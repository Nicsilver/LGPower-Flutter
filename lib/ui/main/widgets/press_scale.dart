import 'dart:async';

import 'package:flutter/gestures.dart' show kLongPressTimeout, kTouchSlop;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../buttons/board_motion.dart';
import 'ripple.dart';

/// Shared press-scale feedback (spec §5's "global press animation"): scale to
/// [pressedScale] over 70ms on down, back to 1.0 over 150ms on up/cancel,
/// same as Android's `applyPressAnimations`. The listener still lets the tap
/// fire (Android's touch listener returns `false` for the same reason).
class PressScale extends StatefulWidget {
  const PressScale({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.82,
    this.semanticLabel,
    this.rippleShape = const CircleBorder(),
    this.pressed,
    this.ripple,
    this.holdRise = false,
  });

  /// While a finger stays down the child rises again, slowly, and pops to full
  /// size when [onLongPress] takes: a sign that something is coming.
  final bool holdRise;

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;
  final String? semanticLabel;

  /// Bounds the ripple to the child's outline.
  final ShapeBorder rippleShape;

  /// Set by a caller that follows the finger itself (a held key); this widget
  /// then only draws.
  final bool? pressed;

  /// Null gives a ripple to whatever can be tapped.
  final bool? ripple;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: 1,
    lowerBound: widget.pressedScale,
    upperBound: 1.0,
    duration: const Duration(milliseconds: 150),
    reverseDuration: const Duration(milliseconds: 70),
  );

  // A raw pointer down/up pair that lands inside the 70ms down animation
  // would otherwise call reverse() then forward() back to back, reversing
  // direction mid-flight so a quick tap never visibly reaches pressedScale.
  // Queuing the up until the down's TickerFuture completes guarantees the
  // full dip is seen even on the fastest tap.
  bool _releasePending = false;

  @override
  void didUpdateWidget(covariant PressScale oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pressed == null || widget.pressed == oldWidget.pressed) return;
    widget.pressed! ? _animateDown() : _animateUp();
  }

  void _animateDown() {
    _releasePending = false;
    _controller.reverse().whenComplete(() {
      if (_releasePending && mounted) _controller.forward();
    });
  }

  void _animateUp() {
    if (_controller.status == AnimationStatus.reverse) {
      _releasePending = true;
    } else {
      _controller.forward();
    }
  }

  Timer? _rise;
  Offset? _down;

  void _onDown(PointerDownEvent event) {
    _down = event.position;
    if (widget.onTap != null || widget.holdRise) _animateDown();
    if (!widget.holdRise) return;
    _rise?.cancel();
    _rise = Timer(BoardMotion.holdRiseAfter, () {
      if (!mounted) return;
      _releasePending = false;
      _controller.animateTo(
        BoardMotion.holdRiseTo,
        duration: kLongPressTimeout - BoardMotion.holdRiseAfter,
        curve: Curves.linear,
      );
    });
  }

  // A finger that slid away or started a scroll gets no hold, so nothing may
  // still look like one is coming
  void _onMove(PointerMoveEvent event) {
    final down = _down;
    if (widget.holdRise && down != null && (event.position - down).distance > kTouchSlop) _onRelease();
  }

  void _onRelease() {
    if (_down == null) return;
    _down = null;
    _rise?.cancel();
    if (widget.holdRise) {
      _releasePending = false;
      _controller.animateTo(1, duration: const Duration(milliseconds: 150));
    } else if (widget.onTap != null) {
      _animateUp();
    }
  }

  void _onLongPress() {
    if (widget.holdRise) {
      _rise?.cancel();
      _down = null;
      _controller.animateWith(SpringSimulation(BoardMotion.pop, _controller.value, 1, 0, snapToEnd: true));
    }
    widget.onLongPress!();
  }

  @override
  void dispose() {
    _rise?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: widget.semanticLabel,
      // A raw Listener fires on the very first pointer contact regardless of
      // the gesture arena -- GestureDetector's onTapDown is delayed until the
      // tap recognizer actually wins (an ancestor scrollable, or another
      // recognizer on this same detector, can hold that up), which is late
      // enough to read as no press feedback at all on a quick tap.
      child: Listener(
        onPointerDown: _onDown,
        onPointerMove: _onMove,
        onPointerUp: (_) => _onRelease(),
        onPointerCancel: (_) => _onRelease(),
        child: GestureDetector(
          onTap: widget.onTap,
          onLongPress: widget.onLongPress == null ? null : _onLongPress,
          child: ScaleTransition(
            scale: _controller,
            child: PointerRipple(
              shape: widget.rippleShape,
              enabled: widget.ripple ?? widget.onTap != null,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}
