import 'dart:io';

import 'package:e_screen_recorder/features/marker/marker_spec.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the app and the native painter know the same marks in the same order', () {
    final src = File(
      'android/app/src/main/kotlin/com/huluca/escreenrecorder/marker/MarkerSpec.kt',
    ).readAsStringSync();
    final body = src.split('enum class MarkerType')[1].split('companion')[0];
    final native = RegExp(r'[A-Z]+\("(\w+)"\)')
        .allMatches(body)
        .map((m) => m.group(1))
        .toList();
    expect(native, [for (final m in MarkerType.values) m.wire]);
  });

  test('marks saved by index before the new kinds keep their meaning', () {
    expect(MarkerType.values.take(7).map((m) => m.name), [
      'finger', 'ripple', 'arrow', 'circle', 'rect', 'pen', 'number', //
    ]);
    expect(MarkerType.values.where((m) => m.inLiveTray).length, 7);
    expect(MarkerType.of('heart'), MarkerType.heart);
  });
}
