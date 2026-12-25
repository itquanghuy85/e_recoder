import 'dart:math' as math;
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../core/formatters.dart';
import '../../core/video_source.dart';
import '../../core/native_recorder.dart';
import '../library/media_repository.dart' show mediaListProvider;
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../../core/diag.dart';
import '../../theme/app_tokens.dart';
import '../../app/settings_store.dart';
import '../marker/marker_settings.dart';
import '../record/recorder_controller.dart';
import 'auto_director.dart' show DirectorOptions;
import 'edit_project.dart';
import 'editor_controller.dart';
import 'editor_extra_players.dart';
import 'edit_history_sheet.dart';
import 'editor_fullscreen.dart';
import 'swipe_hint.dart';
import 'swipe_zone.dart';
import 'editor_playback.dart';
import 'editor_pro_tools.dart' show ensureMicrophone;
import 'project_template.dart';
import 'editor_stage.dart';
import 'scrub_seeker.dart';
import 'editor_timeline.dart';
import 'editor_tools.dart';
import 'export_sheet.dart';
import 'project_store.dart';

/// The editor for one recording. The player shows the ORIGINAL file; the cuts, speed changes and
/// overlays are applied on top of it live (and by the exporter for the final video).
class EditorScreen extends ConsumerStatefulWidget {
  const EditorScreen({super.key, required this.entry});
  final MediaEntry entry;

