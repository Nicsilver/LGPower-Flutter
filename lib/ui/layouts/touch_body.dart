import 'dart:async';

import 'package:flutter/material.dart';

import 'layout_host.dart';
import 'layout_parts.dart';
import 'layout_slider.dart';
import 'touch_pad.dart';

const _padMin = 220;
const _bottomMin = 80;
const _bottomMax = 112;
const touchMinHeight = _padMin + 14 + _bottomMin;

/// A large touch surface beside the volume, with Back, Play/Pause and Home under
/// it.
class TouchBody extends StatelessWidget {
  const TouchBody({super.key, required this.host, required this.size});

  final LayoutHost host;
  final Size size;

  @override
  Widget build(BuildContext context) {
    const space = SizedBox(width: 14);
    final bottom = (size.height.floor() - 14 - _padMin).clamp(_bottomMin, _bottomMax);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: TouchPad(host: host)),
                space,
                SizedBox(
                  width: 72,
                  child: LayoutSlider(host: host, vertical: true, radius: 999, iconSize: 28),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: bottom.toDouble(),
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
        ],
      ),
    );
  }
}
