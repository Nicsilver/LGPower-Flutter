/// What the board draws: a cell for every button, a mark for every plus and
/// dashed circle, and where a dragged button may be dropped.
library;

import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/action_finder.dart';
import '../../core/button_actions.dart';
import '../../core/button_layout.dart';
import 'board_motion.dart';
import 'slots.dart';

/// A change notifier for things that only repaint.
class Repaint extends ChangeNotifier {
  void ping() => notifyListeners();
}

/// A number widgets can fade by, set from the board's own clock.
class Level extends Animation<double>
    with AnimationEagerListenerMixin, AnimationLocalListenersMixin, AnimationLocalStatusListenersMixin {
  Level(this._value);

  double _value;

  @override
  double get value => _value;

  set value(double next) {
    if (next == _value) return;
    _value = next;
    notifyListeners();
  }

  @override
  AnimationStatus get status => AnimationStatus.forward;
}

class BoardCell {
  BoardCell(this.button, this.pos, this.number, this.found, Offset center, double disc)
    : x = Anim(center.dx),
      y = Anim(center.dy),
      size = Anim(disc),
      iconSize = disc;

  LayoutButton button;
  ButtonPos pos;

  /// Stays for the session, so two copies of a button wiggle apart.
  final int number;

  ResolvedAction found;

  /// What was here before a swap, while the two cross over.
  ResolvedAction? before;

  /// The name to take on in a swap, and when.
  (double, Spot)? rename;

  /// The disc size the icon was built for.
  double iconSize;

  final Anim x;
  final Anim y;
  final Anim size;
  final pop = Anim.scale(1);
  final alpha = Anim.alpha(1);
  final nameAlpha = Anim.alpha(1);
  final badge = Anim.scale(0);
  final lift = Anim.scale(1);
  final ring = Anim.alpha(0);
  final trade = Anim.scale(0);
  final press = Anim.scale(1);
  final swap = Anim.alpha(1);

  /// What is left of the ripple a held button had on the remote.
  final glow = Anim.alpha(0);

  NameText? name;
  double nameGap = 5;
  Size nameBox = Size.zero;

  bool exiting = false;

  /// Drawn above everything else, from pick-up until it has landed.
  bool lifted = false;

  /// The wiggle right now.
  double angle = 0;
  double bob = 0;

  /// The picture of it as last built, and what for: a new target rebuilds the
  /// board in the middle of a drag, and must not rebuild thirty pictures.
  Widget? built;
  Object? builtFor;

  final faceKey = GlobalKey();
  final nameKey = GlobalKey();
  final face = Repaint();
  final icon = Repaint();
  final label = Repaint();
  final transform = Matrix4.identity();
  final nameTransform = Matrix4.identity();

  late final anims = [x, y, size, pop, alpha, nameAlpha, badge, lift, ring, trade, press, swap, glow];

  Offset get center => Offset(x.value, y.value);

  // Where it has been, for the guard against removing a button that only just
  // slid under the finger
  static const _samples = 48;
  final _trail = Float64List(_samples * 3)..fillRange(0, _samples * 3, -1);
  int _next = 0;

  void remember(double now) {
    final at = _next * 3;
    _trail[at] = now;
    _trail[at + 1] = x.value;
    _trail[at + 2] = y.value;
    _next = (_next + 1) % _samples;
  }

  bool movedSince(double since, double distance) {
    for (var at = 0; at < _trail.length; at += 3) {
      if (_trail[at] < since) continue;
      if ((Offset(_trail[at + 1], _trail[at + 2]) - center).distance > distance) return true;
    }
    return false;
  }

  Object? _painted;
  Object? _drawn;

  /// Repaints what has changed since the last frame, and nothing else.
  void refresh(double outline, double back) {
    final face = (size.value, outline, ring.value, trade.value, badge.value, swap.value, glow.value, back);
    if (face != _painted) {
      _painted = face;
      this.face.ping();
    }
    // Only an app's picture follows the disc; an icon keeps its size
    final picture = (swap.value, found.action.icon is AppActionIcon ? size.value : 0.0);
    if (picture != _drawn) {
      _drawn = picture;
      icon.ping();
    }
  }

  void dispose() {
    face.dispose();
    icon.dispose();
    label.dispose();
  }
}

enum MarkKind {
  /// Past the end of a row with room.
  plus,

  /// In the middle of a row with nothing in it.
  rowPlus,

  /// An empty place round the dial.
  place,

  /// Where the button in the air would land.
  gap,
}

class BoardMark {
  BoardMark(this.id, this.kind, this.pos, Offset center, double size)
    : x = Anim(center.dx),
      y = Anim(center.dy),
      size = Anim(size);

  final String id;
  final MarkKind kind;

  /// Where a tap on it adds a button.
  ButtonPos pos;

  final Anim x;
  final Anim y;
  final Anim size;
  final pop = Anim.scale(1);
  final alpha = Anim.alpha(0);
  bool exiting = false;

  final face = Repaint();
  final transform = Matrix4.identity();
  late final anims = [x, y, size, pop, alpha];

  Offset get center => Offset(x.value, y.value);
  double _painted = -1;

  void refresh() {
    if (size.value == _painted) return;
    _painted = size.value;
    face.ping();
  }

  void dispose() => face.dispose();
}

/// Where a dragged button would go if it were let go.
@immutable
sealed class DropTarget {
  const DropTarget();
}

/// Back where it came from.
final class DropHome extends DropTarget {
  const DropHome();

  @override
  bool operator ==(Object other) => other is DropHome;

  @override
  int get hashCode => 0;

  @override
  String toString() => 'home';
}

/// Into a row with room, before the button now at [pos].
final class DropInRow extends DropTarget {
  const DropInRow(this.pos);
  final ButtonPos pos;

  @override
  bool operator ==(Object other) => other is DropInRow && other.pos == pos;

  @override
  int get hashCode => Object.hash(1, pos);

  @override
  String toString() => 'row $pos';
}

/// Changing places with the button at [pos].
final class DropTrade extends DropTarget {
  const DropTrade(this.pos);
  final ButtonPos pos;

  @override
  bool operator ==(Object other) => other is DropTrade && other.pos == pos;

  @override
  int get hashCode => Object.hash(2, pos);

  @override
  String toString() => 'trade $pos';
}

/// Into an empty place round the dial.
final class DropOnPlace extends DropTarget {
  const DropOnPlace(this.index);
  final int index;

  @override
  bool operator ==(Object other) => other is DropOnPlace && other.index == index;

  @override
  int get hashCode => Object.hash(3, index);

  @override
  String toString() => 'place $index';
}
