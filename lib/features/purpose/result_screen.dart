import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../core/formatters.dart';
import '../../core/native_recorder.dart';
import '../../core/video_source.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_tokens.dart';
import '../editor/edit_project.dart';
import '../editor/editor_controller.dart';
import '../editor/editor_extra_players.dart';
import '../editor/editor_playback.dart';
import '../editor/editor_screen.dart';
import '../editor/editor_stage.dart';
import '../editor/scrub_seeker.dart';
import '../editor/project_store.dart';
import '../library/delete_dialog.dart';
import '../library/media_repository.dart';
import '../library/player_screen.dart';
import '../marker/marker_settings.dart';
import '../record/recorder_controller.dart';
import '../setup/setup_guide_screen.dart';

/// What a person sees right after recording: the video and three big choices. Nothing is edited here;
/// "Edit more" opens the full editor, "Export now" exports what the recording became (with the automatic
/// edit when there was one) and "Record again" goes back to the recorder.
class ResultScreen extends ConsumerStatefulWidget {
  const ResultScreen({super.key, required this.entry});
  final MediaEntry entry;

  @override
  ConsumerState<ResultScreen> createState() => _ResultScreenState();
}

enum _Phase { building, idle, exporting, done, error }

class _ResultScreenState extends ConsumerState<ResultScreen> {
  VideoPlayerController? _v;
  EditorController? _ctl;
  PlaybackDriver? _driver;
  ExtraPlayers? _extras;
  bool _playerFailed = false;
  late final _seeker = ScrubSeeker(
    (ms) async => _v?.seekTo(Duration(milliseconds: ms)),
  );
  _Phase _phase = _Phase.building;
  double _progress = 0;
  String? _exportedName;
  ExportDoneEvent? _exported;
  ExportQuality _quality = ExportQuality.original;

  @override
  void initState() {
    super.initState();
    // The automatic edit of a clean recording is saved a moment after the recording; wait for it, so
    // that the preview shows the marks and "Export now" never exports the video before the edit is in
    // place.
    ref.read(recorderProvider.notifier).draftReady.whenComplete(_initPreview);
  }

  /// The preview is the editor's own stage (video plus the marks, zoom and text of the saved edit), so
  /// what is played here is what will be exported. Nothing in it can be touched; a tap plays or pauses.
  Future<void> _initPreview() async {
    if (!mounted) return;
    try {
      final v = videoControllerFor(
        widget.entry.uri,
        options: VideoPlayerOptions(mixWithOthers: true),
      );
      await v.initialize();
      if (!mounted) {
        await v.dispose();
        return;
      }
      final store = ref.read(projectStoreProvider);
      final project =
          await store.load(widget.entry.uri) ??
          EditProject.fresh(
            sourceUri: widget.entry.uri,
            name: widget.entry.name,
            durationMs: v.value.duration.inMilliseconds,
            frameW: v.value.size.width.round(),
            frameH: v.value.size.height.round(),
            sourceFps: widget.entry.fps,
          );
      if (!mounted) {
        await v.dispose();
        return;
      }
      final c = EditorController(
        project: project,
        native: ref.read(nativeRecorderProvider),
        store: store,
      );
      c.addListener(_onController);
      setState(() {
        _v = v;
        _ctl = c;
        _driver = PlaybackDriver(controller: c, player: VideoPlayerPort(v));
        _extras = ExtraPlayers(c);
        if (_phase == _Phase.building) _phase = _Phase.idle;
      });
      await v.seekTo(Duration.zero);
    } catch (_) {
      if (mounted) {
        setState(() {
          _playerFailed = true;
          if (_phase == _Phase.building) _phase = _Phase.idle;
        });
      }
    }
  }

  @override
  void dispose() {
    _seeker.dispose();
    _disposePreview();
    super.dispose();
  }

  void _onController() {
    final c = _ctl;
    if (c == null || !mounted) return;
    if (_phase == _Phase.exporting) _onExport();
    // Scrubbing while paused: keep the frame in step with the playhead.
    if (c.playing) {
      _seeker.reset();
    } else {
      _seeker.to(c.sourceMs);
    }
    setState(() {});
  }

  Future<void> _exportNow() async {
    final store = ref.read(projectStoreProvider);
    // The preview may not have come up (a video that cannot be played); the export does not need it.
    var c = _ctl;
    if (c == null) {
      final e = widget.entry;
      final project =
          await store.load(e.uri) ??
          EditProject.fresh(
            sourceUri: e.uri,
            name: e.name,
            durationMs: e.durationMs,
            frameW: e.width,
            frameH: e.height,
            sourceFps: e.fps,
          );
      if (!mounted) return;
      c = EditorController(
        project: project,
        native: ref.read(nativeRecorderProvider),
        store: store,
      )..addListener(_onController);
      _ctl = c;
    }
    await _driver?.pause();
    if (!mounted) return;
    setState(() {
      _phase = _Phase.exporting;
      _progress = 0;
    });
    await c.startExport(_quality);
  }

