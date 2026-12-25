import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/settings_store.dart';
import '../../app/shell_provider.dart';
import '../../core/formatters.dart';
import '../../core/diag.dart';
import '../../core/native_recorder.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../../theme/app_tokens.dart';
import '../library/media_repository.dart';
import '../marker/marker_settings.dart';
import '../purpose/purpose.dart';
import '../purpose/quick_options.dart';
import '../setup/setup_guide_screen.dart';
import '../purpose/ready_check_screen.dart';
import '../purpose/result_screen.dart';
import '../library/media_tile.dart';
import '../library/player_screen.dart';
import '../library/video_thumb.dart';
import 'rec_settings.dart';
import 'recorder_controller.dart';
import 'tally_rim.dart';

class RecordScreen extends ConsumerStatefulWidget {
  const RecordScreen({super.key});

  @override
  ConsumerState<RecordScreen> createState() => _RecordScreenState();
}

class _RecordScreenState extends ConsumerState<RecordScreen> {
  static const _touchNoticeKey = 'privacy.touchNoticeSeen';
  static const _tapsOffQuietKey = 'record.tapsOffQuiet';

  Future<void> _start() async {
    final t = AppL10n.of(context);
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    // A game recorded from a portrait phone comes out nearly black: say so before the recording starts
    // instead of letting the person find out when the clip is already made.
    if (ref.read(purposeProvider) == Purpose.game &&
        MediaQuery.orientationOf(context) == Orientation.portrait) {
      final go = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          key: const ValueKey('game_orientation_dialog'),
          title: Text(t.gameOrientationTitle),
          content: Text(t.gameOrientationBody),
          actions: [
            TextButton(
              key: const ValueKey('game_orientation_cancel'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(t.gameOrientationCancel),
            ),
            FilledButton(
              key: const ValueKey('game_orientation_continue'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(t.gameOrientationContinue),
            ),
          ],
        ),
      );
      if (go != true || !mounted) return;
    }
    // A missing permission is explained on its own screen before recording starts, instead of failing
    // after the tap.
    final rec = ref.read(recSettingsProvider);
    final mk = ref.read(markerSettingsProvider);
    final watchesTouches =
        mk.mode == MarkMode.clean && mk.touchSource == TouchSource.auto;
    // Without "show taps" the place of a touch can only be guessed from what changed on screen, and
    // that is often wrong (a calculator: the number line changes, not the key). The automatic edit
    // then puts no marks: say so before recording, with the way to turn it on.
    // Said once, before the first recording that listens to touches (Play's prominent disclosure).
    final store = ref.read(settingsStoreProvider);
    if (watchesTouches && !store.getBool(_touchNoticeKey, false)) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          key: const ValueKey('touch_notice_dialog'),
          title: Text(t.touchNoticeTitle),
          content: Text(t.touchNoticeBody),
          actions: [
            FilledButton(
              key: const ValueKey('touch_notice_ok'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(t.touchNoticeOk),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
      await store.setBool(_touchNoticeKey, true);
      if (!mounted) return;
    }
    if (watchesTouches &&
        !store.getBool(_tapsOffQuietKey, false) &&
        await _tapsOff()) {
      if (!mounted) return;
      var quiet = false;
      final go = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          key: const ValueKey('taps_off_dialog'),
          title: Text(t.tapsOffTitle),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(t.tapsOffBody),
                StatefulBuilder(
                  builder: (_, set) => CheckboxListTile(
                    key: const ValueKey('taps_off_quiet'),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(t.dontRemind),
                    value: quiet,
                    onChanged: (v) => set(() => quiet = v ?? false),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              key: const ValueKey('taps_off_continue'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(t.tapsOffContinue),
            ),
            FilledButton(
              key: const ValueKey('taps_off_how'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(t.resultTapsHow),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (go == false) {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const SetupGuideScreen()),
        );
        return;
      }
      if (go != true) return;
      // The result screen still says how to get marks.
      if (quiet) await store.setBool(_tapsOffQuietKey, true);
      if (!mounted) return;
    }
    final needs = ReadyNeeds(
      mic: rec.mic || rec.system,
      overlay: rec.floatingBar || rec.countdown > 0 || watchesTouches,
    );
    if (await ReadyCheckScreen.missingAnything(ref, needs)) {
      if (!mounted) return;
      final go = await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(builder: (_) => ReadyCheckScreen(needs: needs)),
      );
      if (go != true || !mounted) return;
    }
    final r = await ref.read(recorderProvider.notifier).start();
    if (!mounted) return;
    final msg = switch (r) {
      StartResult.lowStorage => t.errLowStorage,
      StartResult.micDenied => t.errMic,
      StartResult.needsOverlay => t.errOverlay,
      StartResult.error => t.errStart,
      StartResult.ok || StartResult.declined => null,
    };
    if (msg != null) _snack(msg);
  }

  /// True only when "show taps" is known to be off (unknown, e.g. not Android, is not a reason to ask).
  Future<bool> _tapsOff() async {
    try {
      final s = await ref.read(nativeRecorderProvider).touchSetup();
      return !s.showTaps;
    } catch (_) {
      return false;
    }
  }

  void _snack(String msg, {SnackBarAction? action}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          action: action,
          // With an action Flutter keeps a snack bar until closed by hand: let it go, after a little
          // longer than a plain message so there is time to reach the button.
          persist: false,
          duration: Duration(seconds: action == null ? 4 : 8),
          // Float above the profile card + record button so the primary action stays reachable.
          margin: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, 190),
        ),
      );
  }

