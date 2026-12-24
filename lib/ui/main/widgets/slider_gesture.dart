import '../../../core/haptics.dart';

/// Level of a control [length] long at [pos]: vertical ones fill upwards,
/// horizontal ones rightwards.
int levelAt(double pos, double length, {required bool vertical}) {
  if (length <= 0) return 0;
  final fraction = vertical ? 1 - pos / length : pos / length;
  return (fraction * 100).toInt().clamp(0, 100);
}

/// The drag-or-tap decision of every level control, the full remote's pills
/// included. Positions are along the control's own axis.
class SliderGesture {
  double _start = 0;
  bool dragging = false;
  // Swiping is off and the finger travelled: neither a drag nor a tap.
  bool _swipeIgnored = false;
  int _lastHapticLevel = -1;

  bool get isTap => !dragging && !_swipeIgnored;

  void down(double pos) {
    _start = pos;
    dragging = false;
    _swipeIgnored = false;
    _lastHapticLevel = -1;
  }

  /// True on the move that ends any chance of a tap.
  bool travel(double pos, {required bool swipeEnabled}) {
    if (!isTap || (pos - _start).abs() <= 10) return false;
    if (swipeEnabled) {
      dragging = true;
    } else {
      _swipeIgnored = true;
    }
    return true;
  }

  /// A tick for every few levels dragged past.
  void tick(int level) {
    if (_lastHapticLevel != -1 && (level - _lastHapticLevel).abs() < 3) return;
    Haptics.selection();
    _lastHapticLevel = level;
  }
}
