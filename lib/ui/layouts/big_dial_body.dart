import 'package:flutter/material.dart';

import 'layout_dial.dart';
import 'layout_host.dart';
import 'layout_math.dart';
import 'layout_parts.dart';
import 'layout_slider.dart';

/// Large arrows and OK, the volume under them, Back and Play/Pause at the bottom.
class BigDialBody extends StatelessWidget {
  const BigDialBody({super.key, required this.host, required this.size});

  final LayoutHost host;
  final Size size;

  @override
  Widget build(BuildContext context) {
    final s = bigDialSizes(size.width.floor(), size.height.floor());
    final gap = s.gap.toDouble();
    const side = EdgeInsets.symmetric(horizontal: 16);
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox.square(
          dimension: s.dial.toDouble(),
          child: LayoutDial(host: host, okSize: 168, arrowSize: 42),
        ),
        SizedBox(height: gap),
        Padding(
          padding: side,
          child: SizedBox(
            height: s.slider.toDouble(),
            child: LayoutSlider(host: host, vertical: false, radius: 999, iconSize: 32),
          ),
        ),
        SizedBox(height: gap),
        Padding(
          padding: side,
          child: SizedBox(
            height: s.keys.toDouble(),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 100, child: backKey(host, iconSize: 36)),
                SizedBox(width: gap),
                Expanded(flex: 145, child: playPauseKey(host, iconSize: 42)),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
