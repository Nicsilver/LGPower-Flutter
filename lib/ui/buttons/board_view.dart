/// The board's widgets. Everything that moves is a child of a [Flow], so a frame
/// only changes transforms; discs and marks repaint when their own numbers do.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../../core/action_finder.dart';
import '../../core/button_actions.dart';
import '../../core/button_layout.dart';
import '../../core/haptics.dart';
import '../../theme/theme_config.dart';
import '../../theme/theme_manager.dart';
import '../widgets/app_icon.dart';
import '../main/widgets/ripple.dart';
import '../widgets/app_switch.dart';
import 'board_controller.dart';
import 'board_model.dart';
import 'board_motion.dart';
import 'slots.dart';

/// How the remote itself fills and fills in a button.
typedef ButtonLook = ({
  (Color, Color?) Function(RemoteAction action) colors,
  Widget Function(RemoteAction action, double size, Color background, Color? tint) icon,
});

/// An overflow this small, as the line under "More rows" makes, is not a page
/// worth holding a drag back for.
const _barelyScrolls = 48.0;

/// Whether the editor is enough taller than the screen for a swipe to scroll it.
bool boardScrolls(ScrollController scroll) =>
    scroll.hasClients && scroll.position.maxScrollExtent > _barelyScrolls;

const _edgeWidth = 40.0;
const _panelHeight = 52.0;
const _faceBox = 96.0;
const _nameBoxWidth = 120.0;
const _nameBoxHeight = 90.0;
const _markBox = 64.0;
const _badgeInset = 5.0;
const _badgeRadius = 11.0;
const _badgeReach = 17.0;

/// The layer over the scroll content: veil, cells, the editor's touch surface
/// and its footer. Its coordinates are the content's.
class BoardSurface extends StatelessWidget {
  const BoardSurface({
    super.key,
    required this.board,
    required this.look,
    required this.hasShortcuts,
    required this.margin,
    required this.onEditShortcuts,
    required this.scrolls,
  });

  final BoardController board;
  final ButtonLook look;
  final bool hasShortcuts;

  /// What the app shortcuts keep to the sides.
  final double margin;
  final VoidCallback onEditShortcuts;

  /// Whether the editor is taller than the screen, which makes a drag wait.
  final bool Function() scrolls;