  /// [result]: the three-choice screen shown after a recording; otherwise the plain player.
  Future<void> _openSaved(String uri, {bool result = false}) async {
    // The list may still be the one from before the recording (or the phone's media index may not have
    // the new file yet): look again with a growing wait instead of silently showing nothing. A long
    // recording on a slow card can take several seconds to be indexed.
    const waits = [0, 300, 600, 1200, 2400, 4800, 4800];
    MediaEntry? entry;
    for (var i = 0; i < waits.length && entry == null && mounted; i++) {
      if (waits[i] > 0) {
        await Future<void>.delayed(Duration(milliseconds: waits[i]));
        if (!mounted) return;
        ref.invalidate(mediaListProvider);
      }
      try {
        final list = await ref.read(mediaListProvider.future);
        entry = list.where((e) => e.uri == uri).firstOrNull;
        diag('openSaved try=$i list=${list.length} found=${entry != null}');
      } catch (e) {
        // The library could not be read (this try): never end here silently, try again and, at
        // the end, tell the person the video is saved.
        diag('openSaved try=$i failed: $e');
      }
    }
    diag('openSaved uri=$uri found=${entry != null} mounted=$mounted');
    if (!mounted) return;
    if (entry != null) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => result
              ? ResultScreen(entry: entry!)
              : PlayerScreen(entry: entry!),
        ),
      );
      return;
    }
    // The video was saved but the library cannot see it yet: say so instead of doing nothing.
    _snack(
      AppL10n.of(context).savedIndexing,
      action: SnackBarAction(
        label: AppL10n.of(context).libraryTitle,
        onPressed: () {
          ref.invalidate(mediaListProvider);
          ref.read(shellIndexProvider.notifier).go(1);
        },
      ),
    );
  }

  void _handleNotice(RecNotice n) {
    diag('notice ${n.runtimeType}');
    final t = AppL10n.of(context);
    switch (n) {
      case SavedNotice():
        // Show what came out, with Export now / Edit more / Record again.
        _openSaved(n.uri, result: true);
      case ErrorNotice():
        _snack(switch (n.code) {
          'low_storage' => t.errLowStorage,
          'empty_recording' => t.errEmpty,
          'save_failed' => t.errSave,
          'capture_failed' => t.errCapture,
          _ => t.errStart,
        });
    }
    ref.read(recorderProvider.notifier).clearNotice();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(recorderProvider);

    ref.listen<RecorderState>(recorderProvider, (prev, next) {
      final n = next.notice;
      if (n == null) return;
      diag('notice heard ${n.runtimeType} mounted=$mounted');
      _handleNotice(n);
    });

    // A saved recording replayed when the app comes back (or at launch) sets the notice before this
    // screen listens: handle it now too, or the video would be saved but never announced.
    final pending = state.notice;
    if (pending != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (!identical(ref.read(recorderProvider).notice, pending)) return;
        _handleNotice(pending);
      });
    }

    final live =
        state.phase == RecPhase.recording || state.phase == RecPhase.paused;
    return TallyRim(
      live: live,
      paused: state.phase == RecPhase.paused,
      child: switch (state.phase) {
        RecPhase.idle => _IdleView(onStart: _start),
        _ => _LiveView(state: state),
      },
    );
  }
}

