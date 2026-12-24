import 'package:flutter/material.dart';

import '../../theme/theme_manager.dart';
import '../widgets/app_icon.dart';

/// An indented row under another one: what it sets, the current value and a
/// chevron.
class SubRow extends StatelessWidget {
  const SubRow({
    super.key,
    required this.label,
    required this.value,
    required this.fontSize,
    required this.height,
    required this.onTap,
    this.semanticLabel,
  });

  final String label;
  final String value;
  final double fontSize;
  final double height;
  final VoidCallback onTap;

  /// Read instead of the row's own texts, where those alone don't say whose row
  /// it is.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final row = Container(
      constraints: BoxConstraints(minHeight: height),
      padding: const EdgeInsets.fromLTRB(32, 8, 12, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: TextStyle(fontSize: fontSize, color: theme.primaryText)),
          ),
          const SizedBox(width: 8),
          Text(value, style: TextStyle(fontSize: fontSize, color: theme.secondaryText)),
          const SizedBox(width: 8),
          AppIcon(
            'ic_chevron_right',
            size: 16,
            color: theme.statusBarLightIcons ? const Color(0xFFAAAAAA) : const Color(0xFF555555),
          ),
        ],
      ),
    );
    return InkWell(
      onTap: onTap,
      child: semanticLabel == null
          ? MergeSemantics(child: row)
          : Semantics(button: true, label: semanticLabel, excludeSemantics: true, onTap: onTap, child: row),
    );
  }
}
