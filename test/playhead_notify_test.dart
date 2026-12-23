import 'package:e_screen_recorder/features/editor/edit_project.dart';
import 'package:e_screen_recorder/features/editor/editor_controller.dart';
import 'package:e_screen_recorder/features/editor/project_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/fake_recorder.dart';

void main() {
  test('playback ticks move the playhead without rebuilding the whole editor', () {
    final fake = FakeRecorder();
    final c = EditorController(
      project: EditProject.fresh(
        sourceUri: 'content://v/1',
        name: 'a.mp4',
        durationMs: 30000,
        frameW: 720,
        frameH: 1600,
      ),
      native: fake,
      store: MemoryProjectStore(),
      autosaveDelay: const Duration(milliseconds: 10),
    );
    addTearDown(c.dispose);
    addTearDown(fake.controller.close);
    c.seekOut(10000);
    c.split();
    c.seekOut(0);
    var full = 0, ticks = 0;
    c.addListener(() => full++);
    c.withPlayhead.addListener(() => ticks++);

    for (var t = 40; t < 2000; t += 40) {
      c.setOutFromPlayer(t);
    }
    expect(full, 0, reason: 'same clip: only the playhead listeners hear it');
    expect(ticks, greaterThan(40));
    expect(c.outMs, 1960);
    expect(c.playhead.value, 1960);

    c.setOutFromPlayer(12000); // into the second clip
    expect(full, 1);
    expect(c.selectedSegment, 1);
  });
}