  Widget _faceOf(BoardCell cell) {
    if (!identical(cell.builtFor, look.icon)) {
      cell.built = _Face(key: cell.faceKey, cell: cell, board: board, look: look);
      cell.builtFor = look.icon;
    }
    return cell.built!;
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final waiting = board.mode == BoardMode.waiting;
    final editing = waiting || board.editing || board.mode == BoardMode.leaving;
    // Not read out from under the board either, where a tap would reach the TV
    return BlockSemantics(
      child: _KeepEdges(
        board: board,
        height: board.extent,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(painter: _VeilPainter(board.veilLevel, theme.windowBg)),
              ),
            ),
            // Nothing on the remote beneath takes a touch while the board is up
            Positioned.fill(
              child: board.editing || waiting
                  ? _Touch(board: board, scrolls: scrolls)
                  : const Listener(behavior: HitTestBehavior.opaque),
            ),
            if (editing && hasShortcuts) _ShortcutsPanel(board: board, margin: margin, onTap: onEditShortcuts),
            Positioned.fill(
              child: IgnorePointer(
                child: ExcludeSemantics(
                  child: Flow(
                    clipBehavior: Clip.none,
                    delegate: _BoardFlow(board, [
                      for (final mark in board.marks.values) _Item.mark(mark),
                      for (final cell in board.cells.values) _Item.name(cell),
                      for (final cell in board.cells.values)
                        if (!cell.lifted) _Item.face(cell),
                    ]),
                    children: [
                      for (final mark in board.marks.values) _Mark(mark: mark, theme: theme),
                      for (final cell in board.cells.values) _Name(cell: cell, theme: theme),
                      for (final cell in board.cells.values)
                        if (!cell.lifted) _faceOf(cell),
                    ],
                  ),
                ),
              ),
            ),
            // Not while a button is in the air, which a screen reader cannot do anyway
              if (board.editing)
                Positioned.fill(
                  key: const ValueKey('actions'),
                  child: board.dragged == null && SemanticsBinding.instance.semanticsEnabled
                      ? _Actions(board: board)
                      : const SizedBox.shrink(),
                ),
            if (editing)
              Positioned(
                key: const ValueKey('footer'),
                left: 0,
                right: 0,
                top: 0,
                child: AnimatedBuilder(
                  animation: board.footerTop,
                  builder: (context, child) =>
                      Transform.translate(offset: Offset(0, board.footerTop.value), child: child),
                  child: IgnorePointer(
                    ignoring: !board.editing,
                    child: FadeTransition(opacity: board.footerLevel, child: _Footer(board: board)),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Keeps Android from taking a drag that starts beside a row of six as Back.
class _KeepEdges extends StatefulWidget {
  const _KeepEdges({required this.board, required this.height, required this.child});

  final BoardController board;
  final double height;
  final Widget child;

  @override
  State<_KeepEdges> createState() => _KeepEdgesState();
}

class _KeepEdgesState extends State<_KeepEdges> {
  static const _channel = OptionalMethodChannel('com.nic.lgpower/gestures');
  List<int> _sent = const [];
  ScrollPosition? _scroll;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (position == _scroll) return;
    _scroll?.removeListener(_later);
    _scroll = position?..addListener(_later);
    _later();
  }

  @override
  void didUpdateWidget(_KeepEdges old) {
    super.didUpdateWidget(old);
    _later();
  }

  bool _waiting = false;

  void _later() {
    if (_waiting || defaultTargetPlatform != TargetPlatform.android) return;
    _waiting = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _waiting = false;
      if (mounted) _send(_edges());
    });
  }

  List<int> _edges() {
    final box = context.findRenderObject();
    if (!widget.board.editing || box is! RenderBox || !box.hasSize) return const [];
    final scale = View.of(context).devicePixelRatio;
    final rects = <int>[];
    // Android honours 200 dp a side, so the lowest rows get it first
    var left = 200.0;
    for (final row in widget.board.places.rows.reversed) {
      if (row.count < ButtonLayout.maxPerRow) continue;
      final tall = math.min(left, row.height);
      if (tall <= 0) break;
      left -= tall;
      final top = box.localToGlobal(Offset(0, row.top)).dy;
      for (final x in [0.0, box.size.width - _edgeWidth]) {
        rects.addAll([x, top, x + _edgeWidth, top + tall].map((v) => (v * scale).round()));
      }
    }
    return rects;
  }

  void _send(List<int> rects) {
    if (listEquals(rects, _sent)) return;
    _sent = rects;
    unawaited(_channel.invokeMethod<void>('exclude', rects));
  }

  @override
  void dispose() {
    _scroll?.removeListener(_later);
    if (_sent.isNotEmpty) _send(const []);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SizedBox(width: double.infinity, height: widget.height, child: widget.child);
}

/// The dragged button, drawn over the whole screen so it can pass the header and
/// stays under the finger while the page scrolls.
class BoardLift extends StatelessWidget {
  const BoardLift({super.key, required this.board, required this.look, required this.origin});

  final BoardController board;
  final ButtonLook look;

  /// Where the board's top left corner is on screen right now.
  final Offset Function() origin;

  @override
  Widget build(BuildContext context) {
    final lifted = [
      for (final cell in board.cells.values)
        if (cell.lifted && cell != board.top) cell,
      if (board.top case final top? when top.lifted && board.cells.containsValue(top)) top,
    ];
    if (lifted.isEmpty) return const SizedBox.shrink();
    return IgnorePointer(
      child: ExcludeSemantics(
        child: Flow(
          delegate: _BoardFlow(board, [for (final cell in lifted) _Item.face(cell)], origin: origin),
          children: [
            for (final cell in lifted) _Face(key: cell.faceKey, cell: cell, board: board, look: look),
          ],
        ),
      ),
    );
  }
}

class _Item {
  _Item.face(BoardCell this.cell) : mark = null, isName = false;
  _Item.name(BoardCell this.cell) : mark = null, isName = true;
  _Item.mark(BoardMark this.mark) : cell = null, isName = false;

  final BoardCell? cell;
  final BoardMark? mark;
  final bool isName;

  Object get identity => (cell ?? mark!, isName);
}

class _BoardFlow extends FlowDelegate {
  _BoardFlow(this.board, this.items, {this.origin}) : super(repaint: board.frame);

  final BoardController board;
  final List<_Item> items;
  final Offset Function()? origin;

  @override
  Size getSize(BoxConstraints constraints) => constraints.biggest;

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) {
    final item = items[i];
    return BoxConstraints.tight(item.mark != null
        ? const Size.square(_markBox)
        : item.isName
        ? const Size(_nameBoxWidth, _nameBoxHeight)
        : const Size.square(_faceBox));
  }

  // The matrices belong to the cells, so a frame makes none
  static void _set(Matrix4 m, double x, double y, double angle, double scale, double half) {
    final a = scale * math.cos(angle);
    final b = scale * math.sin(angle);
    m.setValues(a, b, 0, 0, -b, a, 0, 0, 0, 0, 1, 0, x - a * half + b * half, y - b * half - a * half, 0, 1);
  }

  @override
  void paintChildren(FlowPaintingContext context) {
    final at = origin?.call() ?? Offset.zero;
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final mark = item.mark;
      if (mark != null) {
        final alpha = mark.alpha.value.clamp(0.0, 1.0);
        _set(mark.transform, at.dx + mark.x.value, at.dy + mark.y.value, 0, mark.pop.value, _markBox / 2);
        context.paintChild(i, transform: mark.transform, opacity: alpha);
        continue;
      }
      final cell = item.cell!;
      final shown = cell.alpha.value * (cell.found.missing ? 0.4 : 1);
      if (item.isName) {
        final m = cell.nameTransform;
        m.setValues(
          1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, //
          at.dx + cell.x.value - _nameBoxWidth / 2,
          at.dy + cell.y.value + cell.size.value / 2 + cell.nameGap,
          0, 1,
        );
        context.paintChild(i, transform: m, opacity: (shown * cell.nameAlpha.value).clamp(0.0, 1.0));
        continue;
      }
      final scale = cell.pop.value * cell.lift.value * cell.press.value;
      _set(cell.transform, at.dx + cell.x.value, at.dy + cell.y.value + cell.bob, cell.angle, scale, _faceBox / 2);
      context.paintChild(i, transform: cell.transform, opacity: shown.clamp(0.0, 1.0));
    }
  }

  @override
  bool shouldRelayout(_BoardFlow old) => !_same(old);

  @override
  bool shouldRepaint(_BoardFlow old) => true;

  bool _same(_BoardFlow old) {
    if (old.items.length != items.length) return false;
    for (var i = 0; i < items.length; i++) {
      if (old.items[i].identity != items[i].identity) return false;
    }
    return true;
  }
}

class _Face extends StatelessWidget {
  const _Face({super.key, required this.cell, required this.board, required this.look});

