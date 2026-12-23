import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Flutter keeps a SnackBar that has an action on screen until it is closed by hand. One sat over the
/// editor tools for good ("heard N touches but placed no mark"). Every snack bar with an action must
/// say `persist: false` so its duration applies.
void main() {
  test('snack bars with an action still go away by themselves', () {
    final offenders = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final src = f.readAsStringSync();
      final snacks = RegExp(r'SnackBar\(').allMatches(src).length;
      if (snacks == 0) continue;
      final withAction = RegExp(r'SnackBarAction').hasMatch(src);
      if (withAction && !src.contains('persist: false')) offenders.add(f.path);
    }
    expect(offenders, isEmpty);
  });
}