class _IdleView extends ConsumerWidget {
  const _IdleView({required this.onStart});
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppL10n.of(context);
    final tt = Theme.of(context).textTheme;
    final c = Theme.of(context).colorScheme;
    final list = ref.watch(mediaListProvider);
    final purpose = ref.watch(purposeProvider);

    final options = <Widget>[
      Text(t.appTitle, style: tt.headlineSmall),
      if (defaultTargetPlatform == TargetPlatform.iOS) ...[
        const SizedBox(height: Space.sm),
        Semantics(
          identifier: 'ios_notice',
          child: Text(t.iosNoRecording, style: tt.bodyMedium),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const ValueKey('ios_more'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const SetupGuideScreen(),
              ),
            ),
            child: Text(t.iosMore),
          ),
        ),
      ],
      const SetupBanner(),
      const SizedBox(height: Space.lg),
      // One tap changes the purpose; each purpose keeps its own settings (see PurposeNotifier).
      SizedBox(
        width: double.infinity,
        child: SegmentedButton<Purpose>(
          key: const ValueKey('purpose_selector'),
          showSelectedIcon: false,
          segments: [
            for (final p in Purpose.values)
              ButtonSegment(
                value: p,
                label: Semantics(
                  identifier: 'purpose_${p.name}',
                  child: Text(
                    switch (p) {
                      Purpose.tutorial => t.modeTutorial,
                      Purpose.game => t.modeGame,
                      Purpose.plain => t.modePlain,
                    },
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
          ],
          selected: {purpose},
          onSelectionChanged: (v) =>
              ref.read(purposeProvider.notifier).choose(v.first),
        ),
      ),
      const SizedBox(height: Space.md),
      QuickOptions(purpose: purpose),
      const SizedBox(height: Space.sm),
      MoreOptions(purpose: purpose),
    ];
    final recentTitle = Row(
      children: [
        Expanded(child: Text(t.recentTitle, style: tt.titleMedium)),
        TextButton(
          onPressed: () =>
              ref.read(shellIndexProvider.notifier).go(1),
          child: Text(t.seeAll),
        ),
      ],
    );
    Widget recent(int count, Widget Function(MediaEntry) tile) => list.when(
      data: (items) => items.isEmpty
          ? Text(
              t.libraryEmptyBody,
              style: tt.bodyMedium?.copyWith(color: c.onSurfaceVariant),
            )
          : Column(children: [for (final e in items.take(count)) tile(e)]),
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
    );
    void open(MediaEntry e) => Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => PlayerScreen(entry: e)),
    );
    final start = SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        key: const ValueKey('record_start'),
        style: FilledButton.styleFrom(
          backgroundColor: c.primary,
          foregroundColor: c.onPrimary,
          minimumSize: const Size(double.infinity, 84),
          textStyle: tt.titleLarge,
        ),
        onPressed: onStart,
        icon: const Icon(Icons.fiber_manual_record),
        label: Text(t.recordStart),
      ),
    );
    const pad = EdgeInsets.fromLTRB(Space.lg, Space.lg, Space.lg, Space.md);
    const startPad = EdgeInsets.fromLTRB(
      Space.lg,
      Space.sm,
      Space.lg,
      Space.md,
    );

    return LayoutBuilder(
      builder: (context, box) {
        // An unfolded foldable or a tablet: the options on the left, the latest videos and the Start
        // button on the right, instead of one stretched column.
        if (box.maxWidth >= 600 && box.maxHeight >= 560) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                flex: 58,
                child: SingleChildScrollView(
                  padding: pad,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: options,
                  ),
                ),
              ),
              const VerticalDivider(width: 1),
              Expanded(
                flex: 42,
                child: Column(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        key: const ValueKey('record_recent_column'),
                        padding: pad,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            recentTitle,
                            recent(
                              5,
                              (e) => _RecentTile(entry: e, onTap: () => open(e)),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Padding(padding: startPad, child: start),
                  ],
                ),
              ),
            ],
          );
        }
        // The options scroll; the Start button stays pinned at the bottom whatever their length.
        return Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: pad,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ...options,
                    const SizedBox(height: Space.md),
                    recentTitle,
                    recent(1, (e) => MediaTile(entry: e, onTap: () => open(e))),
                  ],
                ),
              ),
            ),
            Padding(padding: startPad, child: start),
          ],
        );
      },
    );
  }
}