  final BoardCell cell;
  final BoardController board;
  final ButtonLook look;

  Widget _picture(ResolvedAction found) {
    final action = found.action;
    final (background, tint) = look.colors(action);
    final icon = look.icon(action, cell.iconSize, background, tint);
    // An app's picture fills its disc less a rim, so it follows the disc
    return action.icon is AppActionIcon
        ? Transform.scale(scale: math.max(0, cell.size.value - 24) / math.max(1, cell.iconSize - 24), child: icon)
        : icon;
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return CustomPaint(
      painter: _DiscPainter(cell, board, theme, look, rippleColorOf(context)),
      foregroundPainter: _BadgePainter(cell, board, theme),
      child: Center(
        child: ListenableBuilder(
          listenable: cell.icon,
          builder: (context, _) {
            final before = cell.before;
            final t = cell.swap.value.clamp(0.0, 1.0);
            if (before == null || t >= 1) return _picture(cell.found);
            return Stack(
              alignment: Alignment.center,
              children: [
                Opacity(
                  opacity: 1 - t,
                  child: Transform.scale(
                    scale: board.reduce ? 1 : 1 - (1 - BoardMotion.swapIconScale) * t,
                    child: _picture(before),
                  ),
                ),
                Opacity(
                  opacity: t,
                  child: Transform.scale(
                    scale: board.reduce ? 1 : BoardMotion.swapIconScale + (1 - BoardMotion.swapIconScale) * t,
                    child: _picture(cell.found),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _DiscPainter extends CustomPainter {
  _DiscPainter(this.cell, this.board, this.theme, this.look, this.ripple) : super(repaint: cell.face);

  final Color ripple;

  final BoardCell cell;
  final BoardController board;
  final ThemeConfig theme;
  final ButtonLook look;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final trade = cell.trade.value;
    final ring = cell.ring.value.clamp(0.0, 1.0);
    final radius = cell.size.value / 2 * (1 - (1 - BoardMotion.tradeScale) * trade);
    var fill = look.colors(cell.found.action).$1;
    final before = cell.before;
    if (before != null && cell.swap.value < 1) {
      fill = Color.lerp(look.colors(before.action).$1, fill, cell.swap.value.clamp(0, 1))!;
    }
    if (trade > 0 || ring > 0) {
      fill = Color.lerp(fill, theme.primaryText, (0.18 * trade + 0.10 * ring).clamp(0, 1))!;
    }
    // A shadow cannot be seen on black, where the ring carries the lift alone
    if (ring > 0 && theme.windowBg.computeLuminance() > 0.4) {
      canvas.drawShadow(
        Path()..addOval(Rect.fromCircle(center: center, radius: radius)),
        Colors.black.withValues(alpha: ring),
        8,
        true,
      );
    }
    canvas.drawCircle(center, radius, Paint()..color = fill);
    final glow = cell.glow.value.clamp(0.0, 1.0);
    if (glow > 0) canvas.drawCircle(center, radius, Paint()..color = ripple.withValues(alpha: ripple.a * glow));
    final outline = board.outline * (1 - ring);
    if (outline > 0) {
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = Color.lerp(theme.windowBg, theme.primaryText, 0.28)!.withValues(alpha: outline.clamp(0, 1)),
      );
    }
    if (ring > 0) {
      canvas.drawCircle(
        center,
        radius + 1,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = theme.primaryText.withValues(alpha: ring),
      );
    }
  }

  @override
  bool shouldRepaint(_DiscPainter old) => old.theme != theme || old.cell != cell;
}

class _BadgePainter extends CustomPainter {
  _BadgePainter(this.cell, this.board, this.theme) : super(repaint: cell.face);

  final BoardCell cell;
  final BoardController board;
  final ThemeConfig theme;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = cell.badge.value * (1 - 0.5 * board.back);
    if (scale <= 0.01) return;
    final corner = cell.size.value / 2 - _badgeInset;
    final center = size.center(Offset(-corner, -corner));
    canvas.drawCircle(center, _badgeRadius * scale, Paint()..color = theme.windowBg);
    canvas.drawCircle(
      center,
      (_badgeRadius - 2) * scale,
      Paint()..color = Color.lerp(theme.windowBg, theme.primaryText, 0.74)!,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: center, width: 10 * scale, height: 2 * scale),
        Radius.circular(scale),
      ),
      Paint()..color = theme.windowBg,
    );
  }

  @override
  bool shouldRepaint(_BadgePainter old) => old.theme != theme || old.cell != cell;
}

class _Name extends StatelessWidget {
  _Name({required this.cell, required this.theme}) : super(key: cell.nameKey);

  final BoardCell cell;
  final ThemeConfig theme;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: cell.label,
    builder: (context, _) {
      final name = cell.name;
      if (name == null) return const SizedBox.shrink();
      // A swap crosses the old name over to the new one
      return AnimatedSwitcher(
        duration: const Duration(milliseconds: 120),
        layoutBuilder: (current, previous) =>
            Stack(alignment: Alignment.topCenter, children: [...previous, ?current]),
        child: Align(
          key: ValueKey(name.text),
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: cell.nameBox.width,
            child: Text(
              name.text,
              maxLines: name.oneLine ? 1 : null,
              softWrap: !name.oneLine,
              overflow: name.oneLine ? TextOverflow.visible : null,
              style: TextStyle(fontSize: name.sp, color: theme.secondaryText),
            ),
          ),
        ),
      );
    },
  );
}

class _Mark extends StatelessWidget {
  _Mark({required this.mark, required this.theme}) : super(key: ObjectKey(mark));

  final BoardMark mark;
  final ThemeConfig theme;

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _MarkPainter(mark, theme));
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.mark, this.theme) : super(repaint: mark.face);

  final BoardMark mark;
  final ThemeConfig theme;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = mark.size.value / 2;
    final gap = mark.kind == MarkKind.gap;
    if (gap) canvas.drawCircle(center, radius, Paint()..color = theme.primaryText.withValues(alpha: 0.08));
    final dashes = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = gap ? 2 : 1.5
      ..color = gap ? theme.primaryText : Color.lerp(theme.windowBg, theme.primaryText, 0.5)!;
    final count = math.max(10, (2 * math.pi * radius / 9).round());
    final step = 2 * math.pi / count;
    final ring = Rect.fromCircle(center: center, radius: radius - dashes.strokeWidth / 2);
    // One path, so a ring is one draw call rather than one a dash
    final path = Path();
    for (var i = 0; i < count; i++) {
      path.addArc(ring, i * step, step * 0.55);
    }
    canvas.drawPath(path, dashes);
    if (mark.kind == MarkKind.plus || mark.kind == MarkKind.rowPlus) {
      final arm = math.min(7.0, radius * 0.42);
      final cross = Paint()
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 2
        ..color = theme.primaryText;
      canvas.drawLine(center - Offset(arm, 0), center + Offset(arm, 0), cross);
      canvas.drawLine(center - Offset(0, arm), center + Offset(0, arm), cross);
    }
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.theme != theme || old.mark != mark;
}

class _VeilPainter extends CustomPainter {
  _VeilPainter(this.level, this.color) : super(repaint: level);

