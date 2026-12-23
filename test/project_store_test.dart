import 'package:e_screen_recorder/features/editor/edit_project.dart';
import 'package:e_screen_recorder/features/editor/project_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'a project that cannot be read is kept aside, not silently dropped',
    () async {
      final store = MemoryProjectStore();
      store.data['content://v/1'] =
          '{"id": "content://v/1", "durationMs": "not a number"}';
      expect(await store.load('content://v/1'), isNull);
      expect(store.broken, hasLength(1));
      expect(store.broken.single, contains('not a number'));
    },
  );

  test('a readable project loads as before', () async {
    final store = MemoryProjectStore();
    final p = EditProject.fresh(
      sourceUri: 'content://v/2',
      name: 'b.mp4',
      durationMs: 1000,
      frameW: 720,
      frameH: 1600,
    );
    await store.save(p);
    expect((await store.load(p.id))!.durationMs, 1000);
    expect(store.broken, isEmpty);
  });

  // Audit 22/12 Flutter #3 / build #4: the project carried 'v' but nothing read it. A project written by
  // a newer build (after a downgrade) loaded with its new fields dropped, and the next save lost them.
  // Now it is kept aside like an unreadable one, never overwritten.
  test(
    'a project from a newer build is kept aside, not loaded and overwritten',
    () async {
      final store = MemoryProjectStore();
      final p = EditProject.fresh(
        sourceUri: 'content://v/3',
        name: 'c.mp4',
        durationMs: 1000,
        frameW: 720,
        frameH: 1600,
      );
      final newer = p.encode().replaceFirst(
        '"v":${EditProject.schemaVersion}',
        '"v":${EditProject.schemaVersion + 1}',
      );
      expect(newer, isNot(p.encode()));
      store.data[p.id] = newer;
      expect(await store.load(p.id), isNull);
      expect(store.broken.single, newer);
    },
  );

  test('a project without a version (the oldest ones) still loads', () async {
    final store = MemoryProjectStore();
    final p = EditProject.fresh(
      sourceUri: 'content://v/4',
      name: 'd.mp4',
      durationMs: 1000,
      frameW: 720,
      frameH: 1600,
    );
    store.data[p.id] = p.encode().replaceFirst(
      '"v":${EditProject.schemaVersion},',
      '',
    );
    expect((await store.load(p.id))!.durationMs, 1000);
    expect(store.broken, isEmpty);
  });
}
