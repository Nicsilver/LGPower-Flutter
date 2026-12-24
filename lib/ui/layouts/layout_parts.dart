import 'dart:async';

import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart';

import '../../theme/theme_config.dart';
import '../../theme/theme_manager.dart';
import '../main/key_hold.dart';
import '../main/widgets/circle_button.dart';
import '../main/widgets/press_scale.dart';
import '../widgets/app_icon.dart';
import 'layout_host.dart';
import 'layout_math.dart';

// The pieces the layouts share. Round keys are the remote's own CircleButton.

const tileRadius = 28.0;
const tileScale = 0.95;

ShapeBorder get tileShape => RoundedRectangleBorder(borderRadius: BorderRadius.circular(tileRadius));

bool isDarkTheme(ThemeConfig theme) => theme.windowBg.computeLuminance() < 0.5;

Widget powerButton(LayoutHost host, {double size = 56, double iconSize = 26}) => CircleButton(
  size: size,
  color: const Color(0xFFE53935),
  semanticLabel: 'Power',
  onTap: () => unawaited(host.controller.tapPower()),
  onLongPress: host.onPowerIr,
  child: AppIcon('ic_power', size: iconSize),
);

/// An icon-only key in a corner of a dial.
Widget roundKey(
  ThemeConfig theme, {
  required String icon,
  required String label,
  required VoidCallback onTap,
  VoidCallback? onLongPress,
  bool active = false,
}) => CircleButton(
  size: streamCornerKey * 1.0,
  color: active ? theme.btnAccentBg : theme.circleBtnBg,
  semanticLabel: label,
  onTap: onTap,
  onLongPress: onLongPress,
  child: AppIcon(icon, size: 26, color: active ? theme.btnAccentText : theme.circleBtnIconTint),
);

/// A labelled tile such as Back or Play/Pause.
class LayoutKey extends StatelessWidget {
  const LayoutKey({
    super.key,
    required this.icon,
    required this.iconSize,
    required this.label,
    required this.onTap,
    this.onLongPress,
    this.active = false,
  });

  final String icon;
  final double iconSize;
  final String label;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  /// Filled with the accent, as Mute is while the TV is muted.
  final bool active;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return PressScale(
      pressedScale: tileScale,
      rippleShape: tileShape,
      semanticLabel: label,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        decoration: BoxDecoration(
          color: active ? theme.btnAccentBg : theme.circleBtnBg,
          borderRadius: BorderRadius.circular(tileRadius),
        ),
        alignment: Alignment.center,
        child: ExcludeSemantics(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIcon(icon, size: iconSize, color: active ? theme.btnAccentText : theme.circleBtnIconTint),
                const SizedBox(height: 6),
                Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(fontSize: 15, color: active ? theme.btnAccentText : theme.secondaryText),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Back: hold it for Exit.
LayoutKey backKey(LayoutHost host, {required double iconSize}) => LayoutKey(
  icon: 'ic_back',
  iconSize: iconSize,
  label: 'Back',
  onTap: () => unawaited(host.controller.pressSimple('BACK')),
  onLongPress: () => unawaited(host.controller.pressSimple('EXIT')),
);

LayoutKey playPauseKey(LayoutHost host, {required double iconSize}) => LayoutKey(
  icon: 'ic_play_pause',
  iconSize: iconSize,
  label: 'Play/Pause',
  onTap: () => unawaited(host.controller.tapPlayPause()),
);

/// A tile that is held: sends on touch down and repeats, like the d-pad arrows.
class HoldKeyArea extends StatefulWidget {
  const HoldKeyArea({
    super.key,
    required this.host,
    required this.keyCode,
    required this.semanticLabel,
    required this.child,
  });

  final LayoutHost host;
  final String keyCode;
  final String semanticLabel;
  final Widget child;

  @override
  State<HoldKeyArea> createState() => _HoldKeyAreaState();
}

class _HoldKeyAreaState extends State<HoldKeyArea> {
  KeyHold? _hold;
  int? _pointer;
  double _startY = 0;

  void _down(PointerDownEvent event) {
    if (_pointer != null) return;
    _pointer = event.pointer;
    _startY = event.position.dy;
    setState(() => _hold = KeyHold(widget.host.controller, widget.keyCode));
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
    setState(() => _hold = null);
  }

  @override
  void dispose() {
    _hold?.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _down,
      onPointerMove: _move,
      onPointerUp: _up,
      onPointerCancel: _up,
      // Only a screen reader gets here: a tap is one press
      child: Semantics(
        button: true,
        label: widget.semanticLabel,
        onTap: () => unawaited(widget.host.controller.pressSimple(widget.keyCode)),
        child: PressScale(
          pressed: _hold != null,
          ripple: true,
          pressedScale: tileScale,
          rippleShape: tileShape,
          child: widget.child,
        ),
      ),
    );
  }
}