  final Level level;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (level.value <= 0) return;
    canvas.drawRect(Offset.zero & size, Paint()..color = color.withValues(alpha: level.value));
  }

  @override
  bool shouldRepaint(_VeilPainter old) => old.color != color || old.level != level;
}

// ---------------------------------------------------------------------
// Touch
// ---------------------------------------------------------------------

/// What a point on the board is.
typedef BoardHit = ({BoardCell? cell, BoardMark? mark, bool badge});

BoardHit? hitAt(BoardController board, Offset at) {
  for (final cell in board.cells.values) {
    if (cell.exiting || cell.badge.target != 1) continue;
    final corner = cell.size.value / 2 - _badgeInset;
    if ((at - cell.center + Offset(corner, corner)).distance <= _badgeReach) {
      return (cell: cell, mark: null, badge: true);
    }
  }
  for (final cell in board.cells.values) {
    if (cell.exiting) continue;
    final radius = cell.size.value / 2;
    final under = Rect.fromLTWH(
      cell.x.value - math.max(cell.nameBox.width, cell.size.value) / 2,
      cell.y.value + radius,
      math.max(cell.nameBox.width, cell.size.value),
      cell.nameGap + cell.nameBox.height,
    );
    if ((at - cell.center).distance <= radius + 4 || under.contains(at)) {
      return (cell: cell, mark: null, badge: false);
    }
  }
  for (final mark in board.marks.values) {
    if (mark.exiting || mark.kind == MarkKind.gap) continue;
    final tall = mark.kind == MarkKind.plus ? 68.0 : math.max(44.0, mark.size.value);
    final wide = mark.kind == MarkKind.place ? mark.size.value : 40.0;
    if (Rect.fromCenter(center: mark.center, width: wide, height: tall).contains(at)) {
      return (cell: null, mark: mark, badge: false);
    }
  }
  return null;
}

/// One finger at a time: a tap, a drag, or (where the editor scrolls) neither,
/// when the finger swipes up or down at once.
class _BoardRecognizer extends OneSequenceGestureRecognizer {
  _BoardRecognizer(this.board, this.scrolls);

