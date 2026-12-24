import 'dart:async';

/// Keeps a paused player on the frame being pointed at while a finger drags: at most one seek per [gap],
/// always ending on the last place asked for.
///
/// The player answers a seek at once, long before the frame is there. Asked again on every touch event
/// (60 times a second) its decoder was emptied before it could give a single frame: the picture stood
/// still for the whole drag, and on a video not played yet it stayed stuck, playback included (Oppo
/// CPH2237, 24/12).
class ScrubSeeker {
  ScrubSeeker(this._seek, {this.gap = const Duration(milliseconds: 150)});

  final Future<void> Function(int ms) _seek;
  final Duration gap;

  Timer? _timer;
  int? _want;
  int _last = -1;
  bool _busy = false;

  /// Shows [ms] (source time). Within 25 ms of the last seek it is the same frame.
  void to(int ms) {
    if ((ms - _last).abs() < 25) {
      _want = null;
      return;
    }
    _want = ms;
    if (!_busy && _timer == null) unawaited(_run());
  }

  /// Forgets a place still waiting (playback takes the player over) and what the player shows.
  void reset() {
    _want = null;
    _last = -1;
  }

  Future<void> _run() async {
    final ms = _want;
    if (ms == null) return;
    _want = null;
    _last = ms;
    _busy = true;
    _timer = Timer(gap, () {
      _timer = null;
      if (!_busy) unawaited(_run());
    });
    try {
      await _seek(ms);
    } catch (_) {
      // The player is gone or refused: the next move asks again.
    } finally {
      _busy = false;
      if (_timer == null) unawaited(_run());
    }
  }

  void dispose() {
    _want = null;
    _timer?.cancel();
  }
}
