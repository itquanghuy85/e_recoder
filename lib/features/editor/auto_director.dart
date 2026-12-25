import 'dart:math' as math;
import 'dart:ui' show Color, Offset;

import '../../core/native_recorder.dart' show RecMark;
import '../marker/marker_spec.dart';
import '../marker/marker_timing.dart';
import 'edit_project.dart';
import 'touch_log.dart';

/// What the "direct it for me" pass may do. Every item is optional and the result is an ordinary
/// project, so each change can be edited or undone like anything made by hand.
class DirectorOptions {
  const DirectorOptions({
    this.zoom = true,
    this.number = true,
    this.idle = true,
    this.stepLabel,
    this.zoomScale = AutoDirector.zoomScale,
    this.zoomRampMs = kZoomRampMs,
    this.zoomHoldMs = 0,
    this.pauseMs = 0,
    this.pauseZoom = 1,
    this.inputMode = InputMode.merge,
    this.typingLabel = 'Typing…',
    this.typedLabel = 'Typed',
    this.markerType,
    this.markerColor = const Color(0xFFFF3B30),
    this.markerThickness = 5,
    this.markerHoldMs = 1500,
    this.markerScale = 1,
    this.guessUnknown = true,
  });

  /// Put a mark at a guessed spot for a touch whose place was not seen (false: leave it unmarked).
  final bool guessUnknown;

  /// Size of each automatic mark (1 = normal).
  final double markerScale;

  /// The mark drawn at each touch of a known place. Null keeps the old rule: a step number when
  /// [number] is on, a ripple when it is off.
  final MarkerType? markerType;
  final Color markerColor;
  final double markerThickness;
  final int markerHoldMs;

  /// Zoom smoothly into the area of each marker.
  final bool zoom;

  /// Renumber step markers 1, 2, 3 in time order.
  final bool number;

  /// Speed up stretches where the screen does not change.
  final bool idle;

  /// When set (for example "Bước "), every step marker also gets a caption "Bước 1", "Bước 2" ...
  final String? stepLabel;

  /// How far automatic zooms go in (a wide spread of markers still gets a gentler zoom).
  final double zoomScale;

  /// Time to zoom in and to come back (shorter = snappier).
  final int zoomRampMs;

  /// Extra time the zoom stays after the marker has faded.
  final int zoomHoldMs;

  /// Freeze the picture for this long at each meaningful touch (0 = never, at most 1.5 s).
  final int pauseMs;

  /// 1 = marks only; 1.2 to 1.5 also eases in a little when the position of the touch is known.
  final double pauseZoom;

  /// What happens to typing bursts.
  final InputMode inputMode;

  /// Captions for a typing step: while keys are pressed, and after they are done.
  final String typingLabel;
  final String typedLabel;

  static const none = DirectorOptions(zoom: false, number: false, idle: false);

  DirectorOptions copyWith({
    bool? zoom,
    bool? number,
    bool? idle,
    Object? stepLabel = _keep,
    double? zoomScale,
    int? zoomRampMs,
    int? zoomHoldMs,
    int? pauseMs,
    double? pauseZoom,
    InputMode? inputMode,
    String? typingLabel,
    String? typedLabel,
    MarkerType? markerType,
    Color? markerColor,
    double? markerThickness,
    int? markerHoldMs,
    double? markerScale,
    bool? guessUnknown,
  }) => DirectorOptions(
    guessUnknown: guessUnknown ?? this.guessUnknown,
    markerScale: markerScale ?? this.markerScale,
    markerType: markerType ?? this.markerType,
    markerColor: markerColor ?? this.markerColor,
    markerThickness: markerThickness ?? this.markerThickness,
    markerHoldMs: markerHoldMs ?? this.markerHoldMs,
    zoom: zoom ?? this.zoom,
    number: number ?? this.number,
    idle: idle ?? this.idle,
    stepLabel: identical(stepLabel, _keep)
        ? this.stepLabel
        : stepLabel as String?,
    zoomScale: zoomScale ?? this.zoomScale,
    zoomRampMs: zoomRampMs ?? this.zoomRampMs,
    zoomHoldMs: zoomHoldMs ?? this.zoomHoldMs,
    pauseMs: pauseMs ?? this.pauseMs,
    pauseZoom: pauseZoom ?? this.pauseZoom,
    inputMode: inputMode ?? this.inputMode,
    typingLabel: typingLabel ?? this.typingLabel,
    typedLabel: typedLabel ?? this.typedLabel,
  );

  static const Object _keep = Object();
}

typedef TimeRange = ({int startMs, int endMs});

/// What goes away with an automatic mark, to be put back with it (see [AutoDirector.withoutMark]).
typedef MarkExtras = ({
  MarkerItem mark,
  int pauseMs,
  List<ZoomItem> zooms,
  List<TextItem> texts,
});

/// Pure functions that turn what was recorded (markers placed in clean mode, a list of idle
/// stretches) into edits. No platform calls: everything here is unit tested.
abstract final class AutoDirector {
  static const zoomScale = 1.7;
  static const zoomLeadMs = 200;
  static const zoomMergeGapMs = 700;

