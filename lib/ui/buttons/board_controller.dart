/// The button editor: what is being edited, where everything is heading, and the
/// one clock that moves it. State changes at once; the springs only chase it.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../core/action_finder.dart';
import '../../core/button_actions.dart';
import '../../core/button_layout.dart';
import '../../core/haptics.dart';
import 'board_model.dart';
import 'board_motion.dart';
import 'button_picker.dart';
import 'slots.dart';

/// What the board needs from the screen it lies on.
abstract class BoardHost {
  Board places(ButtonLayout layout, {bool moreRows = false, bool editing = false});

  ResolvedAction resolve(String id, ButtonLayout layout);

  ScrollController get scroll;

  /// Covers the scroll content, so its coordinates are the board's.
  BuildContext? get surface;

  /// The screen the dragged button is drawn over.
  BuildContext? get root;

  bool get reduceMotion;

  /// What the pinned header and the system bar cover of the visible content.
  EdgeInsets get covered;

  /// The room the line under "More rows" takes.
  double get warningHeight;

  /// Stores [layout] as soon as it is so, without touching the remote.
  void persist(ButtonLayout layout);

  /// Saves [layout] and draws the real remote with it.
  void save(ButtonLayout layout);

  /// The board has nothing left to show and can go.
  void finished();

  /// A message with Undo, which goes back to [undoTo].
  void note(String text, ButtonLayout undoTo);

  /// Takes the message away: after Cancel or Done its Undo would only confuse.
  void clearNote();

  /// A message with nothing to take back.
  void say(String text);

  Future<void> pick(
    PickMode mode, {
    required List<String> Function() onRemote,
    required PickResult Function(String id, [String? name]) onPick,
    required VoidCallback onClosing,
    required VoidCallback onClosed,
    VoidCallback? onUndo,
  });
}

enum BoardMode {
  /// Built ahead of the editor and not shown.
  waiting,

  /// The editor, with all its controls.
  edit,

  /// One change from Undo, played over the plain remote.
  change,

  /// On the way back to the plain remote.
  leaving,

  done,
}

class _Drag {
  _Drag(this.cell, this.from, this.base, this.grab);

  final BoardCell cell;
  final ButtonPos from;

  /// The layout at pick-up, which every place it is tried in starts from.
  final ButtonLayout base;

  /// From the finger to the disc's middle, as it was taken.
  final Offset grab;

  /// Closes the gap the slop left and lifts the button past the finger.
  final dx = Anim(0);
  final dy = Anim(0);

  Offset finger = Offset.zero;
  Offset global = Offset.zero;
  DropTarget target = const DropHome();
  DropTarget? pending;
  double pendingSince = 0;

  final tracker = VelocityTracker.withKind(PointerDeviceKind.touch);
  double movedAt = 0;
  double speed = 0;
  Offset velocity = Offset.zero;
  Duration? stamp;
  Offset? last;

  double? edgeSince;
  double? startY;
  bool clearOfEdge = false;

  /// Where on the screen the finger came down, and whether it has gone anywhere
  /// since.
  Offset cameDown = Offset.zero;
  bool still = true;

  /// Where the gap would sit in each row, worked out once.
  final gaps = <(Zone, int), List<double>>{};
}

class BoardController extends ChangeNotifier {
  BoardController(
    this.host,
    TickerProvider vsync,
    ButtonLayout entry, {
    required bool editing,
    bool waiting = false,
  }) : original = entry,
       _layout = entry,
       mode = waiting ? BoardMode.waiting : BoardMode.change {
    _ticker = vsync.createTicker(_tick);
    real = host.places(entry);
    places = real;
    footerTop = Level(real.footerTop);
    _footer.jump(real.footerTop);
    extent = real.contentHeight;
    _initial = true;
    _retarget(real);
    _initial = false;
    if (editing && !waiting) begin();
  }

  /// The editor, from here on.
  void begin() {
    mode = BoardMode.edit;
    // An empty row added on the way in would move every button
    moreRows = original.topRows.length > 1 && original.bottomRows.length > 1;
    _enter();
    notifyListeners();
  }

  final BoardHost host;

  /// The layout when the board opened, for Cancel.
  final ButtonLayout original;

  ButtonLayout _layout;
  ButtonLayout get layout => _layout;

  // Kept at once, so an app closed mid-edit loses nothing
  set layout(ButtonLayout next) {
    if (identical(next, _layout)) return;
    _layout = next;
    host.persist(next);
    // Its Undo goes back to before this change too, which it does not say
    host.clearNote();
  }

  bool moreRows = false;
  BoardMode mode;

  /// Where the real remote has everything, and where the board has it now.
  late Board real;
  late Board places;

  /// Pings on every frame something moved.
  final frame = Repaint();

  final cells = <int, BoardCell>{};
  final marks = <String, BoardMark>{};

  final titleLevel = Level(1);
  final headerLevel = Level(0);
  final footerLevel = Level(0);
  final dialShift = Level(0);
  final shortcutShift = Level(0);
  late final Level footerTop;
  final veilLevel = Level(0);

  final _title = Anim.alpha(1);
  final _header = Anim.alpha(0);
  final _footerAlpha = Anim.alpha(0);
  final _veil = Anim.alpha(0);
  final _outline = Anim.alpha(0);
  final _dial = Anim(0);
  final _shortcuts = Anim(0);
  final _footer = Anim(0);
  final _back = Anim.alpha(0);
  final wiggle = Ramp();

  double get outline => _outline.value;

  /// How far a back swipe held halfway has faded the editor's controls.
  double get back => _back.value;

  /// The height the scroll content needs.
  double extent = 0;
  double _extentAfter = 0;

  late final Ticker _ticker;
  double _clock = 0;
  Duration _last = Duration.zero;
  double _guardUntil = 0;
  double _leaveBy = 0;
  double _ticked = -1;
  bool _initial = false;
  bool _picking = false;
  bool _hidden = false;
  bool _disposed = false;
  Timer? _idle;
  Timer? _rest;
  Duration? _slept;
  bool _asleep = false;
  int _numbers = 0;

  _Drag? _drag;
  BoardCell? get dragged => _drag?.cell;

  // The finger that held a button on the remote. The gesture that saw it there
  // is over, so the drag follows it through the router every pointer takes
  int? _heldPointer;
  Offset _heldFrom = Offset.zero;
  bool _heldMoved = false;

  /// The button a screen reader is to land on, by its key.
  int? focus;

  /// The last one picked up, drawn above whatever else is in the air.
  BoardCell? top;
  DropTarget? get target => _drag?.target;

  bool get editing => mode == BoardMode.edit;
  bool get reduce => host.reduceMotion;
  bool get changed => !layout.sameIds(original);

  // ---------------------------------------------------------------------
  // The clock
  // ---------------------------------------------------------------------

  void _wake() {
    if (_disposed || _ticker.isActive) return;
    _rest?.cancel();
    _last = Duration.zero;
    _ticker.start();
  }

