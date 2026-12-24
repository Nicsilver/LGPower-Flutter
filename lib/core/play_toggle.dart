enum PlayState { playing, paused }

// webOS ignores every toggle key name, so each press has to choose PLAY or PAUSE
String playPauseKey(PlayState? reported, String? lastSent) => switch (reported) {
  PlayState.playing => 'PAUSE',
  PlayState.paused => 'PLAY',
  null => lastSent == 'PAUSE' ? 'PLAY' : 'PAUSE',
};

class PlayToggle {
  String? _apps;
  PlayState? _reported;
  String? _lastSent;
  // What holds if every key still on its way fails
  PlayState? _settledReport;
  String? _settledSent;

  String press() {
    final key = playPauseKey(_reported, _lastSent);
    sent(key);
    return key;
  }

  // What the TV said before this key no longer holds; its next report takes over again
  void sent(String key) {
    _lastSent = key;
    _reported = null;
  }

  /// How the key passed to [sent] ended. One that never reached the TV must not
  /// leave the state flipped.
  void settled(String key, {required bool delivered}) {
    if (delivered) {
      _settledReport = null;
      _settledSent = key;
    } else {
      _reported = _settledReport;
      _lastSent = _settledSent;
    }
  }

  /// [payload] is a getForegroundAppInfo answer, null when there is none to go by.
  void report(Map<String, dynamic>? payload) {
    _read(payload);
    _settledReport = _reported;
  }

  void _read(Map<String, dynamic>? payload) {
    final list = payload?['foregroundAppInfo'];
    if (list is! List) {
      _reported = null;
      return;
    }
    final entries = list.whereType<Map>().toList();
    final ids = {for (final e in entries) '${e['appId'] ?? ''}'}.toList()..sort();
    final now = ids.join(', ');
    // Both belong to whatever was in front at the time
    if (_apps != null && _apps != now) {
      _reported = null;
      _lastSent = null;
      _settledSent = null;
    }
    _apps = now;
    // unloaded/starting/loaded are steps on the way to one of these two, not states to act on
    final states = [for (final e in entries) e['playState']];
    if (states.contains('playing')) {
      _reported = PlayState.playing;
    } else if (states.contains('paused')) {
      _reported = PlayState.paused;
    }
  }
}
