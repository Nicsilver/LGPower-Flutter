import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart';

import '../../theme/theme_manager.dart';
import '../main/key_hold.dart';
import '../main/widgets/circle_button.dart';
import '../main/widgets/dpad.dart';
import '../main/widgets/press_scale.dart';
import '../widgets/app_icon.dart';
import 'layout_host.dart';
import 'layout_math.dart';

/// The round d-pad of a layout: the whole ring answers, a quarter per arrow,
/// with OK in the middle. It draws itself as the largest circle its bounds hold.
class LayoutDial extends StatefulWidget {
  const LayoutDial({
    super.key,
    required this.host,
    required this.okSize,
    required this.arrowSize,
    this.okShare = 0.45,
  });

  final LayoutHost host;
  final double okSize;
  final double arrowSize;

  /// OK is never wider than this share of the circle.
  final double okShare;

  @override
  State<LayoutDial> createState() => _LayoutDialState();
}

const _keys = {
  DialArrow.up: ('UP', 'ic_arrow_up', 'Up', Offset(0, -1)),
  DialArrow.right: ('RIGHT', 'ic_arrow_right', 'Right', Offset(1, 0)),
  DialArrow.down: ('DOWN', 'ic_arrow_down', 'Down', Offset(0, 1)),
  DialArrow.left: ('LEFT', 'ic_arrow_left', 'Left', Offset(-1, 0)),
};

class _LayoutDialState extends State<LayoutDial> {
  DialArrow? _held;
  KeyHold? _hold;
  // Another finger lying on the ring must not keep the arrow repeating
  int? _pointer;
  double _startY = 0;

  void _down(PointerDownEvent event, double size, double ok) {
    if (_pointer != null) return;
    final from = event.localPosition - Offset(size / 2, size / 2);
    if (from.distance > size / 2 || from.distance <= ok / 2) return;
    final arrow = dialArrow(from.dx, from.dy);
    _pointer = event.pointer;
    _startY = event.position.dy;
    setState(() {
      _held = arrow;
      _hold = KeyHold(widget.host.controller, _keys[arrow]!.$1);
    });
  }

  // The page takes over a finger that travels, so the key lets go. A finger still
  // down when this is taken away goes on reporting to it.
  void _move(PointerMoveEvent event) {
    if (!mounted || event.pointer != _pointer || Scrollable.maybeOf(context) == null) return;
    if ((event.position.dy - _startY).abs() > kTouchSlop) _release();
  }

  void _up(PointerEvent event) {
    if (mounted && event.pointer == _pointer) _release();
  }

  void _release() {
    _pointer = null;
    _hold?.release();
    setState(() {
      _held = null;
      _hold = null;
    });
  }

  @override
  void dispose() {
    _hold?.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final size = math.min(box.maxWidth, box.maxHeight);
        final ok = math.min(widget.okSize, size * widget.okShare).roundToDouble();
        // Halfway between the edge of OK and the edge of the circle
        final out = (size / 2 + ok / 2) / 2;
        return Center(
          child: SizedBox.square(
            dimension: size,
            child: Listener(
              onPointerDown: (e) => _down(e, size, ok),
              onPointerMove: _move,
              onPointerUp: _up,
              onPointerCancel: _up,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: theme.dpadRingBg, shape: BoxShape.circle),
                    ),
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: DpadHighlightPainter(sector: _held, color: dpadHighlight(theme)),
                      ),
                    ),
                  ),
                  for (final MapEntry(key: arrow, value: (code, icon, label, dir)) in _keys.entries)
                    Positioned(
                      left: size / 2 + dir.dx * out - widget.arrowSize / 2,
                      top: size / 2 + dir.dy * out - widget.arrowSize / 2,
                      // Touches belong to the ring; this is the screen reader's way in
                      child: Semantics(
                        button: true,
                        label: label,
                        onTap: () => unawaited(widget.host.controller.pressSimple(code)),
                        child: PressScale(
                          pressed: _held == arrow,
                          child: AppIcon(icon, size: widget.arrowSize, color: theme.circleBtnIconTint),
                        ),
                      ),
                    ),
                  CircleButton(
                    size: ok,
                    color: theme.dpadOkBg,
                    semanticLabel: 'OK',
                    onTap: () => unawaited(widget.host.controller.pressSimple('ENTER')),
                    // Sized by the circle, not by the phone's font setting
                    child: ExcludeSemantics(
                      child: Text(
                        'OK',
                        textScaler: TextScaler.noScaling,
                        style: TextStyle(
                          fontSize: ok * 0.2,
                          fontWeight: FontWeight.bold,
                          color: theme.primaryText,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
