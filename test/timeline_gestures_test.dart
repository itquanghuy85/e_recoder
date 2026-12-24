import 'package:e_screen_recorder/features/editor/edit_project.dart';
import 'package:e_screen_recorder/features/editor/editor_controller.dart';
import 'package:e_screen_recorder/features/editor/editor_playback.dart';
import 'package:e_screen_recorder/features/editor/editor_timeline.dart';
import 'package:e_screen_recorder/features/editor/project_store.dart';
import 'package:e_screen_recorder/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/fake_recorder.dart';

class _Player implements PlayerPort {
  int pos = 0;
  @override
  Future<void> seekTo(int ms) async => pos = ms;
  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<int?> positionMs() async => pos;
  @override
  Future<void> setSpeed(double speed) async {}
  @override
  Future<void> setVolume(double volume) async {}
}

/// Editor audit 24/12: what a finger does on the timeline. 80 px a second, the playhead in the middle.
void main() {
  late EditorController c;

  EditorController make() {
    final fake = FakeRecorder();
    addTearDown(fake.controller.close);
    final c = EditorController(
      project: EditProject.fresh(
        sourceUri: 'content://v/1',
        name: 'a.mp4',
        durationMs: 20000,
        frameW: 720,
        frameH: 1600,
      ),
      native: fake,
      store: MemoryProjectStore(),
      autosaveDelay: const Duration(milliseconds: 10),
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<Rect> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        supportedLocales: AppL10n.supportedLocales,
        localizationsDelegates: AppL10n.localizationsDelegates,
        locale: const Locale('vi'),
        home: Scaffold(body: Center(child: EditorTimeline(controller: c))),
      ),
    );
    await tester.pump();
    return tester.getRect(find.byType(EditorTimeline));
  }

  Future<void> drag(WidgetTester tester, Offset from, double dx, {Duration? hold}) async {
    final g = await tester.startGesture(from);
    await tester.pump(hold);
    for (var i = 0; i < 20; i++) {
      await g.moveBy(Offset(dx / 20, 0));
      await tester.pump();
    }
    await g.up();
    await tester.pump(const Duration(milliseconds: 50));
  }

  const video = 22 + 25.0; // middle of the video row

  testWidgets('dragging the video strip moves through the video and keeps Redo', (tester) async {
    c = make();
    c.seekOut(5000);
    c.split();
    c.undo();
    expect(c.canRedo, isTrue);
    final box = await pump(tester);
    await drag(tester, Offset(box.center.dx + 100, box.top + video), -160);
    expect(c.outMs, greaterThan(6000));
    expect(c.canRedo, isTrue);
    expect(c.canUndo, isFalse);
  });

  testWidgets('a trim handle answers from outside the clip, one undo step', (tester) async {
    c = make();
    c.seekOut(20000); // the end of the clip is in the middle
    final box = await pump(tester);
    await drag(tester, Offset(box.center.dx + 20, box.top + video), -160);
    expect(c.project.segments.single.endMs, inInclusiveRange(17900, 18300));
    c.undo();
    await tester.pump(const Duration(milliseconds: 50));
    expect(c.project.segments.single.endMs, 20000);
    expect(c.canUndo, isFalse);
  });

  testWidgets('holding a handle before moving still trims, it does not reorder', (tester) async {
    c = make();
    c.seekOut(10000);
    c.split();
    c.seekOut(20000);
    final box = await pump(tester);
    await drag(
      tester,
      Offset(box.center.dx - 6, box.top + video),
      -160,
      hold: const Duration(milliseconds: 700),
    );
    expect(c.project.segments.first.startMs, 0);
    expect(c.project.segments.last.endMs, inInclusiveRange(17800, 18200));
  });

  testWidgets('while trimming the picture shows the frame at the edge', (tester) async {
    c = make();
    final box = await pump(tester);
    final g = await tester.startGesture(Offset(box.center.dx + 4, box.top + video));
    await tester.pump();
    for (var i = 0; i < 20; i++) {
      await g.moveBy(const Offset(8, 0));
      await tester.pump();
    }
    expect(c.peekSourceMs, c.project.segments.single.startMs);
    expect(c.peekSourceMs, greaterThan(1500));
    await g.up();
    await tester.pump(const Duration(milliseconds: 50));
    expect(c.peekSourceMs, isNull);
  });

  testWidgets('a trimmed edge clicks onto the playhead', (tester) async {
    c = make();
    c.seekOut(1000); // the start of the clip is 80 px left of the playhead
    final box = await pump(tester);
    await drag(tester, Offset(box.center.dx - 80, box.top + video), 74);
    expect(c.project.segments.single.startMs, 1000);
  });

  testWidgets('an overlay does not stick to its own edges', (tester) async {
    c = make();
    c.seekOut(10000);
    c.addText();
    final start = c.project.texts.single.startMs;
    c.seekOut(12500); // its body, away from the handles, is under the finger
    final box = await pump(tester);
    final g = await tester.startGesture(
      Offset(box.center.dx - 80, box.top + 22 + 50 + 4 + 13),
    );
    await tester.pump();
    await g.moveBy(const Offset(40, 0)); // recognised
    await tester.pump();
    final seen = <int>{};
    for (var i = 0; i < 8; i++) {
      await g.moveBy(const Offset(1, 0));
      await tester.pump();
      seen.add(c.project.texts.single.startMs);
    }
    await g.up();
    await tester.pump(const Duration(milliseconds: 50));
    expect(c.project.texts.single.startMs, greaterThan(start));
    expect(seen.length, 8, reason: 'moves with every pixel');
  });

  testWidgets('the left edge of a reversed clip cuts its last frames', (tester) async {
    c = make();
    c.setReverse(true);
    final box = await pump(tester);
    await drag(tester, Offset(box.center.dx + 4, box.top + video), 160);
    final s = c.project.segments.single;
    expect(s.startMs, 0);
    expect(s.endMs, inInclusiveRange(17900, 18300));
  });

  test('a seek while playing is followed, not pulled back', () async {
    c = make();
    final player = _Player();
    final d = PlaybackDriver(
      controller: c,
      player: player,
      tickEvery: const Duration(hours: 1),
    );
    addTearDown(d.dispose);
    await d.play();
    player.pos = 500;
    await d.tick();
    expect(c.outMs, 500);
    c.seekOut(9000);
    await d.tick();
    expect(c.outMs, 9000);
    expect(player.pos, 9000);
    player.pos = 9040;
    await d.tick();
    expect(c.outMs, 9040);
  });

  testWidgets('tapping another clip brings the playhead to its near edge', (tester) async {
    c = make();
    c.seekOut(5000);
    c.split();
    c.seekOut(6000);
    final box = await pump(tester);
    // the first clip ends 1 s (left) of the playhead
    final edge = find.byType(EditorTimeline);
    final px = tester.state<EditorTimelineState>(edge).pxPerMs;
    await tester.tapAt(Offset(box.center.dx - 1500 * px, box.top + video));
    await tester.pump(const Duration(milliseconds: 50));
    expect(c.selectedSegment, 0);
    expect(c.outMs, 4999);
  });
}