  // A running ticker has every frame drawn, whether anything moved or not, so
  // the wiggle alone sleeps through half of a fast screen's frames
  void _sleep() {
    _ticker.stop();
    _slept = SchedulerBinding.instance.currentFrameTimeStamp;
    _rest = Timer(BoardMotion.wiggleRest, _wake);
  }

  Iterable<Anim> get _globals => [_title, _header, _footerAlpha, _veil, _outline, _dial, _shortcuts, _footer, _back];

  bool get _moving =>
      _globals.any((a) => a.active) ||
      cells.values.any((c) => c.rename != null || c.anims.any((a) => a.active)) ||
      marks.values.any((m) => m.anims.any((a) => a.active));

  void _tick(Duration elapsed) {
    var dt = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    final slept = _slept;
    if (slept != null) {
      _slept = null;
      final since = SchedulerBinding.instance.currentFrameTimeStamp - slept;
      dt += (since.inMicroseconds / 1e6).clamp(0.0, 0.1);
    }
    _clock += dt;

    final drag = _drag;
    if (drag != null) _dragTick(drag, dt);
    for (final anim in _globals) {
      anim.step(_clock);
    }
    _rideAlong();
    for (final cell in cells.values) {
      for (final anim in cell.anims) {
        anim.step(_clock);
      }
      cell.remember(_clock);
    }
    for (final cell in cells.values) {
      if (cell.rename case (final at, final spot)? when _clock >= at) {
        cell.rename = null;
        _setName(cell, spot);
      }
    }
    for (final mark in marks.values) {
      for (final anim in mark.anims) {
        anim.step(_clock);
      }
    }
    wiggle.step(_clock, dt);

    var structure = false;
    cells.removeWhere((_, c) {
      final gone = c.exiting && !c.alpha.active && !c.pop.active;
      if (gone) c.dispose();
      structure |= gone;
      return gone;
    });
    marks.removeWhere((_, m) {
      final gone = m.exiting && !m.alpha.active && !m.pop.active;
      if (gone) m.dispose();
      structure |= gone;
      return gone;
    });
    for (final cell in cells.values) {
      if (cell.lifted && _drag?.cell != cell && !cell.x.active && !cell.y.active && !cell.lift.active) {
        cell.lifted = false;
        structure = true;
      }
    }

    final moving = _moving;
    final busy = moving || _drag != null || structure;
    _paint();

    if (mode == BoardMode.leaving && (!moving || _clock >= _leaveBy)) {
      _finish();
      return;
    }
    if (mode == BoardMode.change && !moving && !_picking) {
      _finish();
      return;
    }
    if (!busy && _extentAfter != extent) {
      extent = _extentAfter;
      structure = true;
    }
    if (structure) notifyListeners();
    if (busy || wiggle.active || mode != BoardMode.edit) return;
    if (wiggle.value > 0) {
      _sleep();
    } else if (_clock >= _guardUntil) {
      _ticker.stop();
    }
  }

  /// Puts the current values on screen.
  void _paint() {
    final keep = 1 - 0.5 * _back.value;
    final amplitude = wiggle.value * (1 - _back.value);
    for (final cell in cells.values) {
      if (amplitude > 0) {
        final (angle, bob) = wiggleAt(cell.number, _clock, amplitude);
        cell.angle = angle;
        cell.bob = bob;
      } else {
        cell.angle = 0;
        cell.bob = 0;
      }
      cell.refresh(_outline.value, _back.value);
    }
    for (final mark in marks.values) {
      mark.refresh();
    }
    titleLevel.value = _title.value.clamp(0, 1);
    headerLevel.value = _header.value.clamp(0, 1);
    footerLevel.value = _footerAlpha.value.clamp(0, 1);
    veilLevel.value = (_veil.value * keep).clamp(0.0, 1.0);
    dialShift.value = _dial.value;
    shortcutShift.value = _shortcuts.value;
    footerTop.value = _footer.value;
    frame.ping();
  }

  void _finish() {
    if (mode == BoardMode.done) return;
    mode = BoardMode.done;
    _ticker.stop();
    _idle?.cancel();
    _rest?.cancel();
    dialShift.value = 0;
    shortcutShift.value = 0;
    extent = host.places(layout).contentHeight;
    host.save(layout);
    notifyListeners();
    host.finished();
  }

  // ---------------------------------------------------------------------
  // Entering and leaving
  // ---------------------------------------------------------------------

  void _enter() {
    final now = _clock;
    final still = reduce;
    _title.fade(0, now);
    _header.fade(1, now, delay: still ? 0 : BoardMotion.headerDelay);
    _veil.fade(BoardMotion.veil, now);
    _outline.fade(1, now);
    _footerAlpha.fade(1, now, delay: still ? 0 : BoardMotion.marksDelay);
    var i = 0;
    for (final cell in _inReadingOrder) {
      if (!_hasBadge(cell)) continue;
      if (still) {
        cell.badge.fade(1, now);
      } else {
        final delay = math.min(BoardMotion.badgeDelay + BoardMotion.badgeStep * i++, BoardMotion.badgeLast);
        cell.badge.spring(1, BoardMotion.pop, now, delay: delay);
      }
    }
    _retarget(
      host.places(layout, moreRows: moreRows, editing: true),
      marksDelay: still ? 0 : BoardMotion.marksDelay,
    );
    if (!still) wiggle.to(1, now, BoardMotion.wiggleIn, delay: BoardMotion.wiggleDelay);
    touched();
    _paint();
    _wake();
  }

  Iterable<BoardCell> get _inReadingOrder =>
      cells.values.toList()..sort((a, b) {
        final byRow = (a.y.target - b.y.target);
        return byRow.abs() > 20 ? byRow.sign.toInt() : a.x.target.compareTo(b.x.target);
      });

  // The only Power can move but never go
  bool _hasBadge(BoardCell cell) =>
      cell.button.id != ButtonActions.power || layout.ids.where((id) => id == ButtonActions.power).length > 1;

  bool canRemove(BoardCell cell) => _hasBadge(cell);

  /// Keeps what was changed.
  void done() {
    if (mode != BoardMode.edit) return;
    host.clearNote();
    _leave(BoardMotion.settle);
  }

  /// Puts everything back as it was, and leaves.
  void cancel() {
    if (mode != BoardMode.edit) return;
    host.clearNote();
    final spring = changed ? BoardMotion.page : BoardMotion.settle;
    layout = original;
    _leave(spring);
  }

  void _leave(SpringDescription move) {
    if (mode != BoardMode.edit) return;
    cancelDrag();
    final now = _clock;
    mode = BoardMode.leaving;
    moreRows = false;
    _idle?.cancel();
    wiggle.to(0, now, BoardMotion.wiggleLeave);
    for (final cell in cells.values) {
      cell.badge.fade(0, now);
      cell.press.fade(1, now);
    }
    // One after the other, as on the way in: they share a line
    _title.fade(1, now, delay: reduce ? 0 : BoardMotion.headerDelay);
    _header.fade(0, now);
    _footerAlpha.fade(0, now);
    _veil.fade(0, now);
    _outline.fade(0, now);
    _back.fade(0, now);
    final next = host.places(layout);
    _retarget(next, move: move, popDelay: BoardMotion.popDelay);
    _leaveBy = now + BoardMotion.leaveMax;
    _scrollWithin(next.contentHeight);
    _wake();
    notifyListeners();
  }

