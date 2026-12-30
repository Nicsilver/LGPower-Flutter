import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;

import 'press_scale.dart';

/// One circular remote control + its label underneath (spec §3.1): Home,
/// Mute, Input, Back, Menu, OK, Screen Off, Picture, Colors, Sound and the
/// numpad's "123"/close buttons all render through this. Callers compute
/// [color]/[iconColor] themselves so the active/inactive accent swap (mute,
/// screen off) and the never-themed power red both fall out naturally.
class CircleButton extends StatelessWidget {
  const CircleButton({
    super.key,
    required this.size,
    required this.color,
    required this.child,
    this.label,
    this.labelColor,
    this.labelFontSize = 11,
    this.labelTopMargin = 5,
    this.semanticLabel,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.82,
    this.circleKey,
    this.labelOneLine = false,
    this.labelWidth,
    this.labelIsRead = true,
    this.circleBuilder,
    this.onHeld,
    this.onMaybeHeld,
    this.holdRise = false,
  });

  /// See [PressScale.onHeld].
  final ValueChanged<HeldPress?>? onHeld;

  /// See [PressScale.onMaybeHeld].
  final ValueChanged<bool>? onMaybeHeld;

  /// Swells back while held, up to the moment the hold takes.
  final bool holdRise;

  /// Cuts the label off where a wrapped one would take a second line.
  final bool labelOneLine;

  /// Lets a one-line label be this wide without making the whole control wider
  /// than the circle.
  final double? labelWidth;

  /// False where [semanticLabel] says the same thing already.
  final bool labelIsRead;

  /// Replaces the tap handling around the circle, for a button that answers to
  /// the finger itself.
  final Widget Function(Widget circle)? circleBuilder;

  /// Marks the circle alone (not the label) so the tour can ring it.
  final Key? circleKey;

  final double size;
  final Color color;
  final Widget child;
  final String? label;
  final Color? labelColor;
  final double labelFontSize;
  final double labelTopMargin;
  final String? semanticLabel;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;

  @override
  Widget build(BuildContext context) {
    final face = Container(
      key: circleKey,
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      child: child,
    );
    final circle =
        circleBuilder?.call(face) ??
        PressScale(
          onTap: onTap,
          onLongPress: onLongPress,
          onHeld: onHeld,
          onMaybeHeld: onMaybeHeld,
          holdRise: holdRise,
          pressedScale: pressedScale,
          semanticLabel: semanticLabel,
          child: face,
        );
    if (label == null) return circle;
    final oneLine = labelOneLine || labelWidth != null;
    final text = ExcludeSemantics(
      excluding: !labelIsRead,
      child: Text(
        label!,
        maxLines: oneLine ? 1 : null,
        overflow: oneLine ? TextOverflow.ellipsis : null,
        style: TextStyle(fontSize: labelFontSize, color: labelColor),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        circle,
        SizedBox(height: labelTopMargin),
        if (labelWidth == null)
          text
        else
          SizedBox(
            width: size,
            // With no least width a short name is centred, not left in the box
            child: OverflowBox(minWidth: 0, maxWidth: labelWidth, fit: OverflowBoxFit.deferToChild, child: text),
          ),
      ],
    );
  }
}
