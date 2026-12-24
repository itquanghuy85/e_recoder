import 'package:e_screen_recorder/features/editor/caption_models.dart';
import 'package:e_screen_recorder/features/editor/edit_project.dart';
import 'package:e_screen_recorder/features/editor/editor_controller.dart';
import 'package:e_screen_recorder/features/editor/project_store.dart';
import 'package:e_screen_recorder/features/marker/marker_spec.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/fake_recorder.dart';

/// Editor audit 24/12: things a first-time user could not do or see.
void main() {
  late EditorController c;
  setUp(() {
    c = EditorController(
      project: EditProject.fresh(
        sourceUri: 'content://v/1',
        name: 'a.mp4',
        durationMs: 20000,
        frameW: 720,
        frameH: 1600,
      ),
      native: FakeRecorder(),
      store: MemoryProjectStore(),
      autosaveDelay: const Duration(milliseconds: 10),
    );
  });
  tearDown(() => c.dispose());

  test('items added with the playhead at the end last a second, not zero', () {
    c.seekOut(20000);
    c.addText(text: 'x');
    c.addCover();
    c.addZoom();
    c.addShape(ShapeKind.rect);
    c.addMarker(MarkerType.finger, color: Colors.red);
    final p = c.project;
    expect((p.texts.single.startMs, p.texts.single.endMs), (19000, 20000));
    expect((p.covers.single.startMs, p.covers.single.endMs), (19000, 20000));
    expect((p.zooms.single.startMs, p.zooms.single.endMs), (19000, 20000));
    expect((p.shapes.single.startMs, p.shapes.single.endMs), (19000, 20000));
    expect(p.markers.single.takeMs, 19000);
  });

  test('anywhere else they still start on the playhead', () {
    c.seekOut(4000);
    c.addText(text: 'x');
    expect(
      (c.project.texts.single.startMs, c.project.texts.single.endMs),
      (4000, 7000),
    );
  });

  test('"drop before" and "drop after" are one undo step each', () {
    c.seekOut(6000);
    expect(c.trimAtPlayhead(before: true), isTrue);
    expect(c.project.segments.single.startMs, 6000);
    expect(c.outMs, 0);
    c.seekOut(4000); // source 10 s
    expect(c.trimAtPlayhead(before: false), isTrue);
    expect(c.project.segments.single.endMs, 10000);
    expect(c.outMs, 3999);
    c.undo();
    expect(c.project.segments.single.endMs, 20000);
    c.undo();
    expect(c.project.segments.single.startMs, 0);
    expect(c.canUndo, isFalse);
  });

  test('they touch only the clip under the playhead', () {
    c.seekOut(10000);
    c.split();
    c.seekOut(15000);
    expect(c.trimAtPlayhead(before: true), isTrue);
    expect(
      [for (final s in c.project.segments) (s.startMs, s.endMs)],
      [(0, 10000), (15000, 20000)],
    );
    expect(c.outMs, 10000);
    expect(c.selectedSegment, 1);
  });

  test('a cut on the very edge reports that nothing was cut', () {
    c.seekOut(0);
    expect(c.split(), isFalse);
    expect(c.trimAtPlayhead(before: true), isFalse);
    expect(c.canUndo, isFalse);
  });

  test('adding a caption line leaves a selected title alone', () {
    c.addText(text: 'Tiêu đề');
    final title = c.selectedId;
    c.addCue(cue: const CaptionCue(text: 'câu', startMs: 0, endMs: 1000));
    final t = c.project.texts.firstWhere((e) => e.id == title);
    expect(t.cues, isNull);
    expect(t.text, 'Tiêu đề');
    expect(c.captionItem!.id, isNot(title));
    expect(c.captionItem!.cues!.single.text, 'câu');
  });
}