  // Where the page goes while rows come or go: (offset, offset, footer, footer)
  (double, double, double, double)? _ride;

  // What is left may be shorter than what was on screen
  void _scrollWithin(double content) {
    final scroll = host.scroll;
    if (!scroll.hasClients) return;
    final end = math.max(0.0, content - scroll.position.viewportDimension);
    if (scroll.offset > end) _scrollTo(end);
  }

  // On the footer's own spring, so that the two cannot drift apart and the
  // switch stays under the finger
  void _scrollTo(double end) {
    final offset = host.scroll.offset;
    if (reduce) {
      host.scroll.jumpTo(end);
    } else if ((_footer.target - _footer.value).abs() > 1) {
      _ride = (offset, end, _footer.value, _footer.target);
    } else {
      host.scroll.animateTo(end, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
    }
  }

  void _rideAlong() {
    final ride = _ride;
    final scroll = host.scroll;
    if (ride == null || !scroll.hasClients) return;
    final (from, to, start, stop) = ride;
    final share = ((_footer.value - start) / (stop - start)).clamp(0.0, 1.0);
    scroll.jumpTo((from + (to - from) * share).clamp(0.0, scroll.position.maxScrollExtent));
    if (!_footer.active) _ride = null;
  }

  // ---------------------------------------------------------------------
  // Heading for a new place
  // ---------------------------------------------------------------------

  /// Sends every cell and mark to where [next] has it.
  void _retarget(
    Board next, {
    SpringDescription move = BoardMotion.settle,
    double moveDelay = 0,
    double popDelay = 0,
    double marksDelay = 0,
    bool morph = false,
    Map<int, (SpringDescription, Offset)> landing = const {},
  }) {
    // Names that have to go fade first, then the rows close up
    if (next.bare.length > places.bare.length) moveDelay = math.max(moveDelay, BoardMotion.popDelay);
    places = next;
    final now = _clock;
    final still = reduce;
    final seen = <int>{};
    var arrivals = 0;
    var far = false;
    final wanted = {
      for (final spot in next.spots)
        if (spot.button.id.isNotEmpty) spot.button.key,
    };

    // A dropped button and its partner share a spring, so they arrive together
    // however far each of them has to go
    final long = next.spots.any(
      (s) =>
          landing.containsKey(s.button.key) &&
          (s.center - (cells[s.button.key]?.center ?? s.center)).distance > BoardMotion.longTrip,
    );

    for (final spot in next.spots) {
      if (spot.button.id.isEmpty) continue;
      final key = spot.button.key;
      seen.add(key);
      var cell = cells[key];
      double? swapping;
      if (cell == null && morph) {
        final old = cells.entries
            .where((e) => e.value.pos == spot.pos && !e.value.exiting && !wanted.contains(e.key))
            .firstOrNull;
        if (old != null) {
          cell = cells.remove(old.key)!;
          cells[key] = cell;
          cell.before = cell.found;
          cell.button = spot.button;
          cell.found = host.resolve(spot.button.id, layout);
          cell.swap.jump(0);
          swapping = still ? 0 : popDelay + BoardMotion.swapDelay;
          cell.swap.fade(1, now, delay: swapping);
        }
      }
      if (cell == null) {
        cell = cells[key] = BoardCell(
          spot.button,
          spot.pos,
          _numbers++,
          host.resolve(spot.button.id, layout),
          spot.center,
          spot.disc,
        );
        cell.name = spot.name;
        cell.nameBox = spot.nameBox;
        cell.nameGap = spot.nameGap;
        cell.nameAlpha.jump(spot.name == null ? 0 : 1);
        if (!_initial) {
          final step = mode == BoardMode.leaving ? 0 : math.min(arrivals++, BoardMotion.addSteps);
          final delay = popDelay + step * BoardMotion.addStep;
          cell.alpha.jump(0);
          cell.alpha.fade(1, now, delay: still ? 0 : delay);
          if (!still) {
            cell.pop.jump(BoardMotion.enterScale);
            cell.pop.spring(1, BoardMotion.pop, now, delay: delay);
          }
          if (editing && _hasBadge(cell)) {
            still ? cell.badge.jump(1) : cell.badge.spring(1, BoardMotion.pop, now, delay: delay);
          }
        }
        continue;
      }
      if (cell.exiting) {
        cell.exiting = false;
        cell.alpha.fade(1, now, delay: still ? 0 : popDelay);
        still ? cell.pop.jump(1) : cell.pop.spring(1, BoardMotion.pop, now, delay: popDelay);
        if (editing && _hasBadge(cell)) cell.badge.spring(1, BoardMotion.pop, now, delay: popDelay);
      }
      cell.pos = spot.pos;
      final held = _drag?.cell == cell;
      final from = cell.center;
      if (still) {
        if (!held) {
          if ((spot.center - from).distance > 1) {
            cell.alpha.jump(0);
            cell.alpha.fade(1, now);
          }
          cell.x.jump(spot.center.dx);
          cell.y.jump(spot.center.dy);
        }
        cell.size.jump(spot.disc);
      } else {
        if (!held) {
          final land = landing[key];
          if (land != null) {
            final spring = long ? BoardMotion.page : land.$1;
            cell.x.spring(spot.center.dx, spring, now, velocity: land.$2.dx);
            cell.y.spring(spot.center.dy, spring, now, velocity: land.$2.dy);
          } else {
            cell.x.spring(spot.center.dx, move, now, delay: moveDelay);
            cell.y.spring(spot.center.dy, move, now, delay: moveDelay);
          }
          far |= (spot.center - from).distance > BoardMotion.guardMove;
        }
        cell.size.spring(spot.disc, BoardMotion.settle, now, delay: moveDelay);
      }
      _rename(cell, spot, moveDelay, swapping);
    }

    for (final entry in cells.entries) {
      final cell = entry.value;
      if (editing && !_initial && cell.button.id == ButtonActions.power && _drag?.cell != cell) {
        final on = _hasBadge(cell) ? 1.0 : 0.0;
        if (cell.badge.target != on) still ? cell.badge.jump(on) : cell.badge.spring(on, BoardMotion.pop, now);
      }
      if (seen.contains(entry.key) || cell.exiting) continue;
      cell.exiting = true;
      cell.alpha.fade(0, now);
      if (!still) cell.pop.fade(BoardMotion.exitScale, now);
    }

    _retargetMarks(next, move: move, delay: marksDelay, moveDelay: moveDelay);

    final dial = next.dialTop - real.dialTop;
    final shortcuts = next.shortcutsTop - real.shortcutsTop;
    for (final (anim, to) in [(_dial, dial), (_shortcuts, shortcuts), (_footer, next.footerTop)]) {
      still ? anim.jump(to) : anim.spring(to, move, now, delay: moveDelay);
    }

    final needed = math.max(real.contentHeight, _contentHeight(next));
    extent = math.max(extent, needed);
    _extentAfter = needed;
    if (far) _guardUntil = _clock + moveDelay + BoardMotion.guardTime * 2;
  }

  double _contentHeight(Board next) {
    if (!editing) return next.contentHeight;
    final footer = contentBottom + (moreRows ? host.warningHeight : 0);
    // A navigation bar with buttons is solid, so the footer has to clear it
    final bar = host.covered.bottom > 34 ? host.covered.bottom : 0.0;
    return next.footerTop + footer + bar;
  }

  /// [swapping] is when the button's icon changes over, which its name does with
  /// it.
  void _rename(BoardCell cell, Spot spot, double delay, [double? swapping]) {
    final now = _clock;
    final held = _drag?.cell == cell;
    final waiting = cell.rename;
    cell.rename = null;
    if (spot.name == null) {
      // The names go a moment before the rows close up
      cell.nameAlpha.fade(0, now, delay: swapping ?? math.max(0, delay - BoardMotion.popDelay));
      return;
    }
    if (waiting != null && waiting.$2.name == spot.name) {
      cell.rename = (waiting.$1, spot);
      return;
    }
    if (swapping != null && cell.nameAlpha.target > 0 && spot.name != cell.name) {
      cell.rename = (now + swapping, spot);
      return;
    }
    _setName(cell, spot);
    if (!held) cell.nameAlpha.fade(1, now, delay: cell.nameAlpha.target == 0 ? math.max(0.1, swapping ?? 0) : 0);
  }

  void _setName(BoardCell cell, Spot spot) {
    if (spot.name == cell.name && spot.nameBox == cell.nameBox && spot.nameGap == cell.nameGap) return;
    cell.name = spot.name;
    cell.nameBox = spot.nameBox;
    cell.nameGap = spot.nameGap;
    cell.label.ping();
  }

  Map<String, (MarkKind, ButtonPos, Offset, double)> _marksFor(Board next) {
    final wanted = <String, (MarkKind, ButtonPos, Offset, double)>{};
    if (!editing) return wanted;
    final width = next.dialCenter.dx * 2;
    for (final row in next.rows) {
      if (row.count >= ButtonLayout.maxPerRow) continue;
      final pos = ButtonPos(row.zone, row.row, row.count);
      final id = '${row.zone.name}${row.row}';
      if (row.count == 0) {
        wanted['row:$id'] = (MarkKind.rowPlus, pos, Offset(width / 2, row.top + row.disc / 2), 40);
        continue;
      }
      // The plus sits in the margin that is free beside the row, which never
      // moves for it
      final margin = width - row.right;
      final size = (margin - 3).clamp(16.0, 40.0);
      final x = row.right + math.min((margin - size) / 2, BoardMotion.plusGap) + size / 2;
      wanted['plus:$id'] = (MarkKind.plus, pos, Offset(x, row.centerY), size);
    }
    for (final spot in next.spots) {
      if (spot.pos.zone == Zone.dial && spot.button.id.isEmpty) {
        wanted['dial:${spot.pos.index}'] = (MarkKind.place, spot.pos, spot.center, dialButton);
      }
    }
    final drag = _drag;
    if (drag != null) {
      final home = drag.target is DropTrade;
      final spot = home ? real.spots.where((s) => s.pos == drag.from).firstOrNull : null;
      final at = home
          ? next.spots.where((s) => s.pos == drag.from).firstOrNull ?? spot
          : next.spots.where((s) => s.button.key == drag.cell.button.key).firstOrNull;
      if (at != null) {
        // A new id for a new place: it fades in there and never slides
        wanted['gap:${at.center.dx.round()},${at.center.dy.round()}'] = (MarkKind.gap, at.pos, at.center, at.disc);
      }
    }
    return wanted;
  }

  void _retargetMarks(Board next, {required SpringDescription move, double delay = 0, double moveDelay = 0}) {
    final now = _clock;
    final still = reduce;
    final wanted = _marksFor(next);
    for (final MapEntry(key: id, value: (kind, pos, center, size)) in wanted.entries) {
      var mark = marks[id];
      if (mark == null) {
        mark = marks[id] = BoardMark(id, kind, pos, center, size);
        // A plus that comes back to a row that was full waits for the row
        final wait = delay > 0 ? delay : (kind == MarkKind.plus && !_initial ? 0.1 : 0.0);
        mark.alpha.fade(1, now, delay: still ? 0 : wait);
        if (!still && kind != MarkKind.gap) {
          mark.pop.jump(0.5);
          mark.pop.spring(1, BoardMotion.pop, now, delay: wait);
        }
        continue;
      }
      mark.pos = pos;
      if (mark.exiting) {
        mark.exiting = false;
        mark.alpha.fade(1, now);
        still ? mark.pop.jump(1) : mark.pop.spring(1, BoardMotion.pop, now);
      }
      if (still) {
        mark.x.jump(center.dx);
        mark.y.jump(center.dy);
        mark.size.jump(size);
      } else {
        mark.x.spring(center.dx, move, now, delay: moveDelay);
        mark.y.spring(center.dy, move, now, delay: moveDelay);
        mark.size.spring(size, BoardMotion.settle, now, delay: moveDelay);
      }
    }
    for (final mark in marks.values) {
      if (wanted.containsKey(mark.id) || mark.exiting) continue;
      mark.exiting = true;
      mark.alpha.fade(0, now);
      if (!still && mark.kind != MarkKind.gap) mark.pop.fade(0, now);
    }
  }

  // ---------------------------------------------------------------------
  // Changes
  // ---------------------------------------------------------------------

  /// Plays the way from the current layout to [next].
  void apply(
    ButtonLayout next, {
    bool? moreRows,
    SpringDescription move = BoardMotion.settle,
    double moveDelay = 0,
    double popDelay = 0,
    bool morph = true,
  }) {
    if (mode == BoardMode.done || mode == BoardMode.leaving) return;
    cancelDrag();
    layout = next;
    this.moreRows = editing && (moreRows ?? this.moreRows);
    _retarget(
      host.places(next, moreRows: this.moreRows, editing: editing),
      move: move,
      moveDelay: moveDelay,
      popDelay: popDelay,
      marksDelay: popDelay,
      morph: morph,
    );
    _scrollWithin(editing ? _extentAfter : places.contentHeight);
    _wake();
    notifyListeners();
  }

  /// A change from Undo, played over the plain remote.
  void change(ButtonLayout next) {
    final removed = next.ids.length < layout.ids.length;
    final added = next.ids.length > layout.ids.length;
    apply(
      next,
      moveDelay: removed ? BoardMotion.closeUpDelay : 0,
      popDelay: added ? BoardMotion.popDelay : 0,
    );
  }

  // A finger aimed at what was there before must not hit what has just slid under it
  bool _settled(BoardCell cell) => !cell.movedSince(_clock - BoardMotion.guardTime, BoardMotion.guardMove);

  /// The minus.
  bool remove(int key) {
    final cell = cells[key];
    if (!editing || _drag != null || cell == null || cell.exiting || !_hasBadge(cell)) return false;
    if (!_settled(cell)) return false;
    final next = layout.remove(cell.pos);
    if (identical(next, layout)) return false;
    final before = layout;
    final name = cell.found.action.name;
    Haptics.light();
    apply(next, moveDelay: BoardMotion.closeUpDelay);
    host.note('$name removed', before);
    return true;
  }

  void reset() {
    if (!editing) return;
    final next = ButtonLayout.defaults.keeping(layout);
    if (next.sameIds(layout) && !moreRows) return;
    final before = layout;
    Haptics.light();
    apply(next, moreRows: false, move: BoardMotion.page, popDelay: BoardMotion.resetPopDelay, morph: false);
    host.note('The normal remote is back', before);
  }

  /// The message lies over the footer, which fades out below it and back.
  void underMessage(bool shown) {
    if (!editing) return;
    _footerAlpha.fade(shown ? 0 : 1, _clock, delay: shown || reduce ? 0 : BoardMotion.headerDelay);
    _wake();
  }

  void setMoreRows(bool on) {
    if (!editing || on == moreRows) return;
    Haptics.light();
    apply(
      layout,
      moreRows: on,
      moveDelay: on ? BoardMotion.moreRowsDelay : 0,
      popDelay: on ? BoardMotion.moreRowsPopDelay : 0,
    );
    final scroll = host.scroll;
    if (!on || !scroll.hasClients) return;
    void toEnd() {
      final end = _extentAfter - scroll.position.viewportDimension;
      if (end > scroll.offset) _scrollTo(end);
    }

    // Without motion there is no later frame for the taller page
    reduce ? WidgetsBinding.instance.addPostFrameCallback((_) => _disposed ? null : toEnd()) : toEnd();
  }

  /// Moves a button one step for a screen reader, which cannot drag.
  void moveTo(int key, ButtonPos to) {
    final cell = cells[key];
    if (!editing || cell == null) return;
    final next = layout.move(cell.pos, to).$1;
    if (identical(next, layout)) return;
    Haptics.light();
    apply(next, morph: false);
  }

  // ---------------------------------------------------------------------
  // The list
  // ---------------------------------------------------------------------

  /// [held] when the finger had it a little off the board, which is not a button
  /// that slid under it.
  void openSwap(int key, {bool held = false}) {
    final cell = cells[key];
    if (!editing || _picking || cell == null || cell.exiting || !(held || _settled(cell))) return;
    // Every pick would be turned down
    if (!_hasBadge(cell)) {
      Haptics.medium();
      host.say('Power stays. Drag it to move it.');
      return;
    }
    _open(PickSwap(cell.button.id), cell.pos);
  }

  void openAt(ButtonPos pos) {
    if (!editing || _picking) return;
    final empty = pos.zone == Zone.dial;
    // A dial place takes one button, so picking for it closes the list
    _open(empty ? const PickSwap('') : const PickAdd(), pos);
  }

  void _open(PickMode pick, ButtonPos pos) {
    _picking = true;
    Haptics.light();
    final now = _clock;
    final before = layout;
    // The button being swapped stays ringed while the list is up
    final chosen = pick is PickSwap ? layout.buttons.where((b) => b.$1 == pos).firstOrNull?.$2.key : null;
    cells[chosen]?.ring.fade(1, now);
    wiggle.to(0, now, BoardMotion.wiggleOut);
    _veil.fade(BoardMotion.listVeil, now);
    _wake();
    // As it was before the last button the list added
    ButtonLayout? last;

    PickResult picked(String id, [String? name]) {
      final ButtonLayout next;
      if (pos.zone == Zone.dial) {
        next = layout.at(pos) == '' ? layout.add(Zone.dial, 0, pos.index, id, name) : layout.replace(pos, id, name);
      } else if (pick is PickAdd) {
        final rows = pos.zone == Zone.top ? layout.topRows : layout.bottomRows;
        final end = pos.row < rows.length ? rows[pos.row].length : 0;
        next = layout.add(pos.zone, pos.row, end, id, name);
      } else {
        next = layout.replace(pos, id, name);
      }
      if (identical(next, layout)) {
        if (pick is PickSwap) return PickResult.landed;
        Haptics.medium();
        return PickResult.rowFull;
      }
      Haptics.light();
      // The remote shows it when the page is on its way out
      last = layout;
      layout = next;
      return PickResult.landed;
    }

    unawaited(
      host.pick(
        pick,
        onRemote: () => layout.ids,
        onPick: picked,
        onClosing: () {
          for (final cell in cells.values) {
            if (cell != _drag?.cell) cell.ring.fade(0, _clock);
          }
          _listClosing(pos, before);
          // A plus may be tapped while the list is still leaving
          _picking = false;
        },
        onClosed: _wake,
        onUndo: pick is PickAdd
            ? () {
                layout = last ?? layout;
                last = null;
              }
            : null,
      ),
    );
  }

  void _listClosing(ButtonPos pos, ButtonLayout before) {
    if (mode != BoardMode.edit) return;
    // The clock stood still under the list; its time must not arrive in one step
    _ticker.stop();
    _slept = null;
    final now = _clock;
    _veil.fade(BoardMotion.veil, now);
    if (!layout.sameIds(before)) {
      final next = host.places(layout, moreRows: moreRows, editing: true);
      _reveal(next, pos);
      final scroll = host.scroll;
      final y = (next.row(pos.zone, pos.row)?.centerY ?? next.at(pos)?.center.dy ?? 0) -
          (scroll.hasClients ? scroll.offset : 0);
      final seen = BoardMotion.pagePast(y / next.height);
      _retarget(
        next,
        moveDelay: seen,
        // The row makes room first, then the new buttons pop into it
        popDelay: seen + BoardMotion.listPopDelay,
        marksDelay: seen,
        morph: true,
      );
    }
    if (!reduce) wiggle.to(1, now, BoardMotion.wiggleIn, delay: 0.3);
    touched();
    _wake();
    notifyListeners();
  }

  // Scrolls the changed row into view before the page shows the remote again
  void _reveal(Board next, ButtonPos pos) {
    final scroll = host.scroll;
    final row = pos.zone == Zone.dial ? null : next.row(pos.zone, pos.row);
    if (row == null || !scroll.hasClients) return;
    final top = host.covered.top;
    final bottom = scroll.position.viewportDimension - host.covered.bottom;
    final y = row.centerY - scroll.offset;
    if (y - row.disc < top) {
      scroll.jumpTo(math.max(0, row.centerY - row.disc - top));
    } else if (y + row.disc > bottom) {
      scroll.jumpTo(math.max(0, row.centerY + row.disc - bottom));
    }
  }

  // ---------------------------------------------------------------------
  // Touch
  // ---------------------------------------------------------------------

  /// Any touch keeps the wiggle going; half a minute without one stops it.
  void touched() {
    _idle?.cancel();
    if (mode != BoardMode.edit) return;
    if (_asleep && !reduce) {
      _asleep = false;
      wiggle.to(1, _clock, BoardMotion.wiggleIn);
      _wake();
    }
    _idle = Timer(BoardMotion.idle, () {
      _asleep = true;
      wiggle.to(0, _clock, BoardMotion.wiggleOut);
      _wake();
    });
  }

  void press(int key, bool down) {
    final cell = cells[key];
    if (cell == null) return;
    cell.press.fade(
      down ? BoardMotion.press : 1,
      _clock,
      length: down ? BoardMotion.pressIn : BoardMotion.pressOut,
    );
    _wake();
  }

  void pressMark(BoardMark mark, bool down) {
    if (mark.exiting) return;
    mark.pop.fade(
      down && !reduce ? BoardMotion.pressMark : 1,
      _clock,
      length: down ? BoardMotion.pressIn : BoardMotion.pressOut,
    );
    _wake();
  }

  /// [down] is where the finger came down and [at] where it is, both on the
  /// board. [held] is the size the button was drawn at where it was held, which
  /// the lift goes on from.
  bool pickUp(int key, Offset down, Offset at, Offset global, {double? held}) {
    final cell = cells[key];
    if (!editing || _picking || _drag != null || cell == null || cell.exiting) return false;
    final drag = _drag = _Drag(cell, cell.pos, layout, cell.center - down)
      ..finger = at
      ..global = global;
    drag.cameDown = global - (at - down);
    drag.still = (at - down).distance <= BoardMotion.slop;
    drag.startY = (host.root?.findRenderObject() as RenderBox?)?.globalToLocal(global).dy;
    final now = _clock;
    final still = reduce;
    drag.dx.jump(down.dx - at.dx);
    drag.dy.jump(down.dy - at.dy);
    if (held != null) {
      cell.lift.jump(held);
      cell.glow.jump(1);
      cell.glow.fade(0, now, length: BoardMotion.pressOut);
    }
    if (still) {
      cell.lift.fade(1, now);
      drag.dx.jump(0);
      drag.dy.jump(-BoardMotion.rise);
    } else {
      drag.dx.spring(0, BoardMotion.settle, now);
      drag.dy.spring(-BoardMotion.rise, BoardMotion.settle, now);
      cell.lift.spring(BoardMotion.lift, BoardMotion.pop, now);
    }
    cell.lifted = true;
    top = cell;
    _ride = null;
    cell.ring.fade(1, now);
    cell.badge.fade(0, now);
    if (cell.rename case (_, final spot)?) {
      cell.rename = null;
      _setName(cell, spot);
    }
    cell.nameAlpha.fade(0, now);
    cell.press.jump(1);
    _follow(drag);
    wiggle.to(0, now, BoardMotion.wiggleOut);
    // A hold has already been felt
    if (held == null) Haptics.medium();
    _retargetMarks(places, move: BoardMotion.settle);
    _wake();
    _paint();
    notifyListeners();
    return true;
  }

  Offset _onBoard(Offset global) {
    final root = host.root!.findRenderObject()! as RenderBox;
    return root.globalToLocal(global) + Offset(0, host.scroll.hasClients ? host.scroll.offset : 0);
  }

  /// A button held on the remote comes up under the finger that held it, which
  /// drags it on from there. [scale] is how large it was drawn there.
  void takeOver(int key, {required int pointer, required Offset global, required double scale}) {
    final at = _onBoard(global);
    if (!pickUp(key, at, at, global, held: scale)) return;
    _heldPointer = pointer;
    _heldFrom = global;
    _heldMoved = false;
    GestureBinding.instance.pointerRouter.addGlobalRoute(_heldEvent);
  }

  void _heldEvent(PointerEvent event) {
    if (event.pointer != _heldPointer) {
      // A second finger puts it back
      if (event is PointerDownEvent) cancelDrag();
      return;
    }
    if (event is PointerMoveEvent) {
      _heldMoved |= (event.position - _heldFrom).distance > BoardMotion.slop;
      dragTo(_onBoard(event.position), event.position, event.timeStamp);
    } else if (event is PointerUpEvent) {
      // Never moved: it goes back where it was, and the editor stays
      _heldMoved ? drop() : cancelDrag();
    } else if (event is PointerCancelEvent) {
      cancelDrag();
    }
  }

  void _letGoOfHeld() {
    if (_heldPointer == null) return;
    _heldPointer = null;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_heldEvent);
  }

