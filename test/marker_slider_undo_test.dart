import 'package:e_screen_recorder/features/editor/edit_project.dart';
import 'package:e_screen_recorder/features/editor/editor_controller.dart';
import 'package:e_screen_recorder/features/editor/editor_tools.dart';
import 'package:e_screen_recorder/features/editor/project_store.dart';
import 'package:e_screen_recorder/features/marker/marker_spec.dart';
import 'package:e_screen_recorder/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';

import 'helpers/fake_recorder.dart';

void main() {
  // Found on a phone: one drag of the mark's Size slider made ~57 undo steps, each undo moved the size
  // by 1 % and the earlier cut / text steps fell off the history.
  testWidgets('one drag of the mark size slider is one undo step', (tester) async {
    final fake = FakeRecorder();
    addTearDown(fake.controller.close);
    final c = EditorController(
      project: EditProject.fresh(
        sourceUri: 'content://v/1',
        name: 'a.mp4',
        durationMs: 20000,
        frameW: 720,
        frameH: 1600,
      ),
      native: fake,
      store: MemoryProjectStore(),
      autosaveDelay: const Duration(milliseconds: 10),
    );
    addTearDown(c.dispose);
    c.addMarker(MarkerType.ripple, color: Colors.red);
    final before = c.undoHistory.length;
    final scale0 = c.project.markers.single.spec.scale;
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('vi'),
        supportedLocales: AppL10n.supportedLocales,
        localizationsDelegates: AppL10n.localizationsDelegates,
        home: Scaffold(
          body: SingleChildScrollView(
            child: EditorTools(
              controller: c,
              tool: EditorTool.marker,
              onTool: (_) {},
              newMarkerColor: Colors.red,
              newMarkerThickness: 5,
              video: VideoPlayerController.networkUrl(Uri.parse('file:///x.mp4')),
              advanced: true,
              onExport: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final size = find.ancestor(of: find.text('Cỡ'), matching: find.byType(Row)).first;
    final slider = find.descendant(of: size, matching: find.byType(Slider));
    await tester.ensureVisible(slider);
    await tester.pump();
    final g = await tester.startGesture(tester.getCenter(slider));
    for (var i = 0; i < 20; i++) {
      await g.moveBy(const Offset(8, 0));
      await tester.pump();
    }
    await g.up();
    await tester.pump(const Duration(milliseconds: 50));

    expect(c.project.markers.single.spec.scale, isNot(scale0));
    expect(c.undoHistory.length, before + 1);
    c.undo();
    expect(c.project.markers.single.spec.scale, scale0);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 50));
  });
}
