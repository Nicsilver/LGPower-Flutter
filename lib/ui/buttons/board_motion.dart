import 'dart:math' as math;

import 'package:flutter/animation.dart';
import 'package:flutter/physics.dart';

/// Every number of the button editor's motion, shared by name with the Android
/// app. Sizes are logical pixels, times seconds at time dilation 1.
abstract final class BoardMotion {
  /// Making room, rows, messages, cancelled gestures.
  static const settle = SpringDescription(mass: 1, stiffness: 700, damping: 52.9);

  /// Scale only: badges, new buttons, pick-up.
  static const pop = SpringDescription(mass: 1, stiffness: 900, damping: 42);

  /// A dropped button and its trading partner.
  static const land = SpringDescription(mass: 1, stiffness: 500, damping: 38);

  /// The list page, the hold menu, any trip over [longTrip].
  static const page = SpringDescription(mass: 1, stiffness: 450, damping: 42.4);

  static const fade = 0.120;
  static const pressIn = 0.070;
  static const pressOut = 0.150;
  static const longTrip = 250.0;

  static const veil = 0.58;
  static const menuVeil = 0.62;
  static const listVeil = 0.75;

  // Entering
  static const headerDelay = 0.060;
  static const badgeDelay = 0.060;
  static const badgeStep = 0.010;
  static const badgeLast = 0.180;
  static const marksDelay = 0.140;
  static const wiggleDelay = 0.200;
  static const wiggleIn = 0.300;
  static const wiggleOut = 0.150;
  static const wiggleLeave = 0.100;

  /// The board is swapped for the rebuilt remote by now even if a spring is
  /// still settling.
  static const leaveMax = 0.420;

  // Wiggle
  static const wiggleAngle = 2.0 * math.pi / 180;
  static const wiggleLift = 0.6;
  static const idle = Duration(seconds: 30);

  /// How long the clock rests between two frames while nothing but the wiggle
  /// runs: every other frame at 120 Hz, every frame at 60.
  static const wiggleRest = Duration(milliseconds: 10);

  /// Between a row and its plus, where the margin has the room.
  static const plusGap = 10.0;

  // Changes
  static const closeUpDelay = 0.040;
  static const popDelay = 0.060;
  static const resetPopDelay = 0.120;
  static const exitScale = 0.3;
  static const enterScale = 0.4;
  static const moreRowsPopDelay = 0.080;

  /// The page has to be laid out taller before it can scroll along.
  static const moreRowsDelay = 0.020;
  static const addStep = 0.060;
  static const addSteps = 3;
  static const swapDelay = 0.060;

  /// After the list, a new button waits until the row has made most of its room;
  /// sooner it would come up on top of its neighbour.
  static const listPopDelay = 0.120;
  static const swapIconScale = 0.6;

  /// How long after the list page starts to leave its top edge is about to pass
  /// [share] of the screen, so a change low on the remote is not played while
  /// the page still covers it.
  static double pagePast(double share) {
    final leaving = SpringSimulation(page, 0, 1, 0);
    final to = share.clamp(0.65, 0.92);
    var t = 0.0;
    while (leaving.x(t) < to) {
      t += 0.005;
    }
    return t - 0.030;
  }

  /// A minus whose button moved more than [guardMove] in the last [guardTime]
  /// ignores taps, so a row closing up does not lose a second button.
  static const guardMove = 8.0;
  static const guardTime = 0.250;

  // Dragging
  static const slop = 8.0;
  static const holdToDrag = Duration(milliseconds: 150);

  /// A press shorter than this that never moved is a tap, also once it has
  /// picked the button up.
  static const tapWithin = Duration(milliseconds: 450);
  static const press = 0.94;
  static const pressMark = 0.82;
  static const lift = 1.12;
  static const rise = 12.0;

  /// The share of the way to the neighbour past which a gap moves to it.
  static const gapShare = 0.6;
  static const rowPast = 12.0;
  static const rowDwell = 0.080;
  static const tradeEnter = 6.0;
  static const tradeLeave = 16.0;
  static const tradeDwell = 0.080;

  /// Faster than this a button is on its way past, not aimed at.
  static const tradeFast = 250.0;
  static const placeEnter = 34.0;
  static const placeLeave = 44.0;
  static const outsideDwell = 0.150;
  static const outerReach = 30.0;
  static const tooFast = 1000.0;
  static const tickGap = 0.080;
  static const landSpeedMax = 3000.0;
  static const wiggleBack = 0.150;
  static const tradeScale = 0.88;
  static const tradeNameDelay = 0.160;

  // Edge scrolling
  static const edgeZone = 72.0;
  static const edgeDelay = 0.200;
  static const edgeSpeed = 480.0;