  void _follow(_Drag drag) {
    drag.cell.x.jump(drag.finger.dx + drag.grab.dx + drag.dx.value);
    drag.cell.y.jump(drag.finger.dy + drag.grab.dy + drag.dy.value);
  }

  void dragTo(Offset at, Offset global, Duration stamp) {
    final drag = _drag;
    if (drag == null) return;
    final last = drag.last;
    final was = drag.stamp;
    if (last != null && was != null && stamp > was) {
      drag.speed = (global - last).distance / ((stamp - was).inMicroseconds / 1e6);
      drag.tracker.addPosition(stamp, global);
      drag.velocity = drag.tracker.getVelocity().pixelsPerSecond;
    }
    drag.last = global;
    drag.stamp = stamp;
    drag.movedAt = _clock;
    drag.finger = at;
    drag.global = global;
    if ((global - drag.cameDown).distance > BoardMotion.slop) drag.still = false;
    _follow(drag);
    _aim(drag);
    _wake();
    frame.ping();
  }

  void _dragTick(_Drag drag, double dt) {
    drag.dx.step(_clock);
    drag.dy.step(_clock);
    // A still finger sends no events
    if (_clock - drag.movedAt > 0.04) {
      drag.speed = 0;
      drag.velocity = Offset.zero;
    }
    _edgeScroll(drag, dt);
    _follow(drag);
    _aim(drag);
  }

