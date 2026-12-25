import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../core/formatters.dart';
import '../../core/platform_support.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_tokens.dart';
import '../marker/marker_inspector.dart';
import '../marker/marker_settings.dart' show MarkerSettings;
import '../marker/marker_spec.dart';
import 'auto_caption_sheet.dart';
import 'auto_marks_panel.dart';
import 'caption_panel.dart';
import 'edit_project.dart';
import 'editor_controller.dart';
import 'editor_pro_tools.dart';
import 'silence_cut_panel.dart';
import 'srt.dart';
import 'touch_log.dart' show InputMode;
import 'transition_preview.dart';

/// Tools the iPhone export cannot draw at all, and tools it draws only in part (see IOSExporter).
const _iosOff = {EditorTool.transition, EditorTool.zoom, EditorTool.auto};
const _iosPart = {
  EditorTool.speed,
  EditorTool.picture,
  EditorTool.overlay,
  EditorTool.cover,
};

/// What the tool gives on Android that the iPhone lacks.
String _iosGets(AppL10n t, EditorTool e) => switch (e) {
  EditorTool.transition => t.getsTransition,
  EditorTool.zoom => t.getsZoom,
  EditorTool.auto => t.getsAuto,
  EditorTool.speed => t.getsSpeedFx,
  EditorTool.picture => t.getsLook,
  EditorTool.overlay => t.getsPipVideo,
  EditorTool.cover => t.getsCover,
  _ => '',
};

enum EditorTool {
  cut,
  speed,
  transition,
  audio,
  picture,
  marker,
  text,
  overlay,
  cover,
  zoom,
  auto,
}

/// What a new person sees: the everyday tools, covering private details included. Export is the seventh tab (the same as the button on top).
const basicTools = [
  EditorTool.cut,
  EditorTool.marker,
  EditorTool.text,
  EditorTool.cover,
  EditorTool.speed,
  EditorTool.audio,
];

/// Shown on top of the basic ones in Advanced mode. Switching mode only changes what is shown: nothing
/// that was made with these tools is touched, previewed or exported any differently.
const advancedTools = [
  EditorTool.transition,
  EditorTool.picture,
  EditorTool.overlay,
  EditorTool.zoom,
  EditorTool.auto,
];

String toolLabel(AppL10n t, EditorTool e) => switch (e) {
  EditorTool.cut => t.toolCut,
  EditorTool.speed => t.toolSpeed,
  EditorTool.transition => t.toolTransition,
  EditorTool.audio => t.toolAudio,
  EditorTool.picture => t.toolPicture,
  EditorTool.overlay => t.toolOverlay,
  EditorTool.marker => t.toolMarker,
  EditorTool.text => t.toolText,
  EditorTool.cover => t.toolCover,
  EditorTool.zoom => t.toolZoom,
  EditorTool.auto => t.toolAuto,
};

IconData toolIcon(EditorTool e) => switch (e) {
  EditorTool.cut => Icons.content_cut,
  EditorTool.speed => Icons.speed,
  EditorTool.transition => Icons.swap_horiz,
  EditorTool.audio => Icons.volume_up_outlined,
  EditorTool.picture => Icons.tune,
  EditorTool.overlay => Icons.layers_outlined,
  EditorTool.marker => Icons.touch_app_outlined,
  EditorTool.text => Icons.title,
  EditorTool.cover => Icons.visibility_off_outlined,
  EditorTool.zoom => Icons.zoom_in,
  EditorTool.auto => Icons.auto_awesome,
};

/// Tool tabs + the panel of the active tool. Each panel is either "add" (nothing selected) or
/// the inspector of the selected clip.
class EditorTools extends StatelessWidget {
  const EditorTools({
    super.key,
    required this.controller,
    required this.tool,
    required this.onTool,
    required this.newMarkerColor,
    required this.newMarkerThickness,
    required this.video,
    this.onRecordVoice,
    this.collapsed = false,
    this.onToggleCollapsed,
    this.advanced = false,
    this.onAdvanced,
    this.onExport,
    this.fill = false,
  });

  /// Takes all the height it is given (the tool column of a large screen) instead of a fixed share.
  final bool fill;

  /// Advanced mode shows the second row of tools; Basic hides it (and nothing else changes).
  final bool advanced;
  final ValueChanged<bool>? onAdvanced;
  final VoidCallback? onExport;

  /// When true only a slim handle is shown, so the preview gets the room.
  final bool collapsed;
  final VoidCallback? onToggleCollapsed;
  final VideoPlayerController video;