  /// How far toward an edge a button picked up beside it has to go before the
  /// page follows.
  static const edgeStart = 24.0;

  // Hold menu and message
  static const holdRiseAfter = Duration(milliseconds: 150);
  static const holdRiseTo = 0.94;
  static const menuFrom = 0.6;
  static const menuAway = 0.85;
  static const menuBack = 0.90;
  static const messageRise = 24.0;
  static const messageTime = Duration(seconds: 6);
  static const nameMenuDelay = Duration(milliseconds: 80);
}

/// One animated number. A new target carries the position and speed over, so
/// anything can be interrupted.
class Anim {
  Anim(this.value, {this.precision = 0.1}) : target = value, _goal = value;

  Anim.scale(double value) : this(value, precision: 0.001);
  Anim.alpha(double value) : this(value, precision: 0.004);

  /// How near it stops and snaps. Half a pixel here is one and a half on the
  /// screen, seen as a small hop at the end of every slide.
  final double precision;

  double value;

  /// Where it ends up once everything asked for has run.
  double target;
  double _velocity = 0;

  // Where the motion running now is heading, which is not [target] while another
  // one waits its turn
  double _goal;

  SpringSimulation? _spring;
  double _start = 0;

  bool _fading = false;
  double _from = 0;
  double _length = 0;

  // Waits its turn; whatever runs now goes on until then
  (double, SpringDescription?, double, double?)? _next;

  bool get active => _spring != null || _fading || _next != null;
  double get velocity => _velocity;

  void jump(double to) {
    value = target = _goal = to;
    _velocity = 0;
    _spring = null;
    _fading = false;
    _next = null;
  }

  void spring(double to, SpringDescription spring, double now, {double delay = 0, double? velocity}) {
    target = to;
    if (delay > 0) {
      _next = (now + delay, spring, to, velocity);
      return;
    }
    _next = null;
    if (velocity == null && !_fading) {
      if (_spring != null ? _goal == to : (value - to).abs() < precision) return;
    }
    _goal = to;
    _fading = false;
    _start = now;
    _spring = SpringSimulation(
      spring,
      value,
      to,
      velocity ?? _velocity,
      tolerance: Tolerance(distance: precision, velocity: precision * 20),
      snapToEnd: true,
    );
  }

  /// A decelerating tween, used for all alpha and for the press.
  void fade(double to, double now, {double length = BoardMotion.fade, double delay = 0}) {
    target = to;
    if (delay > 0) {
      _next = (now + delay, null, to, length);
      return;
    }
    _next = null;
    if (_fading ? _goal == to : _spring == null && value == to) return;
    _goal = to;
    _spring = null;
    _velocity = 0;
    _from = value;
    _start = now;
    _length = length;
    _fading = true;
  }

  void step(double now) {
    final next = _next;
    if (next != null && now >= next.$1) {
      final (at, spring, to, extra) = next;
      spring != null ? this.spring(to, spring, at, velocity: extra) : fade(to, at, length: extra!);
    }
    final spring = _spring;
    if (spring != null) {
      final t = now - _start;
      value = spring.x(t);
      _velocity = spring.dx(t);
      if (spring.isDone(t)) {
        value = _goal;
        _velocity = 0;
        _spring = null;
      }
    } else if (_fading) {
      final t = _length <= 0 ? 1.0 : ((now - _start) / _length).clamp(0.0, 1.0);
      value = _from + (_goal - _from) * Curves.decelerate.transform(t);
      if (t >= 1) {
        value = _goal;
        _fading = false;
      }
    }
  }
}

/// A linear ramp, for the wiggle's amplitude: it never cuts.
class Ramp {
  double value = 0;
  double target = 0;
  double _rate = 1 / BoardMotion.wiggleIn;
  double _at = 0;

  bool get active => value != target;

  void to(double next, double now, double length, {double delay = 0}) {
    target = next;
    _rate = 1 / length;
    _at = now + delay;
  }

  void step(double now, double dt) {
    if (value == target || now < _at) return;
    value = target > value ? math.min(target, value + _rate * dt) : math.max(target, value - _rate * dt);
  }
}

/// Where button [n] is in its wiggle at [t]: neighbours are nearly opposite, and
/// no two keep the same time.
(double angle, double lift) wiggleAt(int n, double t, double amplitude) {
  double fract(double v) => v - v.floorToDouble();
  final phase = fract(n * 0.618);
  final period = 0.520 + 0.120 * fract(n * 0.755);
  return (
    amplitude * BoardMotion.wiggleAngle * math.sin(2 * math.pi * (t / period + phase)),
    amplitude * BoardMotion.wiggleLift * math.sin(2 * math.pi * (t / (period * 1.3) + phase)),
  );
}