  void _edgeScroll(_Drag drag, double dt) {
    // A finger that has not moved since it took hold must not set the page off
    if (drag.still) return;
    final scroll = host.scroll;
    final root = host.root?.findRenderObject() as RenderBox?;
    final surface = host.surface?.findRenderObject() as RenderBox?;
    if (!scroll.hasClients || scroll.position.maxScrollExtent <= 0 || root == null || surface == null) return;
    final y = root.globalToLocal(drag.global).dy;
    final top = host.covered.top + BoardMotion.edgeZone;
    final bottom = scroll.position.viewportDimension - host.covered.bottom - BoardMotion.edgeZone;
    final depth = y < top
        ? -math.min(1.0, (top - y) / BoardMotion.edgeZone)
        : y > bottom
        ? math.min(1.0, (y - bottom) / BoardMotion.edgeZone)
        : 0.0;
    // A button picked up already beside an edge does not set the page off until
    // it has left the edge, or gone further in
    final from = drag.startY ??= y;
    if (depth == 0) drag.clearOfEdge = true;
    if (depth == 0) {
      drag.edgeSince = null;
      return;
    }
    if (!drag.clearOfEdge && (y - from) * depth < BoardMotion.edgeStart) return;
    final since = drag.edgeSince ??= _clock;
    if (_clock - since < BoardMotion.edgeDelay) return;
    final to = (scroll.offset + BoardMotion.edgeSpeed * depth * depth.abs() * dt)
        .clamp(0.0, scroll.position.maxScrollExtent);
    if (to == scroll.offset) return;
    scroll.jumpTo(to);
    drag.finger = surface.globalToLocal(drag.global);
  }

