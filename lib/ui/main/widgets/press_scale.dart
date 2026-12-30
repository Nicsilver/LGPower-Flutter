import 'dart:async';

import 'package:flutter/gestures.dart' show kLongPressTimeout, kTouchSlop;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../buttons/board_motion.dart';
import 'ripple.dart';

/// The finger that held a button, for a caller that goes on with it: where it
/// is, and how large the button was drawn under it.
typedef HeldPress = ({int pointer, Offset position, double scale});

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
    this.onHeld,
    this.onMaybeHeld,
    this.holdRise = false,
  });

  /// A hold that opens the button editor, in place of [onLongPress]. Null from a
  /// screen reader, which has no finger.
  final ValueChanged<HeldPress?>? onHeld;

  /// True once a finger has been down for a while and [onHeld] may follow, false
  /// if it does not.
  final ValueChanged<bool>? onMaybeHeld;

  /// While a finger stays down the child rises again, slowly, up to the moment
  /// [onHeld] takes: a sign that something is coming.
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
  Timer? _soon;
  bool _said = false;
  Offset? _down;

  // The first finger on the button, which is the one a hold is timed for
  int? _pointer;
  Offset _at = Offset.zero;

  void _onDown(PointerDownEvent event) {
    if (_pointer == null) {
      _pointer = event.pointer;
      _at = event.position;
    }
    _down = event.position;
    if (widget.onMaybeHeld != null) {
      _soon?.cancel();
      _soon = Timer(BoardMotion.maybeHeldAfter, () {
        if (!mounted) return;
        _said = true;
        widget.onMaybeHeld?.call(true);
      });
    }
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
    if (event.pointer == _pointer) _at = event.position;
    final down = _down;
    if (widget.holdRise && down != null && (event.position - down).distance > kTouchSlop) _onRelease();
  }

  void _onUp(PointerEvent event) {
    if (event.pointer == _pointer) _pointer = null;
    _onRelease();
  }

  void _onRelease() {
    if (_down == null) return;
    _down = null;
    _rise?.cancel();
    _soon?.cancel();
    if (_said) widget.onMaybeHeld?.call(false);
    _said = false;
    if (widget.holdRise) {
      _releasePending = false;
      _controller.animateTo(1, duration: const Duration(milliseconds: 150));
    } else if (widget.onTap != null) {
      _animateUp();
    }
  }

  void _onHeld() {
    final pointer = _pointer;
    final scale = _controller.value;
    _rise?.cancel();
    _soon?.cancel();
    _said = false;
    _down = null;
    // The editor draws the button from here on, and this one is at rest for when
    // it shows again
    _releasePending = false;
    _controller.value = 1;
    widget.onHeld!(pointer == null ? null : (pointer: pointer, position: _at, scale: scale));
  }

  @override
  void dispose() {
    _rise?.cancel();
    _soon?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final edit = widget.onHeld == null ? null : () => widget.onHeld!(null);
    return Semantics(
      button: true,
      label: widget.semanticLabel,
      onLongPressHint: edit == null ? null : 'Edit remote',
      customSemanticsActions: edit == null ? null : {const CustomSemanticsAction(label: 'Edit remote'): edit},
      // A raw Listener fires on the very first pointer contact regardless of
      // the gesture arena -- GestureDetector's onTapDown is delayed until the
      // tap recognizer actually wins (an ancestor scrollable, or another
      // recognizer on this same detector, can hold that up), which is late
      // enough to read as no press feedback at all on a quick tap.
      child: Listener(
        onPointerDown: _onDown,
        onPointerMove: _onMove,
        onPointerUp: _onUp,
        onPointerCancel: _onUp,
        child: GestureDetector(
          onTap: widget.onTap,
          onLongPress: widget.onHeld != null ? _onHeld : widget.onLongPress,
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
