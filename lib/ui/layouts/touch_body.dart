import 'dart:async';

import 'package:flutter/material.dart';

import '../main/widgets/touchpad_overlay.dart';
import '../widgets/back_gesture_exclusion.dart';
import 'layout_host.dart';
import 'layout_math.dart';
import 'layout_parts.dart';
import 'layout_slider.dart';

/// A touchpad from edge to edge, the volume lying under it, then Back,
/// Play/Pause and Home.
class TouchBody extends StatelessWidget {
  const TouchBody({super.key, required this.host, required this.size});

  final LayoutHost host;
  final Size size;

  @override
  Widget build(BuildContext context) {
    final s = touchSizes(size.width.floor(), size.height.floor());
    const around = EdgeInsets.fromLTRB(16, 14, 16, 0);
    const space = SizedBox(width: 14);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: BackGestureExclusion(
            enabled: host.touchpad != null,
            child: TouchpadPad(controller: host.touchpad, radius: 0, clickOnCancel: false),
          ),
        ),
        Padding(
          padding: around,
          child: SizedBox(
            height: s.slider.toDouble(),
            child: LayoutSlider(host: host, vertical: false, radius: 999, iconSize: 32),
          ),
        ),
        Padding(
          padding: around,
          child: SizedBox(
            height: s.keys.toDouble(),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 2, child: backKey(host, iconSize: 32)),
                space,
                Expanded(flex: 3, child: playPauseKey(host, iconSize: 36)),
                space,
                Expanded(
                  flex: 2,
                  child: LayoutKey(
                    icon: 'ic_home',
                    iconSize: 32,
                    label: 'Home',
                    onTap: () => unawaited(host.controller.pressSimple('HOME')),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
