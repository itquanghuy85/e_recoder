import 'package:e_screen_recorder/core/native_recorder.dart';
import 'package:e_screen_recorder/features/editor/auto_director.dart';
import 'package:e_screen_recorder/features/editor/edit_project.dart';
import 'package:e_screen_recorder/features/editor/editor_controller.dart';
import 'package:e_screen_recorder/features/editor/editor_tools.dart';
import 'package:e_screen_recorder/features/editor/project_store.dart';
import 'package:e_screen_recorder/features/marker/marker_spec.dart';
import 'package:e_screen_recorder/features/marker/marker_timing.dart';
import 'package:e_screen_recorder/features/purpose/purpose.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/fake_recorder.dart';

// The findings of docs/AUDIT_UX_2026-12-25.md, each with the check that keeps it fixed.

MediaEntry _entry(int n) => MediaEntry(
  uri: 'content://v/$n',
  name: 'ESR_$n.mp4',
  durationMs: 20000,
  size: 1000,
  width: 720,
  height: 1600,
  dateAdded: DateTime(2026, 10, 31),
);

void _screen(WidgetTester tester, Size size, {double text = 1}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

Future<void> _wait(WidgetTester tester, [int n = 6]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

EditorController _marks(List<int> takes, {int pauseMs = 0}) {
  final fake = FakeRecorder();
  final base =
      EditProject.fresh(
        sourceUri: 'content://v/1',
        name: 'a.mp4',
        durationMs: 30000,
        frameW: 720,
        frameH: 1600,
      ).copyWith(
        markers: [
          for (final (i, t) in takes.indexed)
            MarkerItem(
              id: 'm$i',
              spec: const MarkerSpec(type: MarkerType.number),
              cueStartMs: t - MarkerTiming.cueMs,
            ),
        ],
      );
  final c = EditorController(
    project: pauseMs > 0 ? AutoDirector.pauseAtMarkers(base, pauseMs) : base,
    native: fake,
    store: MemoryProjectStore(),
    autosaveDelay: const Duration(milliseconds: 10),
  );
  addTearDown(c.dispose);
  addTearDown(fake.controller.close);
  return c;
}

void main() {
  group('#1 the result screen', () {
    Future<FakeRecorder> open(WidgetTester tester) async {
      _screen(tester, const Size(423, 941));
      final (:app, :fake) = await buildTestApp(
        media: [_entry(9)],
        prefs: {'purpose': Purpose.plain.index},
        projects: MemoryProjectStore(),
      );
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
      fake.controller.add(
        RecSavedEvent('content://v/9', 'ESR_9.mp4', 20000, 1000),
      );
      await _wait(tester);
      return fake;
    }

    testWidgets('deletes the recording, only after a yes', (tester) async {
      final fake = await open(tester);
      await tester.tap(find.byKey(const ValueKey('result_delete')));
      await _wait(tester);
      await tester.tap(find.text('Huỷ'));
      await _wait(tester);
      expect(fake.deleted, isEmpty);
      expect(find.byKey(const ValueKey('result_export')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('result_delete')));
      await _wait(tester);
      await tester.tap(find.byKey(const ValueKey('delete_confirm')));
      await _wait(tester);
      expect(fake.deleted, ['content://v/9']);
      expect(find.byKey(const ValueKey('result_export')), findsNothing);
    });

    testWidgets('shares the recording as it is; both shut while exporting', (
      tester,
    ) async {
      final fake = await open(tester);
      await tester.tap(find.byKey(const ValueKey('result_share_original')));
      await tester.pump();
      expect(fake.calls, contains('share'));
      await tester.tap(find.byKey(const ValueKey('result_export')));
      await tester.pump(const Duration(milliseconds: 100));
      for (final k in ['result_share_original', 'result_delete']) {
        final b = tester.widget<IconButton>(find.byKey(ValueKey(k)));
        expect(b.onPressed, isNull, reason: k);
      }
    });
  });

  testWidgets('#2 "do not remind" stops the show-taps question', (
    tester,
  ) async {
    _screen(tester, const Size(423, 941));
    final (:app, :fake) = await buildTestApp(
      prefs: {'privacy.touchNoticeSeen': true},
    );
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('record_start')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('taps_off_quiet')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('taps_off_continue')));
    await _wait(tester, 12);
    expect(fake.calls, contains('start'));
    await fake.stop();
    await _wait(tester);
    fake.calls.clear();
    await tester.tap(find.byKey(const ValueKey('record_start')));
    await _wait(tester, 12);
    expect(find.byKey(const ValueKey('taps_off_dialog')), findsNothing);
    expect(fake.calls, contains('start'));
  });

  group('the Library', () {
    Future<FakeRecorder> pickTwo(WidgetTester tester) async {
      _screen(tester, const Size(423, 941));
      final (:app, :fake) = await buildTestApp(
        media: [_entry(1), _entry(2), _entry(3)],
      );
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Thư viện'));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('ESR_1.mp4').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('ESR_2.mp4').first);
      await tester.pumpAndSettle();
      return fake;
    }

    testWidgets('#3 deletes the picked videos after one question', (
      tester,
    ) async {
      final fake = await pickTwo(tester);
      await tester.tap(find.byKey(const ValueKey('library_delete')));
      await tester.pumpAndSettle();
      expect(find.text('Xoá 2 video?'), findsOneWidget);
      expect(fake.deleted, isEmpty);
      await tester.tap(find.byKey(const ValueKey('delete_confirm')));
      await tester.pumpAndSettle();
      expect(fake.deleted, ['content://v/1', 'content://v/2']);
      expect(find.text('Đã xoá 2 video'), findsOneWidget);
      expect(find.byKey(const ValueKey('library_delete')), findsNothing);
    });

    testWidgets('#3 what could not be deleted is said and stays picked', (
      tester,
    ) async {
      final fake = await pickTwo(tester);
      fake.undeletable.add('content://v/2');
      await tester.tap(find.byKey(const ValueKey('library_delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('delete_confirm')));
      await tester.pumpAndSettle();
      expect(
        find.text('Đã xoá 1 video, 1 video chưa xoá được.'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('library_delete')), findsOneWidget);
    });

    testWidgets('#4 #6 Back does not close a running join; Share when done', (
      tester,
    ) async {
      final fake = await pickTwo(tester);
      await tester.tap(find.bySemanticsIdentifier('library_join'));
      await _wait(tester);
      expect(fake.calls, contains('startExport'));
      await tester.binding.handlePopRoute();
      await _wait(tester);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      fake.controller.add(
        ExportDoneEvent('content://e/1', 'ESR_join_1.mp4', 40000, 5000),
      );
      await _wait(tester);
      await tester.tap(find.bySemanticsIdentifier('join_share'));
      await tester.pump();
      expect(fake.calls, contains('share'));
      await tester.binding.handlePopRoute();
      await _wait(tester);
      expect(find.bySemanticsIdentifier('join_share'), findsNothing);
    });
  });

  testWidgets('#5 a wide screen gets two columns, a phone one', (tester) async {
    _screen(tester, const Size(880, 980));
    final (:app, fake: _) = await buildTestApp(
      media: [for (var i = 1; i <= 7; i++) _entry(i)],
    );
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    final column = find.byKey(const ValueKey('record_recent_column'));
    expect(column, findsOneWidget);
    expect(
      tester.getRect(find.byKey(const ValueKey('record_start'))).left,
      greaterThan(400),
    );
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(423, 941);
    await tester.pumpAndSettle();
    expect(column, findsNothing);
    expect(tester.takeException(), isNull);
  });

  group('marks', () {
    test('a mark moves to a time and to the playhead, one undo each', () async {
      final c = _marks([3000, 9000]);
      c.moveMarkTo('m0', 3100);
      expect(c.project.markers.first.takeMs, 3100);
      c.seekOut(5000);
      c.moveMarkToPlayhead('m0');
      expect(c.project.markers.first.takeMs, closeTo(5000, 1));
      c.undo();
      expect(c.project.markers.first.takeMs, 3100);
      // never before the start
      c.moveMarkTo('m0', -500);
      expect(c.project.markers.first.cueStartMs, 0);
      await Future<void>.delayed(const Duration(milliseconds: 30));
    });

    test('the still made for a mark goes with it, near and far', () async {
      final c = _marks([3000, 9000, 20000], pauseMs: 800);
      List<int> stills() => [
        for (final s in c.project.segments)
          if (s.isStill) s.startMs,
      ];
      final len = c.project.outDurationMs;
      expect(stills(), [3000, 9000, 20000]);
      final at = c.project.sourceToOut(9000);
      c.moveMarkTo('m1', 9100);
      expect(stills(), [3000, 9100, 20000]);
      // one small step is one small step in the finished video
      expect(c.project.sourceToOut(9100) - at, 100);
      c.moveMarkTo('m1', 25000);
      expect(stills(), [3000, 20000, 25000]);
      expect(c.project.outDurationMs, closeTo(len, 2));
      c.undo();
      c.undo();
      expect(stills(), [3000, 9000, 20000]);
      // dragged on the timeline: the still catches up when the finger lifts, in the same undo step
      final m = c.project.markers[1];
      c.beginGesture();
      c.updateMarker(m.copyWith(cueStartMs: m.cueStartMs + 700), record: false);
      c.endMarkDrag('m1', m.takeMs);
      expect(stills(), [3000, 9700, 20000]);
      c.undo();
      expect(stills(), [3000, 9000, 20000]);
      expect(c.project.markers[1].takeMs, 9000);
      await Future<void>.delayed(const Duration(milliseconds: 30));
    });

    test('two quick touches: each still goes with its own mark', () async {
      final c = _marks([3000, 3500], pauseMs: 800);
      // the second touch 0.5 s later shares the first still: it stays
      c.moveMarkTo('m0', 2900);
      expect(c.project.segments.where((s) => s.isStill).single.startMs, 3000);
      c.undo();
      // with a still of its own, only its own goes
      c.seekOut(c.project.sourceToOut(3500));
      final both = AutoDirector.freezeAt(c.project, 3500, 800);
      final moved = AutoDirector.moveFreeze(both, 'm1', 3500, 3600);
      expect(
        [
          for (final s in moved.segments)
            if (s.isStill) s.startMs,
        ],
        [3000, 3600],
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
    });

    test('an earlier mark without a still does not hold the next one', () {
      final c = _marks([3000, 4200, 5300], pauseMs: 800);
      // 4200 shares the still of 3000; 5300 has its own
      final moved = AutoDirector.moveFreeze(c.project, 'm2', 5300, 5400);
      expect(
        [
          for (final s in moved.segments)
            if (s.isStill) s.startMs,
        ],
        [3000, 5400],
      );
    });

    test('the marks beside one, in order of time', () {
      final c = _marks([9000, 3000, 6000]);
      expect(c.markBeside('m2', -1)!.id, 'm1');
      expect(c.markBeside('m2', 1)!.id, 'm0');
      expect(c.markBeside('m1', -1), isNull);
      expect(c.markBeside('m0', 1), isNull);
    });
  });

  for (final big in [false, true]) {
    testWidgets(
      'slider label ${big ? 'above, large' : 'beside, normal'} font',
      (tester) async {
        _screen(tester, const Size(360, 640), text: big ? 1.6 : 1);
        final c = _marks([3000]);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => editorSlider(
                  context: context,
                  c: c,
                  id: 'x',
                  label: 'Tốc độ phóng to',
                  value: 1,
                  min: 0,
                  max: 2,
                  fmt: (v) => '$v',
                  onChanged: (_) {},
                ),
              ),
            ),
          ),
        );
        final label = tester.getRect(find.text('Tốc độ phóng to'));
        final slider = tester.getRect(find.byType(Slider));
        expect(label.bottom <= slider.top + 1, big);
        expect(slider.width, greaterThan(big ? 300 : 150));
        expect(tester.takeException(), isNull);
      },
    );
  }
}