  // ---------------------------------------------------------------------
  // Where a dragged button would go
  // ---------------------------------------------------------------------

  static (Zone, int)? _rowOf(DropTarget target, ButtonPos from) => switch (target) {
    DropInRow(:final pos) => (pos.zone, pos.row),
    DropTrade(:final pos) when pos.zone != Zone.dial => (pos.zone, pos.row),
    DropHome() when from.zone != Zone.dial => (from.zone, from.row),
    _ => null,
  };

  /// The candidate the dragged button's middle points at, and whether that is
  /// only because it is over nothing.
  (DropTarget, bool) _candidate(_Drag drag) {
    final at = drag.cell.center;
    final current = drag.target;
    final from = drag.from;
    final base = drag.base;

    for (var i = 0; i < ButtonLayout.dialSize; i++) {
      final spot = places.at(ButtonPos.dial(i));
      if (spot == null) continue;
      final away = (at - spot.center).distance;
      final home = from == ButtonPos.dial(i);
      if (home || base.dialPlaces[i].id.isEmpty) {
        final DropTarget here = home ? const DropHome() : DropOnPlace(i);
        if (away <= (current == here ? BoardMotion.placeLeave : BoardMotion.placeEnter)) return (here, false);
      } else {
        final here = DropTrade(ButtonPos.dial(i));
        final reach = spot.disc / 2 + (current == here ? BoardMotion.tradeLeave : BoardMotion.tradeEnter);
        if (away <= reach) return (here, false);
      }
    }

    final row = _rowUnder(drag, at);
    if (row == null) return (const DropHome(), true);
    final (zone, index) = row;
    final rows = zone == Zone.top ? base.topRows : base.bottomRows;
    final others = [
      if (index < rows.length)
        for (final (i, b) in rows[index].indexed)
          if (b.key != drag.cell.button.key) (i, b),
    ];

    if (others.length >= ButtonLayout.maxPerRow) {
      DropTarget? best;
      var nearest = double.infinity;
      for (final (i, b) in others) {
        final spot = places.of(b.key);
        if (spot == null) continue;
        final here = DropTrade(ButtonPos(zone, index, i));
        final away = (at - spot.center).distance;
        final reach = spot.disc / 2 + (current == here ? BoardMotion.tradeLeave : BoardMotion.tradeEnter);
        if (away <= reach && away < nearest) {
          best = here;
          nearest = away;
        }
      }
      if (best != null) return (best, false);
      final trading = current is DropTrade && current.pos.zone == zone && current.pos.row == index;
      return (trading ? const DropHome() : current, false);
    }

    final xs = drag.gaps[row] ??= _gapsOf(drag, zone, index);
    if (xs.isEmpty) return (current, false);
    var gap = switch (current) {
      DropInRow(:final pos) when pos.zone == zone && pos.row == index => pos.index,
      DropHome() when from.zone == zone && from.row == index => from.index,
      _ => _nearest(xs, at.dx),
    };
    gap = gap.clamp(0, xs.length - 1);
    while (gap < xs.length - 1 && at.dx > xs[gap] + BoardMotion.gapShare * (xs[gap + 1] - xs[gap])) {
      gap++;
    }
    while (gap > 0 && at.dx < xs[gap] - BoardMotion.gapShare * (xs[gap] - xs[gap - 1])) {
      gap--;
    }
    final home = from.zone == zone && from.row == index && gap == from.index;
    return (home ? const DropHome() : DropInRow(ButtonPos(zone, index, gap)), false);
  }