  @override
  ConsumerState<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends ConsumerState<EditorScreen> {
  EditorController? _c;
  VideoPlayerController? _v;
  PlaybackDriver? _driver;
  ExtraPlayers? _extras;
  bool _wasPlaying = false;
  bool _failed = false;

  /// True while the automatic marks of this recording are still being built.
  bool _waitingDraft = false;
  EditorTool _tool = EditorTool.cut;
  bool _toolsHidden = false;

  /// Advanced mode (all tools) or Basic (the everyday ones). Remembered between launches.
  bool _advanced = false;
  late final _seeker = ScrubSeeker(
    (ms) async => _v?.seekTo(Duration(milliseconds: ms)),
  );
  final _timelineKey = GlobalKey<EditorTimelineState>();

  @override
  void initState() {
    super.initState();
    // A notice from the previous screen (e.g. "Đã lưu…") must not cover the tool tabs.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ScaffoldMessenger.of(context).clearSnackBars();
    });
    try {
      final st = ref.read(settingsStoreProvider);
      _toolsHidden = st.getBool('editor.toolsHidden', false);
      _advanced = st.getBool('editor.advanced', false);
    } catch (_) {}
    _init();
  }

  Future<void> _init() async {
    try {
      // mixWithOthers: the picture-in-picture and music players must not take the audio focus away
      // from this one (Android would pause it, and the playhead would stand still).
      final v = videoControllerFor(
        widget.entry.uri,
        options: VideoPlayerOptions(mixWithOthers: true),
      );
      await v.initialize();
      if (!mounted) {
        await v.dispose();
        return;
      }
      // The automatic marks of this video are still being made (finding where each touch was takes
      // a while on a long recording): wait for them, or the editor would open an empty draft and the
      // finished build would later replace whatever was edited meanwhile.
      final rec = ref.read(recorderProvider.notifier);
      if (rec.draftBuildingFor == widget.entry.uri) {
        diag('editor waits for the automatic marks');
        if (mounted) setState(() => _waitingDraft = true);
        await rec.draftReady;
        if (!mounted) {
          await v.dispose();
          return;
        }
      }
      final store = ref.read(projectStoreProvider);
      var project = await store.load(widget.entry.uri);
      // Left while the project was read: close the player instead of building an editor for nobody
      // (it leaked, and setState threw; audit 22/12 Flutter #8).
      if (!mounted) {
        await v.dispose();
        return;
      }
      final size = v.value.size;
      project ??= EditProject.fresh(
        sourceUri: widget.entry.uri,
        name: widget.entry.name,
        durationMs: v.value.duration.inMilliseconds,
        frameW: size.width.round(),
        frameH: size.height.round(),
        sourceFps: widget.entry.fps,
      );
      final c = EditorController(
        project: project,
        native: ref.read(nativeRecorderProvider),
        store: store,
      );
      final mk = ref.read(markerSettingsProvider);
      c.directorOptions = DirectorOptions(
        zoomScale: mk.zoomScale,
        zoomRampMs: mk.zoomRampMs,
        zoomHoldMs: mk.zoomHoldMs,
        pauseMs: mk.pauseMs,
        pauseZoom: mk.pauseZoom,
        inputMode: mk.inputMode,
      );
      c.touchMode = mk.touchSource == TouchSource.dots ? 'dots' : 'changes';
      c.addListener(_onController);
      c.loadWaveform();
      setState(() {
        _v = v;
        _c = c;
        _driver = PlaybackDriver(controller: c, player: VideoPlayerPort(v));
        _extras = ExtraPlayers(c);
      });
      // Something already built (marks, text, zooms, several clips): show all of it at once, so it can be
      // seen and picked without hunting along a zoomed-in timeline.
      final p = c.project;
      if (p.segments.length > 1 ||
          p.markers.isNotEmpty ||
          p.texts.isNotEmpty ||
          p.zooms.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _timelineKey.currentState?.zoomToFit(
            MediaQuery.sizeOf(context).width,
            share: 0.46,
          );
        });
      }
      // A clean recording that listened for touches but came out without a single mark: say it
      // right away, with the way to look for the touches in the video again.
      final empty = c.autoPassWithoutMarks;
      if (empty != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final t = AppL10n.of(context);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 8),
              // With an action Flutter keeps a snack bar until it is closed by hand; this one sat
              // over the tools panel for good. It goes after its 8 s like any other.
              persist: false,
              content: Text(
                empty == 0 ? t.autoNoTouchesHeard : t.autoHeardNoMarks(empty),
              ),
              action: SnackBarAction(
                label: t.autoFindAgain,
                onPressed: () => c.directFromTouches(
                  options: c.directorOptions.copyWith(
                    typingLabel: t.typingLabel,
                    typedLabel: t.typedLabel,
                  ),
                  stepPrefix: t.stepLabelPrefix,
                ),
              ),
            ),
          );
        });
      }
      await v.seekTo(Duration.zero);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _seeker.dispose();
    _driver?.dispose();
    _extras?.dispose();
    _c?.removeListener(_onController);
    _c?.dispose();
    _v?.dispose();
    super.dispose();
  }

  // ---- glue between player and controller -----------------------------------------------------

  ExportPhase? _lastExportPhase;

  void _onController() {
    final c = _c;
    final v = _v;
    if (c == null || v == null) return;
    // A finished export is a new video: the Library must show it without a manual refresh.
    final ep = c.exportState.phase;
    if (ep != _lastExportPhase) {
      _lastExportPhase = ep;
      if (ep == ExportPhase.done) ref.invalidate(mediaListProvider);
    }
    // A selection made on the timeline/preview switches to the matching tool.
    final id = c.selectedId;
    if (id != null) {
      final want = c.project.markers.any((e) => e.id == id)
          ? EditorTool.marker
          : c.project.texts.any((e) => e.id == id)
          ? EditorTool.text
          : c.project.covers.any((e) => e.id == id)
          ? EditorTool.cover
          : c.project.zooms.any((e) => e.id == id)
          ? EditorTool.zoom
          : c.project.images.any((e) => e.id == id) ||
                c.project.shapes.any((e) => e.id == id) ||
                c.project.pips.any((e) => e.id == id)
          ? EditorTool.overlay
          : c.project.audioTracks.any((e) => e.id == id)
          ? EditorTool.audio
          : null;
      if (want != null &&
          (want != _tool || (!_advanced && advancedTools.contains(want)))) {
        setState(() {
          _tool = want;
          // The clip picked on the timeline belongs to a tool Basic hides: show it, for this session only.
          if (advancedTools.contains(want)) _advanced = true;
        });
      }
    }
    // A voice-over ends when playback ends (the end of the video, or the person pausing).
    if (c.recordingVoice && _wasPlaying && !c.playing) {
      c.stopVoice();
    } else if (!c.recordingVoice && c.playing && _voiceWasRecording) {
      _driver?.pause();
    }
    _wasPlaying = c.playing;
    _voiceWasRecording = c.recordingVoice;
    // Scrubbing / edits while paused: keep the frame in step with the playhead.
    if (c.playing) {
      _seeker.reset();
    } else {
      _seeker.to(_shownSource(c));
    }
  }

  /// The frame the picture is on: the playhead's, or the edge being trimmed.
  int _shownSource(EditorController c) => c.peekSourceMs ?? c.sourceMs;

  bool _voiceWasRecording = false;
  final _stageKey = GlobalKey();

  /// Saves the frame under the playhead, with everything drawn over it, as a PNG in the photo library.
  Future<void> _saveStill() async {
    final t = AppL10n.of(context);
    final boundary =
        _stageKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return;
    // Aim for about 1080 px on the short side.
    final shortSide = boundary.size.shortestSide;
    final ratio = shortSide <= 0 ? 1.0 : (1080 / shortSide).clamp(1.0, 4.0);
    final image = await boundary.toImage(pixelRatio: ratio);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) return;
    final saved = await ref
        .read(nativeRecorderProvider)
        .saveImage(data.buffer.asUint8List(), 'ESR_frame');
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(saved == null ? t.exportError : t.stillSaved)),
    );
  }

  Future<void> _togglePlay() async => _driver?.toggle();

  /// Voice-over: ask for the microphone, start recording and play the video from the playhead.
  Future<void> _recordVoice() async {
    final c = _c;
    final t = AppL10n.of(context);
    if (c == null) return;
    if (!await ensureMicrophone()) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(t.audioMicDenied)));
      }
      return;
    }
    await _pause();
    await c.startVoice();
    await _driver?.play();
  }

  Future<void> _saveTemplate(EditorController c) async {
    final t = AppL10n.of(context);
    final store = ref.read(templateStoreProvider);
    final ctl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t.templateSave),
        content: TextField(
          controller: ctl,
          autofocus: true,
          decoration: InputDecoration(labelText: t.templateName),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(t.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
            child: Text(t.templateSave),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    await store.save(
      ProjectTemplate.capture(
        'tpl_${DateTime.now().microsecondsSinceEpoch}',
        name,
        c.project,
      ),
    );
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(t.templateSaved)));
    }
  }

  Future<void> _pickTemplate(EditorController c) async {
    final t = AppL10n.of(context);
    final store = ref.read(templateStoreProvider);
    final all = await store.list();
    if (!mounted) return;
    final picked = await showModalBottomSheet<ProjectTemplate>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: all.isEmpty
            ? Padding(
                padding: const EdgeInsets.all(Space.xl),
                child: Text(t.templateNone),
              )
            : ListView(
                shrinkWrap: true,
                children: [
                  for (final tpl in all)
                    ListTile(
                      title: Text(tpl.name),
                      onTap: () => Navigator.pop(ctx, tpl),
                      trailing: IconButton(
                        tooltip: t.templateDelete,
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          await store.delete(tpl.id);
                          if (ctx.mounted) Navigator.pop(ctx);
                        },
                      ),
                    ),
                ],
              ),
      ),
    );
    if (picked == null) return;
    c.applyTemplate(picked);
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(t.templateApplied)));
    }
  }

  Future<void> _pause() async => _driver?.pause();

  /// Playback was running when the finger came down on the timeline: it goes on from the new place.
  bool _resumeAfterScrub = false;

  Future<void> _scrubStart() async {
    final c = _c;
    if (c == null || !c.playing) return;
    _resumeAfterScrub = true;
    await _driver?.pause();
  }

  Future<void> _scrubEnd() async {
    if (!_resumeAfterScrub) return;
    _resumeAfterScrub = false;
    await _driver?.play();
  }

  void _setToolsHidden(bool hidden) {
    if (hidden == _toolsHidden) return;
    setState(() => _toolsHidden = hidden);
    ref.read(settingsStoreProvider).setBool('editor.toolsHidden', hidden);
  }

  /// A swipe over the picture or the timeline: down gives more room (tools folded away, then the picture
  /// over the whole screen), up gives it back. The fullscreen page handles its own swipe up.
  void _swipe(bool down) {
    final c = _c;
    final v = _v;
    final now = _toolsHidden ? EditorSpace.workspace : EditorSpace.normal;
    final next = now.swiped(down: down);
    if (next == now) return;
    HapticFeedback.selectionClick();
    if (next == EditorSpace.full) {
      if (c == null || v == null) return;
      showEditorFullscreen(
        context,
        controller: c,
        video: v,
        pipVideos: _extras?.pips ?? const {},
        repaint: _extras,
        onToggle: _togglePlay,
      );
    } else {
      _setToolsHidden(next == EditorSpace.workspace);
    }
  }

  /// The swipe is not for the editor while a mark, text or clip is selected: dragging it is.
  bool _swipeOk() => _c?.selectedId == null;

  Future<void> _openExport() async {
    final c = _c;
    if (c == null) return;
    await _pause();
    if (!mounted) return;
    await showExportSheet(context, c, onSaveStill: _saveStill);
  }

  final _toolsKey = GlobalKey();

  /// On a short or sideways screen the tools scroll: a tool picked there brings its panel into view.
  void _showPanel() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final ctx = _toolsKey.currentContext;
    if (!mounted || ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      duration: const Duration(milliseconds: 200),
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
  });

  /// Basic <-> Advanced. Only what is shown changes; the edit itself (marks, text, zooms, regions, ...)
  /// is not touched. Going back to Basic from an advanced tool lands on Cut.
  void _setAdvanced(bool on) {
    if (on == _advanced) return;
    setState(() {
      _advanced = on;
      if (!on && advancedTools.contains(_tool)) {
        _tool = EditorTool.cut;
        _c?.select(null);
      }
    });
    ref.read(settingsStoreProvider).setBool('editor.advanced', on);
    final t = AppL10n.of(context);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 3),
          content: Text(
            on ? t.editorModeHintAdvanced : t.editorModeHintBasic,
          ),
        ),
      );
  }

  Future<void> _confirmReset(EditorController c) async {
    final t = AppL10n.of(context);
    final cs = Theme.of(context).colorScheme;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t.resetTitle),
        content: Text(t.resetBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(t.cancel),
          ),
          Semantics(
            identifier: 'reset_confirm',
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: cs.error,
                side: BorderSide(color: cs.error),
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(t.resetProject),
            ),
          ),
        ],
      ),
    );
    if (yes == true) {
      await _pause();
      c.resetProject();
    }
  }

  // ---- UI -----------------------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final t = AppL10n.of(context);
    final c = _c;
    final v = _v;
    if (_failed) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(child: Text(t.editorLoadError)),
      );
    }
    if (c == null || v == null) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.entry.name)),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              if (_waitingDraft) ...[
                const SizedBox(height: Space.md),
                Semantics(
                  identifier: 'editor_waiting_marks',
                  liveRegion: true,
                  child: Text(
                    t.editorWaitingMarks,
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }
    final mk = ref.watch(markerSettingsProvider);
    final cs = Theme.of(context).colorScheme;
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) c.flush();
      },
      child: Scaffold(
        appBar: AppBar(
          // #13: the name had one line between six buttons and showed as "ES...". Smaller, up to two
          // lines (a name without spaces breaks anywhere), and History moved into the ⋮ menu.
          titleSpacing: 0,
          title: Text(
            widget.entry.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          actions: [
            ListenableBuilder(
              listenable: c,
              builder: (context, _) => Row(
                children: [
                  Semantics(
                    identifier: 'editor_undo',
                    child: IconButton(
                      tooltip: t.undo,
                      onPressed: c.canUndo ? c.undo : null,
                      icon: const Icon(Icons.undo),
                    ),
                  ),
                  Semantics(
                    identifier: 'editor_redo',
                    child: IconButton(
                      tooltip: t.redo,
                      onPressed: c.canRedo ? c.redo : null,
                      icon: const Icon(Icons.redo),
                    ),
                  ),
                ],
              ),
            ),
            Semantics(
              identifier: 'editor_menu',
              child: PopupMenuButton<int>(
                tooltip: t.menuMore,
                onSelected: (v) => switch (v) {
                  1 => _saveTemplate(c),
                  2 => _pickTemplate(c),
                  3 => showEditHistorySheet(context, c),
                  _ => _confirmReset(c),
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 3,
                    enabled: c.canUndo || c.canRedo,
                    child: Semantics(
                      identifier: 'editor_history',
                      child: Text(t.historyTitle),
                    ),
                  ),
                  PopupMenuItem(value: 1, child: Text(t.templateSave)),
                  PopupMenuItem(value: 2, child: Text(t.templateApply)),
                  PopupMenuItem(value: 0, child: Text(t.resetProject)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: Space.sm),
              child: Semantics(
                identifier: 'editor_export',
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: cs.tertiary,
                    foregroundColor: cs.onTertiary,
                  ),
                  onPressed: _openExport,
                  child: Text(t.exportAction),
                ),
              ),
            ),
          ],
        ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, box) {
              // Read above the Scaffold: inside its body the keyboard inset is already taken out.
              final keyboard = MediaQuery.viewInsetsOf(this.context).bottom;
              final layout = editorLayoutFor(box.biggest, keyboard);
              final wide = layout == EditorLayout.side;
              final sideW = (box.maxWidth * 0.56).clamp(320.0, 640.0);
              final preview = SwipeZone(
                onSwipe: _swipe,
                enabled: _swipeOk,
                // Clipped: a picture zoomed in stays inside the preview, off the buttons below it.
                child: ClipRect(
                  child: Container(
                    color: cs.surfaceContainerLowest,
                    padding: const EdgeInsets.symmetric(vertical: Space.sm),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          // A tap on the empty sides of the picture lets go of what is selected.
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => c.select(null),
                            child: EditorStage(
                              controller: c,
                              video: v,
                              pipVideos: _extras?.pips ?? const {},
                              repaint: _extras,
                              captureKey: _stageKey,
                            ),
                          ),
                        ),
                        Positioned(
                          top: 0,
                          right: Space.sm,
                          child: Semantics(
                            identifier: 'editor_fullscreen',
                            // Neutral: the tonal colour made it the loudest thing on the screen.
                            child: IconButton(
                              style: IconButton.styleFrom(
                                backgroundColor: cs.surfaceContainerHighest
                                    .withValues(alpha: 0.7),
                                foregroundColor: cs.onSurface,
                              ),
                              tooltip: t.enterFullscreen,
                              onPressed: () => showEditorFullscreen(
                                context,
                                controller: c,
                                video: v,
                                pipVideos: _extras?.pips ?? const {},
                                repaint: _extras,
                                onToggle: _togglePlay,
                              ),
                              icon: const Icon(Icons.fullscreen),
                            ),
                          ),
                        ),
                        const SwipeHint(),
                      ],
                    ),
                  ),
                ),
              );
              final timeline = <Widget>[
                SwipeZone(
                  onSwipe: _swipe,
                  child: _Transport(
                    controller: c,
                    busy: _driver?.busy,
                    onToggle: _togglePlay,
                    onZoomOut: () => _timelineKey.currentState?.zoomBy(1 / 1.5),
                    onZoomIn: () => _timelineKey.currentState?.zoomBy(1.5),
                    onFit: () => _timelineKey.currentState?.zoomToFit(
                      wide ? sideW : box.maxWidth,
                    ),
                  ),
                ),
                _SelectBar(c: c),
                SwipeZone(
                  onSwipe: _swipe,
                  child: EditorTimeline(
                    key: _timelineKey,
                    controller: c,
                    onScrubStart: _scrubStart,
                    onScrubEnd: _scrubEnd,
                  ),
                ),
              ];
              EditorTools tools({bool fill = false}) => EditorTools(
                  key: _toolsKey,
                  controller: c,
                  tool: _tool,
                  onTool: (e) {
                    c.select(null);
                    setState(() => _tool = e);
                    _showPanel();
                  },
                  newMarkerColor: Color(mk.color),
                  newMarkerThickness: mk.thickness,
                  video: v,
                  onRecordVoice: _recordVoice,
                  advanced: _advanced,
                  onAdvanced: _setAdvanced,
                  onExport: _openExport,
                  collapsed: _toolsHidden,
                  onToggleCollapsed: () => _setToolsHidden(!_toolsHidden),
                  fill: fill,
                );
              // A tablet or an unfolded foldable: the picture and a tall tool column side by side, the
              // timeline under both over the whole width. While typing, the timeline steps aside (it keeps
              // its zoom) so that the text field and the picture have room.
              if (layout == EditorLayout.large) {
                final toolsW = (box.maxWidth * 0.42).clamp(320.0, 440.0);
                return Column(
                  children: [
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: preview),
                          if (!_toolsHidden)
                            SizedBox(width: toolsW, child: tools(fill: true)),
                        ],
                      ),
                    ),
                    Offstage(
                      offstage: keyboard > 0,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: (box.maxHeight + keyboard) * 0.4,
                        ),
                        child: SingleChildScrollView(
                          child: Column(
                            children: [
                              const Divider(),
                              ...timeline,
                              if (_toolsHidden) tools(),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              }
              final controls = [...timeline, const Divider(), tools()];
              // A phone on its side: the picture on the left, everything else on the right (scrolling
              // if it must). A short screen standing up (Z Flip cover screen): the picture keeps a
              // share of the height and the rest scrolls below it. Else the usual column.
              if (wide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: preview),
                    SizedBox(
                      width: sideW,
                      child: SingleChildScrollView(
                        child: Column(children: controls),
                      ),
                    ),
                  ],
                );
              }
              // Standing up: the picture takes what the tools leave, but never less than a share of the
              // height without the keyboard (40 % on a short screen, 30 % else); the tools scroll when
              // they need more. The same widgets in both cases and with the keyboard up or down, so a
              // text being typed keeps its focus, and the picture no longer vanishes while typing.
              final fullH = box.maxHeight + keyboard;
              final minPreview =
                  fullH * (layout == EditorLayout.short ? 0.4 : 0.3);
              return Column(
                children: [
                  Expanded(child: preview),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: math.max(0, box.maxHeight - minPreview),
                    ),
                    child: SingleChildScrollView(
                      child: Column(children: controls),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

final ValueNotifier<bool> _never = ValueNotifier<bool>(false);

/// How the editor body is laid out.
enum EditorLayout {
  /// Picture on top, tools below (the usual phone).
  column,

  /// Picture beside a tall tool column, the timeline under both (a tablet, an unfolded foldable).
  large,

  /// Picture on the left, tools on the right (a phone on its side).
  side,

  /// Picture keeps 40 % of the height, the rest scrolls (a short screen standing up, e.g. a Z Flip
  /// cover screen).
  short,
}

/// The layout for a body of [box] while the keyboard takes [keyboard] px of it. The choice is made on
/// the height WITHOUT the keyboard: opening the keyboard to type a text shrank the body under 560 and
/// switched layouts, which rebuilt the text field, dropped its focus and closed the keyboard again, so
/// nothing could be typed.
EditorLayout editorLayoutFor(Size box, double keyboard) {
  final h = box.height + keyboard;
  if (box.width > h && h < 600) return EditorLayout.side;
  if (h < 560) return EditorLayout.short;
  if (box.width >= 600) return EditorLayout.large;
  return EditorLayout.column;
}

class _Transport extends StatelessWidget {
  const _Transport({
    required this.controller,
    required this.onToggle,
    required this.busy,
    required this.onZoomOut,
    required this.onZoomIn,
    required this.onFit,
  });
  final EditorController controller;
  final VoidCallback onToggle;
  final ValueListenable<bool>? busy;
  final VoidCallback onZoomOut;
  final VoidCallback onZoomIn;
  final VoidCallback onFit;

  @override
  Widget build(BuildContext context) {
    final t = AppL10n.of(context);
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: controller.withPlayhead,
      builder: (context, _) {
        final c = controller;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.xs),
          child: Row(
            children: [
              Semantics(
                identifier: 'editor_play',
                child: IconButton.filled(
                  tooltip: c.playing ? t.pauseVideo : t.playVideo,
                  style: IconButton.styleFrom(
                    minimumSize: const Size(44, 44),
                    backgroundColor: cs.tertiary,
                    foregroundColor: cs.onTertiary,
                  ),
                  onPressed: onToggle,
                  icon: ValueListenableBuilder<bool>(
                    valueListenable: busy ?? _never,
                    builder: (_, working, _) => working
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.4,
                              color: cs.onTertiary,
                            ),
                          )
                        : Icon(c.playing ? Icons.pause : Icons.play_arrow),
                  ),
                ),
              ),
              const SizedBox(width: Space.sm),
              // The clock gives way (it scales down) before anything can overflow the row.
              Expanded(
                child: FittedBox(
                  alignment: Alignment.centerLeft,
                  fit: BoxFit.scaleDown,
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: formatClockTenths(c.outMs)),
                        TextSpan(
                          text: ' / ${formatClock(c.project.outDurationMs)}',
                          style: TextStyle(color: cs.onSurfaceVariant),
                        ),
                      ],
                    ),
                    maxLines: 1,
                    style: timecodeStyle(context, size: 13),
                  ),
                ),
              ),
              Semantics(
                identifier: 'seek_back',
                child: IconButton(
                  tooltip: t.seekBack,
                  onPressed: () => c.seekOut(c.outMs - 1000),
                  icon: const Icon(Icons.chevron_left),
                ),
              ),
              Semantics(
                identifier: 'seek_fwd',
                child: IconButton(
                  tooltip: t.seekForward,
                  onPressed: () => c.seekOut(c.outMs + 1000),
                  icon: const Icon(Icons.chevron_right),
                ),
              ),
              IconButton(
                tooltip: t.timelineZoomOut,
                onPressed: onZoomOut,
                icon: const Icon(Icons.zoom_out),
              ),
              IconButton(
                tooltip: t.timelineFit,
                onPressed: onFit,
                icon: const Icon(Icons.fit_screen_outlined),
              ),
              IconButton(
                tooltip: t.timelineZoomIn,
                onPressed: onZoomIn,
                icon: const Icon(Icons.zoom_in),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// One row above the timeline for picking clips: "Select many" on/off, and when on: all, from the
/// current clip to the end, or clear. Marks are picked by tapping them while this is on.
class _SelectBar extends StatelessWidget {
  const _SelectBar({required this.c});
  final EditorController c;

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(
        listenable: c,
        // Only while several are being picked: the row's height belongs to the picture otherwise.
        builder: (context, _) =>
            c.multiSelect ? _bar(context) : const SizedBox.shrink(),
      );

  Widget _bar(BuildContext context) {
    final t = AppL10n.of(context);
    final tt = Theme.of(context).textTheme;
    // #13: the row grows with the system font only up to 1.15x and its chips are compact, so it does
    // not take the height the picture needs.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.15,
      child: _barRow(context, t, tt),
    );
  }

  Widget _barRow(BuildContext context, AppL10n t, TextTheme tt) {
    return SingleChildScrollView(
      key: const ValueKey('select_bar'),
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: Space.sm),
      child: Row(
        children: [
          Semantics(
            identifier: 'timeline_select_all',
            child: ActionChip(
              label: Text(t.batchSelectAll),
              onPressed: c.selectAllSegments,
            ),
          ),
          const SizedBox(width: Space.sm),
          Semantics(
            identifier: 'timeline_select_from',
            child: ActionChip(
              label: Text(t.batchFromHere),
              onPressed: () => c.selectSegmentsFrom(c.selectedSegment),
            ),
          ),
          const SizedBox(width: Space.sm),
          Semantics(
            identifier: 'timeline_select_clear',
            child: ActionChip(
              label: Text(t.batchClear),
              onPressed: () {
                c.clearSegmentSelection();
                c.clearMarkerSelection();
              },
            ),
          ),
          const SizedBox(width: Space.sm),
          Text(
            '${c.activeSegments.length}/${c.project.segments.length}',
            style: tt.bodySmall,
          ),
        ],
      ),
    );
  }
}
