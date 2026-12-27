/// Whether a level slider may take what the TV says. The finger and the app's
/// own change on its way outrank it, and an answer to a question asked before
/// either is out of date.
class LevelSync {
  LevelSync(this._now);

  /// Time since any fixed moment.
  final Duration Function() _now;

  static const echo = Duration(milliseconds: 700);
  /// What a TV needs to settle a mute.
  static const muteEcho = Duration(milliseconds: 1500);
  /// A TV can still answer with the old mode's level for a moment after a
  /// picture mode switch, so it is read a few times.
  static const modeChangeReads = [
    Duration(milliseconds: 200),
    Duration(seconds: 1),
    Duration(seconds: 3),
  ];

  int _changes = 0;
  int _writes = 0;
  bool _held = false;
  Duration? _echoUntil;

  /// Taken before asking the TV, and handed to [accepts] with the answer.
  int asking() => _changes;

  bool accepts(int asked) => !_held && _writes == 0 && asked == _changes;

  /// For what the TV pushes by itself: zero to show it, or how long to wait
  /// before reading the level instead. Null to drop it, because a read follows
  /// the finger or the write anyway.
  Duration? pushWait() {
    if (_held || _writes > 0) return null;
    final until = _echoUntil;
    if (until == null) return Duration.zero;
    final left = until - _now();
    return left > Duration.zero ? left : Duration.zero;
  }

  void dragging() {
    _held = true;
    _changes++;
  }

  void released() {
    _held = false;
    echoing();
  }

  void writeStarted() {
    _writes++;
    _changes++;
  }

  void writeDone() {
    _writes--;
    echoing();
  }

  /// The app just changed the level, and the TV can still be pushing the steps
  /// on the way there.
  void echoing([Duration lasting = echo]) {
    _changes++;
    final until = _now() + lasting;
    final current = _echoUntil;
    if (current == null || until > current) _echoUntil = until;
  }

  /// Earlier questions were about another picture mode, or another TV.
  void outdate() => _changes++;
}