  BoardController board;
  bool Function() scrolls;
  Offset Function(Offset global) toBoard = (global) => global;

  PointerDownEvent? _down;
  BoardHit? _hit;
  Timer? _hold;
  bool _dragging = false;
  bool _moved = false;

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      _down == null && hitAt(board, toBoard(event.position)) != null && super.isPointerAllowed(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    final hit = hitAt(board, toBoard(event.position))!;
    _down = event;
    _hit = hit;
    _dragging = _moved = false;
    startTrackingPointer(event.pointer, event.transform);
    board.touched();
    final cell = hit.cell;
    if (cell != null && !hit.badge) board.press(cell.button.key, true);
    if (hit.mark case final mark?) board.pressMark(mark, true);
    if (!scrolls()) {
      resolve(GestureDisposition.accepted);
    } else if (cell != null && !hit.badge) {
      _hold = Timer(BoardMotion.holdToDrag, () {
        if (_down == null || _moved) return;
        resolve(GestureDisposition.accepted);
        _pickUp(_down!.position);
      });
    }
  }

  void _pickUp(Offset global) {
    final down = _down!;
    final cell = _hit!.cell!;
    _dragging = board.pickUp(cell.button.key, toBoard(down.position), toBoard(global), global);
  }

  @override
  void handleEvent(PointerEvent event) {
    final down = _down;
    if (down == null || event.pointer != down.pointer) return;
    if (event is PointerMoveEvent) {
      if (!_moved && (event.position - down.position).distance <= BoardMotion.slop) return;
      if (!_moved) {
        _moved = true;
        _hold?.cancel();
        if (!_dragging) {
          final way = event.position - down.position;
          if (_hit!.cell == null || (scrolls() && way.dy.abs() > way.dx.abs())) {
            resolve(GestureDisposition.rejected);
            return;
          }
          resolve(GestureDisposition.accepted);
          _pickUp(event.position);
        }
      }
      if (_dragging) board.dragTo(toBoard(event.position), event.position, event.timeStamp);
    } else if (event is PointerUpEvent) {
      final tapped = !_moved && (!_dragging || event.timeStamp - down.timeStamp < BoardMotion.tapWithin);
      resolve(GestureDisposition.accepted);
      if (_dragging) {
        tapped ? board.cancelDrag() : board.drop();
      }
      if (tapped) _tap(_hit!, held: _dragging);
      _end(down.pointer);
    } else if (event is PointerCancelEvent) {
      if (_dragging) board.cancelDrag();
      _end(down.pointer);
    }
  }

