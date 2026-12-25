import 'package:e_screen_recorder/core/native_recorder.dart';
import 'package:e_screen_recorder/features/editor/auto_director.dart';
import 'package:e_screen_recorder/features/editor/edit_project.dart';
import 'package:e_screen_recorder/features/editor/editor_controller.dart';
import 'package:e_screen_recorder/features/editor/editor_tools.dart';
import 'package:e_screen_recorder/features/editor/project_store.dart';
import 'package:e_screen_recorder/features/editor/touch_log.dart';
import 'package:e_screen_recorder/features/marker/marker_spec.dart';
import 'package:e_screen_recorder/features/marker/marker_timing.dart';
import 'package:e_screen_recorder/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';

import 'helpers/fake_recorder.dart';

// The findings of docs/AUDIT_SUA_VIDEO_2026-12-25.md, each with the check that keeps it fixed.

EditProject _base() => EditProject.fresh(
  sourceUri: 'content://v/1',
  name: 'a.mp4',
  durationMs: 30000,
  frameW: 720,
  frameH: 1600,
);

MarkerItem _mark(String id, int take, {bool auto = true, double scale = 1}) =>
    MarkerItem(
      id: id,
      spec: MarkerSpec(type: MarkerType.number, x0: 0.4, y0: 0.6, scale: scale),
      cueStartMs: take - MarkerTiming.cueMs,
      holdMs: 1000,
      source: auto ? MarkerItem.autoSource : null,
    );

({EditorController c, FakeRecorder fake}) _rig(EditProject p) {
  final fake = FakeRecorder();
  final c = EditorController(
    project: p,
    native: fake,
    store: MemoryProjectStore(),
    autosaveDelay: const Duration(milliseconds: 10),
  );
  addTearDown(c.dispose);
  addTearDown(fake.controller.close);
  return (c: c, fake: fake);
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 30));

List<int> _stills(EditProject p) => [
  for (final s in p.segments)
    if (s.isStill) s.startMs,
];

const _options = DirectorOptions(pauseMs: 800, idle: false, stepLabel: 'Bước ');

EditProject _directed([List<int> takes = const [5000, 15000]]) =>
    AutoDirector.direct(
      _base().copyWith(markers: [for (final t in takes) _mark('m$t', t)]),
      _options,
    );

