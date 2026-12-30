import 'package:flutter/material.dart';

import '../../../theme/color_util.dart';
import '../../../theme/theme_config.dart';

/// The list page's colours, all from the active theme.
class PickerColors {
  PickerColors(ThemeConfig theme)
    : page = theme.windowBg.withValues(alpha: 1),
      text = theme.primaryText.withValues(alpha: 1),
      // A theme whose buttons are the window's colour would leave the tiles
      // invisible
      tile = theme.circleBtnBg == theme.windowBg
          ? ColorUtil.mix(theme.windowBg, theme.primaryText, 0.12)
          : theme.circleBtnBg,
      line = theme.divider,
      light = ColorUtil.luminance(theme.windowBg) > 0.5;

  final Color page;
  final Color text;
  final Color tile;
  final Color line;
  final bool light;

  /// Words on a tile.
  late final label = ColorUtil.mix(tile, text, 0.84);

  /// Quieter text; mixed, since some themes' own secondary colour is too faint
  /// on a tile.
  late final muted = ColorUtil.mix(page, text, 0.66);
  late final mutedOnTile = ColorUtil.mix(tile, text, 0.64);
  late final soft = ColorUtil.mix(tile, text, 0.77);
  late final faint = ColorUtil.mix(page, text, 0.47);

  // A raised grey on dark themes; on light ones a dark bar, which a pale grey
  // would not pass for
  late final message = ColorUtil.mix(page, text, light ? 0.82 : 0.2);
  /// The page's edge while it moves over a remote of the same colour.
  late final edge = ColorUtil.mix(page, text, light ? 0.12 : 0.24);
  late final onMessage = light ? page : text;
  late final ripple = light ? const Color(0x1F000000) : const Color(0x33FFFFFF);
}