  void _tap(BoardHit hit, {required bool held}) {
    final cell = hit.cell;
    if (cell == null) {
      board.openAt(hit.mark!.pos);
    } else if (hit.badge) {
      board.remove(cell.button.key);
    } else {
      board.openSwap(cell.button.key, held: held);
    }
  }

  void _end(int pointer) {
    final cell = _hit?.cell;
    if (cell != null) board.press(cell.button.key, false);
    if (_hit?.mark case final mark?) board.pressMark(mark, false);
    _hold?.cancel();
    _down = null;
    _hit = null;
    _dragging = false;
    stopTrackingPointer(pointer);
  }

  @override
  void rejectGesture(int pointer) {
    if (_down?.pointer == pointer) _end(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  void dispose() {
    _hold?.cancel();
    super.dispose();
  }

  @override
  String get debugDescription => 'button board';
}

class _Touch extends StatelessWidget {
  const _Touch({required this.board, required this.scrolls});

  final BoardController board;
  final bool Function() scrolls;

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      gestures: {
        _BoardRecognizer: GestureRecognizerFactoryWithHandlers<_BoardRecognizer>(
          () => _BoardRecognizer(board, scrolls),
          (recognizer) => recognizer
            ..board = board
            ..scrolls = scrolls
            ..toBoard = (global) => (context.findRenderObject()! as RenderBox).globalToLocal(global),
        ),
      },
    );
  }
}

// ---------------------------------------------------------------------
// Screen reader
// ---------------------------------------------------------------------

/// Where each button rests, for a screen reader: tap to swap, and actions to
/// move and remove it.
class _Actions extends StatelessWidget {
  const _Actions({required this.board});

  final BoardController board;

  static String _area(Zone zone, int row, int rows) => switch (zone) {
    Zone.top => rows > 1 ? 'top row ${row + 1}' : 'top row',
    Zone.bottom => rows > 1 ? 'bottom row ${row + 1}' : 'bottom row',
    Zone.dial => 'round the dial',
  };

