import 'dart:math' as math;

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

  test('shortcuts fill one row up to 3 and two after that', () {
    List<int> rows(int n) => shortcutRows(n, most: 8, columns: 4);
    expect(rows(0), isEmpty);
    expect(rows(1), [1]);
    expect(rows(2), [2]);
    expect(rows(3), [3]);
    expect(rows(4), [2, 2]);
    expect(rows(5), [3, 2]);
    expect(rows(6), [3, 3]);
    expect(rows(7), [4, 3]);
    expect(rows(8), [4, 4]);
    expect(rows(12), [4, 4]);
  });

  test('one hand takes the first four, two to a row', () {
    List<int> rows(int n) => shortcutRows(n, most: 4, columns: 2);
    expect(rows(2), [2]);
    expect(rows(3), [2, 1]);
    expect(rows(8), [2, 2]);
  });

  test('streaming matches the drawn sizes', () {
    expect(streamSizes(412, 757, rows: 2), (tile: 84, dial: 316, volume: 96, strip: 125));
    expect(streamSizes(412, 757, rows: 1), (tile: 92, dial: 364, volume: 112, strip: 147));
    expect(streamSizes(390, 709, rows: 2), (tile: 74, dial: 300, volume: 92, strip: 117));
  });

  test('streaming corner keys stay clear of the dial', () {
    for (final width in [360, 390, 412, 480]) {
      for (final height in [560, 709, 757, 900]) {
        for (final rows in [1, 2]) {
          final dial = streamSizes(width, height, rows: rows).dial;
          final across = (width - 32) / 2 - streamCornerKey / 2;
          final down = dial / 2 - streamCornerKey / 2;
          final apart = math.sqrt(across * across + down * down) - dial / 2 - streamCornerKey / 2;
          expect(apart, greaterThanOrEqualTo(0), reason: '$width x $height, $rows rows');
        }
      }
    }
  });

  test('streaming fits in its own minimum height', () {
    for (final rows in [1, 2]) {
      final h = streamMinHeight(rows);
      final s = streamSizes(412, h, rows: rows);
      expect(rows * s.tile + (rows - 1) * tileGap + s.dial + s.volume + s.strip + 3 * 14, lessThanOrEqualTo(h));
    }
  });

  test('one hand matches the drawn sizes', () {
    expect(handSizes(412, 757, rows: 1), (tile: 106, dial: 294, keys: 105, bottom: 112));
    expect(handSizes(412, 757, rows: 2), (tile: 58, dial: 294, keys: 85, bottom: 112));
    expect(handSizes(390, 709, rows: 2).dial, 272);
  });

  test('one hand fits in its own minimum height', () {
    for (final rows in [1, 2]) {
      final h = handMinHeight(rows);
      final s = handSizes(412, h, rows: rows);
      expect(
        handTop + rows * s.tile + (rows - 1) * tileGap + s.keys + s.dial + s.bottom + 4 * 14,
        lessThanOrEqualTo(h),
      );
    }
  });

  test('the live TV dial shrinks before the number keys get small', () {
    expect(liveDial(412, 757), 220);
    expect(liveDial(390, 709), 198);
    expect(liveDial(412, liveMinHeight), 150);
  });

  test('typed digits start over after four', () {
    expect(typedAfter('1', '2'), '12');
    expect(typedAfter('123', '4'), '1234');
    expect(typedAfter('1234', '5'), '5');
  });

  TouchGesture touch({double dx = 0, double dy = 0, required int ms, required bool lifted}) =>
      touchGesture(dx, dy, Duration(milliseconds: ms), lifted: lifted, slop: 20);

  test('a quick tap is OK', () {
    expect(touch(ms: 80, lifted: true), TouchGesture.ok);
    expect(touch(dx: 12, dy: -9, ms: 299, lifted: true), TouchGesture.ok);
    expect(touch(ms: 299, lifted: false), TouchGesture.waiting);
  });

  test('a longer still touch sends nothing', () {
    expect(touch(ms: 300, lifted: false), TouchGesture.resting);
    expect(touch(ms: 300, lifted: true), TouchGesture.resting);
    expect(touch(ms: 2000, lifted: true), TouchGesture.resting);
    expect(touch(dx: 12, dy: -9, ms: 800, lifted: true), TouchGesture.resting);
  });

  test('a resting finger can still swipe', () {
    expect(touch(dx: 90, ms: 800, lifted: false), TouchGesture.swipeRight);
    expect(touch(dy: -30, ms: 5000, lifted: true), TouchGesture.swipeUp);
  });

  test('a swipe is the arrow it points at', () {
    expect(touch(dx: 30, dy: 10, ms: 60, lifted: false), TouchGesture.swipeRight);
    expect(touch(dx: -30, ms: 60, lifted: true), TouchGesture.swipeLeft);
    expect(touch(dy: -40, ms: 120, lifted: false), TouchGesture.swipeUp);
    expect(touch(dx: 5, dy: 25, ms: 250, lifted: false), TouchGesture.swipeDown);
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