  /// Touches this close (fractions of the frame) are one spot: their zooms are one.
  static const zoomSameSpot = 0.06;
  static const zoomMinMs = 800;
  static const idleSpeed = 4.0;
  static const idleMinMs = 1800;
  static const idleEdgeMs = 350;

  /// A project that already carries the markers captured while recording. A mark's time is when the
  /// cue ring starts, which is exactly what [MarkerItem.cueStartMs] means.
  static EditProject draft(EditProject base, List<RecMark> marks) {
    final items = <MarkerItem>[];
    for (var i = 0; i < marks.length; i++) {
      final m = marks[i];
      final cue = m.tMs.clamp(0, math.max(0, base.durationMs - 300)).toInt();
      items.add(
        MarkerItem(
          id: 'mk_${i}_${m.tMs}',
          spec: m.spec,
          cueStartMs: cue,
          holdMs: m.holdMs,
        ),
      );
    }
    return base.copyWith(markers: items);
  }

  /// The one entry point used after recording and by the editor's "Direct it" button.
  static EditProject direct(
    EditProject p,
    DirectorOptions o, {
    List<TimeRange> idleRanges = const [],
  }) {
    var out = p;
    if (o.number) out = renumber(out);
    if (o.stepLabel != null) out = labelSteps(out, o.stepLabel!);
    if (o.zoom) out = autoZoom(out, o);
    if (o.idle && idleRanges.isNotEmpty) out = speedUpIdle(out, idleRanges);
    if (o.pauseMs > 0) out = pauseAtMarkers(out, o.pauseMs);
    return out;
  }

  /// Freezes the picture at the moment of each marker's press. Marks closer than [mergeMs] share one freeze.
  static EditProject pauseAtMarkers(
    EditProject p,
    int ms, {
    int mergeMs = 1500,
  }) {
    final takes = [for (final m in p.markers) m.takeMs]..sort();
    final picked = <int>[];
    for (final t in takes) {
      if (picked.isNotEmpty && t - picked.last < mergeMs) continue;
      picked.add(t);
    }
    var out = p;
    // Latest first, so an earlier freeze never moves where a later one goes.
    for (final t in picked.reversed) {
      out = freezeAt(out, t, ms);
    }
    return out;
  }

  /// A still of source time [t] lasting [ms], put at the cut. A cut too close to a segment's edge uses
  /// that edge. Overlays that span [t] stretch over the still, since they follow source time.
  static EditProject freezeAt(
    EditProject p,
    int t,
    int ms, {
    int maxMs = 1500,
  }) {
    final len = ms.clamp(0, maxMs);
    if (len < EditProject.minSegmentMs) return p;
    // Built before: the still there gets this length. Another one beside it made the video longer each time.
    final had = _stillAt(p, t);
    if (had >= 0) return p.setFreezeMs(had, len);
    final q = p.splitAt(t);
    for (var i = 0; i < q.segments.length; i++) {
      final s = q.segments[i];
      if (s.isStill || s.blank || s.reverse) continue;
      if (s.endMs == t) return q.insertFreezeAt(i + 1, t, ms: len);
      if (s.startMs == t) return q.insertFreezeAt(i, t, ms: len);
    }
    final i = q.segmentAtSource(t);
    if (i < 0) return q;
    final s = q.segments[i];
    if (s.reverse || s.blank) return q;
    return t - s.startMs <= s.endMs - t
        ? q.insertFreezeAt(i, t, ms: len)
        : q.insertFreezeAt(i + 1, t, ms: len);
  }

  static int _stillAt(EditProject p, int t) =>
      p.segments.indexWhere((s) => s.isStill && !s.blank && s.startMs == t);

  /// Whether the still at source time [t] serves mark [id] alone. A still is made at the first mark of a
  /// group: a later one close by without its own shares it.
  static bool _ownsStill(EditProject p, String id, int t) {
    final own = {
      for (final s in p.segments)
        if (s.isStill && !s.blank && s.startMs != t) s.startMs,
    };
    return !p.markers.any(
      (m) =>
          m.id != id &&
          m.takeMs >= t &&
          m.takeMs - t < 1500 &&
          !own.contains(m.takeMs),
    );
  }

  /// The automatic zooms that show the press at [t] of mark [id] and no other mark's.
  static List<ZoomItem> _ownZooms(EditProject p, String id, int t) => [
    for (final z in p.zooms)
      if ((z.id.startsWith('zm_') || z.id.startsWith('zt_')) &&
          z.startMs <= t &&
          z.endMs >= t &&
          !p.markers.any(
            (m) => m.id != id && m.takeMs >= z.startMs && m.takeMs <= z.endMs,
          ))
        z,
  ];

