import 'package:flutter/material.dart';

import '../../core/haptics.dart';
import '../../theme/theme_manager.dart';
import '../main/widgets/dpad.dart';
import '../main/widgets/scroll_lock.dart';
import '../main/widgets/slider_gesture.dart';
import '../widgets/app_icon.dart';
import 'layout_host.dart';
import 'layout_math.dart';

const _fill = Color(0x334FC3F7);
const _mutedFill = Color(0x66888888);
const _bubbleWidth = 92.0;
const _bubbleHeight = 72.0;
const _bubbleLift = 84.0;
const _unmuteReach = 48.0;

/// A layout's volume slider, lying down or standing. Lying down, the number
/// rides above the thumb during a drag, where the thumb cannot cover it.
class LayoutSlider extends StatefulWidget {
  const LayoutSlider({
    super.key,
    required this.host,
    required this.vertical,
    required this.radius,
    required this.iconSize,
    this.endPadding = 28,
  });

  final LayoutHost host;
  final bool vertical;
  final double radius;
  final double iconSize;
  final double endPadding;

  @override
  State<LayoutSlider> createState() => _LayoutSliderState();
}

class _LayoutSliderState extends State<LayoutSlider> {
  final _gesture = SliderGesture();
  int? _pointer;
  // What the TV reports meanwhile must not move the level under the finger
  int? _dragLevel;
  bool? _pressedStart;

  double _pos(Offset p) => widget.vertical ? p.dy : p.dx;

  void _down(PointerDownEvent event, double length) {
    if (_pointer != null) return;
    _pointer = event.pointer;
    ScrollLock.of(context)?.value = true;
    final pos = _pos(event.localPosition);
    _gesture.down(pos);
    setState(() => _pressedStart = pos < length / 2);
  }

  // A finger still down when this is taken away goes on reporting to it
  void _move(PointerMoveEvent event, double length) {
    if (!mounted || event.pointer != _pointer) return;
    final pos = _pos(event.localPosition);
    if (_gesture.travel(pos, swipeEnabled: widget.host.controller.volumeSwipe)) {
      setState(() => _pressedStart = null);
    }
    if (!_gesture.dragging) return;
    final level = levelAt(pos, length, vertical: widget.vertical);
    setState(() => _dragLevel = level);
    widget.host.controller.volumeDragMove(level);
    _gesture.tick(level);
  }

  void _up(PointerUpEvent event, double length) {
    if (!mounted || event.pointer != _pointer) return;
    final controller = widget.host.controller;
    final pos = _pos(event.localPosition);
    final dragged = _gesture.dragging;
    final tap = _gesture.isTap;
    final muted = controller.currentMuted;
    _finish();
    Haptics.light();
    if (dragged) {
      controller.volumeDragEnd(levelAt(pos, length, vertical: widget.vertical));
    } else if (tap) {
      switch (levelTap(pos, length, vertical: widget.vertical, muted: muted, numberReach: _unmuteReach)) {
        case LevelTap.unmute:
          controller.toggleMute();
        case LevelTap.up:
          controller.volumeTapUp();
        case LevelTap.down:
          controller.volumeTapDown();
      }
    }
  }

  void _cancel(PointerCancelEvent event) {
    if (!mounted || event.pointer != _pointer) return;
    final draggedTo = _dragLevel;
    _finish();
    if (draggedTo != null) widget.host.controller.volumeDragEnd(draggedTo);
  }

  @override
  void dispose() {
    if (_dragLevel != null) widget.host.controller.volumeDragDropped();
    super.dispose();
  }

  void _finish() {
    ScrollLock.of(context)?.value = false;
    _pointer = null;
    _gesture.dragging = false;
    setState(() {
      _dragLevel = null;
      _pressedStart = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final controller = widget.host.controller;
    final vertical = widget.vertical;
    final muted = controller.currentMuted;
    final shown = _dragLevel ?? controller.currentVolume;
    final lifted = _dragLevel != null && !vertical;
    final fraction = (shown ?? 0).clamp(0, 100) / 100;
    final highlight = dpadHighlight(theme);

    Widget end(String icon, String label, VoidCallback step) => Positioned(
      left: vertical ? 0 : (icon == 'ic_volume_down' ? widget.endPadding : null),
      right: vertical ? 0 : (icon == 'ic_volume_up' ? widget.endPadding : null),
      top: vertical ? (icon == 'ic_volume_up' ? widget.endPadding : null) : 0,
      bottom: vertical ? (icon == 'ic_volume_down' ? widget.endPadding : null) : 0,
      child: Center(
        child: Semantics(
          button: true,
          label: label,
          onTap: step,
          child: AppIcon(icon, size: widget.iconSize, color: theme.circleBtnIconTint),
        ),
      ),
    );

    final muteSize = vertical ? 24.0 : 28.0;
    return LayoutBuilder(
      builder: (context, box) {
        final length = vertical ? box.maxHeight : box.maxWidth;
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) => _down(e, length),
          onPointerMove: (e) => _move(e, length),
          onPointerUp: (e) => _up(e, length),
          onPointerCancel: _cancel,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(widget.radius),
                  child: ColoredBox(
                    color: theme.pillBg,
                    child: Stack(
                      children: [
                        Align(
                          alignment: vertical ? Alignment.bottomCenter : Alignment.centerLeft,
                          child: FractionallySizedBox(
                            widthFactor: vertical ? 1 : fraction,
                            heightFactor: vertical ? fraction : 1,
                            child: ColoredBox(color: muted ? _mutedFill : _fill),
                          ),
                        ),
                        if (_pressedStart != null)
                          Align(
                            alignment: vertical
                                ? (_pressedStart! ? Alignment.topCenter : Alignment.bottomCenter)
                                : (_pressedStart! ? Alignment.centerLeft : Alignment.centerRight),
                            child: FractionallySizedBox(
                              widthFactor: vertical ? 1 : 0.5,
                              heightFactor: vertical ? 0.5 : 1,
                              child: ColoredBox(color: highlight),
                            ),
                          ),
                        end('ic_volume_down', 'Volume Down', controller.volumeTapDown),
                        end('ic_volume_up', 'Volume Up', controller.volumeTapUp),
                        if (!lifted)
                          Center(
                            child: Semantics(
                              label:
                                  'Volume ${shown ?? 'unknown'}${muted ? ', muted. Tap to unmute' : ''}',
                              onTap: muted ? controller.toggleMute : null,
                              excludeSemantics: true,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (muted) ...[
                                      AppIcon('ic_mute', size: muteSize, color: theme.primaryText),
                                      SizedBox(width: vertical ? 4 : 10),
                                    ],
                                    Text(
                                      shown?.toString() ?? '',
                                      maxLines: 1,
                                      style: TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.bold,
                                        color: theme.primaryText,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              if (lifted)
                Positioned(
                  left: (length * fraction - _bubbleWidth / 2).clamp(
                    0.0,
                    length > _bubbleWidth ? length - _bubbleWidth : 0.0,
                  ),
                  top: -_bubbleLift,
                  width: _bubbleWidth,
                  height: _bubbleHeight,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: theme.btnAccentBg,
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: Center(
                      child: Text(
                        '$shown',
                        style: TextStyle(fontSize: 34, fontWeight: FontWeight.bold, color: theme.btnAccentText),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
