import 'package:e_screen_recorder/core/native_recorder.dart';
import 'package:e_screen_recorder/features/purpose/purpose.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/fake_recorder.dart';

void main() {
  // The audit: the recording view (72 sp clock, hint, two buttons) did not scroll and overflowed on a
  // Z Flip cover screen, a phone on its side and with a large font.
  for (final (name, size, scale) in [
    ('Z Flip cover screen', const Size(360, 380), 1.0),
    ('phone on its side', const Size(800, 360), 1.0),
    ('small phone, large font', const Size(360, 640), 1.6),
  ]) {
    testWidgets('recording view fits: $name', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final (:app, :fake) = await buildTestApp(
        prefs: {'purpose': Purpose.plain.index},
      );
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
      fake.controller.add(RecStateEvent(RecPhase.recording, 65000));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('live_stop')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('"Saving video..." sits in the middle of the screen', (tester) async {
    tester.view.physicalSize = const Size(411, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (:app, :fake) = await buildTestApp(
      prefs: {'purpose': Purpose.plain.index},
    );
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    fake.controller.add(RecStateEvent(RecPhase.saving, 65000));
    await tester.pump(const Duration(milliseconds: 100));
    final spinner = tester.getCenter(find.byType(CircularProgressIndicator));
    expect(spinner.dx, closeTo(411 / 2, 2));
    expect(tester.getCenter(find.text('Đang lưu video…')).dx, closeTo(411 / 2, 2));
  });
}
