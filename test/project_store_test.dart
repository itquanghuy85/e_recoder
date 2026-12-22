import 'package:e_screen_recorder/features/editor/edit_project.dart';
import 'package:e_screen_recorder/features/editor/project_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a project that cannot be read is kept aside, not silently dropped', () async {
    final store = MemoryProjectStore();
    store.data['content://v/1'] = '{"id": "content://v/1", "durationMs": "not a number"}';
    expect(await store.load('content://v/1'), isNull);
    expect(store.broken, hasLength(1));
    expect(store.broken.single, contains('not a number'));
  });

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
}
