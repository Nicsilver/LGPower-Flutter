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

class _TouchPadState extends State<TouchPad> {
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
  Offset _at = Offset.zero;
  Timer? _clear;

  bool get _decided => _gesture == TouchGesture.ok || _gesture.arrow != null;

  void _down(PointerDownEvent event) {
    _fingers.add(event.pointer);
    if (_fingers.length > 1) return;
    _finger = event.pointer;
    _start = event.localPosition;
    _downAt = event.timeStamp;
    _gesture = TouchGesture.waiting;
    _at = event.localPosition;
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
    _at = event.localPosition;
    if (_gesture == TouchGesture.resting) setState(() {});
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
      _hold = KeyHold(widget.host.controller, _arrows[arrow]!.$1);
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

  void _ok() => unawaited(widget.host.controller.pressSimple('ENTER'));

  @override
  void dispose() {
    _rest?.cancel();
    _clear?.cancel();
    _hold?.release();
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
              child: ExcludeSemantics(child: LayoutBuilder(builder: (context, box) => _face(theme, box.biggest))),
            ),
          ),
        ),
      ),
    );
  }

  Widget _face(ThemeConfig theme, Size size) {
    Color shade(double amount) => ColorUtil.mix(theme.dpadRingBg, theme.primaryText, amount);
    final shown = _shown;
    final center = size.center(Offset.zero);

    Widget arrow(DialArrow which, Alignment at) => Align(
      alignment: at,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 22),
        child: AppIcon(
          _arrows[which]!.$2,
          size: _arrowSize,
          color: shown.arrow == which
              ? theme.primaryText
              : shade(shown == TouchGesture.resting ? 0.14 : 0.48),
        ),
      ),
    );

    Widget circle(Offset at, double radius, Color color) => Positioned.fromRect(
      rect: Rect.fromCircle(center: at, radius: radius),
      child: DecoratedBox(decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
    );

    Widget words() {
      final hint = TextStyle(fontSize: 17, height: 1.5, color: theme.secondaryText);
      return Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'OK',
                style: TextStyle(
                  fontSize: 34,
                  height: 1.3,
                  fontWeight: FontWeight.bold,
                  color: shown == TouchGesture.resting ? shade(0.2) : theme.primaryText,
                ),
              ),
              // Keeps OK where it was when the hint goes
              Visibility.maintain(
                visible: shown == TouchGesture.waiting,
                child: Column(
                  children: [
                    Text('Tap anywhere', style: hint),
                    Text('Swipe to move', style: hint),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    final swipe = shown.arrow;
    return Stack(
      children: [
        arrow(DialArrow.up, Alignment.topCenter),
        arrow(DialArrow.right, Alignment.centerRight),
        arrow(DialArrow.down, Alignment.bottomCenter),
        arrow(DialArrow.left, Alignment.centerLeft),
        if (shown == TouchGesture.waiting || shown == TouchGesture.resting) words(),
        if (shown == TouchGesture.resting) circle(_at, 48, shade(0.14)),
        if (shown == TouchGesture.ok) ...[
          circle(center, math.min(74, size.shortestSide * 0.35), theme.btnAccentBg),
          Center(
            child: Text(
              'OK',
              style: TextStyle(fontSize: 34, fontWeight: FontWeight.bold, color: theme.btnAccentText),
            ),
          ),
          circle(_at, 26, shade(0.27)),
        ],
        if (swipe != null)
          Positioned.fill(
            child: CustomPaint(painter: _TrailPainter(swipe, shade(0.14), theme.btnAccentBg)),
          ),
      ],
    );
  }
}

/// The streak and dot that show which way a swipe was taken.
class _TrailPainter extends CustomPainter {
  _TrailPainter(this.arrow, this.trail, this.dot);

  final DialArrow arrow;
  final Color trail;
  final Color dot;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    canvas
      ..translate(c.dx, c.dy)
      // Drawn pointing right, then turned
      ..rotate(math.pi / 2 * (arrow.index - DialArrow.right.index))
      ..drawLine(
        const Offset(-57, 0),
        const Offset(17, 0),
        Paint()
          ..color = trail
          ..strokeWidth = 56
          ..strokeCap = StrokeCap.round,
      )
      ..drawCircle(const Offset(51, 0), 34, Paint()..color = dot);
  }

  @override
  bool shouldRepaint(_TrailPainter old) => old.arrow != arrow || old.trail != trail || old.dot != dot;
}