  /// Starts a voice-over (microphone, recording and playback are the screen's business).
  final Future<void> Function()? onRecordVoice;
  final EditorController controller;
  final EditorTool tool;
  final ValueChanged<EditorTool> onTool;
  final Color newMarkerColor;
  final double newMarkerThickness;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
      children: [
        _utilityRow(context),
        if (!collapsed) ...[
          // Every tool shown is one tap away: no hidden sideways scrolling.
          _toolRow(context, [
            for (final e in basicTools) _tab(context, e),
            _exportTab(context),
          ]),
          if (advanced)
            _toolRow(context, [
              for (final e in advancedTools) _tab(context, e),
            ]),
          const Divider(),
          if (fill)
            Expanded(child: _panel(context))
          else
            // A fifth of the screen for every tool: with a height of its own per tool, the picture and the
            // timeline jumped at each change of tool or selection (the panel scrolls).
            SizedBox(
              height: (MediaQuery.sizeOf(context).height * 0.21).clamp(
                140.0,
                210.0,
              ),
              width: double.infinity,
              child: _panel(context),
            ),
        ],
      ],
    );
  }

  // A new tool or a new selection opens its panel at the top: the scroll of the previous panel
  // would otherwise hide the first controls (e.g. the text of a speech bubble).
  Widget _panel(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => SingleChildScrollView(
      key: ValueKey('${tool.name}/${controller.selectedId}'),
      padding: const EdgeInsets.fromLTRB(
        Space.lg,
        Space.sm,
        Space.lg,
        Space.sm,
      ),
      child: _iosGate(context, tool, switch (tool) {
        EditorTool.cut => _CutPanel(c: controller),
        EditorTool.speed => _SpeedPanel(c: controller),
        EditorTool.transition => _TransitionPanel(c: controller),
        EditorTool.audio => _AudioPanel(
          c: controller,
          onRecordVoice: onRecordVoice,
        ),
        EditorTool.picture => PicturePanel(
          c: controller,
          video: video,
        ),
        EditorTool.overlay => OverlayPanel(c: controller),
        EditorTool.marker => _MarkerPanel(
          c: controller,
          color: newMarkerColor,
          thickness: newMarkerThickness,
        ),
        EditorTool.text => _TextPanel(c: controller),
        EditorTool.cover => _CoverPanel(c: controller),
        EditorTool.zoom => _ZoomPanel(c: controller),
        EditorTool.auto => _AutoPanel(c: controller),
      }),
    ),
  );

  /// On iPhone some tools do nothing (the export does not draw them yet) and some only in part: say so
  /// instead of letting a person make an edit that will not show in the video.
  Widget _iosGate(BuildContext context, EditorTool e, Widget panel) {
    if (!isIOS) return panel;
    final t = AppL10n.of(context);
    if (_iosOff.contains(e)) {
      return AndroidOnlyPanel(feature: toolLabel(t, e), gets: _iosGets(t, e));
    }
    if (_iosPart.contains(e)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AndroidOnlyNote(gets: _iosGets(t, e)),
          panel,
        ],
      );
    }
    return panel;
  }

  // 48 dp: the smallest touch target. The labels grow with the system font only up to 1.3x, so a
  // very large font cannot push them out of the row.
  Widget _toolRow(BuildContext context, List<Widget> tabs) => SizedBox(
    height: 48,
    child: MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Row(children: [for (final w in tabs) Expanded(child: w)]),
    ),
  );

  Widget _tabBody(
    BuildContext context,
    IconData icon,
    String label,
    bool selected,
  ) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          width: 40,
          height: 24,
          decoration: BoxDecoration(
            color: selected ? cs.tertiaryContainer : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(
            icon,
            size: 18,
            color: selected ? cs.onTertiaryContainer : cs.onSurfaceVariant,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              maxLines: 1,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                fontSize: 11,
                color: selected ? cs.onSurface : cs.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _tab(BuildContext context, EditorTool e) {
    final t = AppL10n.of(context);
    return Semantics(
      identifier: 'tool_${e.name}',
      button: true,
      selected: tool == e,
      child: InkWell(
        onTap: () => onTool(e),
        child: Stack(
          alignment: Alignment.center,
          children: [
            _tabBody(context, toolIcon(e), toolLabel(t, e), tool == e),
            if (isIOS && _iosOff.contains(e))
              const Positioned(
                top: 2,
                right: 6,
                child: Icon(Icons.android, size: 12),
              ),
          ],
        ),
      ),
    );
  }

  Widget _exportTab(BuildContext context) {
    final t = AppL10n.of(context);
    return Semantics(
      identifier: 'tool_export',
      button: true,
      child: InkWell(
        onTap: onExport,
        child: _tabBody(context, Icons.ios_share, t.toolExport, false),
      ),
    );
  }

  /// One row for what used to take three (hide the tools, Basic / Advanced with its explanation, select
  /// several): that height goes to the picture. The explanation shows for a moment when the mode is
  /// switched. The row grows with the system font only up to 1.15x, like the tool rows under it.
  Widget _utilityRow(BuildContext context) {
    final t = AppL10n.of(context);
    final cs = Theme.of(context).colorScheme;
    Widget mode(bool adv) => Semantics(
      identifier: adv ? 'editor_mode_advanced' : 'editor_mode_basic',
      child: ChoiceChip(
        key: ValueKey(adv ? 'editor_mode_advanced' : 'editor_mode_basic'),
        label: Text(adv ? t.editorModeAdvanced : t.editorModeBasic),
        showCheckmark: false,
        selected: advanced == adv,
        visualDensity: VisualDensity.compact,
        onSelected: (_) => onAdvanced?.call(adv),
      ),
    );
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.15,
      child: Padding(
        padding: const EdgeInsets.only(left: Space.md),
        child: SizedBox(
          height: 48,
          child: Row(
            children: [
              if (!collapsed) ...[
                // On a narrow screen the chips shrink a little rather than push the buttons out.
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(
                      children: [
                        mode(false),
                        const SizedBox(width: Space.xs),
                        mode(true),
                      ],
                    ),
                  ),
                ),
                ListenableBuilder(
                  listenable: controller,
                  builder: (context, _) => Semantics(
                    identifier: 'timeline_multi',
                    child: IconButton(
                      tooltip: t.editMultiSelect,
                      isSelected: controller.multiSelect,
                      onPressed: () =>
                          controller.setMultiSelect(!controller.multiSelect),
                      icon: const Icon(Icons.library_add_check_outlined),
                      selectedIcon: Icon(
                        Icons.library_add_check,
                        color: cs.tertiary,
                      ),
                    ),
                  ),
                ),
              ],
              _toggle(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _toggle(BuildContext context) {
    final t = AppL10n.of(context);
    final cs = Theme.of(context).colorScheme;
    final button = Semantics(
      identifier: 'tools_toggle',
      button: true,
      label: collapsed ? t.toolsShow : t.toolsHide,
      child: collapsed
          ? InkWell(
              onTap: onToggleCollapsed,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(toolIcon(tool), size: 16, color: cs.onSurfaceVariant),
                  const SizedBox(width: Space.sm),
                  Flexible(
                    child: Text(
                      '${toolLabel(t, tool)} · ${t.toolsShow}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium
                          ?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ),
                  Icon(Icons.expand_less, size: 20, color: cs.onSurfaceVariant),
                ],
              ),
            )
          : IconButton(
              tooltip: t.toolsHide,
              onPressed: onToggleCollapsed,
              // The tool column of a large screen closes to the side, not down.
              icon: Icon(fill ? Icons.last_page : Icons.expand_more),
            ),
    );
    return collapsed ? Expanded(child: button) : button;
  }
}

// ---- shared bits ------------------------------------------------------------------------------

Widget editorSlider({
  required BuildContext context,
  required EditorController c,
  required String label,
  required double value,
  required double min,
  required double max,
  required ValueChanged<double> onChanged,
  required String Function(double) fmt,
  String? id,
}) {
  final tt = Theme.of(context).textTheme;
  final slider = Semantics(
          identifier: id,
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChangeStart: (_) => c.beginGesture(),
            onChanged: onChanged,
            onChangeEnd: (_) => c.flush(),
          ),
        );
  // With a large font the words do not fit beside the slider: they get a line of their own.
  if (MediaQuery.textScalerOf(context).scale(100) > 115) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(label, style: tt.labelLarge)),
            const SizedBox(width: Space.sm),
            Text(fmt(value), style: tt.bodySmall),
          ],
        ),
        slider,
      ],
    );
  }
  return Row(
    children: [
      SizedBox(width: 92, child: Text(label, style: tt.labelLarge)),
      Expanded(child: slider),
      SizedBox(
        width: 52,
        child: Text(fmt(value), style: tt.bodySmall, textAlign: TextAlign.end),
      ),
    ],
  );
}

String editorSecs(double ms) =>
    '${localDecimal((ms / 1000).toStringAsFixed(1))}s';

String editorSecs2(double ms) =>
    '${localDecimal((ms / 1000).toStringAsFixed(2))}s';

/// How long an item stays. One longer than the slider reaches (stretched on the timeline, or "whole video")
/// shows its length only: a touch on the slider used to cut it back to [max].
Widget itemLengthRow({
  required BuildContext context,
  required EditorController c,
  required int lengthMs,
  double min = 500,
  required double max,
  required ValueChanged<double> onChanged,
}) {
  final t = AppL10n.of(context);
  final Widget length;
  if (lengthMs > max) {
    length = Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.sm),
      child: Text(
        '${t.clipLength}: ${editorSecs(lengthMs.toDouble())}. ${t.clipLengthLong}',
        style: Theme.of(context).textTheme.bodyMedium,
      ),
    );
  } else {
    length = editorSlider(
      context: context,
      c: c,
      label: t.clipLength,
      value: lengthMs.toDouble(),
      min: min,
      max: max,
      onChanged: onChanged,
      fmt: editorSecs,
    );
  }
  if (c.selectedSpan == null) return length;
  // Exactly from this picture to that one: a slider only comes near, and a cover must not.
  Widget edge(String id, String label, IconData icon, bool start) => Semantics(
    identifier: id,
    child: OutlinedButton.icon(
      onPressed: () {
        if (c.setEdgeAtPlayhead(start: start)) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text(start ? t.edgeStartLate : t.edgeEndEarly)),
          );
      },
      icon: Icon(icon),
      label: Text(label),
    ),
  );
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      length,
      Wrap(
        spacing: Space.sm,
        runSpacing: Space.xs,
        children: [
          edge('edge_start', t.edgeStart, Icons.start, true),
          edge('edge_end', t.edgeEnd, Icons.keyboard_tab, false),
        ],
      ),
      const SizedBox(height: Space.sm),
    ],
  );
}

/// Title row of an inspector with the delete action always in reach (the panel scrolls).
Widget inspectorHeader(BuildContext context, EditorController c, String title) {
  final t = AppL10n.of(context);
  final cs = Theme.of(context).colorScheme;
  return Row(
    children: [
      Expanded(
        child: Text(title, style: Theme.of(context).textTheme.titleSmall),
      ),
      if (c.canDuplicateSelected)
        Semantics(
          identifier: 'overlay_duplicate',
          child: IconButton(
            tooltip: t.editDuplicate,
            onPressed: c.duplicateSelectedOverlay,
            icon: const Icon(Icons.copy_outlined),
          ),
        ),
      Semantics(
        identifier: 'overlay_delete',
        child: IconButton(
          tooltip: t.menuDelete,
          color: cs.error,
          onPressed: c.deleteSelectedOverlay,
          icon: const Icon(Icons.delete_outline),
        ),
      ),
      // Back to the list where another one is added: until now only a tap on an empty spot did it.
      Semantics(
        identifier: 'overlay_done',
        child: TextButton(
          onPressed: () {
            FocusManager.instance.primaryFocus?.unfocus();
            c.select(null);
          },
          child: Text(t.cropDone),
        ),
      ),
    ],
  );
}

