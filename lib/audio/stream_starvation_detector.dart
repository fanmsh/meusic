import 'dart:collection';

/// Counts distinct mid-song buffering entries on a monotonic clock.
class StreamStarvationDetector {
  static const grace = Duration(seconds: 5);
  static const window = Duration(seconds: 30);
  static const count = 3;
  static const maxReloadsPerPlay = 2;

  final _entries = Queue<Duration>();
  Duration _resetAt = Duration.zero;
  bool _buffering = false;
  int _reloads = 0;

  void reset(Duration now, {bool newPlay = false}) {
    _entries.clear();
    _resetAt = now;
    _buffering = false;
    if (newPlay) _reloads = 0;
  }

  bool observe({
    required Duration now,
    required Duration position,
    required bool buffering,
    required bool loaded,
    required bool playing,
  }) {
    final entered = buffering && !_buffering;
    _buffering = buffering;
    if (!entered ||
        !loaded ||
        !playing ||
        position <= grace ||
        now - _resetAt < grace ||
        _reloads >= maxReloadsPerPlay) {
      return false;
    }
    while (_entries.isNotEmpty && now - _entries.first > window) {
      _entries.removeFirst();
    }
    _entries.addLast(now);
    if (_entries.length < count) return false;
    _reloads++;
    _entries.clear();
    return true;
  }
}
