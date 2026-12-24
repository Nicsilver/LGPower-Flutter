import 'dart:async';

import '../../core/haptics.dart';
import 'remote_controller.dart';

/// A held key: sends at once and repeats after a pause, until [release].
class KeyHold {
  KeyHold(this._controller, this._keyCode, {void Function()? onRepeat}) {
    unawaited(_controller.pressSimple(_keyCode));
    _initialDelay = Timer(const Duration(milliseconds: 400), () {
      _repeat = Timer.periodic(const Duration(milliseconds: 120), (_) {
        Haptics.selection();
        onRepeat?.call();
        unawaited(_controller.client.pressKey(_keyCode, hold: this));
      });
    });
  }

  final RemoteController _controller;
  final String _keyCode;
  Timer? _initialDelay;
  Timer? _repeat;

  // Repeats still queued behind a slow connect must not fire after release.
  void release() {
    _initialDelay?.cancel();
    _repeat?.cancel();
    _controller.client.endHold(this);
  }
}