  static int _nearest(List<double> xs, double x) {
    var best = 0;
    for (var i = 1; i < xs.length; i++) {
      if ((xs[i] - x).abs() < (xs[best] - x).abs()) best = i;
    }
    return best;
  }

  List<double> _gapsOf(_Drag drag, Zone zone, int row) {
    final shown = drag.base.preview(drag.from, ButtonPos(zone, row, 0));
    final board = host.places(shown, moreRows: moreRows, editing: true);
    return [
      for (final spot in board.spots)
        if (spot.pos.zone == zone && spot.pos.row == row) spot.center.dx,
    ];
  }

  /// The row the dragged button is over. The one it is in already reaches past
  /// the middle line, so it cannot flicker between two.
  (Zone, int)? _rowUnder(_Drag drag, Offset at) {
    final above = places.at(const ButtonPos.dial(1))!.center.dy;
    final below = places.at(const ButtonPos.dial(4))!.center.dy;
    final bands = <(Zone, int), (double, double)>{};
    for (final zone in [Zone.top, Zone.bottom]) {
      final rows = places.rows.where((r) => r.zone == zone).toList();
      for (final (i, row) in rows.indexed) {
        final from = i > 0
            ? (rows[i - 1].centerY + row.centerY) / 2
            : zone == Zone.top
            ? row.centerY - row.disc / 2 - BoardMotion.outerReach
            : (below + row.centerY) / 2;
        final to = i < rows.length - 1
            ? (rows[i + 1].centerY + row.centerY) / 2
            : zone == Zone.top
            ? (above + row.centerY) / 2
            : row.centerY + row.disc / 2 + BoardMotion.outerReach;
        bands[(zone, row.row)] = (from, to);
      }
    }
    final current = _rowOf(drag.target, drag.from);
    final held = bands[current];
    if (held != null && at.dy >= held.$1 - BoardMotion.rowPast && at.dy < held.$2 + BoardMotion.rowPast) {
      return current;
    }
    return bands.entries.where((e) => at.dy >= e.value.$1 && at.dy < e.value.$2).firstOrNull?.key;
  }

