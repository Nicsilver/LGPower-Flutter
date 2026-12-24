import 'dart:async';

import 'package:flutter/material.dart';

import '../../theme/color_util.dart';
import '../../theme/theme_config.dart';
import '../../theme/theme_manager.dart';
import '../main/widgets/press_scale.dart';
import '../widgets/app_icon.dart';
import 'layout_host.dart';
import 'layout_math.dart';
import 'layout_parts.dart';
import 'layout_slider.dart';

/// Every control a tile that reaches the edge; all of them grow by the same share.
class SlabsBody extends StatelessWidget {
  const SlabsBody({super.key, required this.host});

  final LayoutHost host;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    const gap = slabsGap * 1.0;
    final bands = [
      _arrow(theme, 'UP', 'ic_arrow_up', 'Up'),
      Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(flex: 2, child: _arrow(theme, 'LEFT', 'ic_arrow_left', 'Left')),
          const SizedBox(width: gap),
          Expanded(flex: 3, child: _ok(theme)),
          const SizedBox(width: gap),
          Expanded(flex: 2, child: _arrow(theme, 'RIGHT', 'ic_arrow_right', 'Right')),
        ],
      ),
      _arrow(theme, 'DOWN', 'ic_arrow_down', 'Down'),
      LayoutSlider(host: host, vertical: false, radius: tileRadius, iconSize: 30),
      Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(flex: 2, child: backKey(host, iconSize: 34)),
          const SizedBox(width: gap),
          Expanded(flex: 3, child: playPauseKey(host, iconSize: 38)),
        ],
      ),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < bands.length; i++) ...[
            if (i > 0) const SizedBox(height: gap),
            Expanded(flex: slabShares[i], child: bands[i]),
          ],
        ],
      ),
    );
  }

  Widget _arrow(ThemeConfig theme, String code, String icon, String label) => HoldKeyArea(
    host: host,
    keyCode: code,
    semanticLabel: label,
    child: Container(
      decoration: BoxDecoration(color: theme.dpadRingBg, borderRadius: BorderRadius.circular(tileRadius)),
      alignment: Alignment.center,
      child: AppIcon(icon, size: 44, color: theme.circleBtnIconTint),
    ),
  );

  // One shade off the arrows, so the middle can be told apart without reading it
  Widget _ok(ThemeConfig theme) => PressScale(
    pressedScale: tileScale,
    rippleShape: tileShape,
    semanticLabel: 'OK',
    onTap: () => unawaited(host.controller.pressSimple('ENTER')),
    child: Container(
      decoration: BoxDecoration(
        color: ColorUtil.mix(theme.dpadRingBg, theme.primaryText, isDarkTheme(theme) ? 0.06 : 0.1),
        borderRadius: BorderRadius.circular(tileRadius),
      ),
      alignment: Alignment.center,
      child: ExcludeSemantics(
        child: Text(
          'OK',
          style: TextStyle(fontSize: 34, fontWeight: FontWeight.bold, color: theme.primaryText),
        ),
      ),
    ),
  );
}