// ---- cut ----------------------------------------------------------------------------------------

/// "From here", then move on, then what to do with everything in between. Taking a piece out of the middle was
/// two cuts, picking the right clip and deleting: the clip picked after the second cut was the one to keep.
class _RangeRow extends StatelessWidget {
  const _RangeRow({required this.c, required this.say});
  final EditorController c;
  final void Function(String) say;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c.withPlayhead,
    builder: (context, _) {
      final t = AppL10n.of(context);
      final tt = Theme.of(context).textTheme;
      final cs = Theme.of(context).colorScheme;
      if (c.rangeFrom == null) {
        return Semantics(
          identifier: 'range_start',
          child: OutlinedButton.icon(
            onPressed: c.startRange,
            icon: const Icon(Icons.flag_outlined),
            label: Text(t.rangeStart),
          ),
        );
      }
      final r = c.range;
      Widget act(String id, IconData icon, String label, bool Function() on) =>
          Semantics(
            identifier: id,
            child: OutlinedButton.icon(
              style: id == 'range_delete'
                  ? OutlinedButton.styleFrom(
                      foregroundColor: cs.error,
                      side: BorderSide(color: cs.error),
                    )
                  : null,
              onPressed: r == null
                  ? null
                  : () {
                      if (!on()) say(t.rangeNothing);
                    },
              icon: Icon(icon),
              label: Text(label),
            ),
          );
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(Space.md),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(Radii.md),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              identifier: 'range_text',
              child: Text(
                r == null
                    ? t.rangeMove(formatClockTenths(c.rangeFrom!))
                    : t.rangeShown(
                        formatClockTenths(r.from),
                        formatClockTenths(r.to),
                      ),
                style: tt.bodyMedium,
              ),
            ),
            const SizedBox(height: Space.sm),
            Wrap(
              spacing: Space.sm,
              runSpacing: Space.xs,
              children: [
                act(
                  'range_delete',
                  Icons.delete_outline,
                  t.rangeDelete,
                  c.deleteRange,
                ),
                act(
                  'range_speed',
                  Icons.fast_forward,
                  t.rangeSpeed,
                  () => c.speedRange(4),
                ),
                act(
                  'range_mute',
                  Icons.volume_off_outlined,
                  t.rangeMute,
                  c.muteRange,
                ),
                Semantics(
                  identifier: 'range_cancel',
                  child: TextButton(
                    onPressed: c.clearRange,
                    child: Text(t.rangeCancel),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    },
  );
}

class _CutPanel extends StatelessWidget {
  const _CutPanel({required this.c});
  final EditorController c;

  @override
  Widget build(BuildContext context) {
    final t = AppL10n.of(context);
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final p = c.project;
    final many = c.activeSegments.length;
    final canDelete = many < p.segments.length;
    void say(String text) => ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
    // A cut that cannot be made says why instead of doing nothing.
    void tryCut(bool Function() cut) {
      final i = p.segmentAtOut(c.outMs);
      final still = i >= 0 && p.segments[i].isStill;
      if (!cut()) say(still ? t.cutStill : t.cutTooClose);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // On top while a part is being picked: its buttons were below the edge of the panel.
        if (c.rangeFrom != null) ...[
          _RangeRow(c: c, say: say),
          const SizedBox(height: Space.sm),
        ],
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.sm,
          children: [
            Semantics(
              identifier: 'cut_split',
              child: FilledButton.tonalIcon(
                onPressed: () => tryCut(c.split),
                icon: const Icon(Icons.vertical_split),
                label: Text(t.splitHere),
              ),
            ),
            Semantics(
              identifier: 'cut_delete',
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: cs.error,
                  side: BorderSide(color: cs.error),
                ),
                onPressed: canDelete
                    ? c.deleteSelectedSegment
                    : () => say(t.cutOnlyOne),
                icon: const Icon(Icons.delete_outline),
                label: Text(t.deleteSegment),
              ),
            ),
            Semantics(
              identifier: 'cut_trim_before',
              child: OutlinedButton.icon(
                onPressed: () => tryCut(() => c.trimAtPlayhead(before: true)),
                icon: const Icon(Icons.first_page),
                label: Text(t.cutBefore),
              ),
            ),
            Semantics(
              identifier: 'cut_trim_after',
              child: OutlinedButton.icon(
                onPressed: () => tryCut(() => c.trimAtPlayhead(before: false)),
                icon: const Icon(Icons.last_page),
                label: Text(t.cutAfter),
              ),
            ),
            if (c.rangeFrom == null) _RangeRow(c: c, say: say),
            Semantics(
              identifier: 'cut_blank',
              child: OutlinedButton.icon(
                onPressed: c.blankSelectedSegment,
                icon: const Icon(Icons.crop_square),
                label: Text(t.editBlank),
              ),
            ),
            Semantics(
              identifier: 'cut_duplicate',
              child: OutlinedButton.icon(
                onPressed: c.duplicateSelectedSegment,
                icon: const Icon(Icons.copy_all_outlined),
                label: Text(t.editDuplicate),
              ),
            ),
            Semantics(
              identifier: 'cut_freeze',
              child: OutlinedButton.icon(
                onPressed: c.freezeAtPlayhead,
                icon: const Icon(Icons.ac_unit),
                label: Text(t.editFreeze),
              ),
            ),
            IconButton.outlined(
              tooltip: t.moveLeft,
              onPressed: c.selectedSegment > 0
                  ? () => c.moveSelectedSegment(-1)
                  : null,
              icon: const Icon(Icons.arrow_back),
            ),
            IconButton.outlined(
              tooltip: t.moveRight,
              onPressed: c.selectedSegment < p.segments.length - 1
                  ? () => c.moveSelectedSegment(1)
                  : null,
              icon: const Icon(Icons.arrow_forward),
            ),
            Semantics(
              identifier: 'frame_back',
              child: IconButton.outlined(
                tooltip: t.frameBack,
                onPressed: () => c.stepFrame(-1),
                icon: const Icon(Icons.skip_previous),
              ),
            ),
            Semantics(
              identifier: 'frame_fwd',
              child: IconButton.outlined(
                tooltip: t.frameForward,
                onPressed: () => c.stepFrame(1),
                icon: const Icon(Icons.skip_next),
              ),
            ),
          ],
        ),
        const SizedBox(height: Space.sm),
        Semantics(
          identifier: 'cut_multi',
          child: SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(t.editMultiSelect, style: tt.titleSmall),
            subtitle: Text(
              c.multiSelect ? t.editMultiHint : t.reorderHint,
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
            value: c.multiSelect,
            onChanged: c.setMultiSelect,
          ),
        ),
        Text(
          t.trimHint,
          style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
        // Find the quiet stretches and cut them out, with a preview list and one undo step.
        SilenceCutPanel(c: c),
      ],
    );
  }
}

// ---- speed --------------------------------------------------------------------------------------

String _fmtX(double s) =>
    '${s == s.roundToDouble() ? s.toInt() : localDecimal(s.toStringAsFixed(2).replaceAll(RegExp(r'0+$'), ''))}×';

class _SpeedPanel extends StatelessWidget {
  const _SpeedPanel({required this.c});
  final EditorController c;

  static const presets = [0.25, 0.5, 0.75, 1.0, 1.5, 2.0, 3.0, 4.0, 8.0];