  /// Takes an automatic mark out together with what was made for it alone: the pause, the zoom and the step
  /// caption. They stayed, and the video stopped and zoomed at nothing. [extras] puts them back.
  static (EditProject, MarkExtras) withoutMark(EditProject p, MarkerItem m) {
    final still = _stillAt(p, m.takeMs);
    final pause = m.isAuto && still >= 0 && _ownsStill(p, m.id, m.takeMs)
        ? p.segments[still].freezeMs
        : 0;
    final zooms = m.isAuto ? _ownZooms(p, m.id, m.takeMs) : <ZoomItem>[];
    final texts = [
      for (final t in p.texts)
        if (t.id == 'step_${m.id}') t,
    ];
    var out = p.removeOverlay(m.id);
    if (pause > 0) {
      out = out.copyWith(segments: [...out.segments]..removeAt(still));
    }
    for (final id in [...zooms.map((z) => z.id), ...texts.map((t) => t.id)]) {
      out = out.removeOverlay(id);
    }
    return (out, (mark: m, pauseMs: pause, zooms: zooms, texts: texts));
  }

  /// Undoes [withoutMark], as far as nothing new took the place.
  static EditProject withMark(EditProject p, MarkExtras e) {
    var out = p.upsertMarker(e.mark);
    if (e.pauseMs > 0 && _stillAt(out, e.mark.takeMs) < 0) {
      out = freezeAt(out, e.mark.takeMs, e.pauseMs, maxMs: 30000);
    }
    for (final z in e.zooms) {
      if (_zoomFits(out, z)) out = out.upsertZoom(z);
    }
    for (final t in e.texts) {
      out = out.upsertText(t);
    }
    return out;
  }

  static bool _zoomFits(EditProject p, ZoomItem z) =>
      z.startMs >= 0 &&
      z.endMs <= p.durationMs &&
      !p.zooms.any(
        (o) =>
            o.id != z.id &&
            z.startMs < o.endMs + 100 &&
            z.endMs > o.startMs - 100,
      );

  /// What was made for mark [id] alone goes with it from [from] to [to]: pause, zoom, step caption.
  static EditProject moveMarkParts(EditProject p, String id, int from, int to) {
    if (from == to) return p;
    var out = moveFreeze(p, id, from, to);
    final by = to - from;
    if (p.markers.any((m) => m.id == id && m.isAuto)) {
      for (final z in _ownZooms(p, id, from)) {
        final moved = z.copyWith(startMs: z.startMs + by, endMs: z.endMs + by);
        if (_zoomFits(out, moved)) out = out.upsertZoom(moved);
      }
    }
    for (final t in p.texts) {
      if (t.id != 'step_$id') continue;
      final start = t.startMs + by;
      final end = t.endMs + by;
      if (start >= 0 && end <= p.durationMs) {
        out = out.upsertText(t.copyWith(startMs: start, endMs: end));
      }
    }
    return out;
  }

  /// A zoom on what mark [m] points at, for as long as it shows. Null when a zoom is there already.
  static ZoomItem? zoomOnMark(EditProject p, MarkerItem m, DirectorOptions o) {
    final at = anchorOf(m.spec);
    final z = ZoomItem(
      id: 'zm_u_${m.id}_${m.takeMs}',
      fx: at.dx,
      fy: at.dy,
      scale: o.zoomScale,
      startMs: math.max(0, m.cueStartMs - zoomLeadMs),
      endMs: math.min(p.durationMs, m.endMs + o.zoomHoldMs),
      inMs: o.zoomRampMs,
      outMs: o.zoomRampMs,
    );
    if (z.endMs - z.startMs < zoomMinMs || p.zooms.any((o) => o.id == z.id)) {
      return null;
    }
    if (_zoomFits(p, z)) return z;
    // A neighbour is close: only while the mark itself shows.
    final tight = z.copyWith(
      startMs: m.cueStartMs,
      endMs: math.min(p.durationMs, m.endMs),
    );
    return tight.endMs - tight.startMs >= zoomMinMs && _zoomFits(p, tight)
        ? tight
        : null;
  }

  /// The still made for mark [id], pressed at [from], goes with it to [to]; without it the picture would stop
  /// at one moment and the mark show at another. A still shared with another mark stays where it is.
  static EditProject moveFreeze(EditProject p, String id, int from, int to) {
    final i = _stillAt(p, from);
    if (i < 0 || from == to || !_ownsStill(p, id, from)) return p;
    final still = p.segments[i];
    final before = i > 0 ? p.segments[i - 1] : null;
    final after = i + 1 < p.segments.length ? p.segments[i + 1] : null;
    bool plain(Segment? s) =>
        s != null && !s.isStill && !s.blank && !s.reverse && !s.isRamp;
    if (plain(before) &&
        plain(after) &&
        before!.endMs == from &&
        after!.startMs == from &&
        before.speed == after.speed &&
        to - before.startMs >= EditProject.minSegmentMs &&
        after.endMs - to >= EditProject.minSegmentMs) {
      return p.copyWith(
        segments: [...p.segments]
          ..[i - 1] = before.copyWith(endMs: to)
          ..[i] = still.copyWith(startMs: to, endMs: to + 1)
          ..[i + 1] = after.copyWith(startMs: to),
      );
    }
    // Further than the cuts beside it: taken out and put in again at the new place.
    if (still.transition != null || after?.transition != null) return p;
    final out = freezeAt(
      p.copyWith(segments: [...p.segments]..removeAt(i)),
      to,
      still.freezeMs,
      maxMs: 30000,
    );
    // Nothing to stop at there (cut out, or played backwards): better the old pause than none.
    return _stillAt(out, to) < 0 ? p : out;
  }

