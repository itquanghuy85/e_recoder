import 'package:e_screen_recorder/app/settings_store.dart';
import 'package:e_screen_recorder/core/native_recorder.dart';
import 'package:e_screen_recorder/core/permissions_gateway.dart';
import 'package:e_screen_recorder/features/editor/editor_controller.dart';
import 'package:e_screen_recorder/features/editor/auto_director.dart';
import 'package:e_screen_recorder/features/editor/edit_project.dart';
import 'package:e_screen_recorder/features/editor/touch_log.dart';
import 'package:e_screen_recorder/features/editor/project_store.dart';
import 'package:e_screen_recorder/features/marker/marker_settings.dart';
import 'package:e_screen_recorder/features/marker/marker_spec.dart';
import 'package:e_screen_recorder/features/record/recorder_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_recorder.dart';

Future<(ProviderContainer, FakeRecorder, MemoryProjectStore)> _make([
  Map<String, Object> prefs = const {},
]) async {
  SharedPreferences.setMockInitialValues(prefs);
  final store = MemoryProjectStore();
  final fake = FakeRecorder();
  final container = ProviderContainer(
    overrides: [
      settingsStoreProvider.overrideWithValue(await SettingsStore.load()),
      nativeRecorderProvider.overrideWithValue(fake),
      permissionsGatewayProvider.overrideWithValue(FakePermissions()),
      projectStoreProvider.overrideWithValue(store),
    ],
  );
  addTearDown(container.dispose);
  addTearDown(fake.controller.close);
  container.read(recorderProvider); // start listening to the event stream
  return (container, fake, store);
}

RecSavedEvent _saved({List<RecMark> marks = const []}) => RecSavedEvent(
  'content://v/9',
  'ESR_9.mp4',
  20000,
  1000,
  width: 720,
  height: 1600,
  marks: marks,
);

RecMark _mark(int t, {MarkerType type = MarkerType.finger, double x = 0.5}) =>
    RecMark(
      tMs: t,
      holdMs: 2500,
      spec: MarkerSpec(type: type, x0: x, y0: 0.4, x1: x, y1: 0.4),
    );

