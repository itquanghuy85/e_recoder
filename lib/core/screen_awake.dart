import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Keeps the screen lit while a video plays: a longer video otherwise dims and locks the phone, as nobody
/// touches it. Each player says for itself whether it plays; the screen may sleep again once none does.
/// Android only (a flag on the app's window, no permission): iOS keeps the screen on for a playing video.
class ScreenAwake {
  ScreenAwake._();

  static const _channel = MethodChannel('escreenrecorder/recorder');
  static final Set<Object> _players = Set.identity();

  static void set(Object player, bool playing) {
    final was = _players.isNotEmpty;
    playing ? _players.add(player) : _players.remove(player);
    final on = _players.isNotEmpty;
    if (on == was) return;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    _send(on);
  }

  static Future<void> _send(bool on) async {
    try {
      await _channel.invokeMethod<void>('keepScreenOn', {'on': on});
    } catch (_) {
      // No platform side (tests): playing goes on, the screen just follows the phone's own timeout.
    }
  }
}
