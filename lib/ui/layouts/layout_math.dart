import 'dart:math' as math;

/// How a row of the full remote that is fuller than it used to be fits the
/// screen, in logical pixels.
typedef RowFit = ({double button, double gap, double side});

/// Up to [usual] buttons a row is as it always was (null). Past that the buttons
/// shrink to fit, and from six the side margin narrows as well so they stay big
/// enough to hit.
RowFit? rowFit(int count, int usual, double screen, double margin, double button) {
  if (count <= usual) return null;
  final side = count >= 6 ? math.min(12.0, margin) : margin;
  const gap = 8.0;
  final fits = ((screen - 2 * side - (count - 1) * gap) / count).floorToDouble();
  return (button: math.min(button, fits), gap: gap, side: side);
}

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

/// [h] between the sizes drawn for the three reference phones, flat beyond them.
int _along(int h, int short, int mid, int tall) => switch (h) {
  <= 709 => short,
  <= 757 => short + (mid - short) * (h - 709) ~/ (757 - 709),
  <= 842 => mid + (tall - mid) * (h - 757) ~/ (842 - 757),
  _ => tall,
};

/// How many shortcut tiles each row holds: one row up to 3, then two that fill
/// edge to edge.
List<int> shortcutRows(int count, {required int most, required int columns}) {
  final n = math.min(count, most);
  if (n <= 0) return const [];
  final perRow = n <= 2 || (n <= 3 && columns > 2) ? n : (n + 1) ~/ 2;
  return [for (var i = 0; i < n; i += perRow) math.min(perRow, n - i)];
}

const streamCornerKey = 60;
const tileGap = 10;
const _cornerAir = 4;
const _gap = 14;

/// The widest circle a box [width] wide can hold with a round key still clear of
/// it in each corner.
int dialBetweenCorners(int width) {
  const key = streamCornerKey ~/ 2;
  final across = width ~/ 2 - key;
  return (across * across ~/ (2 * key + _cornerAir) - _cornerAir).clamp(0, width);
}

const _streamDialMin = 232;
const _streamTileMin = 56;
const _streamVolumeMin = 56;
const _streamStripMin = 72;
const _streamStripMax = 200;

typedef StreamSizes = ({int tile, int dial, int volume, int strip});

int streamMinHeight(int rows) =>
    rows * _streamTileMin +
    (rows - 1) * tileGap +
    _streamDialMin +
    _streamVolumeMin +
    _streamStripMin +
    3 * _gap;

/// [width] is the whole screen's, [rows] how many rows of shortcut tiles there
/// are (at least 1).
StreamSizes streamSizes(int width, int height, {required int rows}) {
  final content = width - 32;
  var tile = rows == 1 ? _along(height, 84, 92, 112) : _along(height, 74, 84, 106);
  var volume = rows == 1 ? _along(height, 104, 112, 128) : _along(height, 92, 96, 108);
  final wanted = rows == 1
      ? math.min(_along(height, 340, 364, 380), content)
      : math.min(_along(height, 300, 316, 332), content - 48);
  var dial = math.min(wanted, dialBetweenCorners(content));
  int left() => height - rows * tile - (rows - 1) * tileGap - dial - volume - 3 * _gap;
  // Short of room, the dial gives up height first, then the tiles and the slider
  if (left() < _streamStripMin) {
    dial = math.max(math.min(dial, _streamDialMin), dial - (_streamStripMin - left()));
  }
  if (left() < _streamStripMin) {
    volume = math.max(_streamVolumeMin, volume - (_streamStripMin - left()));
    if (left() < _streamStripMin) {
      tile = math.max(_streamTileMin, tile - (_streamStripMin - left() + rows - 1) ~/ rows);
    }
  }
  return (tile: tile, dial: dial, volume: volume, strip: left().clamp(_streamStripMin, _streamStripMax));
}

const handTop = 84;
const handVolume = 72;
const _handDialMin = 200;
const _handKeysMin = 72;
const _handTileMin = 52;
const _handBottomMin = 72;

typedef HandSizes = ({int tile, int dial, int keys, int bottom});

int handMinHeight(int rows) =>
    handTop +
    rows * _handTileMin +
    (rows - 1) * tileGap +
    _handKeysMin +
    _handDialMin +
    _handBottomMin +
    4 * _gap;

/// The dial and slider row is as tall as the dial is wide; the three small keys
/// get what is left.
HandSizes handSizes(int width, int height, {required int rows}) {
  var tile = rows == 1
      ? _along(height, 92, 106, 130)
      : width < 400
      ? 56
      : 58;
  var dial = math.max(_handDialMin, width - 32 - handVolume - _gap);
  var bottom = _along(height, 100, 112, 124);
  int left() => height - handTop - rows * tile - (rows - 1) * tileGap - dial - bottom - 4 * _gap;
  if (left() < _handKeysMin) dial = math.max(_handDialMin, dial - (_handKeysMin - left()));
  if (left() < _handKeysMin) {
    tile = math.max(_handTileMin, tile - (_handKeysMin - left() + rows - 1) ~/ rows);
    bottom = math.max(_handBottomMin, bottom - math.max(0, _handKeysMin - left()));
  }
  return (tile: tile, dial: dial, keys: math.max(_handKeysMin, left()), bottom: bottom);
}

const _liveDialMin = 150;
const _livePadMin = 4 * 48 + 3 * 8;
const liveKeys = 88;
const liveKeysGap = 12;
const liveMinHeight = _liveDialMin + liveKeysGap + liveKeys + _gap + _livePadMin;

/// The dial's height; the number pad under it takes whatever is left, so it is
/// what gives on a small screen.
int liveDial(int width, int height) => math.max(
  _liveDialMin,
  math.min(width - 192, height - liveKeysGap - liveKeys - _gap - _livePadMin),
);

/// A number typed after [shown], as the channel display echoes it: four digits
/// at most.
String typedAfter(String shown, String key) => (shown.length >= 4 ? '' : shown) + key;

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

const _touchPadMin = 220;
const _touchSlider = 64;
const _touchSliderMax = 72;
const _touchKeysMin = 88;
const _touchKeysMax = 96;
const touchMinHeight = _touchPadMin + _gap + _sliderMin + _gap + _touchKeysMin;

typedef TouchSizes = ({int slider, int keys});

/// The slider stays slim and the keys stop growing early, so spare height goes
/// to the pad.
TouchSizes touchSizes(int height) {
  final keys = _along(height, _touchKeysMin, _touchKeysMax, _touchKeysMax);
  final slider = (_touchSlider + (height - 842) ~/ 8).clamp(_touchSlider, _touchSliderMax);
  final spare = height - 2 * _gap - keys - _touchPadMin;
  return (slider: math.max(_sliderMin, math.min(slider, spare)), keys: keys);
}
