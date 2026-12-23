import 'package:e_screen_recorder/features/editor/caption_panel.dart';
import 'package:e_screen_recorder/features/editor/edit_project.dart';
import 'package:e_screen_recorder/features/editor/editor_controller.dart';
import 'package:e_screen_recorder/features/editor/editor_tools.dart';
import 'package:e_screen_recorder/features/editor/project_store.dart';
import 'package:e_screen_recorder/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';

import 'helpers/fake_recorder.dart';

// Audit 22/12 UI #15: a new text, caption line and speech bubble were always in Vietnamese
// ('Văn bản', 'Câu mới', 'Nhấn vào đây'), even with the app in English.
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

  Widget host(Widget child, String lang) => MaterialApp(
    locale: Locale(lang),
    supportedLocales: AppL10n.supportedLocales,
    localizationsDelegates: AppL10n.localizationsDelegates,
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );

  Widget tools(EditorTool tool) => EditorTools(
    controller: c,
    tool: tool,
    onTool: (_) {},
    newMarkerColor: Colors.red,
    newMarkerThickness: 5,
    video: VideoPlayerController.networkUrl(Uri.parse('file:///x.mp4')),
    advanced: true,
    onExport: () {},
  );

  for (final lang in ['en', 'vi']) {
    testWidgets('$lang: a new text is in the app language', (tester) async {
      final t = await AppL10n.delegate.load(Locale(lang));
      await tester.pumpWidget(host(tools(EditorTool.text), lang));
      await tester.tap(find.bySemanticsIdentifier('add_text'));
      await tester.pump();
      expect(c.project.texts.single.text, t.textDefault);
      await tester.pump(const Duration(milliseconds: 50)); // autosave
    });

    testWidgets('$lang: a new speech bubble is in the app language', (
      tester,
    ) async {
      final t = await AppL10n.delegate.load(Locale(lang));
      await tester.pumpWidget(host(tools(EditorTool.overlay), lang));
      final b = find.bySemanticsIdentifier(
        'add_shape_${ShapeKind.bubble.name}',
      );
      await tester.ensureVisible(b);
      await tester.tap(b);
      await tester.pump();
      expect(c.project.shapes.single.text, t.bubbleDefault);
      await tester.pump(const Duration(milliseconds: 50)); // autosave
    });

    testWidgets('$lang: a new caption line is in the app language', (
      tester,
    ) async {
      final t = await AppL10n.delegate.load(Locale(lang));
      await tester.pumpWidget(host(CaptionPanel(controller: c), lang));
      final add = find.bySemanticsIdentifier('caption_add');
      await tester.ensureVisible(add);
      await tester.tap(add);
      await tester.pump();
      expect(c.captionItem!.cues!.single.text, t.captionDefault);
      await tester.pump(const Duration(milliseconds: 50)); // autosave
    });
  }
}