  @override
  Widget build(BuildContext context) {
    final t = AppL10n.of(context);
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final p = c.project;
    final seg = p.segments[c.selectedSegment.clamp(0, p.segments.length - 1)];
    if (seg.isStill) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(t.speedStillHint, style: tt.bodyMedium),
          const SizedBox(height: Space.md),
          editorSlider(
            context: context,
            c: c,
            label: t.freezeLength,
            value: seg.freezeMs.toDouble(),
            min: 200,
            max: 10000,
            onChanged: (v) => c.setFreezeMsLive(v.round()),
            fmt: (v) => editorSecs(v),
            id: 'freeze_length',
          ),
        ],
      );
    }
    // Logarithmic feel for the free slider: 0.1x .. 8x.
    double toSlider(double v) =>
        (math.log(v / 0.1) / math.log(80)).clamp(0.0, 1.0);
    double fromSlider(double s) => 0.1 * math.pow(80, s);
    double snap(double v) => (v * 20).round() / 20;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(t.segmentSpeed, style: tt.titleSmall),
        const SizedBox(height: Space.sm),
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.xs,
          children: [
            for (final s in presets)
              Semantics(
                identifier: 'speed_${s.toString().replaceAll('.', '_')}',
                child: ChoiceChip(
                  label: Text(_fmtX(s)),
                  selected: !seg.isRamp && seg.speed == s,
                  onSelected: (_) => c.setSpeed(s),
                ),
              ),
          ],
        ),
        const SizedBox(height: Space.sm),
        if (!seg.isRamp)
          editorSlider(
            context: context,
            c: c,
            label: t.speedFree,
            value: toSlider(seg.speed),
            min: 0,
            max: 1,
            onChanged: (v) => c.setSpeedLive(snap(fromSlider(v))),
            fmt: (v) => _fmtX(snap(fromSlider(v))),
            id: 'speed_free',
          ),
        Semantics(
          identifier: 'speed_ramp',
          child: SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(t.speedRamp, style: tt.titleSmall),
            value: seg.isRamp,
            onChanged: (on) {
              if (on) {
                c.setSpeedRamp(seg.speed, (seg.speed * 3).clamp(0.1, 8.0));
              } else {
                c.setSpeed(seg.speed);
              }
            },
          ),
        ),
        if (seg.isRamp) ...[
          editorSlider(
            context: context,
            c: c,
            label: t.speedRampFrom,
            value: toSlider(seg.speed),
            min: 0,
            max: 1,
            onChanged: (v) =>
                c.setSpeedRampLive(snap(fromSlider(v)), seg.speedEnd!),
            fmt: (v) => _fmtX(snap(fromSlider(v))),
            id: 'ramp_from',
          ),
          editorSlider(
            context: context,
            c: c,
            label: t.speedRampTo,
            value: toSlider(seg.speedEnd!),
            min: 0,
            max: 1,
            onChanged: (v) =>
                c.setSpeedRampLive(seg.speed, snap(fromSlider(v))),
            fmt: (v) => _fmtX(snap(fromSlider(v))),
            id: 'ramp_to',
          ),
        ],
        Semantics(
          identifier: 'speed_mute_fast',
          child: SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(t.speedMuteFast, style: tt.titleSmall),
            value: c.project.muteFast,
            onChanged: c.setMuteFast,
          ),
        ),
        Semantics(
          identifier: 'speed_reverse',
          child: SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(t.speedReverse, style: tt.titleSmall),
            subtitle: Text(
              t.speedReverseHint,
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
            value: seg.reverse,
            onChanged: c.reverseAllowed(seg) ? c.setReverse : null,
          ),
        ),
      ],
    );
  }
}

// ---- transitions --------------------------------------------------------------------------------

String transitionLabel(AppL10n t, TransitionKind k) => switch (k) {
  TransitionKind.none => t.transNone,
  TransitionKind.dipBlack => t.transDipBlack,
  TransitionKind.dipWhite => t.transDipWhite,
  TransitionKind.slideLeft => t.transSlideLeft,
  TransitionKind.slideRight => t.transSlideRight,
  TransitionKind.slideUp => t.transSlideUp,
  TransitionKind.slideDown => t.transSlideDown,
  TransitionKind.zoom => t.transZoom,
};

class _TransitionPanel extends StatelessWidget {
  const _TransitionPanel({required this.c});
  final EditorController c;