  void _onExport() {
    final s = _ctl?.exportState;
    if (s == null) return;
    switch (s.phase) {
      case ExportPhase.running:
        _progress = s.progress;
      case ExportPhase.done:
        ref.invalidate(mediaListProvider);
        _phase = _Phase.done;
        _exportedName = s.result?.name;
        _exported = s.result;
      case ExportPhase.error:
        _phase = _Phase.error;
      case ExportPhase.idle:
        // Cancelled from the notification.
        _phase = _Phase.idle;
    }
  }

  /// A long video must not hold the person on this screen: stop the export and go back to the choices.
  Future<void> _cancelExport() async {
    await _ctl?.cancelExport();
    if (mounted) setState(() => _phase = _Phase.idle);
  }

  void _view() {
    final r = _exported;
    final c = _ctl;
    if (r == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlayerScreen(
          entry: MediaEntry(
            uri: r.uri,
            name: r.name,
            durationMs: r.durationMs,
            size: r.size,
            width: c?.project.frameW ?? widget.entry.width,
            height: c?.project.frameH ?? widget.entry.height,
            fps: widget.entry.fps,
            dateAdded: DateTime.now(),
          ),
        ),
      ),
    );
  }

  String _qualityLabel(AppL10n t, ExportQuality q) => switch (q) {
    ExportQuality.original => t.qualityOriginal,
    ExportQuality.p1080 => t.resolution1080,
    ExportQuality.p720 => t.resolution720,
    ExportQuality.p480 => t.resolution480,
  };

  /// A recording that went wrong can go right here instead of being looked up in the Library.
  Future<void> _delete() async {
    final t = AppL10n.of(context);
    final yes = await confirmDelete(
      context,
      title: t.deleteTitle,
      body: t.deleteBody(widget.entry.name),
    );
    if (!yes || !mounted) return;
    _driver?.pause();
    final r = await ref.read(nativeRecorderProvider).delete(widget.entry.uri);
    ref.invalidate(mediaListProvider);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          r == 'ok'
              ? t.deleteDone
              : (r == 'needs_permission' ? t.needsPermission : t.genericError),
        ),
      ),
    );
    if (r == 'ok') Navigator.of(context).pop();
  }

  Future<void> _edit() async {
    _driver?.pause();
    final before = _ctl?.project.encode();
    // Closing a controller saves its edit. This one has not changed anything, so closing it now is
    // harmless; closing it after the editor, it would save the old edit over the person's changes.
    _disposePreview();
    _seeker.reset();
    setState(() {});
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EditorScreen(entry: widget.entry),
      ),
    );
    if (!mounted) return;
    // The editor writes its changes when it closes, a moment after the route is gone. Give the write time
    // to land, then load the edit again, so the preview and "Export now" use what was just changed.
    await Future<void>.delayed(const Duration(milliseconds: 800));
    if (!mounted) return;
    setState(() => _playerFailed = false);
    await _initPreview();
    if (!mounted) return;
    final after = _ctl?.project.encode();
    if (before == null || after == null || before != after) {
      setState(_forgetExport);
    }
  }

  /// What was exported no longer matches the choices on the screen: offer "Export" again. It stayed grey
  /// after an edit, and Share sent the video without the changes.
  void _forgetExport() {
    if (_phase != _Phase.done && _phase != _Phase.error) return;
    _phase = _Phase.idle;
    _exported = null;
    _exportedName = null;
  }

  void _disposePreview() {
    _driver?.dispose();
    _extras?.dispose();
    _ctl?.removeListener(_onController);
    _ctl?.dispose();
    _v?.dispose();
    _driver = null;
    _extras = null;
    _ctl = null;
    _v = null;
  }

  Widget _preview(AppL10n t, ColorScheme c, bool busy) {
    final ctl = _ctl;
    final v = _v;
    if (_playerFailed) return Center(child: Text(t.resultPreviewError));
    if (ctl == null || v == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final total = ctl.project.outDurationMs;
    return Column(
      children: [
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: EditorStage(
                    controller: ctl,
                    video: v,
                    pipVideos: _extras?.pips ?? const {},
                    repaint: _extras,
                    viewZoom: false,
                  ),
                ),
              ),
              Positioned.fill(
                child: Semantics(
                  identifier: 'result_preview',
                  button: true,
                  // A name for TalkBack (audit 22/12 UI #19).
                  label: ctl.playing ? t.pauseVideo : t.playVideo,
                  child: GestureDetector(
                    key: const ValueKey('result_preview'),
                    behavior: HitTestBehavior.opaque,
                    onTap: busy ? null : () => _driver?.toggle(),
                    child: Center(
                      child: ctl.playing
                          ? const SizedBox.shrink()
                          : Icon(
                              Icons.play_circle_fill,
                              size: 64,
                              color: c.onSurface.withValues(alpha: 0.7),
                            ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Semantics(
          label: t.videoPosition,
          child: Slider(
            key: const ValueKey('result_seek'),
            value: ctl.outMs.clamp(0, total).toDouble(),
            max: total.clamp(1, 1 << 30).toDouble(),
            semanticFormatterCallback: (x) => formatClock(x.round()),
            onChanged: busy
                ? null
                : (x) async {
                    await _driver?.pause();
                    ctl.seekOut(x.round());
                  },
          ),
        ),
      ],
    );
  }

  /// A clean recording with automatic marks, and "show taps" known to be off: the marks are guessed.
  bool get _needsTaps {
    final mk = ref.watch(markerSettingsProvider);
    return mk.mode == MarkMode.clean &&
        mk.touchSource == TouchSource.auto &&
        ref.watch(setupStatusProvider).value?.showTaps == false;
  }

  Widget _controls(
    AppL10n t,
    TextTheme tt,
    ColorScheme c,
    bool busy,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // At least one line high so the buttons below do not jump; grows when a large font wraps it.
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 28),
          child: switch (_phase) {
            _Phase.building => Row(
              children: [
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: Space.sm),
                Expanded(
                  child: StreamBuilder<int>(
                  stream: Stream.periodic(
                    const Duration(milliseconds: 500),
                    (i) => i,
                  ),
                  builder: (_, _) {
                    final rec = ref.read(recorderProvider.notifier);
                    final start = rec.buildStartedAt;
                    if (start == null) {
                      return Text(t.resultBuilding, style: tt.bodyMedium);
                    }
                    final left =
                        (rec.buildEstimate - DateTime.now().difference(start))
                            .inMilliseconds;
                    return Text(
                      left > 1000
                          ? t.resultBuildingLeft((left / 1000).ceil())
                          : t.resultBuildingAlmost,
                      style: tt.bodyMedium,
                    );
                  },
                  ),
                ),
              ],
            ),
            _Phase.exporting => Row(
              children: [
                Expanded(child: LinearProgressIndicator(value: _progress)),
                const SizedBox(width: Space.sm),
                Text(
                  t.exportRunning((_progress * 100).round()),
                  style: tt.bodyMedium,
                ),
                const SizedBox(width: Space.xs),
                TextButton(
                  key: const ValueKey('result_cancel'),
                  onPressed: _cancelExport,
                  child: Text(t.cancel),
                ),
              ],
            ),
            _Phase.done => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  key: const ValueKey('result_done'),
                  t.resultExported(_exportedName ?? ''),
                  style: tt.bodyMedium?.copyWith(color: c.tertiary),
                  overflow: TextOverflow.ellipsis,
                ),
                if (_exported != null)
                  Wrap(
                    spacing: Space.sm,
                    children: [
                      TextButton.icon(
                        key: const ValueKey('result_share'),
                        onPressed: () => ref
                            .read(nativeRecorderProvider)
                            .share(_exported!.uri),
                        icon: const Icon(Icons.share_outlined),
                        label: Text(t.menuShare),
                      ),
                      if (!_exported!.isGif)
                        TextButton.icon(
                          key: const ValueKey('result_view'),
                          onPressed: _view,
                          icon: const Icon(Icons.play_circle_outline),
                          label: Text(t.actionView),
                        ),
                    ],
                  ),
              ],
            ),
            _Phase.error => Text(
              key: const ValueKey('result_error'),
              t.resultExportFailed,
              style: tt.bodyMedium?.copyWith(color: c.error),
            ),
            _Phase.idle => const SizedBox.shrink(),
          },
        ),
        if (_needsTaps) ...[
          const SizedBox(height: Space.sm),
          Card(
            key: const ValueKey('result_taps_hint'),
            margin: EdgeInsets.zero,
            child: Padding(
              // #15: smaller text and a compact button, so the note takes less of the preview's height.
              padding: const EdgeInsets.symmetric(
                horizontal: Space.sm,
                vertical: Space.xs,
              ),
              child: Row(
                children: [
                  Icon(Icons.touch_app_outlined, size: 20, color: c.tertiary),
                  const SizedBox(width: Space.sm),
                  Expanded(child: Text(t.resultTapsHint, style: tt.bodySmall)),
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    key: const ValueKey('result_taps_how'),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const SetupGuideScreen(),
                      ),
                    ),
                    child: Text(t.resultTapsHow),
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: Space.sm),
        // #15: the label sat in the same Wrap and "480p" fell to a second row at a large font. The
        // label is a line of its own now and the four choices share one row, each a quarter wide;
        // they grow with the system font only up to 1.2x and a label still too wide scales down.
        Text(
          t.exportQuality,
          style: tt.bodySmall?.copyWith(color: c.onSurfaceVariant),
        ),
        const SizedBox(height: Space.xs),
        MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.2,
          child: Row(
            children: [
              for (final q in ExportQuality.values) ...[
                if (q != ExportQuality.values.first)
                  const SizedBox(width: Space.xs),
                Expanded(
                  child: Semantics(
                    identifier: 'result_quality_${q.name}',
                    child: ChoiceChip(
                      key: ValueKey('result_quality_${q.name}'),
                      showCheckmark: false,
                      labelPadding: EdgeInsets.zero,
                      padding: const EdgeInsets.symmetric(horizontal: Space.xs),
                      label: SizedBox(
                        width: double.infinity,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(_qualityLabel(t, q)),
                        ),
                      ),
                      selected: _quality == q,
                      onSelected: busy
                          ? null
                          : (_) => setState(() {
                              if (_quality != q) _forgetExport();
                              _quality = q;
                            }),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: Space.sm),
        Semantics(
          identifier: 'result_export',
          child: FilledButton(
            key: const ValueKey('result_export'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(56),
            ),
            onPressed: _phase == _Phase.idle || _phase == _Phase.error
                ? _exportNow
                : null,
            child: Text(t.resultExport),
          ),
        ),
        const SizedBox(height: Space.md),
        Row(
          children: [
            Expanded(
              child: Semantics(
                identifier: 'result_edit',
                child: OutlinedButton(
                  key: const ValueKey('result_edit'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(56),
                  ),
                  onPressed: busy ? null : _edit,
                  child: Text(t.resultEdit),
                ),
              ),
            ),
            const SizedBox(width: Space.md),
            Expanded(
              child: Semantics(
                identifier: 'result_back',
                child: OutlinedButton(
                  key: const ValueKey('result_back'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(56),
                  ),
                  onPressed: busy
                      ? null
                      : () => Navigator.of(context).maybePop(),
                  child: Text(t.resultBack),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppL10n.of(context);
    final tt = Theme.of(context).textTheme;
    final c = Theme.of(context).colorScheme;
    final busy = _phase == _Phase.exporting;
    final name = Text(
      widget.entry.name,
      style: tt.bodySmall?.copyWith(color: c.onSurfaceVariant),
      overflow: TextOverflow.ellipsis,
    );
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: Text(t.resultTitle),
          actions: [
            Semantics(
              identifier: 'result_share_original',
              child: IconButton(
                key: const ValueKey('result_share_original'),
                tooltip: t.resultShareOriginal,
                onPressed: busy
                    ? null
                    : () => ref
                          .read(nativeRecorderProvider)
                          .share(widget.entry.uri),
                icon: const Icon(Icons.share_outlined),
              ),
            ),
            Semantics(
              identifier: 'result_delete',
              child: IconButton(
                key: const ValueKey('result_delete'),
                tooltip: t.menuDelete,
                color: c.error,
                // Not while the file is being read for its marks or exported.
                onPressed: busy || _phase == _Phase.building ? null : _delete,
                icon: const Icon(Icons.delete_outline),
              ),
            ),
            const SizedBox(width: Space.sm),
          ],
        ),
        body: SafeArea(
          // A phone turned sideways has too little height for the column: the preview and the
          // controls sit side by side then, and the controls scroll if they still do not fit.
          child: LayoutBuilder(
            builder: (context, constraints) {
              const pad = EdgeInsets.fromLTRB(
                Space.lg,
                Space.sm,
                Space.lg,
                Space.lg,
              );
              final controls = _controls(t, tt, c, busy);
              // Side by side only when there is room for both (a Z Flip cover screen is wider than
              // tall but far too small for two columns).
              if (constraints.maxWidth > constraints.maxHeight &&
                  constraints.maxWidth >= 560) {
                final side = (constraints.maxWidth * 0.42).clamp(
                  280.0,
                  420.0,
                );
                return Padding(
                  padding: pad,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: _preview(t, c, busy)),
                      const SizedBox(width: Space.md),
                      SizedBox(
                        width: side,
                        child: SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              name,
                              const SizedBox(height: Space.sm),
                              controls,
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }
              return Padding(
                padding: pad,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    name,
                    const SizedBox(height: Space.sm),
                    Expanded(child: _preview(t, c, busy)),
                    const SizedBox(height: Space.md),
                    // Large font, the "show taps" note or a small screen: the controls scroll instead
                    // of squeezing the preview to nothing.
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: constraints.maxHeight * 0.62,
                      ),
                      child: SingleChildScrollView(child: controls),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
