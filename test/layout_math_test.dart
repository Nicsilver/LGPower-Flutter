import 'package:flutter_test/flutter_test.dart';
import 'package:lgpower/ui/layouts/layout_math.dart';
import 'package:lgpower/ui/main/widgets/slider_gesture.dart';

void main() {
  test('the big dial matches the drawn sizes', () {
    expect(bigDialSizes(412, 757), (dial: 396, slider: 130, keys: 176, gap: 22));
    expect(bigDialSizes(390, 709).dial, 374);
    // A tall phone: the circle is as wide as it gets, the slider and keys top out
    expect(bigDialSizes(412, 842), (dial: 396, slider: 163, keys: 180, gap: 26));
  });

  test('the big dial gives up circle before the keys get small', () {
    final s = bigDialSizes(412, 480);
    expect(s.keys, 72);
    expect(s.slider, 56);
    expect(s.dial, 480 - 2 * 22 - 56 - 72);
  });

  test('the big dial fits in its own minimum height', () {
    final s = bigDialSizes(412, bigDialMinHeight);
    expect(s.dial + s.slider + s.keys + 2 * s.gap, lessThanOrEqualTo(bigDialMinHeight));
  });

  test('slabs keep the bottom keys at 72 or more', () {
    final forBands = slabsMinHeight - 4 * slabsGap;
    final total = slabShares.reduce((a, b) => a + b);
    expect(forBands * slabShares.last / total, greaterThan(72));
  });

  test('a level fills upwards or rightwards and stays in range', () {
    expect(levelAt(25, 100, vertical: true), 75);
    expect(levelAt(25, 100, vertical: false), 25);
    expect(levelAt(-10, 100, vertical: false), 0);
    expect(levelAt(-10, 100, vertical: true), 100);
    expect(levelAt(5, 0, vertical: false), 0);
  });

  test('a tap steps toward the end it lands on', () {
    LevelTap tap(double pos, {required bool vertical}) =>
        levelTap(pos, 100, vertical: vertical, muted: false, numberReach: 20);
    expect(tap(10, vertical: true), LevelTap.up);
    expect(tap(90, vertical: true), LevelTap.down);
    expect(tap(10, vertical: false), LevelTap.down);
    expect(tap(90, vertical: false), LevelTap.up);
  });

  test('only a muted tap on the number unmutes', () {
    LevelTap tap(double pos, {required bool muted}) =>
        levelTap(pos, 100, vertical: false, muted: muted, numberReach: 20);
    expect(tap(55, muted: true), LevelTap.unmute);
    expect(tap(55, muted: false), LevelTap.up);
    expect(tap(90, muted: true), LevelTap.up);
  });

  test('the dial is split on its diagonals', () {
    expect(dialArrow(10, -50), DialArrow.up);
    expect(dialArrow(-10, 50), DialArrow.down);
    expect(dialArrow(-50, 10), DialArrow.left);
    expect(dialArrow(50, -10), DialArrow.right);
  });

  test('pictures shrink only as far as the page needs', () {
    double fit(double room) => fittedPicture(room, 818, 196, rows: 2, least: 150, most: 196);
    expect(fit(900), 196);
    expect(fit(778), 176);
    expect(fit(600), 150);
  });
}
