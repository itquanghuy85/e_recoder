import 'dart:math' as math;

/// What a touch turned out to be once the whole recording is looked at.
/// [tap]: a press that means something (button, menu, switch). [input]: one key of a typing burst.
/// [swipe]: a scroll or drag. [noise]: a stray or repeated touch that is not worth a mark.
enum TouchKind {
  tap,
  input,
  swipe,
  noise;

  String get wire => name;
  static TouchKind of(String? s) =>
      TouchKind.values.firstWhere((k) => k.name == s, orElse: () => tap);
}

/// What the director does with typing.
enum InputMode {
  /// A burst of keys becomes one "typing" step (default).
  merge,

  /// Every key gets its own mark, but only for short bursts.
  perKey,

  /// Typing is left out completely.
  skip;

  static InputMode of(int i) => values[i.clamp(0, values.length - 1)];
}

/// A touch as found by the scan: [x]/[y] are fractions of the frame, or null when only the moment is
/// known (frame-change fallback). [dist] is how far the finger travelled, in frame widths.
class RawTouch {
  const RawTouch({
    required this.tMs,
    this.x,
    this.y,
    this.durMs = 0,
    this.dist = 0,
    this.app,
    this.changeMs,
    this.exact = false,
  });
  final int tMs;
  final double? x;
  final double? y;
  final int durMs;
  final double dist;
  final String? app;

  /// When the screen changed for real after this touch (a new page, a keyboard), if it did.
  final int? changeMs;

  bool get hasPosition => x != null && y != null;

  /// The place was seen exactly (the spot "show taps" draws), not guessed from what changed on screen.
  final bool exact;

  /// The same touch with its place forgotten (when only exact places may be shown).
  RawTouch withoutPlace() => RawTouch(
    tMs: tMs,
    durMs: durMs,
    dist: dist,
    app: app,
    changeMs: changeMs,
  );

  factory RawTouch.fromMap(Map<dynamic, dynamic> m) {
    double? pos(Object? v) {
      final d = (v as num?)?.toDouble();
      return d == null || d < 0 ? null : d;
    }

    return RawTouch(
      tMs: (m['tMs'] as num).toInt(),
      x: pos(m['x']),
      y: pos(m['y']),
      durMs: (m['durMs'] as num?)?.toInt() ?? 0,
      dist: (m['dist'] as num?)?.toDouble() ?? 0,
      app: m['app'] as String?,
      changeMs: switch ((m['changeMs'] as num?)?.toInt()) {
        final int c when c >= 0 => c,
        _ => null,
      },
      exact: m['via'] == 'dot',
    );
  }
}

/// A classified touch. Typing keys that follow each other share a [group] (> 0) and [count] tells how
/// many keys the group has; [sensitive] marks content that must never be shown.
class TouchEvent {
  const TouchEvent({
    required this.tMs,
    required this.kind,
    this.x,
    this.y,
    this.endMs,
    this.group = 0,
    this.count = 1,
    this.sensitive = false,
    this.app,
    this.pauseMs,
    this.changeMs,
  });
  final int tMs;
  final int? endMs;
  final TouchKind kind;
  final double? x;
  final double? y;
  final int group;
  final int count;
  final bool sensitive;
  final String? app;

  /// Freeze time for this touch alone; null follows the project-wide setting.
  final int? pauseMs;

  /// When the screen changed for real after this touch, if it did: its mark must be gone by then.
  final int? changeMs;

  bool get hasPosition => x != null && y != null;
}

/// Pure rules that turn raw touches into [TouchEvent]s.
abstract final class TouchClassifier {
  /// Below this fraction of the frame height a touch can be a key of the on-screen keyboard.
  static const keyboardTop = 0.55;

  /// Keys closer than this belong to the same typing burst.
  static const burstGapMs = 2000;
  static const minKeys = 3;

  /// A second touch this close in time to the previous one is a bounce, not a new step.
  static const bounceMs = 300;
  static const swipeDist = 0.05;

