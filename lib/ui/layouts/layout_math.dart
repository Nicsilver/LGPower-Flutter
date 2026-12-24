import 'dart:math' as math;

enum LevelTap { up, down, unmute }

/// A tap steps toward the end it lands on; while muted, one on the number
/// unmutes.
LevelTap levelTap(
  double pos,
  double length, {
  required bool vertical,
  required bool muted,
  required double numberReach,
}) {
  if (muted && (pos - length / 2).abs() <= numberReach) return LevelTap.unmute;
  return (pos < length / 2) == vertical ? LevelTap.up : LevelTap.down;
}

enum DialArrow { up, right, down, left }

/// Which arrow a touch belongs to, measured from the middle of the dial.
DialArrow dialArrow(double dx, double dy) {
  if (dx.abs() > dy.abs()) return dx > 0 ? DialArrow.right : DialArrow.left;
  return dy > 0 ? DialArrow.down : DialArrow.up;
}

/// Sizes in logical pixels.
typedef BigDialSizes = ({int dial, int slider, int keys, int gap});

const _dialMax = 440;
const _dialMin = 232;
const _sliderMin = 56;
const _sliderMax = 164;
const _keysMin = 72;
const _keysMax = 180;

const bigDialMinHeight = _dialMin + 2 * 22 + _sliderMin + _keysMin;

/// The circle is as wide as the screen allows; the slider and the keys share what
/// it leaves. Only when those would get too small does the circle give up height.
BigDialSizes bigDialSizes(int width, int height) {
  final gap = height >= 820 ? 26 : 22;
  var dial = (width - 16).clamp(_dialMin, _dialMax);
  // A little air above and below, so the block does not touch the header
  var rest = height - dial - 2 * gap - 11;
  if (rest < _sliderMin + _keysMin) {
    dial = (height - 2 * gap - _sliderMin - _keysMin).clamp(_dialMin, dial);
    rest = _sliderMin + _keysMin;
  }
  final slider = (rest * 0.425).round().clamp(_sliderMin, _sliderMax);
  final keys = (rest - slider).clamp(_keysMin, _keysMax);
  return (dial: dial, slider: slider, keys: keys, gap: gap);
}

const slabsGap = 14;

/// The slabs' heights relative to each other, top to bottom.
const slabShares = [30, 42, 30, 20, 26];

// Below this the bottom keys fall under 72
final slabsMinHeight =
    (slabShares.reduce((a, b) => a + b) / 10 * 28).floor() + (slabShares.length - 1) * slabsGap;

/// The height each of [rows] rows of pictures can have so that [content], drawn
/// with them [now] high, fits [room].
double fittedPicture(
  double room,
  double content,
  double now, {
  required int rows,
  required double least,
  required double most,
}) => math.max(least, math.min(most, (room - (content - rows * now)) / rows));