void main() {
  group('building again', () {
    test('does not add a second pause beside the first', () {
      final once = _directed();
      final twice = AutoDirector.direct(once, _options);
      expect(_stills(twice), _stills(once));
      expect(twice.outDurationMs, once.outDurationMs);
    });

    test('with another length changes the pause that is there', () {
      final p = AutoDirector.pauseAtMarkers(_directed(), 1200);
      expect(_stills(p), [5000, 15000]);
      expect(p.segments.where((s) => s.isStill).map((s) => s.freezeMs), [
        1200,
        1200,
      ]);
    });
  });

  group('what was made for a mark', () {
    test('goes off and on with it', () async {
      final (:c, fake: _) = _rig(_directed());
      final before = c.project;
      expect(before.zooms.length, 2);
      expect(before.texts.length, 2);
      c.toggleAutoMark('m5000');
      expect(_stills(c.project), [15000]);
      expect(c.project.zooms.length, 1);
      expect(c.project.texts.single.id, 'step_m15000');
      c.toggleAutoMark('m5000');
      expect(_stills(c.project), [5000, 15000]);
      expect(c.project.outDurationMs, before.outDurationMs);
      expect(
        {for (final z in c.project.zooms) '${z.id} ${z.startMs} ${z.endMs}'},
        {for (final z in before.zooms) '${z.id} ${z.startMs} ${z.endMs}'},
      );
      expect(c.project.texts.length, 2);
      await _settle();
    });

    test('goes with a deleted mark, one undo brings all back', () async {
      final (:c, fake: _) = _rig(_directed());
      c.select('m5000');
      c.deleteSelectedOverlay();
      expect(_stills(c.project), [15000]);
      expect(c.project.zooms.length, 1);
      c.undo();
      expect(_stills(c.project), [5000, 15000]);
      expect(c.project.zooms.length, 2);
      expect(c.project.texts.length, 2);
      await _settle();
    });

    test('moves with it', () async {
      final (:c, fake: _) = _rig(_directed());
      final z = c.project.zooms.first;
      c.moveMarkTo('m5000', 7000);
      expect(_stills(c.project), [7000, 15000]);
      expect(c.project.zooms.first.startMs, z.startMs + 2000);
      expect(c.project.texts.first.startMs, 6900);
      c.undo();
      expect(c.project.zooms.first.startMs, z.startMs);
      await _settle();
    });

    test('a zoom shared with another mark stays', () {
      final p = _directed([5000, 6200]);
      expect(p.zooms.length, 1);
      final (next, _) = AutoDirector.withoutMark(p, p.markers.first);
      expect(next.zooms.length, 1);
    });

    test('a freeze the person made stays when their own mark goes', () {
      final p = AutoDirector.freezeAt(
        _base().copyWith(markers: [_mark('a', 5000, auto: false)]),
        5000,
        800,
      );
      final (next, _) = AutoDirector.withoutMark(p, p.markers.single);
      expect(_stills(next), [5000]);
    });
  });

  // The user's report of 26/12: in the bottom bar "I press More and the mark is on Home".
  test('a mark is gone when the next touch comes, also one without a place', () {
    MarkerItem home(TouchEvent next) => AutoDirector.fromTouches(
      _base(),
      [
        const TouchEvent(tMs: 5000, kind: TouchKind.tap, x: 0.1, y: 0.92),
        next,
      ],
      const DirectorOptions(guessUnknown: false, markerHoldMs: 2500),
    ).markers.single;
    for (final next in const [
      TouchEvent(tMs: 6400, kind: TouchKind.tap),
      TouchEvent(tMs: 6400, kind: TouchKind.swipe, x: 0.5, y: 0.5),
    ]) {
      expect(home(next).takeMs, 5000);
      expect(home(next).endMs, lessThanOrEqualTo(6400));
    }
    // A bounce of the same press does not cut the mark short.
    expect(
      home(const TouchEvent(tMs: 5100, kind: TouchKind.noise)).endMs,
      greaterThan(7000),
    );
  });

  test('the ring of a quick next touch waits until its page is there', () {
    final p = AutoDirector.fromTouches(_base(), const [
      TouchEvent(
        tMs: 5000,
        kind: TouchKind.tap,
        x: 0.5,
        y: 0.5,
        changeMs: 5440,
      ),
      TouchEvent(tMs: 6150, kind: TouchKind.tap, x: 0.1, y: 0.1),
      TouchEvent(tMs: 12000, kind: TouchKind.tap, x: 0.4, y: 0.4),
    ], const DirectorOptions(guessUnknown: false));
    // The page came at 5440 and has settled at 5690; the ring of the next touch would start at 5650.
    expect(p.markers.map((m) => m.cueHideMs), [0, 40, 0]);
    expect(p.markers[1].takeMs, 6150);
    final back = EditProject.decode(p.encode());
    expect(back.markers[1].cueHideMs, 40);
    final sent = p.toExportMap(outHeight: 0, bitrate: 1)['markers']! as List;
    expect((sent[1] as Map)['cueHideMs'], 40);
    // The zoom does not run ahead over the old page either.
    final z = AutoDirector.autoZoom(p);
    expect(z.zooms.every((e) => e.startMs < 5000 || e.startMs >= 5690), isTrue);
  });

  group('a pause moved far', () {
    test('keeps its length', () {
      var p = _base().copyWith(markers: [_mark('a', 5000)]);
      p = AutoDirector.freezeAt(p, 5000, 5000, maxMs: 30000).splitAt(10000);
      final moved = AutoDirector.moveFreeze(p, 'a', 5000, 12000);
      expect(_stills(moved), [12000]);
      expect(moved.segments.firstWhere((s) => s.isStill).freezeMs, 5000);
    });

    test('to a part that was cut out: stays instead of vanishing', () {
      var p = _base().copyWith(markers: [_mark('a', 5000)]);
      p = AutoDirector.freezeAt(p, 5000, 800).splitAt(10000).splitAt(20000);
      final cut = p.segments.indexWhere((s) => s.startMs == 10000);
      p = p.deleteSegment(cut);
      expect(_stills(AutoDirector.moveFreeze(p, 'a', 5000, 15000)), [5000]);
    });
  });

  test('another kind of mark keeps its size', () {
    final p = _base().copyWith(markers: [_mark('a', 5000, scale: 1.5)]);
    final next = AutoDirector.restyleMarkers(p, type: MarkerType.circle);
    expect(next.markers.single.spec.scale, 1.5);
  });

  group('a part of the video', () {
    EditorController pick(int from, int to) {
      final c = _rig(_base()).c;
      c.seekOut(from);
      c.startRange();
      c.seekOut(to);
      return c;
    }

    test('is deleted in one step, picked in either direction', () async {
      for (final (a, b) in [(4000, 9000), (9000, 4000)]) {
        final c = pick(a, b);
        expect(c.deleteRange(), isTrue);
        expect(c.project.outDurationMs, 25000);
        expect(c.project.segments.map((s) => s.startMs), [0, 9000]);
        expect(c.rangeFrom, isNull);
        c.undo();
        expect(c.project.segments.length, 1);
      }
      await _settle();
    });

    test('is sped up or muted, the rest is not', () async {
      final c = pick(4000, 12000);
      expect(c.speedRange(4), isTrue);
      expect(c.project.segments.map((s) => s.speed), [1, 4, 1]);
      expect(c.project.outDurationMs, 24000);
      final d = pick(4000, 12000);
      expect(d.muteRange(), isTrue);
      expect(d.project.segments.map((s) => s.volume), [1, 0, 1]);
      await _settle();
    });

    test('too short, or the whole video: nothing is done', () async {
      expect(pick(4000, 4100).deleteRange(), isFalse);
      final c = pick(0, 30000);
      expect(c.deleteRange(), isFalse);
      expect(c.project.segments.length, 1);
      await _settle();
    });

    test('is forgotten after another edit', () async {
      final c = pick(4000, 9000);
      c.split();
      expect(c.rangeFrom, isNull);
      await _settle();
    });
  });

  test('starts and ends at the playhead, never with nothing left', () async {
    final (:c, fake: _) = _rig(_base());
    c.seekOut(5000);
    c.addZoom();
    c.seekOut(6000);
    expect(c.setEdgeAtPlayhead(start: true), isTrue);
    expect(c.selectedSpan!.start, 6000);
    c.seekOut(9000);
    expect(c.setEdgeAtPlayhead(start: false), isTrue);
    expect(c.selectedSpan, (start: 6000, end: 9000));
    c.seekOut(6100);
    expect(c.setEdgeAtPlayhead(start: false), isFalse);
    expect(c.selectedSpan, (start: 6000, end: 9000));
    c.seekOut(12000);
    c.addText();
    c.seekOut(13000);
    expect(c.setEdgeAtPlayhead(start: false), isTrue);
    expect(c.selectedSpan, (start: 12000, end: 13000));
    await _settle();
  });

  test('zoom in on one mark, once', () async {
    final (:c, fake: _) = _rig(
      _base().copyWith(markers: [_mark('a', 5000, auto: false)]),
    );
    expect(c.zoomOnMark('a'), isTrue);
    final z = c.project.zooms.single;
    expect(z.fx, closeTo(0.4, 1e-9));
    expect(z.startMs, lessThan(5000));
    expect(z.endMs, greaterThan(6000));
    expect(c.zoomOnMark('a'), isFalse);
    expect(c.project.zooms.length, 1);
    await _settle();
  });

  test('a new text over a fast stretch shows for 3 s of the video', () async {
    final (:c, fake: _) = _rig(_base().setSpeed(0, 4));
    c.seekOut(1000);
    c.addText();
    final x = c.project.texts.single;
    expect(
      c.project.sourceToOut(x.endMs) - c.project.sourceToOut(x.startMs),
      closeTo(3000, 5),
    );
    await _settle();
  });

  group('export', () {
    test('no room: said before the work', () async {
      final (:c, :fake) = _rig(_base());
      fake.freeBytes = 1000;
      await c.startExport(ExportQuality.p720);
      expect(c.exportState.phase, ExportPhase.error);
      expect(c.exportState.errorCode, 'save_failed');
      expect(fake.calls, isNot(contains('startExport')));
    });

    test('cancelled from the notification: not running any more', () async {
      final (:c, :fake) = _rig(_base());
      await c.startExport(ExportQuality.p720);
      expect(c.exportState.phase, ExportPhase.running);
      fake.controller.add(ExportCancelledEvent());
      await _settle();
      expect(c.exportState.phase, ExportPhase.idle);
    });
  });

  Future<void> panel(
    WidgetTester tester,
    EditorController c,
    EditorTool tool,
  ) => tester.pumpWidget(
    MaterialApp(
      supportedLocales: AppL10n.supportedLocales,
      localizationsDelegates: AppL10n.localizationsDelegates,
      locale: const Locale('vi'),
      home: Scaffold(
        body: ListenableBuilder(
          listenable: c,
          builder: (_, _) => EditorTools(
            controller: c,
            tool: tool,
            onTool: (_) {},
            newMarkerColor: Colors.red,
            newMarkerThickness: 5,
            video: VideoPlayerController.networkUrl(Uri.parse('https://x/v')),
            advanced: true,
          ),
        ),
      ),
    ),
  );

  testWidgets('typed words are an undo step of their own', (tester) async {
    final (:c, fake: _) = _rig(_base());
    c.addText();
    await panel(tester, c, EditorTool.text);
    await tester.enterText(find.byType(TextField), 'Xin');
    await tester.enterText(find.byType(TextField), 'Xin chào');
    await tester.pump();
    expect(c.project.texts.single.text, 'Xin chào');
    c.undo();
    await tester.pump();
    expect(c.project.texts.single.text, 'Văn bản');
    expect(find.widgetWithText(TextField, 'Văn bản'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('a part is picked and deleted with the buttons', (tester) async {
    final (:c, fake: _) = _rig(_base());
    await panel(tester, c, EditorTool.cut);
    c.seekOut(4000);
    await tester.tap(find.bySemanticsIdentifier('range_start'));
    await tester.pump();
    c.seekOut(9000);
    await tester.pump();
    expect(find.text('Từ 00:04,0 đến 00:09,0'), findsOneWidget);
    await tester.tap(find.bySemanticsIdentifier('range_delete'));
    await tester.pump();
    expect(c.project.outDurationMs, 25000);
    expect(find.bySemanticsIdentifier('range_start'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('a song can start further on', (tester) async {
    final (:c, fake: _) = _rig(
      _base().copyWith(
        audioTracks: [
          const AudioTrack(
            id: 'a1',
            kind: AudioKind.music,
            path: '/x.mp3',
            name: 'x',
            fileMs: 60000,
          ),
        ],
      ),
    );
    c.select('a1');
    await panel(tester, c, EditorTool.audio);
    expect(find.text('Bỏ đoạn đầu bài'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 50));
  });
}