  /// A mark of [type] for a tap at (x, y). Shapes that need a size (circle, box) get one around the
  /// tap that is square on screen; the arrow points at it from the lower right; the pen underlines it.
  static MarkerSpec tapSpec(
    MarkerType type,
    double x,
    double y,
    int step, {
    required int frameW,
    required int frameH,
    Color color = const Color(0xFFFF3B30),
    double thickness = 5,
  }) {
    final ar = frameH > 0
        ? frameW / frameH
        : 0.45; // width per height, to keep shapes round
    double cx(double v) => v.clamp(0.0, 1.0);
    switch (type) {
      case MarkerType.circle:
      case MarkerType.rect:
        final hw = type == MarkerType.circle ? 0.09 : 0.16;
        // half height in fractions of the height, from a half height of hw (circle) or 0.06 (box) of the width
        final h =
            (type == MarkerType.circle ? hw : 0.06) / (ar == 0 ? 1 : 1 / ar);
        return MarkerSpec(
          type: type,
          color: color,
          thickness: thickness,
          x0: cx(x - hw),
          y0: cx(y - h),
          x1: cx(x + hw),
          y1: cx(y + h),
          number: step,
        );
      case MarkerType.arrow:
        return MarkerSpec(
          type: type,
          color: color,
          thickness: thickness,
          x0: cx(x + 0.22),
          y0: cx(y + 0.22 * ar * 2),
          x1: x,
          y1: y,
          number: step,
        );
      case MarkerType.pen:
        return MarkerSpec(
          type: type,
          color: color,
          thickness: thickness,
          x0: x,
          y0: y,
          points: [
            cx(x - 0.12),
            cx(y + 0.03),
            cx(x - 0.06),
            cx(y + 0.04),
            cx(x),
            cx(y + 0.03),
            cx(x + 0.06),
            cx(y + 0.04),
            cx(x + 0.12),
            cx(y + 0.03),
          ],
          number: step,
        );
      default:
        return MarkerSpec(
          type: type,
          color: color,
          thickness: thickness,
          x0: x,
          y0: y,
          x1: x,
          y1: y,
          number: step,
        );
    }
  }

