import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../theme/color_util.dart';
import '../../theme/theme_config.dart';
import '../../theme/theme_manager.dart';
import '../main/key_hold.dart';
import '../widgets/app_icon.dart';
import 'layout_host.dart';
import 'layout_math.dart';

const _radius = 36.0;
const _slop = 20.0;
const _feedbackTime = Duration(milliseconds: 220);
const _arrowSize = 34.0;
const _lightTime = Duration(milliseconds: 120);
const _fadeTime = Duration(milliseconds: 200);
const _pulseTime = Duration(milliseconds: 110);
const _grown = 1.25;
const _pulseGrowth = 0.1;

const _arrows = {
  DialArrow.up: ('UP', 'ic_arrow_up', 'Up'),
  DialArrow.right: ('RIGHT', 'ic_arrow_right', 'Right'),
  DialArrow.down: ('DOWN', 'ic_arrow_down', 'Down'),
  DialArrow.left: ('LEFT', 'ic_arrow_left', 'Left'),
};

/// The whole surface is one control: a quick tap anywhere is OK, a swipe is an
/// arrow that repeats while the finger stays down, and a finger left lying on it
/// sends nothing until it swipes.
class TouchPad extends StatefulWidget {
  const TouchPad({super.key, required this.host});

  final LayoutHost host;

  @override
  State<TouchPad> createState() => _TouchPadState();
}

