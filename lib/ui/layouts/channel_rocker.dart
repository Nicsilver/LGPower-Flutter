import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/haptics.dart';
import '../../theme/theme_manager.dart';
import '../main/widgets/dpad.dart';
import '../main/widgets/scroll_lock.dart';
import '../main/widgets/slider_gesture.dart';
import '../widgets/app_icon.dart';
import 'layout_host.dart';

/// The standing channel pill: its upper half is channel up, its lower half
/// channel down.
class ChannelRocker extends StatefulWidget {
  const ChannelRocker({super.key, required this.host});

  final LayoutHost host;

  @override
  State<ChannelRocker> createState() => _ChannelRockerState();
}

class _ChannelRockerState extends State<ChannelRocker> {
  final _gesture = SliderGesture();
  int? _pointer;
  bool? _pressedUp;

  void _down(PointerDownEvent event, double length) {
    if (_pointer != null) return;
    _pointer = event.pointer;
    ScrollLock.of(context)?.value = true;
    _gesture.down(event.localPosition.dy);
    setState(() => _pressedUp = event.localPosition.dy < length / 2);
  }

  void _move(PointerMoveEvent event) {
    if (!mounted || event.pointer != _pointer) return;
    if (_gesture.travel(event.localPosition.dy, swipeEnabled: false)) setState(() => _pressedUp = null);
  }

  void _up(PointerUpEvent event, double length) {
    if (!mounted || event.pointer != _pointer) return;
    final tap = _gesture.isTap;
    final up = event.localPosition.dy < length / 2;
    _finish();
    if (!tap) return;
    Haptics.light();
    unawaited(up ? widget.host.controller.channelUp() : widget.host.controller.channelDown());
  }

  void _cancel(PointerCancelEvent event) {
    if (mounted && event.pointer == _pointer) _finish();
  }

  void _finish() {
    ScrollLock.of(context)?.value = false;
    _pointer = null;
    setState(() => _pressedUp = null);
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    Widget end(String icon, String label, VoidCallback step) => Semantics(
      button: true,
      label: label,
      onTap: step,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: AppIcon(icon, size: 26, color: theme.circleBtnIconTint),
      ),
    );

    return LayoutBuilder(
      builder: (context, box) => Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => _down(e, box.maxHeight),
        onPointerMove: _move,
        onPointerUp: (e) => _up(e, box.maxHeight),
        onPointerCancel: _cancel,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: ColoredBox(
            color: theme.pillBg,
            child: Stack(
              children: [
                if (_pressedUp != null)
                  Align(
                    alignment: _pressedUp! ? Alignment.topCenter : Alignment.bottomCenter,
                    child: FractionallySizedBox(
                      widthFactor: 1,
                      heightFactor: 0.5,
                      child: ColoredBox(color: dpadHighlight(theme)),
                    ),
                  ),
                Align(
                  alignment: Alignment.topCenter,
                  child: end('ic_channel_up', 'Channel up', () => unawaited(widget.host.controller.channelUp())),
                ),
                Center(
                  child: Text(
                    'CH',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: theme.primaryText),
                  ),
                ),
                Align(
                  alignment: Alignment.bottomCenter,
                  child: end(
                    'ic_channel_down',
                    'Channel down',
                    () => unawaited(widget.host.controller.channelDown()),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
