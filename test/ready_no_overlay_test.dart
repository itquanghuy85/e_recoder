import 'package:e_screen_recorder/features/record/rec_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/fake_recorder.dart';

void main() {
  // Found in the audit: refusing "display over other apps" left the person on the checklist with no way
  // forward. Now they can record without what needs it.
  testWidgets('display over other apps refused: record without it', (
    tester,
  ) async {
    final (:app, :fake) = await buildTestApp();
    fake.overlayGranted = false;
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('record_start')));
    await tester.pumpAndSettle();
    // the default tutorial profile asks first: the one-time notice, then "show taps" is off
    await tester.tap(find.byKey(const ValueKey('touch_notice_ok')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('taps_off_continue')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey("ready_no_overlay")), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ready_no_overlay')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(fake.lastRequest, isNotNull);
    final ctx = tester.element(find.byType(Scaffold).first);
    final rec = ProviderScope.containerOf(ctx).read(recSettingsProvider);
    expect(rec.floatingBar, isFalse);
    expect(rec.countdown, 0);
  });
}
