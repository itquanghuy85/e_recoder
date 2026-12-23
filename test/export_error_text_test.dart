import 'package:e_screen_recorder/app/settings_store.dart';
import 'package:e_screen_recorder/core/native_recorder.dart';
import 'package:e_screen_recorder/features/editor/edit_project.dart';
import 'package:e_screen_recorder/features/editor/editor_controller.dart';
import 'package:e_screen_recorder/features/editor/export_sheet.dart';
import 'package:e_screen_recorder/features/editor/project_store.dart';
import 'package:e_screen_recorder/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_recorder.dart';

// Audit 22/12 UI #20: a failed export showed the raw code and exception ("save_failed:
// java.io.IOException ...") to the person. Now a plain sentence; the raw text only under "details".
void main() {
  Future<(EditorController, FakeRecorder)> open(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = await SettingsStore.load();
    final fake = FakeRecorder();
    addTearDown(fake.controller.close);
    final c = EditorController(
      project: EditProject.fresh(
        sourceUri: 'content://v/1',
        name: 'a.mp4',
        durationMs: 30000,
        frameW: 1080,
        frameH: 2400,
      ),
      native: fake,
      store: MemoryProjectStore(),
      autosaveDelay: const Duration(milliseconds: 10),
    );
    addTearDown(c.dispose);
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsStoreProvider.overrideWithValue(store)],
        child: MaterialApp(
          supportedLocales: AppL10n.supportedLocales,
          localizationsDelegates: AppL10n.localizationsDelegates,
          locale: const Locale('vi'),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => showExportSheet(ctx, c),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return (c, fake);
  }

  for (final (code, plain) in [
    ('save_failed', 'Không lưu được video'),
    ('export_failed', 'Xuất không thành công'),
  ]) {
    testWidgets('$code: a plain sentence, the raw text only under details', (
      tester,
    ) async {
      final (c, fake) = await open(tester);
      await c.startExport(ExportQuality.original);
      fake.controller.add(
        ExportErrorEvent(code, 'java.io.IOException: ENOSPC'),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining(plain), findsOneWidget);
      expect(find.textContaining('java.io'), findsNothing);
      expect(find.textContaining(code), findsNothing);
      await tester.ensureVisible(
        find.byKey(const ValueKey('export_error_more')),
      );
      await tester.tap(find.byKey(const ValueKey('export_error_more')));
      await tester.pumpAndSettle();
      expect(find.textContaining('java.io'), findsOneWidget);
    });
  }
}
