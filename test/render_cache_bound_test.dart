import 'package:e_screen_recorder/features/editor/editor_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('render cache stays bounded and keeps recently used entries', () async {
    final map = <int, Future<int>>{};
    var builds = 0;
    Future<int> get(int k) => EditorController.cachedRender(map, k, () async {
      builds++;
      return k;
    });
    await get(0);
    for (var i = 1; i < EditorController.imageCacheMax + 20; i++) {
      await get(i);
      await get(0); // keep 0 hot
    }
    expect(map.length, EditorController.imageCacheMax);
    final before = builds;
    expect(await get(0), 0);
    expect(builds, before, reason: 'hot entry must not be rebuilt');
  });

  test('a failed render is dropped so the next call retries', () async {
    final map = <String, Future<int>>{};
    var n = 0;
    Future<int> get() => EditorController.cachedRender(map, 'k', () async {
      n++;
      if (n == 1) throw StateError('boom');
      return 7;
    });
    await expectLater(get(), throwsStateError);
    await Future<void>.delayed(Duration.zero);
    expect(await get(), 7);
    expect(n, 2);
  });
}
