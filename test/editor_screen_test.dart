import 'package:e_screen_recorder/core/native_recorder.dart';
import 'package:e_screen_recorder/features/editor/editor_screen.dart';
import 'package:e_screen_recorder/features/editor/editor_stage.dart';
import 'package:e_screen_recorder/features/editor/editor_timeline.dart';
import 'package:e_screen_recorder/features/editor/editor_tools.dart';
import 'package:e_screen_recorder/features/editor/project_store.dart';
import 'package:e_screen_recorder/features/purpose/result_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// Comes with video_player: only the fake player below needs it.
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'helpers/fake_recorder.dart';

class _FakeVideo extends VideoPlayerPlatform {
  @override
  Future<void> init() async {}
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async => 1;
  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => Stream.value(
    VideoEvent(
      eventType: VideoEventType.initialized,
      duration: const Duration(seconds: 20),
      size: const Size(720, 1600),
    ),
  );
  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const SizedBox.expand();
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}
  @override
  Future<void> play(int playerId) async {}
  @override
  Future<void> pause(int playerId) async {}
  @override
  Future<void> seekTo(int playerId, Duration position) async {}
  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;
  @override
  Future<void> dispose(int playerId) async {}
}

/// The whole editor screen, as a person sees it. The parts have their own tests; this one is here because
/// a preview that could not be built passed all of them and showed as a grey box on the phone (24/12).
void main() {
  Future<void> open(WidgetTester tester, {Size size = const Size(423, 941)}) async {
    VideoPlayerPlatform.instance = _FakeVideo();
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (:app, fake: _) = await buildTestApp(projects: MemoryProjectStore());
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator).first).push(
      MaterialPageRoute<void>(
        builder: (_) => EditorScreen(
          entry: MediaEntry(
            uri: 'content://v/9',
            name: 'ESR_9.mp4',
            durationMs: 20000,
            size: 1000,
            width: 720,
            height: 1600,
            fps: 30,
            dateAdded: DateTime(2026),
          ),
        ),
      ),
    );
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6)); // the swipe hint waits 5 s
  }

  testWidgets('it opens, with a picture, and nothing jumps between tools', (tester) async {
    await open(tester);
    expect(tester.takeException(), isNull);
    final stage = tester.getRect(find.byType(EditorStage));
    // the picture gets at least a third of the screen with every tool showing
    expect(stage.height, greaterThan(941 / 3));
    await tester.tap(find.byKey(const ValueKey('editor_mode_advanced')));
    await tester.pump(const Duration(milliseconds: 400));
    // What the mode means shows for a moment (the Maestro flow may look too late for it).
    expect(find.textContaining('Hiện đủ công cụ'), findsOneWidget);
    final advanced = tester.getRect(find.byType(EditorStage));
    for (final id in ['tool_text', 'tool_cover', 'tool_auto', 'tool_cut']) {
      await tester.tap(find.bySemanticsIdentifier(id), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull, reason: id);
      expect(tester.getRect(find.byType(EditorStage)), advanced, reason: id);
    }
    await close(tester);
  });

  testWidgets('an edit made after exporting can be exported', (tester) async {
    VideoPlayerPlatform.instance = _FakeVideo();
    tester.view.physicalSize = const Size(423, 941);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final entry = MediaEntry(
      uri: 'content://v/9',
      name: 'ESR_9.mp4',
      durationMs: 20000,
      size: 1000,
      width: 720,
      height: 1600,
      fps: 30,
      dateAdded: DateTime(2026),
    );
    final (:app, :fake) = await buildTestApp(
      media: [entry],
      projects: MemoryProjectStore(),
    );
    Future<void> wait([int n = 8]) async {
      for (var i = 0; i < n; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    bool canExport() =>
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('result_export')))
            .onPressed !=
        null;
    Future<void> visitEditor({required bool change}) async {
      await tester.tap(find.byKey(const ValueKey('result_edit')));
      await wait();
      if (change) {
        await tester.tap(find.bySemanticsIdentifier('tool_text'));
        await wait(2);
        await tester.tap(find.bySemanticsIdentifier('add_text'));
        await wait(2);
      }
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await wait(12);
    }

    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator).first).push(
      MaterialPageRoute<void>(builder: (_) => ResultScreen(entry: entry)),
    );
    await wait();
    await tester.tap(find.byKey(const ValueKey('result_export')));
    await wait(2);
    fake.controller.add(
      ExportDoneEvent('content://e/1', 'ESR_edit_9.mp4', 20000, 5000),
    );
    await wait(2);
    expect(canExport(), isFalse);
    // Only looked: what was exported still matches, Share stays.
    await visitEditor(change: false);
    expect(find.byKey(const ValueKey('result_share')), findsOneWidget);
    await visitEditor(change: true);
    expect(find.byKey(const ValueKey('result_share')), findsNothing);
    expect(canExport(), isTrue);
    await close(tester);
  });

  testWidgets('on its side and on a short screen it builds too', (tester) async {
    await open(tester, size: const Size(941, 423));
    expect(tester.takeException(), isNull);
    expect(find.byType(EditorStage), findsOneWidget);
    await close(tester);
    await open(tester, size: const Size(360, 480));
    expect(tester.takeException(), isNull);
    expect(find.byType(EditorStage), findsOneWidget);
    await close(tester);
  });

  for (final size in const [Size(752, 835), Size(835, 752), Size(1280, 800)]) {
    testWidgets('a large screen ($size) gives the picture and the tools room', (
      tester,
    ) async {
      await open(tester, size: size);
      expect(tester.takeException(), isNull);
      final stage = tester.getRect(find.byType(EditorStage));
      final tools = tester.getRect(find.byType(EditorTools));
      final line = tester.getRect(find.byType(EditorTimeline));
      expect(tools.left, greaterThanOrEqualTo(stage.right));
      expect(stage.height, greaterThan(size.height * 0.5));
      expect(tools.height, greaterThan(size.height * 0.5));
      expect(line.top, greaterThanOrEqualTo(stage.bottom));
      expect(line.width, size.width);

      // Hidden tools give their width to the picture and can be called back.
      await tester.tap(find.bySemanticsIdentifier('tools_toggle'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.getRect(find.byType(EditorStage)).width, size.width);
      await tester.tap(find.bySemanticsIdentifier('tools_toggle'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.getRect(find.byType(EditorStage)), stage);

      // The keyboard: picture and tools stay, the timeline steps aside.
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      expect(find.byType(EditorTimeline), findsNothing);
      expect(
        tester.getRect(find.byType(EditorTools)).height,
        greaterThan(size.height * 0.3),
      );
      tester.view.resetViewInsets();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.getRect(find.byType(EditorTimeline)), line);
      await close(tester);
    });
  }
}