  /// A project drawn from the touches found in a recording: a mark and (if wanted) a freeze at each
  /// meaningful touch, and one "typing" step for each typing burst instead of a mark per key. A touch
  /// whose place could not be found still gets a mark at the nearest known spot (or the middle of the
  /// frame), because a heard tap must never silently disappear from the edit.
  static EditProject fromTouches(
    EditProject base,
    List<TouchEvent> events,
    DirectorOptions o, {
    String stepPrefix = 'Step ',
  }) {
    var out = base;
    final dur = base.durationMs;
    final freezes = <FreezeAt>[];
    final sorted = [...events]..sort((a, b) => a.tMs.compareTo(b.tMs));

    bool keyAsTap(TouchEvent e) =>
        e.kind == TouchKind.input &&
        o.inputMode == InputMode.perKey &&
        e.count <= 4;

    // With [DirectorOptions.guessUnknown] off, a touch whose place could not be seen gets no mark: a
    // mark at a guessed spot shows the viewer the wrong place, which is worse than none.
    final taps = [
      for (final e in sorted)
        if (e.kind == TouchKind.tap) e else if (keyAsTap(e)) _asTap(e),
    ].where((e) => o.guessUnknown || e.hasPosition).toList();
    final at = markTimes(taps);
    var step = 0;
    for (var i = 0; i < taps.length; i++) {
      final e = taps[i];
      step++;
      // Where the finger was is often hidden from an overlay window. Fall back to the last place
      // seen shortly before, and to the middle of the frame: the step stays countable either way.
      final fallback = _nearestPlace(taps, i);
      final x = (e.x ?? fallback.dx).clamp(0.0, 1.0);
      final y = (e.y ?? fallback.dy).clamp(0.0, 1.0);
      final cue = (at[i] - MarkerTiming.cueMs)
          .clamp(0, math.max(0, dur - 300))
          .toInt();
      out = out.upsertMarker(
        MarkerItem(
          id: 'tp_${i}_${e.tMs}',
          cueStartMs: cue,
          holdMs: tapHoldMs(taps, at, i, cue + MarkerTiming.cueMs, o.markerHoldMs, all: sorted),
          cueHideMs: cueHideMs(sorted, e, cue),
          source: MarkerItem.autoSource,
          // A guessed place is marked as such, so the review panel can offer to look again.
          estimated: !e.hasPosition,
          touchMs: e.tMs,
          spec: tapSpec(
            _tapKind(o),
            x,
            y,
            step,
            frameW: base.frameW,
            frameH: base.frameH,
            color: o.markerColor,
            thickness: o.markerThickness,
          ).copyWith(scale: o.markerScale),
        ),
      );
    }
    // The picture is frozen where the mark is taken (see [markTimes]).
    freezes.addAll(
      TouchPlan.freezes([
        for (var i = 0; i < taps.length; i++) _movedTo(taps[i], at[i]),
      ], o.pauseMs),
    );

    if (o.inputMode != InputMode.skip) {
      final groups = <int, List<TouchEvent>>{};
      for (final e in sorted) {
        if (e.kind != TouchKind.input || keyAsTap(e)) continue;
        groups.putIfAbsent(e.group, () => []).add(e);
      }
      var gi = 0;
      for (final keys in groups.values) {
        gi++;
        final start = keys.first.tMs;
        final end = keys.last.endMs ?? keys.last.tMs;
        final typing = keys.any((k) => k.sensitive)
            ? o.typedLabel
            : o.typingLabel;
        out = out.upsertText(
          _caption('typ_$gi', typing, start - 400, end, dur),
        );
        out = out.upsertText(
          _caption('typd_$gi', o.typedLabel, end, end + 1500, dur),
        );
        // The field is the last tap before the first key, when its place is known.
        final field = sorted
            .where((e) => e.kind == TouchKind.tap && e.tMs < start)
            .lastOrNull;
        if (o.pauseZoom > 1 &&
            field != null &&
            field.hasPosition &&
            start - field.tMs < 5000) {
          final zs = math.max(0, start - 500);
          final ze = math.min(dur, end + 500);
          if (ze - zs >= 800 &&
              !out.zooms.any(
                (z) => zs < z.endMs + 100 && ze > z.startMs - 100,
              )) {
            out = out.upsertZoom(
              ZoomItem(
                id: 'zi_$gi',
                fx: field.x!,
                fy: field.y!,
                scale: o.pauseZoom.clamp(1.2, 1.5),
                startMs: zs,
                endMs: ze,
                inMs: o.zoomRampMs,
                outMs: o.zoomRampMs,
              ),
            );
          }
        }
        if (o.pauseMs > 0) {
          freezes.add((tMs: start, ms: 500));
          freezes.add((tMs: end, ms: 500));
        }
      }
    }

    if (o.pauseZoom > 1) {
      for (final e in taps) {
        if (!e.hasPosition) continue;
        final zs = math.max(0, e.tMs - zoomLeadMs);
        final ze = math.min(dur, e.tMs + 1200);
        if (ze - zs < 800) continue;
        if (out.zooms.any((z) => zs < z.endMs + 100 && ze > z.startMs - 100)) {
          continue;
        }
        out = out.upsertZoom(
          ZoomItem(
            id: 'zt_${e.tMs}',
            fx: e.x!,
            fy: e.y!,
            scale: o.pauseZoom.clamp(1.2, 1.5),
            startMs: zs,
            endMs: ze,
            inMs: o.zoomRampMs,
            outMs: o.zoomRampMs,
          ),
        );
      }
    }

    freezes.sort((a, b) => b.tMs.compareTo(a.tMs));
    for (final f in freezes) {
      out = freezeAt(out, f.tMs, f.ms);
    }
    return out;
  }

  static TouchEvent _asTap(TouchEvent e) => TouchEvent(
    tMs: e.tMs,
    kind: TouchKind.tap,
    x: e.x,
    y: e.y,
    endMs: e.endMs,
    app: e.app,
    changeMs: e.changeMs,
  );

  /// The place to use for a tap whose own place is hidden: the last one seen within a few seconds,
  /// else the middle of the frame. Keeps every heard tap countable.
  static Offset _nearestPlace(List<TouchEvent> taps, int i) {
    for (var j = i - 1; j >= 0; j--) {
      final t = taps[j];
      if (!t.hasPosition) continue;
      if (taps[i].tMs - t.tMs > 4000) break;
      return Offset(t.x!, t.y!);
    }
    return const Offset(0.5, 0.5);
  }

  /// The mark put at each tap. Step numbers only appear when steps are numbered: without it a "number"
  /// mark (the default kind) is drawn as the plain ripple instead.
  static MarkerType _tapKind(DirectorOptions o) {
    final k =
        o.markerType ?? (o.number ? MarkerType.number : MarkerType.ripple);
    return k == MarkerType.number && !o.number ? MarkerType.ripple : k;
  }

  /// A mark starts fading this long before the screen changes, so it is gone before the new screen
  /// shows: the fade itself plus the step the change is looked for with (it can be found that late).
  static const screenLeadMs = MarkerTiming.fadeMs + 150;