  static List<TouchEvent> classify(List<RawTouch> raw) {
    final sorted = [...raw]..sort((a, b) => a.tMs.compareTo(b.tMs));
    final kinds = List<TouchKind>.filled(sorted.length, TouchKind.tap);
    RawTouch? lastTap;
    for (var i = 0; i < sorted.length; i++) {
      final t = sorted[i];
      if (t.dist >= swipeDist) {
        kinds[i] = TouchKind.swipe;
        continue;
      }
      final p = lastTap;
      // Two marks this close could never both be seen; the place of the second one is often wrong
      // too (it is found from how the screen reacted to the first), so it is dropped wherever it is.
      if (p != null && t.tMs - p.tMs < bounceMs) {
        kinds[i] = TouchKind.noise;
        continue;
      }
      lastTap = t;
    }
    final groups = List<int>.filled(sorted.length, 0);
    final counts = List<int>.filled(sorted.length, 1);
    var nextGroup = 1;
    var i = 0;
    while (i < sorted.length) {
      if (!_isKey(sorted[i], kinds[i])) {
        i++;
        continue;
      }
      var j = i;
      final run = <int>[i];
      for (var k = i + 1; k < sorted.length; k++) {
        if (kinds[k] == TouchKind.noise) continue;
        if (!_isKey(sorted[k], kinds[k])) break;
        if (sorted[k].tMs - sorted[run.last].tMs > burstGapMs) break;
        run.add(k);
        j = k;
      }
      if (run.length >= minKeys && !_isEdgeColumn([for (final r in run) sorted[r]])) {
        for (final r in run) {
          kinds[r] = TouchKind.input;
          groups[r] = nextGroup;
          counts[r] = run.length;
        }
        nextGroup++;
      }
      i = j + 1;
    }
    return [
      for (var n = 0; n < sorted.length; n++)
        TouchEvent(
          tMs: sorted[n].tMs,
          endMs: sorted[n].tMs + sorted[n].durMs,
          kind: kinds[n],
          x: sorted[n].x,
          y: sorted[n].y,
          group: groups[n],
          count: counts[n],
          app: sorted[n].app,
          changeMs: sorted[n].changeMs,
        ),
    ];
  }

  /// Only touches whose place is known can be told to be on the keyboard. A key leaves the page as it is:
  /// a touch that soon changes the screen is a menu row or a button.
  static bool _isKey(RawTouch t, TouchKind k) =>
      k == TouchKind.tap &&
      t.hasPosition &&
      t.y! >= keyboardTop &&
      !(t.changeMs != null && t.changeMs! - t.tMs <= opensMs);
  static const opensMs = 1000;

  /// Touches straight above each other at the very side of the screen: switches of a list or its letter
  /// index. Columns further in stay typing, they can be a PIN (2-5-8-0).
  static bool _isEdgeColumn(List<RawTouch> run) {
    final xs = [for (final t in run) t.x!];
    final ys = [for (final t in run) t.y!];
    final lo = xs.reduce(math.min), hi = xs.reduce(math.max);
    final tall = ys.reduce(math.max) - ys.reduce(math.min) >= 0.04;
    return tall && hi - lo <= 0.04 && (hi <= 0.1 || lo >= 0.88);
  }
}

/// One merged freeze: where and for how long (source time).
typedef FreezeAt = ({int tMs, int ms});

abstract final class TouchPlan {
  /// Freeze points for the meaningful touches: touches closer than [mergeMs] share one freeze (the
  /// first one's moment), and a touch can carry its own [TouchEvent.pauseMs]. Typing is not handled
  /// here (the director freezes before and after a typing step itself).
  ///
  /// A tap that changes the screen within [quickChangeMs] keeps a freeze of its own unless it is closer
  /// than [apartMs]: its mark must be gone before the new screen, so without the freeze it shows for a
  /// few tenths of a second, and on a still page, recorded at 2 pictures a second, not at all.
  static List<FreezeAt> freezes(
    List<TouchEvent> events,
    int defaultMs, {
    int mergeMs = 1500,
    int quickChangeMs = 1000,
    int apartMs = 800,
  }) {
    final taps = events.where((e) => e.kind == TouchKind.tap).toList()
      ..sort((a, b) => a.tMs.compareTo(b.tMs));
    final out = <FreezeAt>[];
    int? lastT;
    for (final e in taps) {
      final ms = (e.pauseMs ?? defaultMs).clamp(0, 1500);
      if (ms <= 0) continue;
      final change = e.changeMs;
      final quick = change != null && change - e.tMs < quickChangeMs;
      if (lastT != null && e.tMs - lastT < (quick ? apartMs : mergeMs)) continue;
      out.add((tMs: e.tMs, ms: ms));
      lastT = e.tMs;
    }
    return out;
  }
}
