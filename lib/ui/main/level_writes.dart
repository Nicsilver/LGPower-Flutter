/// Sends levels one at a time: two writes at once can reach the TV in the
/// wrong order, and it keeps the last to arrive. A level with a newer one
/// behind it, or meant for another TV than the active [_tv], is skipped.
class LevelWrites {
  LevelWrites(this._tv);

  final String? Function() _tv;
  Future<void> _queue = Future.value();
  int _latest = 0;

  /// The turn of the newest level, for [drop].
  int get turn => _latest;

  /// Runs [send] when its turn comes, and completes once it was sent or
  /// skipped. `wanted` turns false when a newer level comes along.
  Future<void> write(Future<void> Function(bool Function() wanted) send) {
    final turn = ++_latest;
    final target = _tv();
    bool wanted() => turn == _latest && target == _tv();
    final sent = _queue.then((_) async {
      if (wanted()) await send(wanted);
    });
    _queue = sent.catchError((_) {});
    return sent;
  }

  /// Skips the level of [turn] if it still waits. One written after it stays.
  void drop(int turn) {
    if (turn == _latest) _latest++;
  }
}
