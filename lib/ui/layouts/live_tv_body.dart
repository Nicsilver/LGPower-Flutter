import 'dart:async';

import 'package:flutter/material.dart';

import '../../theme/color_util.dart';
import '../../theme/theme_manager.dart';
import '../main/widgets/press_scale.dart';
import 'channel_rocker.dart';
import 'layout_dial.dart';
import 'layout_host.dart';
import 'layout_math.dart';
import 'layout_parts.dart';
import 'layout_slider.dart';

const _pad = [
  ['1', '2', '3'],
  ['4', '5', '6'],
  ['7', '8', '9'],
  ['Guide', '0', 'Info'],
];

/// Volume and channel either side of a small dial, over the number pad with
/// Guide and Info.
class LiveTvBody extends StatelessWidget {
  const LiveTvBody({super.key, required this.host, required this.size, required this.onDigit});

  final LayoutHost host;
  final Size size;

  /// For the header to echo, as a TV's channel display does.
  final ValueChanged<String> onDigit;

  void _press(String label) {
    final digit = int.tryParse(label) != null;
    unawaited(host.controller.pressSimple(digit ? label : label.toUpperCase()));
    if (digit) onDigit(label);
  }

  @override
  Widget build(BuildContext context) {
    final controller = host.controller;
    final dial = liveDial(size.width.floor(), size.height.floor());
    const space = SizedBox(width: 14);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: (dial + liveKeysGap + liveKeys).toDouble(),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 68,
                  child: LayoutSlider(host: host, vertical: true, radius: 999, iconSize: 26, endPadding: 18),
                ),
                space,
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: LayoutDial(host: host, okSize: 200, arrowSize: 30, okShare: 0.48)),
                      const SizedBox(height: liveKeysGap * 1.0),
                      SizedBox(
                        height: liveKeys * 1.0,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: backKey(host, iconSize: 26)),
                            space,
                            Expanded(
                              child: LayoutKey(
                                icon: 'ic_mute',
                                iconSize: 26,
                                label: 'Mute',
                                active: controller.currentMuted,
                                onTap: () => unawaited(controller.toggleMute()),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                space,
                SizedBox(width: 68, child: ChannelRocker(host: host)),
              ],
            ),
          ),
          for (var row = 0; row < _pad.length; row++) ...[
            SizedBox(height: row == 0 ? 14 : 8),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < _pad[row].length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(child: _padKey(context, _pad[row][i])),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _padKey(BuildContext context, String label) {
    final theme = AppTheme.of(context);
    final digit = int.tryParse(label) != null;
    return PressScale(
      pressedScale: tileScale,
      rippleShape: tileShape,
      semanticLabel: label,
      onTap: () => _press(label),
      child: Container(
        decoration: BoxDecoration(
          // A step back from the tiles around it, towards the page
          color: ColorUtil.mix(theme.windowBg, theme.circleBtnBg, 0.72),
          borderRadius: BorderRadius.circular(tileRadius),
        ),
        alignment: Alignment.center,
        child: ExcludeSemantics(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              style: TextStyle(
                fontSize: digit ? 28 : 15,
                fontWeight: digit ? FontWeight.w300 : FontWeight.w500,
                color: digit ? theme.primaryText : theme.primaryText.withAlpha(0xCC),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