/// A recent video in the narrow right column: its picture, when it was made, how long it is.
class _RecentTile extends StatelessWidget {
  const _RecentTile({required this.entry, required this.onTap});
  final MediaEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final c = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.sm),
        child: Row(
          children: [
            VideoThumb(uri: entry.uri),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(formatDate(entry.dateAdded), style: tt.titleSmall),
                  Text(
                    '${formatClock(entry.durationMs)} · ${formatBytes(entry.size)}',
                    style: tt.bodySmall?.copyWith(color: c.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LiveView extends ConsumerWidget {
  const _LiveView({required this.state});
  final RecorderState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppL10n.of(context);
    final tt = Theme.of(context).textTheme;
    final c = Theme.of(context).colorScheme;
    final bar = ref.watch(recSettingsProvider).floatingBar;
    final mk = ref.watch(markerSettingsProvider);
    final clean = mk.mode == MarkMode.clean;
    final ctl = ref.read(recorderProvider.notifier);
    final paused = state.phase == RecPhase.paused;

    final status = switch (state.phase) {
      RecPhase.countdown => t.statusCountdown,
      RecPhase.saving => t.statusSaving,
      RecPhase.paused => t.statusPaused,
      _ => t.statusRecording,
    };

    return Padding(
      padding: const EdgeInsets.all(Space.xl),
      // A Z Flip cover screen, a phone on its side or a very large font has less height than this
      // column: it scrolls then, instead of overflowing; with room to spare the Spacers centre it.
      child: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          child: ConstrainedBox(
            // Full width too: the scroll view lets its child be narrower, and the column (clock,
            // "Saving video...") then sat on the left instead of in the middle.
            constraints: BoxConstraints(
              minHeight: box.maxHeight,
              minWidth: box.maxWidth,
            ),
            child: IntrinsicHeight(
              child: Column(
                children: [
                  const Spacer(),
                  if (state.phase == RecPhase.saving)
                    const CircularProgressIndicator()
                  else
                    Semantics(
                      liveRegion: false,
                      label: '$status ${formatClock(state.elapsedMs)}',
                      child: ExcludeSemantics(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            formatClock(state.elapsedMs),
                            style: timecodeStyle(context, size: 72),
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: Space.md),
                  Text(
                    status,
                    style: tt.titleMedium?.copyWith(
                      color: paused ? c.secondary : c.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: Space.lg),
                  if (state.phase == RecPhase.recording || paused)
                    Text(
                      !bar
                          ? t.recordingHintNoBar
                          : (clean
                                // Clean recording shows nothing on screen: say plainly where Stop is.
                                ? (mk.touchSource == TouchSource.auto
                                      ? t.recordingHintCleanAuto
                                      : t.recordingHintClean)
                                : t.recordingHint),
                      style: tt.bodyMedium?.copyWith(color: c.onSurfaceVariant),
                      textAlign: TextAlign.center,
                    ),
                  const Spacer(),
                  if (state.phase == RecPhase.recording || paused)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // Flexible: on a narrow phone the two buttons share the row instead of overflowing it.
                        Flexible(
                          child: FilledButton.tonalIcon(
                            key: const ValueKey('live_pause'),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(120, 56),
                            ),
                            onPressed: paused ? ctl.resume : ctl.pause,
                            icon: Icon(paused ? Icons.play_arrow : Icons.pause),
                            label: Text(
                              paused ? t.recordResume : t.recordPause,
                            ),
                          ),
                        ),
                        const SizedBox(width: Space.md),
                        Flexible(
                          child: FilledButton.icon(
                            key: const ValueKey('live_stop'),
                            style: FilledButton.styleFrom(
                              backgroundColor: c.primary,
                              foregroundColor: c.onPrimary,
                              minimumSize: const Size(120, 56),
                            ),
                            onPressed: ctl.stop,
                            icon: const Icon(Icons.stop),
                            label: Text(t.recordStop),
                          ),
                        ),
                      ],
                    )
                  else if (state.phase == RecPhase.countdown)
                    OutlinedButton(onPressed: ctl.stop, child: Text(t.cancel)),
                  const SizedBox(height: Space.lg),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
