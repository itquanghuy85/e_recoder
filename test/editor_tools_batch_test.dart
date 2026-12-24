import 'package:e_screen_recorder/features/editor/auto_director.dart';
import 'package:e_screen_recorder/features/editor/edit_project.dart';
import 'package:e_screen_recorder/features/editor/editor_controller.dart';
import 'package:e_screen_recorder/features/editor/editor_stage.dart';
import 'package:e_screen_recorder/features/editor/editor_tools.dart';
import 'package:e_screen_recorder/features/editor/project_store.dart';
import 'package:e_screen_recorder/features/marker/marker_spec.dart';
import 'package:e_screen_recorder/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';

import 'helpers/fake_recorder.dart';

class _FullStore extends MemoryProjectStore {
  @override
  Future<void> save(EditProject p) async => throw StateError('disk full');
}

EditProject _base([int ms = 120000]) => EditProject.fresh(
  sourceUri: 'content://v/1',
  name: 'a.mp4',
  durationMs: ms,
  frameW: 720,
  frameH: 1600,
);

MarkerItem _step(String id, int n, int at) => MarkerItem(
  id: id,
  cueStartMs: at,
  spec: AutoDirector.tapSpec(
    MarkerType.number,
    0.3,
    0.4,
    n,
    frameW: 720,
    frameH: 1600,
  ),
);

EditorController _ctl(EditProject p, {ProjectStore? store}) => EditorController(
  project: p,
  native: FakeRecorder(),
  store: store ?? MemoryProjectStore(),
  autosaveDelay: const Duration(milliseconds: 1),
);

Widget _host(EditorController c, EditorTool tool) => MaterialApp(
  locale: const Locale('vi'),
  supportedLocales: AppL10n.supportedLocales,
  localizationsDelegates: AppL10n.localizationsDelegates,
  home: Scaffold(
    body: SingleChildScrollView(
      child: EditorTools(
        controller: c,
        tool: tool,
        onTool: (_) {},
        newMarkerColor: Colors.red,
        newMarkerThickness: 5,
        video: VideoPlayerController.networkUrl(Uri.parse('file:///x.mp4')),
        onAdvanced: (_) {},
      ),
    ),
  ),
);