  @override
  Widget build(BuildContext context) {
    final t = AppL10n.of(context);
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final p = c.project;
    final i = c.selectedSegment.clamp(0, p.segments.length - 1);
    if (p.segments.length < 2) {
      return Text(t.transFirstHint, style: tt.bodyMedium);
    }
    final seg = p.segments[i];
    final cur = seg.transition;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (i == 0)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.sm),
            child: Text(
              t.transFirstHint,
              style: tt.bodyMedium?.copyWith(color: cs.error),
            ),
          ),
        // Each choice plays on the two frames around this cut when they can be read; otherwise
        // (still loading, first clip, unreadable file) the choices are plain names.
        FutureBuilder<CutFrames?>(
          future: i == 0
              ? Future.value()
              : CutFrames.load(
                  c.native,
                  p.sourceUri,
                  beforeMs: (p.segments[i - 1].endMs - 80).clamp(
                    p.segments[i - 1].startMs,
                    p.durationMs,
                  ),
                  afterMs: (seg.startMs + 40).clamp(seg.startMs, seg.endMs),
                ),
          builder: (context, snap) {
            void pick(TransitionKind k) => c.setTransition(
              k == TransitionKind.none ? null : Transition(k, cur?.ms ?? 600),
            );
            // While the two frames load, hold the place of the tiles: names that turn into tiles under
            // the finger would make a tap land on the wrong choice.
            if (i > 0 && snap.connectionState != ConnectionState.done) {
              return const SizedBox(
                height: 96,
                child: Center(child: LinearProgressIndicator()),
              );
            }
            final frames = snap.data;
            if (frames == null) {
              return Wrap(
                spacing: Space.sm,
                runSpacing: Space.xs,
                children: [
                  for (final k in TransitionKind.values)
                    Semantics(
                      identifier: 'trans_${k.name}',
                      child: ChoiceChip(
                        label: Text(transitionLabel(t, k)),
                        selected: (cur?.kind ?? TransitionKind.none) == k,
                        onSelected: i == 0 ? null : (_) => pick(k),
                      ),
                    ),
                ],
              );
            }
            const th = 64.0;
            final aspect = p.frameH <= 0 ? 1.0 : p.frameW / p.frameH;
            final tw = (th * aspect).clamp(36.0, 114.0);
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final k in TransitionKind.values)
                    Padding(
                      padding: const EdgeInsets.only(right: Space.sm),
                      child: Semantics(
                        identifier: 'trans_${k.name}',
                        button: true,
                        selected: (cur?.kind ?? TransitionKind.none) == k,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => pick(k),
                          child: Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                width: 2,
                                color: (cur?.kind ?? TransitionKind.none) == k
                                    ? cs.primary
                                    : Colors.transparent,
                              ),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                TransitionPreview(
                                  kind: k,
                                  frames: frames,
                                  width: tw,
                                  height: th,
                                ),
                                const SizedBox(height: 2),
                                SizedBox(
                                  width: math.max(tw, 64),
                                  child: Text(
                                    transitionLabel(t, k),
                                    textAlign: TextAlign.center,
                                    maxLines: 2,
                                    style: tt.labelSmall,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
        if (cur != null)
          editorSlider(
            context: context,
            c: c,
            label: t.transLength,
            value: cur.ms.toDouble(),
            min: Transition.minMs.toDouble(),
            max: Transition.maxMs.toDouble(),
            onChanged: (v) =>
                c.setTransitionLive(Transition(cur.kind, v.round())),
            fmt: (v) => editorSecs(v),
            id: 'trans_length',
          ),
        Row(
          children: [
            Expanded(
              child: Text(
                t.transHint,
                style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
            if (cur != null)
              Semantics(
                identifier: 'trans_all',
                child: TextButton(
                  onPressed: () => c.setAllTransitions(cur),
                  child: Text(t.transApplyAll),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

// ---- audio --------------------------------------------------------------------------------------

class _AudioPanel extends StatelessWidget {
  const _AudioPanel({required this.c, this.onRecordVoice});
  final EditorController c;
  final Future<void> Function()? onRecordVoice;

  @override
  Widget build(BuildContext context) {
    final t = AppL10n.of(context);
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final p = c.project;
    final seg = p.segments[c.selectedSegment.clamp(0, p.segments.length - 1)];
    final Widget segment = seg.isStill
        ? Text(t.audioStillHint, style: tt.bodyMedium)
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                identifier: 'audio_mute',
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(t.audioMute, style: tt.titleSmall),
                  value: seg.volume == 0,
                  onChanged: (on) => c.setSegmentAudio(volume: on ? 0 : 1),
                ),
              ),
              editorSlider(
                context: context,
                c: c,
                label: t.audioVolume,
                value: seg.volume,
                min: 0,
                max: 2,
                onChanged: (v) =>
                    c.setSegmentAudioLive(volume: (v * 20).round() / 20),
                fmt: (v) => '${(v * 100).round()}%',
                id: 'audio_volume',
              ),
              editorSlider(
                context: context,
                c: c,
                label: t.audioFadeIn,
                value: seg.fadeInMs.toDouble(),
                min: 0,
                max: 3000,
                onChanged: (v) => c.setSegmentAudioLive(fadeInMs: v.round()),
                fmt: editorSecs,
                id: 'audio_fade_in',
              ),
              editorSlider(
                context: context,
                c: c,
                label: t.audioFadeOut,
                value: seg.fadeOutMs.toDouble(),
                min: 0,
                max: 3000,
                onChanged: (v) => c.setSegmentAudioLive(fadeOutMs: v.round()),
                fmt: editorSecs,
                id: 'audio_fade_out',
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: Semantics(
                  identifier: 'audio_normalize',
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      final ok = await c.normalizeSelectedVolume();
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            ok ? t.audioNormalized : t.audioNoSound,
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.graphic_eq),
                    label: Text(t.audioNormalize),
                  ),
                ),
              ),
              Text(
                t.speedReverseHint,
                style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ],
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        segment,
        AudioTracksSection(c: c, onRecordVoice: onRecordVoice),
      ],
    );
  }
}

// ---- markers --------------------------------------------------------------------------------------

class _MarkerPanel extends StatelessWidget {
  const _MarkerPanel({
    required this.c,
    required this.color,
    required this.thickness,
  });
  final EditorController c;
  final Color color;
  final double thickness;

  @override
  Widget build(BuildContext context) {
    final t = AppL10n.of(context);
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final sel = c.project.markers
        .where((m) => m.id == c.selectedId)
        .firstOrNull;
    if (sel == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The automatic marks can be checked here too: their list was only in an Advanced tool.
          AutoMarksPanel(c: c),
          if (c.project.markers.isNotEmpty) _MarkerBatch(c: c),
          if (c.stepsOutOfOrder) _renumberButton(t),
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.sm,
            children: [
              for (final m in MarkerType.values)
                Semantics(
                  identifier: 'add_marker_${m.name}',
                  button: true,
                  child: ActionChip(
                    avatar: Icon(markerTypeIcon(m), size: 18),
                    label: Text(markerTypeLabel(t, m)),
                    onPressed: () =>
                        c.addMarker(m, color: color, thickness: thickness),
                  ),
                ),
            ],
          ),
          const SizedBox(height: Space.md),
          Text(
            t.markerAddHint,
            style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        inspectorHeader(context, c, t.toolMarker),
        _whenRow(context, sel),
        Wrap(
          spacing: Space.sm,
          children: [
            Semantics(
              identifier: 'marker_kind',
              child: PopupMenuButton<MarkerType>(
                tooltip: t.batchKind,
                initialValue: sel.spec.type,
                onSelected: (m) {
                  if (m != sel.spec.type) {
                    c.restyleMarkers(type: m, only: sel.id);
                  }
                },
                itemBuilder: (_) => [
                  for (final m in MarkerType.values)
                    PopupMenuItem(
                      value: m,
                      child: Semantics(
                        identifier: 'marker_kind_${m.name}',
                        child: Row(
                          children: [
                            Icon(markerTypeIcon(m), size: 20),
                            const SizedBox(width: Space.md),
                            Flexible(child: Text(markerTypeLabel(t, m))),
                          ],
                        ),
                      ),
                    ),
                ],
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: Space.md),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(markerTypeIcon(sel.spec.type), size: 20),
                      const SizedBox(width: Space.sm),
                      Flexible(
                        child: Text(
                          '${t.batchKind}: ${markerTypeLabel(t, sel.spec.type)}',
                          style: tt.labelLarge,
                        ),
                      ),
                      const Icon(Icons.arrow_drop_down),
                    ],
                  ),
                ),
              ),
            ),
            if (c.stepsOutOfOrder) _renumberButton(t),
          ],
        ),
        if (c.project.markers.length > 1) _MarkerBatch(c: c),
        editorSlider(
          context: context,
          c: c,
          label: t.clipHold,
          value: sel.holdMs.toDouble(),
          min: 300,
          max: 10000,
          onChanged: (v) =>
              c.updateMarker(sel.copyWith(holdMs: v.round()), record: false),
          fmt: editorSecs,
        ),
        MarkerInspector(
          spec: sel.spec,
          onChanged: (s) => c.updateMarker(sel.copyWith(spec: s)),
          onSlideStart: c.beginGesture,
          onSliding: (s) =>
              c.updateMarker(sel.copyWith(spec: s), record: false),
          onSlideEnd: c.flush,
        ),
      ],
    );
  }
}

/// Shown only when it does something.
extension on _MarkerPanel {
  /// When the mark is, small steps either way, "bring it to the playhead", and the marks beside it. Moving
  /// a mark used to be possible only by dragging its small block on the timeline.
  Widget _whenRow(BuildContext context, MarkerItem sel) {
    final t = AppL10n.of(context);
    final tt = Theme.of(context).textTheme;
    final before = c.markBeside(sel.id, -1);
    final after = c.markBeside(sel.id, 1);
    Widget button(String id, String tip, IconData icon, VoidCallback? on) =>
        Semantics(
          identifier: id,
          child: IconButton(tooltip: tip, onPressed: on, icon: Icon(icon)),
        );
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        button(
          'marker_prev',
          t.markerPrev,
          Icons.skip_previous,
          before == null ? null : () => c.focusMark(before.id),
        ),
        button(
          'marker_earlier',
          t.markerEarlier,
          Icons.remove,
          () => c.moveMarkTo(sel.id, sel.takeMs - 100),
        ),
        Semantics(
          identifier: 'marker_time',
          child: Text(
            t.markerAt(
              formatClockTenths(c.project.sourceToOut(sel.takeMs)),
            ),
            style: tt.labelLarge,
          ),
        ),
        button(
          'marker_later',
          t.markerLater,
          Icons.add,
          () => c.moveMarkTo(sel.id, sel.takeMs + 100),
        ),
        button(
          'marker_next',
          t.markerNext,
          Icons.skip_next,
          after == null ? null : () => c.focusMark(after.id),
        ),
        Semantics(
          identifier: 'marker_to_playhead',
          child: TextButton.icon(
            onPressed: () => c.moveMarkToPlayhead(sel.id),
            icon: const Icon(Icons.vertical_align_center),
            label: Text(t.markerToPlayhead),
          ),
        ),
        Semantics(
          identifier: 'marker_zoom',
          child: TextButton.icon(
            onPressed: () {
              final done = c.zoomOnMark(sel.id);
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(
                  SnackBar(
                    content: Text(done ? t.markerZoomDone : t.markerZoomThere),
                  ),
                );
            },
            icon: const Icon(Icons.zoom_in),
            label: Text(t.markerZoom),
          ),
        ),
      ],
    );
  }

  Widget _renumberButton(AppL10n t) => Semantics(
    identifier: 'marker_renumber',
    child: OutlinedButton.icon(
      onPressed: () => c.renumberSteps(),
      icon: const Icon(Icons.format_list_numbered),
      label: Text(t.markerRenumber),
    ),
  );
}

/// Changes every mark (or the ticked ones) in one go: kind, colour, thickness.
class _MarkerBatch extends StatelessWidget {
  const _MarkerBatch({required this.c});
  final EditorController c;