  /// A tap that changes the screen almost at once cannot show its mark and let it fade (0.3 s) before the
  /// new screen if the mark is taken at the touch. So that mark is taken a little earlier (at most
  /// [maxEarlyMs]): the viewer sees the mark press, it fades, and then the screen changes. Taps keep
  /// their order, and a tap with no change found is taken at the touch.
  static List<int> markTimes(List<TouchEvent> taps) {
    final out = <int>[];
    for (final e in taps) {
      var t = e.tMs;
      final change = e.changeMs;
      if (change != null) {
        t = math.max(e.tMs - maxEarlyMs, math.min(t, change - screenLeadMs));
      }
      if (out.isNotEmpty) t = math.max(t, out.last + 1);
      out.add(math.max(0, t));
    }
    return out;
  }

  static const maxEarlyMs = 450;

  static TouchEvent _movedTo(TouchEvent e, int t) => TouchEvent(
    tMs: t,
    kind: e.kind,
    x: e.x,
    y: e.y,
    endMs: e.endMs,
    app: e.app,
    pauseMs: e.pauseMs,
    changeMs: e.changeMs,
  );

  /// How much of the cue of touch [e] is left out because the page opened by a touch before it is still
  /// coming in.
  static int cueHideMs(List<TouchEvent> all, TouchEvent e, int cueStart) {
    final change = all
        .where((x) => x.tMs < e.tMs && x.changeMs != null)
        .lastOrNull
        ?.changeMs;
    // The press itself always shows.
    return change == null || change >= e.tMs
        ? 0
        : (change + settleMs - cueStart).clamp(0, MarkerTiming.cueMs);
  }

  /// A new page slides in for about this long after it is first seen.
  static const settleMs = 250;

  /// How long the mark of `taps[i]` stays after its take ([takeMs]): [holdMs], but never past the
  /// moment the screen changed after the tap (it would sit on the new screen) and never into the next
  /// mark, so only one mark is on the screen at a time. 0 means it fades right after the press.
  static int tapHoldMs(
    List<TouchEvent> taps,
    List<int> at,
    int i,
    int takeMs,
    int holdMs, {
    List<TouchEvent> all = const [],
  }) {
    var fadeAt = takeMs + holdMs;
    final change = taps[i].changeMs;
    if (change != null) fadeAt = math.min(fadeAt, change - screenLeadMs);
    if (i + 1 < taps.length) {
      final nextCue = math.max(0, at[i + 1] - MarkerTiming.cueMs);
      fadeAt = math.min(fadeAt, nextCue - MarkerTiming.fadeMs);
    }
    // The next touch may have no mark (its place was not seen, or it is a swipe). The old mark must be gone by
    // then all the same: left on, it says "pressed here" while the finger presses somewhere else.
    final next = all
        .where((e) => e.tMs > taps[i].tMs && e.kind != TouchKind.noise)
        .firstOrNull;
    if (next != null) {
      fadeAt = math.min(fadeAt, next.tMs - MarkerTiming.fadeMs);
    }
    return math.max(0, fadeAt - takeMs);
  }

  static TextItem _caption(String id, String text, int from, int to, int dur) {
    final start = from.clamp(0, math.max(0, dur - 300)).toInt();
    final end = to.clamp(start + 300, math.max(start + 300, dur)).toInt();
    return TextItem(
      id: id,
      text: text,
      x: 0.5,
      y: 0.1,
      sizeU: 20,
      startMs: start,
      endMs: end,
      box: const Color(0xB3000000),
      outline: false,
      motion: const ItemMotion(enter: EnterExit.pop),
    );
  }

  /// A caption (the prefix, then N) over each step marker while it is shown. Ids are derived from the marker, so
  /// running this again replaces the captions instead of piling up new ones.
  static EditProject labelSteps(EditProject p, String prefix) {
    var out = p;
    for (final m in p.markers.where((m) => m.spec.type == MarkerType.number)) {
      final id = 'step_${m.id}';
      final existing = out.texts.where((t) => t.id == id).firstOrNull;
      final start = math.max(0, m.takeMs - 100);
      final end = math.min(p.durationMs, m.endMs);
      if (end - start < 300) continue;
      out = out.upsertText(
        (existing ??
                TextItem(
                  id: id,
                  x: 0.5,
                  y: 0.1,
                  sizeU: 20,
                  startMs: start,
                  endMs: end,
                  box: const Color(0xB3000000),
                  outline: false,
                  motion: const ItemMotion(enter: EnterExit.pop),
                ))
            .copyWith(
              text: '$prefix${m.spec.number}',
              startMs: start,
              endMs: end,
            ),
      );
    }
    return out;
  }

