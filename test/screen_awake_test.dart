import 'package:e_screen_recorder/core/screen_awake.dart';
import 'package:e_screen_recorder/features/editor/edit_project.dart';
import 'package:e_screen_recorder/features/editor/editor_controller.dart';
import 'package:e_screen_recorder/features/editor/project_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/fake_recorder.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('escreenrecorder/recorder');
  final sent = <bool>[];

  setUp(() {
    sent.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'keepScreenOn') {
            sent.add((call.arguments as Map)['on'] as bool);
          }
          return null;
        });
  });

  test('on while a video plays, off when it stops, each said once', () async {
    final a = Object();
    ScreenAwake.set(a, true);
    ScreenAwake.set(a, true);
    ScreenAwake.set(a, false);
    ScreenAwake.set(a, false);
    await pumpEventQueue();
    expect(sent, [true, false]);
  });

  test('one player that closes does not darken another that plays', () async {
    final a = Object();
    final b = Object();
    ScreenAwake.set(a, true);
    ScreenAwake.set(b, true);
    ScreenAwake.set(a, false);
    await pumpEventQueue();
    expect(sent, [true]);
    ScreenAwake.set(b, false);
    await pumpEventQueue();
    expect(sent, [true, false]);
  });

  EditorController editor() => EditorController(
    project: EditProject.fresh(
      sourceUri: 'content://v/1',
      name: 'a.mp4',
      durationMs: 10000,
      frameW: 720,
      frameH: 1600,
    ),
    native: FakeRecorder(),
    store: MemoryProjectStore(),
  );

  test('the editor and the result preview: pause lets the screen sleep', () async {
    final c = editor();
    c.setPlaying(true);
    c.setPlaying(false);
    await pumpEventQueue();
    expect(sent, [true, false]);
    c.dispose();
  });

  test('leaving the editor while it plays lets the screen sleep', () async {
    final c = editor();
    c.setPlaying(true);
    c.dispose();
    await pumpEventQueue();
    expect(sent, [true, false]);
  });
}