void main() {
  group('cover for the whole scene', () {
    testWidgets('to the end and from the start, each one undo step', (t) async {
      final c = _ctl(_base());
      c.seekOut(40000);
      c.addCover();
      await t.pumpWidget(_host(c, EditorTool.cover));
      final before = c.project;
      await t.ensureVisible(find.text('Đến hết video'));
      await t.tap(find.text('Đến hết video'));
      await t.pump(const Duration(milliseconds: 20));
      expect(c.project.covers.single.endMs, 120000);
      expect(c.project.covers.single.startMs, 40000);
      // 80 s does not fit the slider: it is told, not cut back to 30 s.
      expect(find.textContaining('80,0s'), findsOneWidget);
      c.undo();
      expect(c.project, same(before));
      await t.pump();
      await t.ensureVisible(find.text('Từ đầu video'));
      await t.tap(find.text('Từ đầu video'));
      await t.pump(const Duration(milliseconds: 20));
      expect(c.project.covers.single.startMs, 0);
      expect(c.project.covers.single.endMs, 43000);
      c.dispose();
      await t.pump(const Duration(milliseconds: 20));
    });
  });

  group('step numbers', () {
    test('1, 2, 3 again after one is deleted, captions too, one undo', () {
      var p = _base().copyWith(
        markers: [_step('a', 1, 1000), _step('b', 2, 9000), _step('c', 3, 20000)],
      );
      p = AutoDirector.labelSteps(p, 'Bước ');
      final c = _ctl(p);
      expect(c.stepsOutOfOrder, isFalse);
      c.select('b');
      c.deleteSelectedOverlay();
      expect(c.stepsOutOfOrder, isTrue);
      final before = c.project;
      c.renumberSteps();
      expect(c.project.markers.map((m) => m.spec.number), [1, 2]);
      // the caption of the deleted mark is gone, the other one follows
      expect({for (final t in c.project.texts) t.id: t.text}, {
        'step_a': 'Bước 1',
        'step_c': 'Bước 2',
      });
      expect(c.stepsOutOfOrder, isFalse);
      c.undo();
      expect(c.project, same(before));
      c.dispose();
    });

    test('words the person wrote are left alone', () {
      var p = _base().copyWith(markers: [_step('b', 2, 9000), _step('c', 3, 20000)]);
      p = AutoDirector.labelSteps(p, 'Bước ');
      p = p.upsertText(
        p.texts.firstWhere((t) => t.id == 'step_c').copyWith(text: 'Mở mục 3'),
      );
      p = p.upsertText(
        const TextItem(id: 'step_gone', text: 'Ghi chú', startMs: 0, endMs: 900),
      );
      final out = AutoDirector.renumberSteps(p);
      expect(out.texts.map((t) => t.text), ['Bước 1', 'Mở mục 3', 'Ghi chú']);
    });
  });

  test('a mark turned into a step pushes the captions after it along', () {
    var p = _base().copyWith(markers: [_step('a', 1, 1000), _step('c', 2, 20000)]);
    p = AutoDirector.labelSteps(p, 'Step '); // made while the app was in English
    p = p.upsertMarker(
      _step('b', 1, 9000).copyWith(
        spec: AutoDirector.tapSpec(MarkerType.circle, 0.3, 0.4, 1, frameW: 720, frameH: 1600),
      ),
    );
    final c = _ctl(p);
    c.restyleMarkers(type: MarkerType.number, only: 'b');
    expect(c.project.texts.map((t) => t.text), ['Step 1', 'Step 3']);
    c.dispose();
  });

  test('a mark that is no longer a step loses its caption when renumbering', () {
    var p = _base().copyWith(
      markers: [_step('a', 1, 1000), _step('b', 2, 9000), _step('c', 3, 20000)],
    );
    p = AutoDirector.labelSteps(p, 'Bước ');
    p = AutoDirector.restyleMarkers(p, type: MarkerType.circle, ids: {'b'});
    final out = AutoDirector.renumberSteps(p);
    expect(out.texts.map((t) => t.text), ['Bước 1', 'Bước 2']);
  });

  test('steps count in the order the viewer meets them', () {
    var p = _base(20000).copyWith(markers: [_step('a', 1, 1000), _step('b', 2, 12000)]);
    p = p.splitAt(10000);
    p = p.copyWith(segments: p.segments.reversed.toList());
    final out = AutoDirector.renumberSteps(p);
    expect(out.markers.map((m) => m.spec.number), [2, 1]);
  });

  test('a mark near or past the edge keeps its shape when copied', () {
    MarkerItem mark(String id, MarkerSpec s) => MarkerItem(id: id, spec: s, cueStartMs: 1000);
    const pen = MarkerSpec(
      type: MarkerType.pen,
      color: Color(0xFFFF0000),
      x0: 0.5,
      y0: 0.5,
      x1: 0.5,
      y1: 0.5,
      points: [0.1, 0.95, 0.2, 0.99],
    );
    const tall = MarkerSpec(
      type: MarkerType.rect,
      color: Color(0xFFFF0000),
      x0: 0.1,
      y0: 0.9,
      x1: 0.5,
      y1: 1.1,
    );
    final c = _ctl(_base().copyWith(markers: [mark('p', pen), mark('r', tall)]));
    c.seekOut(1500);
    c.select('p');
    c.duplicateSelectedOverlay();
    final q = c.project.markers.last.spec.points;
    expect(q[1], closeTo(0.89, 1e-9));
    expect(q[3], closeTo(0.93, 1e-9));
    c.seekOut(60000);
    c.select('r');
    c.duplicateSelectedOverlay();
    final r = c.project.markers.last.spec;
    expect(r.y1 - r.y0, closeTo(0.2, 1e-9));
    c.dispose();
  });

  group('duplicate', () {
    late EditorController c;
    setUp(() {
      c = _ctl(
        _base().copyWith(
          markers: [_step('m1', 1, 1000).copyWith(source: 'auto', touchMs: 1600)],
          texts: const [
            TextItem(
              id: 't1',
              text: 'A',
              startMs: 1000,
              endMs: 4000,
              fx: TextFx.glow,
              box: Color(0xFF112233),
            ),
          ],
          covers: const [
            CoverItem(
              id: 'c1',
              startMs: 1000,
              endMs: 4000,
              y0: 0.85,
              y1: 0.97,
              style: CoverStyle.blur,
              end: Rect.fromLTRB(0.2, 0.1, 0.8, 0.22),
            ),
          ],
          shapes: const [
            ShapeItem(id: 's1', kind: ShapeKind.rect, startMs: 1000, endMs: 4000),
          ],
        ),
      );
    });
    tearDown(() => c.dispose());

    test('at the same time: lower, new id, same look, one undo', () {
      c.seekOut(2000);
      final before = c.project;
      c.select('t1');
      c.duplicateSelectedOverlay();
      final t = c.project.texts.last;
      expect(c.project.texts.length, 2);
      expect(c.selectedId, t.id);
      expect(t.id, isNot('t1'));
      expect((t.startMs, t.endMs, t.text, t.fx), (1000, 4000, 'A', TextFx.glow));
      expect(t.box, const Color(0xFF112233));
      expect(t.y, closeTo(0.56, 1e-9));
      c.undo();
      expect(c.project, same(before));
    });

    test('elsewhere it starts at the playhead, in place', () {
      c.seekOut(50000);
      c.select('t1');
      c.duplicateSelectedOverlay();
      final t = c.project.texts.last;
      expect((t.startMs, t.endMs, t.y), (50000, 53000, 0.5));
    });

    test('a copied step gets the next number and is not a heard touch', () {
      c.seekOut(50000);
      c.select('m1');
      c.duplicateSelectedOverlay();
      final m = c.project.markers.last;
      expect(m.spec.number, 2);
      expect(m.isAuto, isFalse);
      expect(m.touchMs, isNull);
      expect(m.takeMs, 50000);
    });

    test('a cover near the edge keeps its size and stays inside', () {
      c.seekOut(2000);
      c.select('c1');
      c.duplicateSelectedOverlay();
      final v = c.project.covers.last;
      expect(v.y1 - v.y0, closeTo(0.12, 1e-9));
      expect(v.end!.height, closeTo(0.12, 1e-9));
      expect(v.y0 >= 0 && v.y1 <= 1 && v.end!.top >= -1e-9, isTrue);
      expect(v.style, CoverStyle.blur);
      expect(EditProject.decode(c.project.encode()).covers.length, 2);
    });

    test('a shape is copied; captions and zooms are not', () {
      c.select('s1');
      c.duplicateSelectedOverlay();
      expect(c.project.shapes.length, 2);
      c.addZoom();
      expect(c.canDuplicateSelected, isFalse);
      c.addCue();
      expect(c.canDuplicateSelected, isFalse);
    });
  });

  test('one mark changes kind, the others stay', () {
    final c = _ctl(
      _base().copyWith(markers: [_step('a', 1, 1000), _step('b', 2, 9000)]),
    );
    final other = c.project.markers.last;
    c.restyleMarkers(type: MarkerType.circle, only: 'a');
    final m = c.project.markers.first;
    expect((m.id, m.spec.type, m.cueStartMs), ('a', MarkerType.circle, 1000));
    expect(AutoDirector.anchorOf(m.spec).dx, closeTo(0.3, 0.02));
    expect(c.project.markers.last.spec, other.spec);
    c.dispose();
  });

  testWidgets('the kind menu of the selected mark', (t) async {
    final c = _ctl(
      _base().copyWith(markers: [_step('a', 1, 1000), _step('b', 2, 9000)]),
    );
    c.select('a');
    await t.pumpWidget(_host(c, EditorTool.marker));
    await t.ensureVisible(find.bySemanticsIdentifier('marker_kind'));
    await t.tap(find.bySemanticsIdentifier('marker_kind'));
    await t.pumpAndSettle();
    await t.tap(find.bySemanticsIdentifier('marker_kind_arrow'));
    await t.pumpAndSettle();
    expect(c.project.markers.map((m) => m.spec.type), [
      MarkerType.arrow,
      MarkerType.number,
    ]);
    // the step left is number 2: offered to renumber
    expect(find.bySemanticsIdentifier('marker_renumber'), findsOneWidget);
    c.dispose();
    await t.pump(const Duration(milliseconds: 20));
  });

  test('the look of one text on every text, not on captions', () {
    final c = _ctl(
      _base().copyWith(
        texts: const [
          TextItem(id: 'a', text: 'A', startMs: 0, endMs: 900, sizeU: 40, box: Color(0xFF010203)),
          TextItem(id: 'b', text: 'B', startMs: 5000, endMs: 6000, x: 0.2),
          TextItem(id: 'cap', startMs: 0, endMs: 9000, cues: []),
        ],
      ),
    );
    final before = c.project;
    expect(c.otherTexts(before.texts.first), 1);
    c.applyTextLookToAll(before.texts.first);
    final b = c.project.texts[1];
    expect((b.text, b.x, b.startMs, b.sizeU, b.box), (
      'B',
      0.2,
      5000,
      40.0,
      const Color(0xFF010203),
    ));
    expect(c.project.texts[2], same(before.texts[2]));
    c.undo();
    expect(c.project, same(before));
    c.dispose();
  });

  testWidgets('a selected zoom shows while playing, its frame while paused', (t) async {
    final c = _ctl(
      _base().copyWith(
        zooms: const [ZoomItem(id: 'z', startMs: 0, endMs: 8000, scale: 2)],
      ),
    );
    c.seekOut(4000);
    c.select('z');
    await t.pumpWidget(
      MaterialApp(
        home: EditorStage(
          controller: c,
          video: VideoPlayerController.networkUrl(Uri.parse('file:///x.mp4')),
        ),
      ),
    );
    bool zoomed() => t
        .widgetList<Transform>(find.byType(Transform))
        .any((w) => w.transform.entry(0, 0) == 2.0);
    expect(zoomed(), isFalse);
    c.setPlaying(true);
    await t.pump();
    expect(zoomed(), isTrue);
    c.setPlaying(false);
    await t.pump();
    expect(zoomed(), isFalse);
    c.dispose();
  });

  test('looping music: place in the file, as exported', () {
    const a = AudioTrack(
      id: 'm',
      kind: AudioKind.music,
      path: 'x',
      name: 'x',
      fileMs: 30000,
      trimStartMs: 10000,
      loop: true,
    );
    expect(a.filePosAt(0), 10000);
    expect(a.filePosAt(19999), 29999);
    expect(a.filePosAt(20000), 0); // later passes start at the beginning of the file
    expect(a.filePosAt(50000), 0);
    expect(a.filePosAt(50500), 500);
    expect(a.copyWith(loop: false).filePosAt(25000), 35000);
  });

  test('an export goes on when the edit cannot be saved', () async {
    final c = _ctl(_base(), store: _FullStore());
    await c.startExport(ExportQuality.values.first);
    expect((c.native as FakeRecorder).calls, contains('startExport'));
    c.dispose();
  });

  test('times on the output stay right with cached starts', () {
    var p = _base(10000);
    p = p.splitAt(4000);
    p = p.setSpeed(1, 2);
    expect(p.outDurationMs, 7000);
    expect(p.segmentOutStarts, [0, 4000]);
    expect(p.sourceToOut(6000), 5000);
    expect(p.outToSource(5000), 6000);
    expect(p.segmentAtOut(3999), 0);
    expect(p.segmentAtOut(4000), 1);
    expect(p.segmentAtOut(99999), 1);
  });
}