  @override
  Widget build(BuildContext context) {
    final layout = board.layout;
    final places = board.places;
    final view = View.of(context);
    void say(String text) => unawaited(SemanticsService.sendAnnouncement(view, text, TextDirection.ltr));
    // Rows as they are drawn, which is where the cells' places count from
    int rowCount(Zone zone) => places.rows.where((r) => r.zone == zone).length;
    int inRow(Zone zone, int row) => places.row(zone, row)?.count ?? 0;

    Widget node(
      Rect rect, {
      required String label,
      required VoidCallback onTap,
      Map<CustomSemanticsAction, VoidCallback>? actions,
      bool focus = false,
    }) =>
        Positioned.fromRect(
          rect: rect,
          child: Semantics(
            container: true,
            button: true,
            label: label,
            onTap: onTap,
            customSemanticsActions: actions,
            child: focus ? _TakeFocus(board: board) : const SizedBox.expand(),
          ),
        );

    Map<CustomSemanticsAction, VoidCallback> actionsFor(BoardCell cell) {
      final pos = cell.pos;
      final key = cell.button.key;
      final name = cell.found.action.name;
      void move(ButtonPos to, String where) {
        board.moveTo(key, to);
        say('$name moved $where');
      }

      final last = pos.zone == Zone.dial ? ButtonLayout.dialSize - 1 : inRow(pos.zone, pos.row) - 1;
      return {
        if (pos.index > 0)
          const CustomSemanticsAction(label: 'Move left'): () =>
              move(ButtonPos(pos.zone, pos.row, pos.index - 1), 'left'),
        if (pos.index < last)
          const CustomSemanticsAction(label: 'Move right'): () =>
              move(ButtonPos(pos.zone, pos.row, pos.index + 1), 'right'),
        for (final zone in [Zone.top, Zone.bottom])
          for (var r = 0; r < rowCount(zone); r++)
            if ((zone != pos.zone || r != pos.row) && inRow(zone, r) < ButtonLayout.maxPerRow)
              CustomSemanticsAction(label: 'Move to ${_area(zone, r, rowCount(zone))}'): () =>
                  move(ButtonPos(zone, r, inRow(zone, r)), 'to the ${_area(zone, r, rowCount(zone))}'),
        for (var i = 0; i < ButtonLayout.dialSize; i++)
          if (layout.dialPlaces[i].id.isEmpty)
            CustomSemanticsAction(label: 'Move to empty place ${i + 1} by the dial'): () =>
                move(ButtonPos.dial(i), 'round the dial'),
        if (board.canRemove(cell))
          const CustomSemanticsAction(label: 'Remove'): () {
            if (board.remove(key)) say('$name removed');
          },
      };
    }

    return Stack(
      children: [
        for (final cell in board.cells.values)
          if (!cell.exiting)
            node(
              Rect.fromCircle(center: Offset(cell.x.target, cell.y.target), radius: cell.size.target / 2),
              label: '${cell.found.action.spoken}, '
                  '${_area(cell.pos.zone, cell.pos.row, rowCount(cell.pos.zone))}'
                  '${cell.pos.zone == Zone.dial ? '' : ', ${cell.pos.index + 1} of ${inRow(cell.pos.zone, cell.pos.row)}'}',
              onTap: () => board.openSwap(cell.button.key),
              actions: actionsFor(cell),
              focus: cell.button.key == board.focus,
            ),
        for (final mark in board.marks.values)
          if (!mark.exiting && mark.kind != MarkKind.gap)
            node(
              Rect.fromCircle(center: Offset(mark.x.target, mark.y.target), radius: mark.size.target / 2),
              label: 'Add a button, ${_area(mark.pos.zone, mark.pos.row, rowCount(mark.pos.zone))}',
              onTap: () => board.openAt(mark.pos),
            ),
      ],
    );
  }
}

/// Puts the screen reader on the button whose hold opened the editor.
class _TakeFocus extends StatefulWidget {
  const _TakeFocus({required this.board});

  final BoardController board;

  @override
  State<_TakeFocus> createState() => _TakeFocusState();
}

class _TakeFocusState extends State<_TakeFocus> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.board.focus = null;
      context.findRenderObject()?.sendSemanticsEvent(const FocusSemanticEvent());
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

// ---------------------------------------------------------------------
// The editor's own controls
// ---------------------------------------------------------------------

/// Cancel, the title and Done, pinned over the strip the TV's name was in.
class BoardHeader extends StatelessWidget {
  const BoardHeader({super.key, required this.board, required this.titleHeight});