  /// Changes the look of marks in one go: another kind (an arrow becomes a tap mark, a number, ...),
  /// colour and/or thickness. [ids] limits it to those marks, null means every mark. A mark that changes
  /// kind is redrawn around the spot it pointed at, and step numbers are renumbered when numbers are
  /// involved. Timing, text and zoom stay as they were.
  static EditProject restyleMarkers(
    EditProject p, {
    MarkerType? type,
    Color? color,
    double? thickness,
    Set<String>? ids,
  }) {
    if (type == null && color == null && thickness == null) return p;
    MarkerSpec restyle(MarkerSpec s) {
      if (type != null && type != s.type) {
        final at = anchorOf(s);
        return tapSpec(
          type,
          at.dx,
          at.dy,
          s.number,
          frameW: p.frameW,
          frameH: p.frameH,
          color: color ?? s.color,
          thickness: thickness ?? s.thickness,
        ).copyWith(opacity: s.opacity, scale: s.scale);
      }
      return s.copyWith(color: color, thickness: thickness);
    }

    final out = p.copyWith(
      markers: [
        for (final m in p.markers)
          ids != null && !ids.contains(m.id)
              ? m
              : m.copyWith(spec: restyle(m.spec)),
      ],
    );
    return type == MarkerType.number
        ? _captionsFollow(p, renumber(out))
        : out;
  }

  /// Step markers get 1, 2, 3 ... in the order they appear.
  static EditProject renumber(EditProject p) {
    final steps =
        p.markers.where((m) => m.spec.type == MarkerType.number).toList()
          // As the viewer meets them: clips can be in another order than they were recorded.
          ..sort((a, b) {
            final d = p.sourceToOut(a.takeMs).compareTo(p.sourceToOut(b.takeMs));
            return d != 0 ? d : a.cueStartMs.compareTo(b.cueStartMs);
          });
    if (steps.isEmpty) return p;
    final byId = <String, int>{
      for (var i = 0; i < steps.length; i++) steps[i].id: i + 1,
    };
    return p.copyWith(
      markers: [
        for (final m in p.markers)
          byId.containsKey(m.id)
              ? m.copyWith(spec: m.spec.copyWith(number: byId[m.id]))
              : m,
      ],
    );
  }

  /// What the captions of [labelSteps] start with, in every language of the app: one made before the language
  /// was changed is still recognised.
  static const stepPrefixes = ['Bước ', 'Step '];

  /// [renumber] plus the captions made by [labelSteps], which follow their marks; one whose mark is gone, or
  /// is no longer a step, goes too. Words the person changed are left alone.
  /// Returns [p] itself when the numbers are already right.
  static EditProject renumberSteps(EditProject p) {
    final next = renumber(p);
    final same = {for (final m in p.markers) m.id: m.spec.number};
    if (next.markers.every((m) => same[m.id] == m.spec.number)) return p;
    return _captionsFollow(p, next, dropOrphans: true);
  }

  static Map<String, int> _stepNumbers(EditProject p) => {
    for (final m in p.markers)
      if (m.spec.type == MarkerType.number) m.id: m.spec.number,
  };

  /// [after] with the captions of steps showing the numbers its marks have now ([before]: the numbers the
  /// captions were made for).
  static EditProject _captionsFollow(
    EditProject before,
    EditProject after, {
    bool dropOrphans = false,
  }) {
    final was = _stepNumbers(before);
    final now = _stepNumbers(after);
    return after.copyWith(
      texts: [
        for (final t in after.texts)
          ?_follow(t, was, now, dropOrphans: dropOrphans),
      ],
    );
  }

  static TextItem? _follow(
    TextItem t,
    Map<String, int> was,
    Map<String, int> now, {
    required bool dropOrphans,
  }) {
    if (!t.id.startsWith('step_')) return t;
    final id = t.id.substring(5);
    final prefix = stepPrefixes.where((x) => t.text.startsWith(x)).firstOrNull;
    if (prefix == null) return t;
    final shown = int.tryParse(t.text.substring(prefix.length));
    // Typed by the person: not a number, or not the one its mark had.
    if (shown == null || (was[id] ?? shown) != shown) return t;
    final n = now[id];
    if (n == null) return dropOrphans ? null : t;
    return n == shown ? t : t.copyWith(text: '$prefix$n');
  }

  /// Where the viewer should look for a marker: same rule as the native renderer's anchor.
  static Offset anchorOf(MarkerSpec s) {
    switch (s.type) {
      case MarkerType.arrow:
        return Offset(s.x1, s.y1);
      case MarkerType.circle:
      case MarkerType.rect:
        return Offset((s.x0 + s.x1) / 2, (s.y0 + s.y1) / 2);
      case MarkerType.pen:
        if (s.points.length < 2) return Offset(s.x0, s.y0);
        var l = s.points[0], r = s.points[0], t = s.points[1], b = s.points[1];
        for (var i = 0; i + 1 < s.points.length; i += 2) {
          l = math.min(l, s.points[i]);
          r = math.max(r, s.points[i]);
          t = math.min(t, s.points[i + 1]);
          b = math.max(b, s.points[i + 1]);
        }
        return Offset((l + r) / 2, (t + b) / 2);
      default:
        return Offset(s.x0, s.y0);
    }
  }