  void _aim(_Drag drag, {bool release = false}) {
    var (candidate, outside) = _candidate(drag);
    if (candidate == drag.target) {
      drag.pending = null;
      return;
    }
    if (!release) {
      if (drag.speed > BoardMotion.tooFast) return;
      // The way to a row goes over the dial's buttons, which must not light up
      // one after the other
      if (candidate is DropTrade && drag.velocity.distance > BoardMotion.tradeFast) {
        if (drag.target is! DropTrade) {
          drag.pending = null;
          return;
        }
        candidate = const DropHome();
      }
      final dwell = outside
          ? BoardMotion.outsideDwell
          : candidate is DropTrade
          ? BoardMotion.tradeDwell
          : _rowOf(candidate, drag.from) != _rowOf(drag.target, drag.from) &&
                _rowOf(candidate, drag.from) != null
          ? BoardMotion.rowDwell
          : 0.0;
      if (drag.pending != candidate) {
        drag.pending = candidate;
        drag.pendingSince = _clock;
      }
      if (_clock - drag.pendingSince < dwell) return;
    }
    drag.pending = null;
    _show(drag, candidate, quiet: release);
  }

  /// Opens the way for [target].
  void _show(_Drag drag, DropTarget target, {required bool quiet}) {
    final was = drag.target;
    drag.target = target;
    final ButtonLayout shown = switch (target) {
      DropHome() || DropTrade() => drag.base,
      DropInRow(:final pos) => drag.base.preview(drag.from, pos),
      DropOnPlace(:final index) => drag.base.preview(drag.from, ButtonPos.dial(index)),
    };
    final now = _clock;
    for (final (old, on) in [(was, false), (target, true)]) {
      if (old is! DropTrade) continue;
      final key = _buttonAt(drag.base, old.pos)?.key;
      if (key != null) cells[key]?.trade.spring(on ? 1 : 0, BoardMotion.settle, now);
    }
    _retarget(host.places(shown, moreRows: moreRows, editing: true));
    if (!quiet && _clock - _ticked >= BoardMotion.tickGap) {
      _ticked = _clock;
      Haptics.selection();
    }
    notifyListeners();
  }

  static LayoutButton? _buttonAt(ButtonLayout layout, ButtonPos pos) =>
      layout.buttons.where((b) => b.$1 == pos).firstOrNull?.$2;

  /// Lets go: decided once more from where the button is now.
  void drop() {
    final drag = _drag;
    if (drag == null) return;
    _aim(drag, release: true);
    _land(drag, drag.target);
  }

  /// The drag is over with nothing done: back home.
  void cancelDrag({bool jump = false}) {
    final drag = _drag;
    if (drag == null) return;
    if (drag.target != const DropHome()) _show(drag, const DropHome(), quiet: true);
    drag.velocity = Offset.zero;
    _land(drag, const DropHome(), jump: jump);
  }

  void _land(_Drag drag, DropTarget target, {bool jump = false}) {
    _letGoOfHeld();
    _drag = null;
    final cell = drag.cell;
    final now = _clock;
    final next = switch (target) {
      DropHome() => drag.base,
      DropInRow(:final pos) => drag.base.move(drag.from, pos).$1,
      DropTrade(:final pos) => drag.base.swap(drag.from, pos),
      DropOnPlace(:final index) => drag.base.move(drag.from, ButtonPos.dial(index)).$1,
    };
    layout = next;
    var velocity = drag.velocity;
    if (velocity.distance > BoardMotion.landSpeedMax) {
      velocity *= BoardMotion.landSpeedMax / velocity.distance;
    }
    final partner = target is DropTrade ? _buttonAt(drag.base, target.pos)?.key : null;
    for (final other in cells.values) {
      other.trade.spring(0, BoardMotion.settle, now);
    }
    _retarget(
      host.places(next, moreRows: moreRows, editing: editing),
      landing: {
        cell.button.key: (BoardMotion.land, velocity),
        ?partner: (BoardMotion.land, Offset.zero),
      },
    );
    reduce ? cell.lift.jump(1) : cell.lift.spring(1, BoardMotion.settle, now);
    cell.ring.fade(0, now);
    if (cell.name != null && places.of(cell.button.key)?.name != null) cell.nameAlpha.fade(1, now);
    // The partner flies over the others too, and its name comes when it is there
    final other = cells[partner];
    if (other != null && !reduce) {
      other.lifted = true;
      if (other.nameAlpha.target > 0) {
        other.nameAlpha.fade(0, now);
        other.nameAlpha.fade(1, now, delay: BoardMotion.tradeNameDelay);
      }
    }
    _scrollWithin(_extentAfter);
    if (_hasBadge(cell)) cell.badge.spring(1, BoardMotion.pop, now);
    if (reduce) {
      cell.alpha.jump(0);
      cell.alpha.fade(1, now);
    }
    if (jump) {
      for (final other in cells.values) {
        for (final anim in other.anims) {
          anim.jump(anim.target);
        }
        other.lifted = false;
      }
    }
    if (!reduce) wiggle.to(1, now, BoardMotion.wiggleIn, delay: BoardMotion.wiggleBack);
    if (!next.sameIds(drag.base)) Haptics.light();
    touched();
    _wake();
    _paint();
    notifyListeners();
  }

  // ---------------------------------------------------------------------
  // Back, and the app going away
  // ---------------------------------------------------------------------

  /// A back swipe held at [progress].
  void previewBack(double progress) {
    _back.jump(progress.clamp(0, 1));
    _paint();
    _wake();
  }

  void cancelBack() {
    _back.spring(0, BoardMotion.settle, _clock);
    _wake();
  }

  /// [hidden] when nothing of the app is on screen, so nothing is animated.
  void appAway({required bool hidden}) {
    _hidden = hidden;
    cancelDrag(jump: hidden);
    wiggle.value = hidden ? 0 : wiggle.value;
    wiggle.to(0, _clock, BoardMotion.wiggleOut);
    _wake();
    _paint();
  }

  void appBack() {
    _hidden = false;
    if (editing && !reduce) wiggle.to(1, _clock, BoardMotion.wiggleIn);
    _asleep = false;
    touched();
    _wake();
  }

  /// The window changed under the board: a foldable, a split screen, the text
  /// size. Everything goes straight to its new place.
  void resized() {
    if (_disposed || mode == BoardMode.done) return;
    cancelDrag(jump: true);
    real = host.places(original);
    extent = 0;
    _retarget(host.places(layout, moreRows: moreRows, editing: editing));
    extent = _extentAfter;
    for (final anim in [
      _dial, _shortcuts, _footer, //
      for (final cell in cells.values) ...[cell.x, cell.y, cell.size],
      for (final mark in marks.values) ...[mark.x, mark.y, mark.size],
    ]) {
      anim.jump(anim.target);
    }
    _wake();
    _paint();
    notifyListeners();
  }

  bool get hidden => _hidden;

  @override
  void dispose() {
    _disposed = true;
    _letGoOfHeld();
    _idle?.cancel();
    _rest?.cancel();
    _ticker.dispose();
    for (final cell in cells.values) {
      cell.dispose();
    }
    for (final mark in marks.values) {
      mark.dispose();
    }
    frame.dispose();
    titleLevel.dispose();
    headerLevel.dispose();
    footerLevel.dispose();
    dialShift.dispose();
    shortcutShift.dispose();
    footerTop.dispose();
    veilLevel.dispose();
    super.dispose();
  }
}