  final BoardController board;
  final double titleHeight;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final middle = contentTop + titleHeight / 2;
    return IgnorePointer(
      ignoring: !board.editing,
      child: FadeTransition(
        opacity: board.headerLevel,
        child: SizedBox(
          height: math.max(middle + 22, contentTop + titleHeight),
          child: Stack(
            children: [
              // What scrolls under the header must not show through it
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: contentTop + titleHeight,
                child: ColoredBox(color: theme.windowBg),
              ),
              Positioned(
                left: 8,
                right: 12,
                top: middle - 22,
                height: 44,
                child: Row(
                  children: [
                    TextButton(
                      onPressed: () {
                        Haptics.light();
                        board.cancel();
                      },
                      style: TextButton.styleFrom(
                        foregroundColor: theme.secondaryText,
                        minimumSize: const Size(64, 44),
                      ),
                      child: const Text('Cancel', maxLines: 1, style: TextStyle(fontSize: 15)),
                    ),
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Semantics(
                          header: true,
                          child: Text(
                            'Edit remote',
                            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: theme.primaryText),
                          ),
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        Haptics.light();
                        board.done();
                      },
                      style: TextButton.styleFrom(
                        backgroundColor: theme.primaryText,
                        foregroundColor: theme.windowBg,
                        minimumSize: const Size(68, 36),
                      ),
                      child: const Text(
                        'Done',
                        maxLines: 1,
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The line under "More rows".
const moreRowsWarning = 'This can get messy. Reset puts everything back.';

class _Footer extends StatelessWidget {
  const _Footer({required this.board});

  final BoardController board;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final on = board.moreRows;
    void toggle() => board.setMoreRows(!on);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 48,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: TextButton(
                    onPressed: board.reset,
                    style: TextButton.styleFrom(
                      foregroundColor: theme.primaryText,
                      minimumSize: const Size(48, 44),
                    ),
                    child: const Text(
                      'Reset to default',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14),
                    ),
                  ),
                ),
                Flexible(
                  child: MergeSemantics(
                    child: Semantics(
                      toggled: on,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: toggle,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                'More rows',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 14, color: theme.secondaryText),
                              ),
                            ),
                            const SizedBox(width: 12),
                            AppSwitch(value: on, onChanged: (_) => toggle()),
                            const SizedBox(width: 10),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 120),
            layoutBuilder: (current, previous) =>
                Stack(alignment: Alignment.topLeft, children: [...previous, ?current]),
            child: on
                ? Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text(moreRowsWarning, style: TextStyle(fontSize: 14, color: theme.secondaryText)),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

/// Stands in for the app shortcuts, which are picked in Settings.
class _ShortcutsPanel extends StatelessWidget {
  const _ShortcutsPanel({required this.board, required this.margin, required this.onTap});

  final BoardController board;
  final double margin;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final room = board.real.shortcutsHeight;
    final height = math.min(room, _panelHeight);
    return Positioned(
      left: margin,
      right: margin,
      top: board.real.shortcutsTop + (room - height) / 2,
      height: height,
      child: AnimatedBuilder(
        animation: board.shortcutShift,
        builder: (context, child) => Transform.translate(offset: Offset(0, board.shortcutShift.value), child: child),
        child: IgnorePointer(
          ignoring: !board.editing,
          child: FadeTransition(
            opacity: board.headerLevel,
            child: Semantics(
              button: true,
              label: 'Edit app shortcuts',
              excludeSemantics: true,
              onTap: onTap,
              child: Material(
                color: Color.lerp(theme.windowBg, theme.primaryText, 0.07),
                borderRadius: BorderRadius.circular(16),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onTap,
                  splashColor: theme.primaryText.withAlpha(0x22),
                  highlightColor: theme.primaryText.withAlpha(0x22),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 10, 0),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'App shortcuts',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: theme.secondaryText),
                          ),
                        ),
                        Text('Edit', style: TextStyle(fontSize: 14, color: theme.secondaryText)),
                        const SizedBox(width: 2),
                        AppIcon('ic_chevron_right', size: 18, color: theme.secondaryText),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