void main() {
  group('marker settings', () {
    test('default to the small dot, bottom-left, no shake', () async {
      final (c, _, _) = await _make();
      final s = c.read(markerSettingsProvider);
      expect(s.mode, MarkMode.dot);
      expect(s.corner, 2);
      expect(s.armShake, isFalse);
      expect(s.autoZoom, isTrue);
      expect(s.autoNumber, isTrue);
    });

    test('the effect time is kept, limited to 0,5 .. 10 s, and reaches recording', () async {
      final (c, fake, _) = await _make({'marker.hold': 7500});
      expect(c.read(markerSettingsProvider).holdMs, 7500);
      await c
          .read(markerSettingsProvider.notifier)
          .update(const MarkerSettings(holdMs: 500));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('marker.hold'), 500);
      // A value from an old or hand-edited store is pulled back into the range.
      final (low, _, _) = await _make({'marker.hold': 50});
      expect(low.read(markerSettingsProvider).holdMs, 500);
      final (high, _, _) = await _make({'marker.hold': 99000});
      expect(high.read(markerSettingsProvider).holdMs, 10000);
      expect(fake, isNotNull);
    });

    test('mode, corner and shake survive a restart', () async {
      final (c, _, _) = await _make();
      await c
          .read(markerSettingsProvider.notifier)
          .update(
            const MarkerSettings(
              mode: MarkMode.clean,
              corner: 3,
              armShake: true,
              autoZoom: false,
            ),
          );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('marker.mode'), MarkMode.clean.index);
      expect(prefs.getInt('marker.corner'), 3);

      final (c2, _, _) = await _make({
        'marker.mode': MarkMode.clean.index,
        'marker.corner': 3,
        'marker.armShake': true,
        'marker.autoZoom': false,
      });
      final s = c2.read(markerSettingsProvider);
      expect(s.mode, MarkMode.clean);
      expect(s.corner, 3);
      expect(s.armShake, isTrue);
      expect(s.autoZoom, isFalse);
    });

    test(
      'a start request carries the mode and corner to the native side',
      () async {
        final (c, fake, _) = await _make({
          'marker.mode': 1,
          'marker.corner': 1,
        });
        await c.read(recorderProvider.notifier).start();
        expect(fake.lastRequest!.markMode, 'clean');
        expect(fake.lastRequest!.markCorner, 1);
        expect(fake.lastRequest!.toMap()['markMode'], 'clean');
      },
    );

    test('clean + automatic needs the overlay permission before recording', () async {
      final (c, fake, _) = await _make({
        'marker.mode': MarkMode.clean.index,
        'marker.touchSourceV2': TouchSource.auto.index,
      });
      fake.overlayGranted = false;
      final r = await c.read(recorderProvider.notifier).start();
      expect(r, StartResult.needsOverlay);
      expect(fake.calls, contains('requestOverlay'));
      expect(fake.calls, isNot(contains('start')));
    });

    test('a save replayed after a background stop still makes the edit', () async {
      final (c, fake, store) = await _make({'marker.mode': 1});
      fake.nextSaved = _saved(marks: [_mark(2000)]);
      await c.read(recorderProvider.notifier).syncSaved();
      await c.read(recorderProvider.notifier).draftReady;
      expect(c.read(recorderProvider).notice, isA<SavedNotice>());
      final p = await store.load('content://v/9');
      expect(p, isNotNull);
      expect(p!.markers.length, 1);
    });

    test('the same saved video announced twice does not open twice', () async {
      final (c, fake, _) = await _make({'marker.mode': 1});
      final e = _saved(marks: [_mark(2000)]);
      fake.controller.add(e);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(c.read(recorderProvider).notice, isA<SavedNotice>());
      c.read(recorderProvider.notifier).clearNotice();
      fake.controller.add(e);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(c.read(recorderProvider).notice, isNull);
    });
  });

  group('draft after a clean recording', () {
    test(
      'marks become a project waiting in the store, zoom and steps applied',
      () async {
        final (c, fake, store) = await _make();
        fake.controller.add(
          _saved(
            marks: [
              _mark(2000, type: MarkerType.number),
              _mark(12000, type: MarkerType.number, x: 0.7),
            ],
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
        final p = await store.load('content://v/9');
        expect(p, isNotNull);
        expect(p!.markers.length, 2);
        expect(p.zooms.length, 2);
        expect(p.markers.map((m) => m.spec.number).toList()..sort(), [1, 2]);
        expect(p.frameW, 720);
        expect(c.read(recorderProvider).notice, isA<SavedNotice>());
      },
    );

    test('with the options off the markers come without zoom', () async {
      final (_, fake, store) = await _make({
        'marker.autoZoom': false,
        'marker.autoNumber': false,
      });
      fake.controller.add(_saved(marks: [_mark(2000)]));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final p = await store.load('content://v/9');
      expect(p!.markers.length, 1);
      expect(p.zooms, isEmpty);
    });

    test('a normal recording leaves no project behind', () async {
      final (_, fake, store) = await _make();
      fake.controller.add(_saved());
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await store.load('content://v/9'), isNull);
    });
  });

  group('automatic touches (no shake, no hidden corner)', () {
    RecSavedEvent withTouches(List<int> times) => RecSavedEvent(
      'content://v/9',
      'ESR_9.mp4',
      20000,
      1000,
      width: 720,
      height: 1600,
      touches: [for (final t in times) RawTouch(tMs: t)],
    );

    test('a start request in clean mode listens to touches, in dot mode it does not', () async {
      final (c, fake, _) = await _make({'marker.mode': 1});
      await c.read(recorderProvider.notifier).start();
      expect(fake.lastRequest!.watchTouches, isTrue);
      expect(fake.lastRequest!.toMap()['watchTouches'], true);
      final (c2, fake2, _) = await _make({'marker.mode': 0});
      await c2.read(recorderProvider.notifier).start();
      expect(fake2.lastRequest!.watchTouches, isFalse);
    });

    test('the other ways of finding touches do not listen', () async {
      for (final src in [0, 1, 2]) {
        final (c, fake, _) = await _make({
          'marker.mode': 1,
          'marker.touchSourceV2': src,
        });
        await c.read(recorderProvider.notifier).start();
        expect(fake.lastRequest!.watchTouches, isFalse, reason: 'source $src');
      }
    });

    test(
      'a choice saved before the automatic source existed does not hide it',
      () async {
        // the old key held "manual" for almost everyone because it was the quiet default
        final (c, _, _) = await _make({'marker.touchSource': 2});
        expect(c.read(markerSettingsProvider).touchSource, TouchSource.auto);
      },
    );

    test('automatic is the default source', () async {
      final (c, _, _) = await _make();
      expect(c.read(markerSettingsProvider).touchSource, TouchSource.auto);
    });

    // Found on a phone: every clean video ended on the app's own "Recording 00:16" screen, because the
    // only way to stop was to come back to the app.
    test('stop pressed in the app: the automatic edit ends where the app came back', () async {
      final (_, fake, store) = await _make({'marker.mode': 1});
      fake.touchPlaces[3000] = (x: 0.3, y: 0.6);
      fake.controller.add(
        RecSavedEvent(
          'content://v/9',
          'ESR_9.mp4',
          20000,
          1000,
          width: 720,
          height: 1600,
          touches: [RawTouch(tMs: 3000), RawTouch(tMs: 16500)],
          tailMs: 16000,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final p = (await store.load('content://v/9'))!;
      expect(p.segments.last.endMs, lessThanOrEqualTo(16000));
      expect(p.outDurationMs, lessThanOrEqualTo(16000 + 3000)); // plus the freeze of one step at most
      // the touch on the way back is not a step
      expect(fake.calls, contains('locateTouches:1'));
    });

    // Found on a phone without "show taps": six calculator keys, six marks on the number line (what
    // changed), none on the keys. A guessed place gets no mark and no zoom.
    test('a place only guessed from the screen change gets no mark', () async {
      final (_, fake, store) = await _make({'marker.mode': 1});
      fake.touchPlaces[3000] = (x: 0.3, y: 0.6);
      fake.touchPlaces[9000] = (x: 0.5, y: 0.2);
      fake.guessedPlaces.add(9000);
      fake.controller.add(withTouches([3000, 9000]));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final p = (await store.load('content://v/9'))!;
      expect(p.markers.length, 1);
      expect(p.markers.single.spec.x0, closeTo(0.3, 0.05));
      expect(p.zooms.every((z) => (z.fy - 0.2).abs() > 0.05), isTrue);
    });

    test('no tail known: the whole recording stays', () async {
      final (_, fake, store) = await _make({'marker.mode': 1});
      fake.controller.add(withTouches([]));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final p = (await store.load('content://v/9'))!;
      expect(p.segments.single.endMs, 20000);
    });

    test('touches alone make a finished edit: a mark only where the place was found', () async {
      final (_, fake, store) = await _make({'marker.mode': 1});
      fake.touchPlaces[3000] = (x: 0.3, y: 0.6);
      // 9000 has no place: no mark at a guessed spot (it would show the viewer the wrong place)
      fake.controller.add(withTouches([3000, 9000]));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final p = (await store.load('content://v/9'))!;
      expect(fake.calls, contains('locateTouches:2'));
      expect(p.markers.length, 1);
      expect(p.markers.single.spec.x0, closeTo(0.3, 1e-9));
      expect(p.markers.single.spec.y0, closeTo(0.6, 1e-9));
      expect(p.markers.single.estimated, isFalse);
      expect(p.texts, isEmpty);
      expect(p.segments.any((s) => s.isStill), isTrue); // the freeze at the touch
      expect(p.zooms.length, 1);
    });

    test('the press on the stop button is not a step', () async {
      final (_, fake, store) = await _make({'marker.mode': 1});
      fake.touchPlaces[3000] = (x: 0.3, y: 0.6);
      fake.touchPlaces[19500] = (x: 0.5, y: 0.9); // the stop button, 0.5 s before the end
      fake.controller.add(withTouches([3000, 19500]));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final p = (await store.load('content://v/9'))!;
      expect(fake.calls, contains('locateTouches:1'));
      expect(p.markers.length, 1);
      expect(p.markers.single.spec.x0, closeTo(0.3, 1e-9));
    });

    test('only the stop press heard: nothing to build', () async {
      final (_, fake, store) = await _make({'marker.mode': 1});
      fake.controller.add(withTouches([19600]));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(fake.calls.where((e) => e.startsWith('locateTouches')), isEmpty);
      final p = await store.load('content://v/9');
      expect(p?.markers ?? const [], isEmpty);
    });

    test('no touches heard: an empty edit is still saved and announced', () async {
      final (_, fake, store) = await _make({'marker.mode': 1});
      fake.controller.add(_saved());
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(fake.calls.where((e) => e.startsWith('locateTouches')), isEmpty);
      // The project exists (so the person can add marks by hand and knows the pass ran), with none.
      final p = await store.load('content://v/9');
      expect(p, isNotNull);
      expect(p!.markers, isEmpty);
      // ...and it remembers that the pass heard nothing, so the editor can say so.
      expect(p.autoHeard, 0);
      final ed = EditorController(project: p, native: fake, store: store);
      expect(ed.autoPassWithoutMarks, 0);
    });

    test('heard touches are remembered in the project, the stop press is not', () async {
      final (_, fake, store) = await _make({'marker.mode': 1});
      fake.touchPlaces[3000] = (x: 0.3, y: 0.6);
      fake.controller.add(withTouches([3000, 9000, 19600]));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final p = (await store.load('content://v/9'))!;
      expect(p.autoHeard, 2);
      // marks came out of it: nothing to warn about
      expect(
        EditorController(project: p, native: fake, store: store)
            .autoPassWithoutMarks,
        isNull,
      );
    });

    test('dot mode and old projects carry no automatic pass', () async {
      final (_, fake, store) = await _make({'marker.mode': 0});
      fake.controller.add(_saved(marks: [_mark(2000)]));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final p = (await store.load('content://v/9'))!;
      expect(p.autoHeard, isNull);
      expect(p.encode().contains('autoHeard'), isFalse);
      // an old file without the key reads back as "no pass", a new one keeps its value
      expect(EditProject.decode(p.encode()).autoHeard, isNull);
      expect(
        EditProject.decode(p.copyWith(autoHeard: 3).encode()).autoHeard,
        3,
      );
    });

    test('hand-placed marks and heard touches live together', () async {
      final (_, fake, store) = await _make({'marker.mode': 1});
      fake.touchPlaces[5000] = (x: 0.7, y: 0.2);
      fake.controller.add(
        RecSavedEvent(
          'content://v/9',
          'ESR_9.mp4',
          20000,
          1000,
          width: 720,
          height: 1600,
          marks: [_mark(1000)],
          touches: [RawTouch(tMs: 5000)],
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final p = (await store.load('content://v/9'))!;
      expect(p.markers.length, greaterThanOrEqualTo(2));
    });
  });

  group('editor auto direct', () {
    test(
      'analyses idle stretches once and applies everything as one undo step',
      () async {
        final fake = FakeRecorder();
        addTearDown(fake.controller.close);
        fake.idleRanges = [(startMs: 8000, endMs: 18000)];
        final base = AutoDirector.draft(
          EditProject.fresh(
            sourceUri: 'content://v/3',
            name: 'a.mp4',
            durationMs: 30000,
            frameW: 720,
            frameH: 1600,
          ),
          [_mark(2000)],
        );
        final c = EditorController(
          project: base,
          native: fake,
          store: MemoryProjectStore(),
          autosaveDelay: const Duration(milliseconds: 10),
        );
        addTearDown(c.dispose);

        await c.directAuto();
        expect(fake.calls.where((e) => e == 'analyzeIdle').length, 1);
        expect(c.project.zooms, isNotEmpty);
        expect(c.project.segments.any((s) => s.speed > 1), isTrue);
        expect(c.lastDirect!.zooms, 1);
        expect(c.lastDirect!.idle, 1);
        expect(c.directing, isFalse);

        c.undo();
        expect(c.project.zooms, isEmpty);
        expect(c.project.segments.length, 1);
      },
    );

    test('with idle off the video is not analysed', () async {
      final fake = FakeRecorder();
      addTearDown(fake.controller.close);
      final c = EditorController(
        project: AutoDirector.draft(
          EditProject.fresh(
            sourceUri: 'content://v/3',
            name: 'a.mp4',
            durationMs: 30000,
            frameW: 720,
            frameH: 1600,
          ),
          [_mark(2000)],
        ),
        native: fake,
        store: MemoryProjectStore(),
      );
      addTearDown(c.dispose);
      c.setDirectorOptions(const DirectorOptions(idle: false));
      await c.directAuto();
      expect(fake.calls, isNot(contains('analyzeIdle')));
      expect(c.project.zooms, isNotEmpty);
    });
  });

  group('editor build from touches', () {
    EditorController make(FakeRecorder fake) {
      final c = EditorController(
        project: EditProject.fresh(
          sourceUri: 'content://v/3',
          name: 'a.mp4',
          durationMs: 30000,
          frameW: 720,
          frameH: 1600,
        ),
        native: fake,
        store: MemoryProjectStore(),
      );
      addTearDown(c.dispose);
      c.setDirectorOptions(const DirectorOptions(idle: false, pauseMs: 800));
      return c;
    }

    test('one undo step: marks, typing step and freezes', () async {
      final fake = FakeRecorder();
      addTearDown(fake.controller.close);
      fake.touches = [
        const RawTouch(tMs: 2000, x: 0.5, y: 0.3),
        for (var i = 0; i < 6; i++)
          RawTouch(tMs: 6000 + i * 300, x: 0.1 + i * 0.1, y: 0.8),
      ];
      for (final t in fake.touches) {
        fake.touchPlaces[t.tMs] = (x: t.x!, y: t.y!);
      }
      final c = make(fake);
      await c.directFromTouches(
        options: c.directorOptions,
        stepPrefix: 'Step ',
      );
      expect(fake.calls, contains('scanTouches:dots'));
      expect(c.lastTouches, (taps: 1, typing: 1, placed: true));
      expect(c.project.markers.length, 1);
      expect(c.project.segments.where((s) => s.isStill).length, 3);
      c.undo();
      expect(c.project.markers, isEmpty);
      expect(c.project.segments.length, 1);
    });

    // The user's report of 25/12: "I touch in one place and the mark points at another". This button put
    // every touch whose place was not seen in the middle of the picture, on top of the right marks.
    test('no place seen: no mark in the middle, nothing changes', () async {
      final fake = FakeRecorder();
      addTearDown(fake.controller.close);
      fake.touches = const [RawTouch(tMs: 4000), RawTouch(tMs: 12000)];
      final c = make(fake);
      final before = c.project;
      await c.directFromTouches(
        options: c.directorOptions.copyWith(pauseZoom: 1.5),
        stepPrefix: 'Step ',
      );
      expect(c.lastTouches, (taps: 2, typing: 0, placed: false));
      expect(identical(c.project, before), isTrue);
      expect(c.canUndo, isFalse);
    });

    test('a place only guessed is not a place seen', () async {
      final fake = FakeRecorder();
      addTearDown(fake.controller.close);
      fake.touches = const [RawTouch(tMs: 4000), RawTouch(tMs: 12000)];
      fake.touchPlaces[4000] = (x: 0.2, y: 0.3);
      fake.touchPlaces[12000] = (x: 0.8, y: 0.9);
      fake.guessedPlaces.add(12000);
      final c = make(fake);
      await c.directFromTouches(
        options: c.directorOptions,
        stepPrefix: 'Step ',
      );
      expect(c.project.markers.map((m) => m.touchMs), [4000]);
      expect(c.project.markers.single.spec.x0, closeTo(0.2, 1e-9));
    });

    test('an older project with far fewer dots than touches heard gets no marks', () async {
      final fake = FakeRecorder();
      addTearDown(fake.controller.close);
      fake.touches = const [RawTouch(tMs: 4000), RawTouch(tMs: 12000)];
      fake.touchPlaces[4000] = (x: 0.1, y: 0.93);
      fake.touchPlaces[12000] = (x: 0.1, y: 0.13);
      final c = make(fake);
      c.applyForTest(c.project.copyWith(autoHeard: 25));
      final before = c.project;
      await c.directFromTouches(
        options: c.directorOptions,
        stepPrefix: 'Step ',
      );
      expect(c.lastTouches!.placed, isFalse);
      expect(identical(c.project, before), isTrue);
    });

    test('pressed twice: the marks are replaced, not doubled, and keep their look', () async {
      final fake = FakeRecorder();
      addTearDown(fake.controller.close);
      final c = make(fake);
      c.applyForTest(
        c.project.copyWith(heardMs: [4000, 12000], tapsShown: true),
      );
      fake.touchPlaces[4000] = (x: 0.2, y: 0.3);
      fake.touchPlaces[12000] = (x: 0.8, y: 0.9);
      Future<void> press() => c.directFromTouches(
        options: c.directorOptions,
        stepPrefix: 'Step ',
      );
      await press();
      // The times heard while recording are used, not a new search.
      expect(fake.calls.where((e) => e.startsWith('scanTouches')), isEmpty);
      c.restyleMarkers(type: MarkerType.star);
      final once = c.project;
      await press();
      expect(c.project.markers.length, 2);
      expect(c.project.markers.map((m) => m.spec.type).toSet(), {
        MarkerType.star,
      });
      expect(c.project.outDurationMs, once.outDurationMs);
      c.undo();
      expect(c.project.markers.length, 2);
    });
  });
}