  @override
  Widget build(BuildContext context) {
    final t = AppL10n.of(context);
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final picked = c.multiMarkerIds.length;
    final total = c.project.markers.length;
    // What the marks have in common shows as chosen.
    T? common<T>(T Function(MarkerSpec) of) {
      final all = {for (final m in c.batchMarks) of(m.spec)};
      return all.length == 1 ? all.first : null;
    }

    final kind = common((s) => s.type);
    final color = common((s) => s.color);
    final thickness = common((s) => s.thickness);
    return Semantics(
      identifier: 'marker_batch',
      container: true,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          // Stays open while one mark after another is looked at.
          key: const PageStorageKey('marker_batch'),
          tilePadding: EdgeInsets.zero,
          childrenPadding: EdgeInsets.zero,
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          title: Text(t.batchTitle, style: tt.titleSmall),
          children: [
            Text(
              picked > 0 ? t.batchScopeSel(picked) : t.batchScopeAll(total),
              key: const ValueKey('marker_batch_scope'),
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: Space.sm),
            Wrap(
              spacing: Space.sm,
              children: [
                Semantics(
                  identifier: 'marker_select_all',
                  child: OutlinedButton(
                    onPressed: c.selectAllMarkers,
                    child: Text(t.batchSelectAll),
                  ),
                ),
                if (picked > 0)
                  Semantics(
                    identifier: 'marker_select_none',
                    child: OutlinedButton(
                      onPressed: c.clearMarkerSelection,
                      child: Text(t.batchClear),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: Space.sm),
            Text(t.batchKind, style: tt.labelLarge),
            Wrap(
              spacing: Space.sm,
              runSpacing: Space.xs,
              children: [
                for (final m in MarkerType.values)
                  Semantics(
                    identifier: 'batch_kind_${m.name}',
                    button: true,
                    child: ChoiceChip(
                      avatar: Icon(markerTypeIcon(m), size: 18),
                      showCheckmark: false,
                      label: Text(markerTypeLabel(t, m)),
                      selected: kind == m,
                      onSelected: (on) {
                        if (on) c.restyleMarkers(type: m);
                      },
                    ),
                  ),
              ],
            ),
            const SizedBox(height: Space.sm),
            Text(t.batchColor, style: tt.labelLarge),
            // 48 dp to the finger, with its name for TalkBack.
            MarkerColorRow(
              selected: color ?? Colors.transparent,
              onChanged: (i) =>
                  c.restyleMarkers(color: MarkerPalette.colors[i]),
            ),
            const SizedBox(height: Space.sm),
            Text(t.batchThickness, style: tt.labelLarge),
            Wrap(
              spacing: Space.sm,
              children: [
                for (final th in MarkerSettings.thicknessOptions)
                  Semantics(
                    identifier: 'batch_thickness_${th.round()}',
                    button: true,
                    child: ChoiceChip(
                      showCheckmark: false,
                      label: Text('${th.round()}'),
                      selected: thickness == th,
                      onSelected: (on) {
                        if (on) c.restyleMarkers(thickness: th);
                      },
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ---- text -------------------------------------------------------------------------------------------

class _TextPanel extends StatefulWidget {
  const _TextPanel({required this.c});
  final EditorController c;

  @override
  State<_TextPanel> createState() => _TextPanelState();
}

class _TextPanelState extends State<_TextPanel> {
  final _ctl = TextEditingController();
  String? _bound;

  /// The words typed in one go are one undo step of their own.
  bool _typing = false;

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppL10n.of(context);
    final c = widget.c;
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final sel = c.project.texts.where((m) => m.id == c.selectedId).firstOrNull;
    if (sel == null) {
      _bound = null;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            identifier: 'add_text',
            child: FilledButton.tonalIcon(
              onPressed: () => c.addText(text: t.textDefault),
              icon: const Icon(Icons.add),
              label: Text(t.textAdd),
            ),
          ),
          const SizedBox(height: Space.sm),
          Semantics(
            identifier: 'caption_panel',
            child: OutlinedButton.icon(
              onPressed: () => showCaptionPanel(context, c),
              icon: const Icon(Icons.closed_caption_outlined),
              label: Text(t.presetSubtitle),
            ),
          ),
          const SizedBox(height: Space.sm),
          Semantics(
            identifier: 'import_srt',
            child: OutlinedButton.icon(
              onPressed: () => importSubtitleFile(context, c),
              icon: const Icon(Icons.subtitles_outlined),
              label: Text(t.subtitlesImport),
            ),
          ),
          const SizedBox(height: Space.sm),
          Semantics(
            identifier: 'auto_captions',
            child: OutlinedButton.icon(
              onPressed: () => showAutoCaptions(context, c),
              icon: const Icon(Icons.auto_awesome),
              label: Text(t.captionsAutoTitle),
            ),
          ),
          const SizedBox(height: Space.md),
          Text(
            t.textHint,
            style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
      );
    }
    if (_bound != sel.id || _ctl.text != sel.text) {
      // Another text, or changed from outside (Undo): the field shows what the video has.
      _bound = sel.id;
      _typing = false;
      _ctl.text = sel.text;
    }
    if (sel.cues != null) {
      // A caption's text, look and timing live in the caption panel; the plain-text controls below
      // would not change it.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          inspectorHeader(context, c, t.presetSubtitle),
          Semantics(
            identifier: 'caption_panel',
            child: FilledButton.tonalIcon(
              onPressed: () => showCaptionPanel(context, c),
              icon: const Icon(Icons.closed_caption_outlined),
              label: Text(t.presetSubtitle),
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        inspectorHeader(context, c, t.toolText),
        itemLengthRow(
          context: context,
          c: c,
          lengthMs: sel.endMs - sel.startMs,
          max: 15000,
          onChanged: (v) => c.updateText(
            sel.copyWith(endMs: sel.startMs + v.round()),
            record: false,
          ),
        ),
        Semantics(
          identifier: 'text_field',
          child: TextField(
            controller: _ctl,
            minLines: 1,
            maxLines: 3,
            decoration: InputDecoration(
              labelText: t.textField,
              border: const OutlineInputBorder(),
            ),
            // The words a new text starts with are there to be replaced, not deleted letter by letter.
            onTap: () {
              _typing = false;
              if (_ctl.text != t.textDefault) return;
              _ctl.selection = TextSelection(
                baseOffset: 0,
                extentOffset: _ctl.text.length,
              );
            },
            onChanged: (v) {
              if (!_typing) c.beginGesture();
              _typing = true;
              c.updateText(sel.copyWith(text: v), record: false);
            },
            onEditingComplete: c.flush,
          ),
        ),
        const SizedBox(height: Space.sm),
        TextPresetRow(c: c, item: sel),
        const SizedBox(height: Space.sm),
        Semantics(
          identifier: 'caption_panel',
          child: OutlinedButton.icon(
            onPressed: () => showCaptionPanel(context, c),
            icon: const Icon(Icons.closed_caption_outlined),
            label: Text(t.presetSubtitle),
          ),
        ),
        const SizedBox(height: Space.sm),
        Text(t.markerColor, style: tt.titleSmall),
        MarkerColorRow(
          selected: sel.color,
          onChanged: (i) =>
              c.updateText(sel.copyWith(color: MarkerPalette.colors[i])),
        ),
        editorSlider(
          context: context,
          c: c,
          label: t.textSize,
          value: sel.sizeU,
          min: 10,
          max: 60,
          onChanged: (v) => c.updateText(sel.copyWith(sizeU: v), record: false),
          fmt: (v) => v.round().toString(),
        ),
        TextStyleControls(c: c, item: sel),
        if (c.otherTexts(sel) > 0)
          Semantics(
            identifier: 'text_look_all',
            child: OutlinedButton.icon(
              onPressed: () {
                final n = c.otherTexts(sel);
                c.applyTextLookToAll(sel);
                ScaffoldMessenger.of(context)
                  ..hideCurrentSnackBar()
                  ..showSnackBar(
                    SnackBar(content: Text(t.textLookAllDone(n))),
                  );
              },
              icon: const Icon(Icons.format_paint_outlined),
              label: Text(t.textLookAll),
            ),
          ),
      ],
    );
  }
}

/// Picks a .srt file and turns every cue into a caption (one undo step).
Future<void> importSubtitleFile(
  BuildContext context,
  EditorController c,
) async {
  final t = AppL10n.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final picked = await c.native.pickMedia('file');
  if (picked == null) return;
  var n = 0;
  try {
    final text = await File(picked.path).readAsString();
    n = c.importSubtitles(parseSrt(text));
  } catch (_) {}
  messenger.showSnackBar(
    SnackBar(content: Text(n > 0 ? t.subtitlesImported(n) : t.subtitlesNone)),
  );
}

IconData coverStyleIcon(CoverStyle s) => switch (s) {
  CoverStyle.solid => Icons.crop_square,
  CoverStyle.blur => Icons.blur_on,
  CoverStyle.mosaic => Icons.grid_view,
  CoverStyle.spotlight => Icons.center_focus_strong_outlined,
};

String coverStyleLabel(AppL10n t, CoverStyle s) => switch (s) {
  CoverStyle.solid => t.coverStyleSolid,
  CoverStyle.blur => t.coverStyleBlur,
  CoverStyle.mosaic => t.coverStyleMosaic,
  CoverStyle.spotlight => t.coverStyleSpotlight,
};

// ---- cover ------------------------------------------------------------------------------------------

class _CoverPanel extends StatelessWidget {
  const _CoverPanel({required this.c});
  final EditorController c;

  @override
  Widget build(BuildContext context) {
    final t = AppL10n.of(context);
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final sel = c.project.covers.where((m) => m.id == c.selectedId).firstOrNull;
    if (sel == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(t.coverAdd, style: tt.titleSmall),
          const SizedBox(height: Space.xs),
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.xs,
            children: [
              for (final s in CoverStyle.values)
                Semantics(
                  identifier: s == CoverStyle.solid
                      ? 'add_cover'
                      : 'add_cover_${s.name}',
                  child: ActionChip(
                    avatar: Icon(coverStyleIcon(s), size: 18),
                    label: Text(coverStyleLabel(t, s)),
                    onPressed: () => c.addCover(s),
                  ),
                ),
            ],
          ),
          const SizedBox(height: Space.md),
          Text(
            t.coverHint,
            style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
      );
    }
    final total = c.project.durationMs;
    final atEnd = c.coverEditEnd && sel.end != null;
    final rect = sel.editRect(atEnd);
    final w = rect.width;
    final h = rect.height;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        inspectorHeader(context, c, t.toolCover),
        itemLengthRow(
          context: context,
          c: c,
          lengthMs: sel.endMs - sel.startMs,
          max: 30000,
          onChanged: (v) => c.updateCover(
            sel.copyWith(endMs: sel.startMs + v.round()),
            record: false,
          ),
        ),
        // A number or a face to hide is often there for the whole scene; a cover that ends early shows it.
        Wrap(
          spacing: Space.sm,
          children: [
            Semantics(
              identifier: 'cover_from_start',
              child: OutlinedButton(
                onPressed: sel.startMs <= 0
                    ? null
                    : () => c.updateCover(sel.copyWith(startMs: 0)),
                child: Text(t.coverFromStart),
              ),
            ),
            Semantics(
              identifier: 'cover_to_end',
              child: OutlinedButton(
                onPressed: sel.endMs >= total
                    ? null
                    : () => c.updateCover(sel.copyWith(endMs: total)),
                child: Text(t.coverToEnd),
              ),
            ),
          ],
        ),
        // Wraps instead of scrolling sideways: with large text the last kind was off the screen.
        Wrap(
          spacing: Space.xs,
          children: [
            for (final s in CoverStyle.values)
              Semantics(
                identifier: 'cover_style_${s.name}',
                child: ChoiceChip(
                  visualDensity: VisualDensity.compact,
                  avatar: Icon(coverStyleIcon(s), size: 16),
                  label: Text(coverStyleLabel(t, s)),
                  selected: sel.style == s,
                  onSelected: (_) => c.updateCover(sel.copyWith(style: s)),
                ),
              ),
          ],
        ),
        Semantics(
          identifier: 'cover_move',
          child: SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(
              t.coverMove,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            value: sel.end != null,
            onChanged: (on) {
              c.setCoverEditEnd(on);
              c.updateCover(
                sel.copyWith(
                  // Start the end point a little lower so the glide is visible straight away.
                  end: on
                      ? sel.startRect.shift(
                          Offset(0, math.min(0.15, 1 - sel.y1)),
                        )
                      : null,
                ),
              );
            },
          ),
        ),
        if (sel.end != null)
          Wrap(
            spacing: Space.xs,
            children: [
              Semantics(
                identifier: 'cover_edit_start',
                child: ChoiceChip(
                  visualDensity: VisualDensity.compact,
                  label: Text(t.coverPointStart),
                  selected: !c.coverEditEnd,
                  onSelected: (_) => c.setCoverEditEnd(false),
                ),
              ),
              Semantics(
                identifier: 'cover_edit_end',
                child: ChoiceChip(
                  visualDensity: VisualDensity.compact,
                  label: Text(t.coverPointEnd),
                  selected: c.coverEditEnd,
                  onSelected: (_) => c.setCoverEditEnd(true),
                ),
              ),
            ],
          ),
        if (sel.style != CoverStyle.solid)
          editorSlider(
            context: context,
            c: c,
            id: 'cover_strength',
            label: t.coverStrength,
            value: sel.strength,
            min: 0,
            max: 1,
            onChanged: (v) =>
                c.updateCover(sel.copyWith(strength: v), record: false),
            fmt: (v) => '${(v * 100).round()}%',
          ),
        editorSlider(
          context: context,
          c: c,
          label: t.coverWidth,
          value: w,
          min: 0.05,
          max: 1,
          onChanged: (v) {
            final x0 = rect.left.clamp(0.0, 1.0 - v);
            c.updateCover(
              sel.withRect(
                Rect.fromLTWH(x0, rect.top, v, rect.height),
                atEnd: atEnd,
              ),
              record: false,
            );
          },
          fmt: (v) => '${(v * 100).round()}%',
        ),
        editorSlider(
          context: context,
          c: c,
          label: t.coverHeight,
          value: h,
          min: 0.02,
          max: 1,
          onChanged: (v) {
            final y0 = rect.top.clamp(0.0, 1.0 - v);
            c.updateCover(
              sel.withRect(
                Rect.fromLTWH(rect.left, y0, rect.width, v),
                atEnd: atEnd,
              ),
              record: false,
            );
          },
          fmt: (v) => '${(v * 100).round()}%',
        ),
        if (sel.end != null)
          Padding(
            padding: const EdgeInsets.only(top: Space.xs),
            child: Text(
              t.coverMoveHint,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }
}

// ---- zoom -------------------------------------------------------------------------------------------

class _ZoomPanel extends StatelessWidget {
  const _ZoomPanel({required this.c});
  final EditorController c;

  @override
  Widget build(BuildContext context) {
    final t = AppL10n.of(context);
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final sel = c.project.zooms.where((m) => m.id == c.selectedId).firstOrNull;
    if (sel == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            identifier: 'add_zoom',
            child: FilledButton.tonalIcon(
              onPressed: c.addZoom,
              icon: const Icon(Icons.add),
              label: Text(t.zoomAdd),
            ),
          ),
          const SizedBox(height: Space.md),
          Text(
            t.zoomHint,
            style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        inspectorHeader(context, c, t.toolZoom),
        editorSlider(
          context: context,
          c: c,
          label: t.zoomScale,
          value: sel.scale,
          min: 1.3,
          max: 4,
          onChanged: (v) => c.updateZoom(sel.copyWith(scale: v), record: false),
          fmt: (v) => '${localDecimal(v.toStringAsFixed(1))}×',
        ),
        itemLengthRow(
          context: context,
          c: c,
          lengthMs: sel.endMs - sel.startMs,
          min: 800,
          max: 15000,
          onChanged: (v) => c.updateZoom(
            sel.copyWith(endMs: sel.startMs + v.round()),
            record: false,
          ),
        ),
        editorSlider(
          context: context,
          c: c,
          id: 'zoom_in_ms',
          label: t.zoomIn,
          value: sel.inMs.toDouble(),
          min: 0,
          max: 2000,
          onChanged: (v) =>
              c.updateZoom(sel.copyWith(inMs: v.round()), record: false),
          fmt: editorSecs2,
        ),
        editorSlider(
          context: context,
          c: c,
          id: 'zoom_out_ms',
          label: t.zoomOut,
          value: sel.outMs.toDouble(),
          min: 0,
          max: 2000,
          onChanged: (v) =>
              c.updateZoom(sel.copyWith(outMs: v.round()), record: false),
          fmt: editorSecs2,
        ),
        const SizedBox(height: Space.sm),
        Text(
          t.zoomDragHint,
          style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
      ],
    );
  }
}

// ---- auto direct ------------------------------------------------------------------------------

class _AutoPanel extends StatelessWidget {
  const _AutoPanel({required this.c});
  final EditorController c;

  @override
  Widget build(BuildContext context) {
    final t = AppL10n.of(context);
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final o = c.directorOptions;
    final last = c.lastDirect;
    Widget option(String id, String label, bool value, ValueChanged<bool> on) =>
        Semantics(
          identifier: id,
          child: CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(label, style: tt.bodyMedium),
            value: value,
            onChanged: c.directing ? null : (v) => on(v ?? false),
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          t.autoHint,
          style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
        if (last != null && !c.directing) ...[
          Semantics(
            identifier: 'auto_result',
            liveRegion: true,
            child: Text(
              last.zooms <= 0 && last.idle <= 0 && last.steps <= 0
                  ? t.autoNothing
                  : t.autoDone(last.zooms, last.steps, last.idle),
              style: tt.bodySmall?.copyWith(color: cs.onSurface),
            ),
          ),
        ],
        // Once there are automatic marks, checking them comes first; then building again.
        if (c.reviewMarks.isNotEmpty) ...[
          AutoMarksPanel(c: c),
          if (c.project.markers.isNotEmpty) _MarkerBatch(c: c),
        ],
        const SizedBox(height: Space.sm),
        Semantics(
          identifier: 'auto_run',
          child: FilledButton.icon(
            onPressed: c.directing ? null : c.directAuto,
            icon: c.directing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.auto_awesome),
            label: Text(c.directing ? t.autoRunning : t.autoRun),
          ),
        ),
        const SizedBox(height: Space.sm),
        Semantics(
          identifier: 'auto_touches_run',
          child: OutlinedButton.icon(
            onPressed: c.directing
                ? null
                : () => c.directFromTouches(
                    options: o.copyWith(
                      typingLabel: t.typingLabel,
                      typedLabel: t.typedLabel,
                    ),
                    stepPrefix: t.stepLabelPrefix,
                  ),
            icon: const Icon(Icons.touch_app),
            label: Text(
              c.directing ? t.autoFromTouchesRunning : t.autoFromTouches,
            ),
          ),
        ),
        if (c.lastTouches != null && !c.directing)
          Semantics(
            identifier: 'auto_touches_result',
            liveRegion: true,
            child: Text(
              c.lastTouches!.taps + c.lastTouches!.typing == 0 && c.project.heardMs.isEmpty
                  ? t.autoTouchesNone
                  : '${t.autoTouchesDone(c.lastTouches!.taps, c.lastTouches!.typing)}'
                        '${c.lastTouches!.placed ? '' : ' ${t.autoTouchesNoPlace}'}',
              style: tt.bodySmall?.copyWith(color: cs.onSurface),
            ),
          ),
        // The recording listened for touches but no mark came out of it: say so (never a silent
        // empty draft); the "build from touches" button above is the way to try again.
        if (c.autoPassWithoutMarks != null && !c.directing)
          Semantics(
            identifier: 'auto_pass_empty',
            liveRegion: true,
            child: Text(
              c.autoPassWithoutMarks == 0
                  ? t.autoNoTouchesHeard
                  : t.autoHeardNoMarks(c.autoPassWithoutMarks!),
              style: tt.bodySmall?.copyWith(color: cs.tertiary),
            ),
          ),
        Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: Semantics(
            identifier: 'auto_tuning',
            container: true,
            child: ExpansionTile(
              key: const PageStorageKey('auto_tuning'),
              tilePadding: EdgeInsets.zero,
              childrenPadding: EdgeInsets.zero,
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              title: Text(t.autoTuning, style: tt.titleSmall),
              children: [
        option(
          'auto_zoom',
          t.autoZoomOpt,
          o.zoom,
          (v) => c.setDirectorOptions(o.copyWith(zoom: v)),
        ),
        option(
          'auto_number',
          t.autoNumberOpt,
          o.number,
          (v) => c.setDirectorOptions(o.copyWith(number: v)),
        ),
        option(
          'auto_idle',
          t.autoIdleOpt,
          o.idle,
          (v) => c.setDirectorOptions(o.copyWith(idle: v)),
        ),
        option(
          'auto_step_label',
          t.autoStepLabels,
          o.stepLabel != null,
          (v) => c.setDirectorOptions(
            o.copyWith(stepLabel: v ? t.stepLabelPrefix : null),
          ),
        ),
        editorSlider(
          context: context,
          c: c,
          id: 'auto_pause',
          label: t.pauseTitle,
          value: o.pauseMs.toDouble(),
          min: 0,
          max: 1500,
          onChanged: (v) =>
              c.setDirectorOptions(o.copyWith(pauseMs: v.round())),
          fmt: editorSecs2,
        ),
        editorSlider(
          context: context,
          c: c,
          id: 'auto_pause_zoom',
          label: t.pauseZoomTitle,
          value: o.pauseZoom,
          min: 1,
          max: 1.5,
          onChanged: (v) => c.setDirectorOptions(
            o.copyWith(pauseZoom: v < 1.1 ? 1.0 : v.clamp(1.2, 1.5)),
          ),
          fmt: (v) =>
              v < 1.1 ? '—' : '${localDecimal(v.toStringAsFixed(1))}×',
        ),
        Text(t.inputModeTitle, style: tt.labelLarge),
        Wrap(
          spacing: Space.sm,
          children: [
            for (final (m, label) in [
              (InputMode.merge, t.inputModeMerge),
              (InputMode.perKey, t.inputModePerKey),
              (InputMode.skip, t.inputModeSkip),
            ])
              Semantics(
                identifier: 'auto_input_${m.name}',
                child: ChoiceChip(
                  label: Text(label),
                  selected: o.inputMode == m,
                  onSelected: c.directing
                      ? null
                      : (_) => c.setDirectorOptions(o.copyWith(inputMode: m)),
                ),
              ),
          ],
        ),
        Text(
          t.pauseHint,
          style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
        if (c.project.segments.any((s) => s.isStill))
          TextButton.icon(
            onPressed: c.seekToFirstFreeze,
            icon: const Icon(Icons.play_circle_outline),
            label: Text(t.autoPreviewPause),
          ),
        if (o.zoom) ...[
          Text(t.zoomAutoTuning, style: tt.labelLarge),
          editorSlider(
            context: context,
            c: c,
            id: 'auto_zoom_scale',
            label: t.zoomScale,
            value: o.zoomScale,
            min: 1.2,
            max: 4,
            onChanged: (v) => c.setDirectorOptions(o.copyWith(zoomScale: v)),
            fmt: (v) => '${localDecimal(v.toStringAsFixed(1))}×',
          ),
          editorSlider(
            context: context,
            c: c,
            id: 'auto_zoom_ramp',
            label: t.zoomIn,
            value: o.zoomRampMs.toDouble(),
            min: 100,
            max: 2000,
            onChanged: (v) =>
                c.setDirectorOptions(o.copyWith(zoomRampMs: v.round())),
            fmt: editorSecs2,
          ),
          editorSlider(
            context: context,
            c: c,
            id: 'auto_zoom_hold',
            label: t.zoomHold,
            value: o.zoomHoldMs.toDouble(),
            min: 0,
            max: 5000,
            onChanged: (v) =>
                c.setDirectorOptions(o.copyWith(zoomHoldMs: v.round())),
            fmt: editorSecs,
          ),
          Text(
            t.zoomTimingHint,
            style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