class _TouchPadState extends State<TouchPad> with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(vsync: this, duration: _pulseTime);

  // Every finger on the pad: only one that lands on an empty pad is read
  final _fingers = <int>{};
  int? _finger;
  Offset _start = Offset.zero;
  Duration _downAt = Duration.zero;
  TouchGesture _gesture = TouchGesture.waiting;
  KeyHold? _hold;
  Timer? _rest;

  // What is drawn outlives the finger for a moment, or a flick would not be seen
  TouchGesture _shown = TouchGesture.waiting;
  Timer? _clear;

  bool get _decided => _gesture == TouchGesture.ok || _gesture.arrow != null;

  void _down(PointerDownEvent event) {
    _fingers.add(event.pointer);
    if (_fingers.length > 1) return;
    _finger = event.pointer;
    _start = event.localPosition;
    _downAt = event.timeStamp;
    _gesture = TouchGesture.waiting;
    _show(TouchGesture.waiting);
    _rest?.cancel();
    _rest = Timer(tapTime, () => _decide(TouchGesture.resting));
  }

  // A finger still down when the pad is taken away goes on reporting to it
  void _move(PointerMoveEvent event) {
    if (mounted && event.pointer == _finger) _read(event, lifted: false);
  }

  void _up(PointerUpEvent event) {
    _fingers.remove(event.pointer);
    if (!mounted || event.pointer != _finger) return;
    _read(event, lifted: true);
    _release();
    if (_shown == TouchGesture.resting) {
      _show(TouchGesture.waiting);
    } else {
      _clear = Timer(_feedbackTime, () => _show(TouchGesture.waiting));
    }
  }

  void _cancel(PointerCancelEvent event) {
    _fingers.remove(event.pointer);
    if (!mounted || event.pointer != _finger) return;
    _release();
    _show(TouchGesture.waiting);
  }

  void _read(PointerEvent event, {required bool lifted}) {
    if (_decided) return;
    final from = event.localPosition - _start;
    var held = event.timeStamp - _downAt;
    // Once it has rested it cannot become a tap again, whatever the clocks say
    if (_gesture == TouchGesture.resting && held < tapTime) held = tapTime;
    _decide(touchGesture(from.dx, from.dy, held, lifted: lifted, slop: _slop));
  }

  void _decide(TouchGesture now) {
    if (now == _gesture || _decided || _finger == null) return;
    _gesture = now;
    _rest?.cancel();
    final arrow = now.arrow;
    if (arrow != null) {
      _hold = KeyHold(widget.host.controller, _arrows[arrow]!.$1, onRepeat: _beat);
    } else if (now == TouchGesture.ok) {
      _ok();
    }
    _show(now);
  }

  void _release() {
    _rest?.cancel();
    _finger = null;
    _hold?.release();
    _hold = null;
  }

  void _show(TouchGesture what) {
    _clear?.cancel();
    setState(() => _shown = what);
  }

  // iOS reports Reduce Motion apart from the flag Android's animator scale sets
  bool get _still =>
      MediaQuery.disableAnimationsOf(context) ||
      View.of(context).platformDispatcher.accessibilityFeatures.reduceMotion;

  void _beat() {
    if (mounted && !_still) _pulse.forward(from: 0);
  }

  void _ok() => unawaited(widget.host.controller.pressSimple('ENTER'));

  @override
  void dispose() {
    _rest?.cancel();
    _clear?.cancel();
    _hold?.release();
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return Semantics(
      container: true,
      button: true,
      label: 'Touch pad. Tap for OK, swipe to move',
      // Only a screen reader gets these: touches are read as pointers
      onTap: _ok,
      customSemanticsActions: {
        for (final (code, _, label) in _arrows.values)
          CustomSemanticsAction(label: label): () => unawaited(widget.host.controller.pressSimple(code)),
      },
      child: RawGestureDetector(
        // Wins the finger at once, from a page that scrolls and from the edge
        // swipe that goes back
        gestures: {
          EagerGestureRecognizer: GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
            EagerGestureRecognizer.new,
            (_) {},
          ),
        },
        excludeFromSemantics: true,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _down,
          onPointerMove: _move,
          onPointerUp: _up,
          onPointerCancel: _cancel,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(_radius),
            child: ColoredBox(
              color: theme.dpadRingBg,
              child: ExcludeSemantics(child: _face(theme)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _face(ThemeConfig theme) {
    Color shade(double amount) => ColorUtil.mix(theme.dpadRingBg, theme.primaryText, amount);
    final shown = _shown;
    final lit = shown.arrow;
    final rest = shown == TouchGesture.resting;
    final answered = lit != null || shown == TouchGesture.ok;
    final time = _still
        ? Duration.zero
        : shown == TouchGesture.waiting
        ? _fadeTime
        : _lightTime;

    Widget grow(bool grown, Widget child) =>
        AnimatedScale(scale: grown ? _grown : 1, duration: time, curve: Curves.easeOut, child: child);

    Widget words(String text, TextStyle style) => AnimatedDefaultTextStyle(
      style: DefaultTextStyle.of(context).style.merge(style),
      duration: time,
      curve: Curves.easeOut,
      child: Text(text),
    );

    Widget arrow(DialArrow which, Alignment at) => Align(
      alignment: at,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 22),
        child: AnimatedBuilder(
          animation: _pulse,
          builder: (_, child) => Transform.scale(
            scale: lit == which ? 1 + _pulseGrowth * math.sin(math.pi * _pulse.value) : 1,
            child: child,
          ),
          child: grow(
            lit == which,
            TweenAnimationBuilder<Color?>(
              tween: ColorTween(
                end: shade(
                  lit == which
                      ? 1
                      : answered
                      ? 0.22
                      : rest
                      ? 0.3
                      : 0.48,
                ),
              ),
              duration: time,
              curve: Curves.easeOut,
              builder: (_, color, _) => AppIcon(_arrows[which]!.$2, size: _arrowSize, color: color!),
            ),
          ),
        ),
      ),
    );

    final hint = TextStyle(
      fontSize: 17,
      height: 1.5,
      color: ColorUtil.mix(
        theme.dpadRingBg,
        theme.secondaryText,
        answered
            ? 0.4
            : rest
            ? 0.6
            : 1,
      ),
    );
    return Stack(
      children: [
        arrow(DialArrow.up, Alignment.topCenter),
        arrow(DialArrow.right, Alignment.centerRight),
        arrow(DialArrow.down, Alignment.bottomCenter),
        arrow(DialArrow.left, Alignment.centerLeft),
        Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                grow(
                  shown == TouchGesture.ok,
                  words(
                    'OK',
                    TextStyle(
                      fontSize: 34,
                      height: 1.3,
                      fontWeight: FontWeight.bold,
                      color: shade(
                        lit != null
                            ? 0.35
                            : rest
                            ? 0.6
                            : 1,
                      ),
                    ),
                  ),
                ),
                words('Tap anywhere', hint),
                words('Swipe to move', hint),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