  /// One eased zoom per marker, merged when markers follow each other closely. Existing zoom clips
  /// are kept; a new window that would overlap one of them is dropped (clips must not overlap).
  static EditProject autoZoom(
    EditProject p, [
    DirectorOptions o = const DirectorOptions(),
  ]) {
    final marks = [...p.markers]
      ..sort((a, b) => a.cueStartMs.compareTo(b.cueStartMs));
    // One zoom per touch, centred on that touch. Touches at the same spot share one zoom; a touch
    // elsewhere ends the zoom before it (it zooms out) when it comes before that one is over, and a zoom
    // cut too short to be seen is dropped, so a quick run of touches is zoomed at its last one.
    final windows = <_Win>[];
    for (final m in marks) {
      final start = m.cueHideMs > 0
          ? m.cueStartMs + m.cueHideMs
          : math.max(0, m.cueStartMs - zoomLeadMs);
      final end = math.min(p.durationMs, m.endMs + o.zoomHoldMs);
      if (end - start < zoomMinMs) continue;
      final a = anchorOf(m.spec);
      final last = windows.isEmpty ? null : windows.last;
      if (last != null) {
        final near = (last.focus - a).distance <= zoomSameSpot;
        if (near && start - last.end < zoomMergeGapMs) {
          last.end = math.max(last.end, end);
          continue;
        }
        if (start < last.end + 100) {
          last.end = start - 100;
          if (last.end - last.start < zoomMinMs) windows.removeLast();
        }
      }
      windows.add(_Win(start, end, a));
    }
    var out = p;
    var n = 0;
    for (final w in windows) {
      final overlaps = out.zooms.any(
        (z) => w.start < z.endMs + 100 && w.end > z.startMs - 100,
      );
      if (overlaps) continue;
      out = out.upsertZoom(
        ZoomItem(
          id: 'zm_${n++}_${w.start}',
          fx: w.focus.dx,
          fy: w.focus.dy,
          scale: o.zoomScale,
          startMs: w.start,
          endMs: w.end,
          inMs: o.zoomRampMs,
          outMs: o.zoomRampMs,
        ),
      );
    }
    return out;
  }

  /// Source-time ranges to speed up: each idle range, trimmed at both ends, minus the time a marker
  /// or caption is on screen (the viewer must see those at normal speed).
  static List<TimeRange> idleToSpeedUp(EditProject p, List<TimeRange> idle) {
    final busy = <TimeRange>[
      for (final m in p.markers) (startMs: m.cueStartMs, endMs: m.endMs),
      for (final t in p.texts) (startMs: t.startMs, endMs: t.endMs),
    ];
    final out = <TimeRange>[];
    for (final r in idle) {
      var pieces = <TimeRange>[
        (startMs: r.startMs + idleEdgeMs, endMs: r.endMs - idleEdgeMs),
      ];
      for (final b in busy) {
        final next = <TimeRange>[];
        for (final q in pieces) {
          if (b.endMs <= q.startMs || b.startMs >= q.endMs) {
            next.add(q);
            continue;
          }
          if (b.startMs > q.startMs) {
            next.add((startMs: q.startMs, endMs: b.startMs));
          }
          if (b.endMs < q.endMs) next.add((startMs: b.endMs, endMs: q.endMs));
        }
        pieces = next;
      }
      for (final q in pieces) {
        if (q.endMs - q.startMs >= idleMinMs) out.add(q);
      }
    }
    return out;
  }

  /// Splits at each range edge and plays the inside at [idleSpeed].
  static EditProject speedUpIdle(EditProject p, List<TimeRange> idle) {
    var out = p;
    for (final r in idleToSpeedUp(p, idle)) {
      out = out.splitAt(r.startMs).splitAt(r.endMs);
      for (var i = 0; i < out.segments.length; i++) {
        final s = out.segments[i];
        if (s.startMs >= r.startMs && s.endMs <= r.endMs && s.speed == 1) {
          out = out.setSpeed(i, idleSpeed);
        }
      }
    }
    return out;
  }

  /// Cuts the given source ranges out of the video (ripple), keeping [padMs] at each end so a word
  /// or a gesture that starts right where the silence ends is not clipped. Pure, so it is unit tested;
  /// the caller checks the result is still a usable video.
  static EditProject cutRanges(
    EditProject p,
    List<TimeRange> ranges, {
    int padMs = 200,
  }) {
    var out = p;
    final sorted = [...ranges]..sort((a, b) => a.startMs.compareTo(b.startMs));
    for (final r in sorted) {
      final start = r.startMs + padMs;
      final end = r.endMs - padMs;
      if (end - start < EditProject.minSegmentMs) continue;
      out = out.splitAt(start).splitAt(end);
      final gone = <int>{};
      for (var i = 0; i < out.segments.length; i++) {
        final s = out.segments[i];
        if (s.isStill || s.blank) continue;
        if (s.startMs >= start && s.endMs <= end) gone.add(i);
      }
      out = out.deleteSegments(gone);
    }
    return out;
  }
}

/// One zoom window: when, and the touch it is centred on.
class _Win {
  _Win(this.start, this.end, this.focus);
  final int start;
  int end;
  final Offset focus;
}
