import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../net/webos_client.dart';
import '../../theme/theme_manager.dart';
import '../main/widgets/press_scale.dart';
import 'layout_host.dart';
import 'layout_math.dart';
import 'layout_parts.dart';

const _radius = 20.0;

/// The first [most] shortcuts as coloured tiles in rows that fill the width.
/// With none saved, one tile that leads to where they are picked.
class ShortcutTiles extends StatelessWidget {
  const ShortcutTiles({
    super.key,
    required this.host,
    required this.most,
    required this.columns,
    required this.rowHeight,
  });

  final LayoutHost host;
  final int most;
  final int columns;
  final double rowHeight;

  /// How many rows [count] shortcuts take; the tile for adding them is one.
  static int rowCount(int count, {required int most, required int columns}) =>
      math.max(1, shortcutRows(count, most: most, columns: columns).length);

  @override
  Widget build(BuildContext context) {
    final apps = host.controller.shortcuts;
    final sizes = shortcutRows(apps.length, most: most, columns: columns);
    var next = 0;
    final rows = [
      if (sizes.isEmpty) [_addTile(context)],
      for (final n in sizes) [for (var i = 0; i < n; i++) _tile(context, apps[next++])],
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var row = 0; row < rows.length; row++) ...[
          if (row > 0) const SizedBox(height: tileGap * 1.0),
          SizedBox(
            height: rowHeight,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < rows[row].length; i++) ...[
                  if (i > 0) const SizedBox(width: tileGap * 1.0),
                  Expanded(child: rows[row][i]),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _tile(BuildContext context, TvApp app) {
    final theme = AppTheme.of(context);
    final color = host.controller.client.loadCachedColor(app.id);
    return _Tile(
      label: app.title,
      color: color == null ? theme.circleBtnBg : Color(color),
      textColor: color == null ? theme.primaryText : Colors.white,
      bold: true,
      onTap: () => unawaited(host.controller.launchShortcut(app)),
    );
  }

  Widget _addTile(BuildContext context) {
    final theme = AppTheme.of(context);
    return _Tile(
      label: 'Add app shortcuts',
      color: theme.circleBtnBg,
      textColor: theme.secondaryText,
      bold: false,
      onTap: host.openShortcutSettings,
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.label,
    required this.color,
    required this.textColor,
    required this.bold,
    required this.onTap,
  });

  final String label;
  final Color color;
  final Color textColor;
  final bool bold;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return PressScale(
      pressedScale: tileScale,
      rippleShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(_radius)),
      semanticLabel: label,
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(_radius)),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        alignment: Alignment.center,
        child: ExcludeSemantics(child: LayoutBuilder(builder: _label)),
      ),
    );
  }

  // Shrinks until the longest word fits, so no word is broken over two lines
  Widget _label(BuildContext context, BoxConstraints box) {
    var size = MediaQuery.textScalerOf(context).scale(17);
    final base = DefaultTextStyle.of(context).style;
    TextStyle style() => base.copyWith(
      fontSize: size,
      height: 1.2,
      fontWeight: bold ? FontWeight.bold : FontWeight.normal,
      color: textColor,
    );
    final painter = TextPainter(textDirection: Directionality.of(context), textScaler: TextScaler.noScaling);
    bool fits() => label.split(' ').every((word) {
      painter
        ..text = TextSpan(text: word, style: style())
        ..layout();
      return painter.width <= box.maxWidth;
    });
    while (size > 10 && !fits()) {
      size -= 1;
    }
    painter.dispose();
    return Text(
      label,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      textScaler: TextScaler.noScaling,
      style: style(),
    );
  }
}
