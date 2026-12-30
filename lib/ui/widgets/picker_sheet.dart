import 'package:flutter/material.dart';

import '../../core/haptics.dart';
import '../../theme/theme_config.dart';
import '../../theme/theme_manager.dart';
import 'section.dart';

/// (id, label, is currently active) — one row in the sheet.
typedef PickerRow = (String id, String label, bool ticked);

/// Bottom sheet picker (spec 3.5), mirroring `PickerSheet.kt`'s
/// `showPickerSheet`. Selecting a row waits 110ms before dismissing so its
/// ripple is visible first; [onLongPress], when given, dismisses immediately
/// with a haptic (the caller is expected to show a follow-up action sheet —
/// this function only reports which row id was held).
Future<void> showPickerSheet(
  BuildContext context, {
  required String title,
  required List<PickerRow> rows,
  required ValueChanged<String> onSelect,
  ValueChanged<String>? onLongPress,
  // A card of its own for what is not one of the choices above
  (String id, String label)? footer,
  (String id, String label)? extra,
}) {
  final theme = AppTheme.of(context);
  // The rows still take taps in the moment before the sheet closes
  var picked = false;
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.5),
    // The default sheet caps itself at ~9/16 of the screen, which clips the
    // nine picture modes; size to content instead and scroll past 85 %.
    isScrollControlled: true,
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * 0.85,
    ),
    // The Material default sheet shape/clip would round its own corners on
    // top of the windowBg container painting its own 20dp top radius below.
    shape: const RoundedRectangleBorder(),
    builder: (sheetContext) {
      // Closed another way meanwhile, a pop would take the screen below
      void close() {
        if (sheetContext.mounted && (ModalRoute.of(sheetContext)?.isCurrent ?? false)) {
          Navigator.of(sheetContext).pop();
        }
      }

      Widget tile(PickerRow row, {required bool longPress}) => _PickerRowTile(
        row: row,
        theme: theme,
        onTap: () async {
          if (picked) return;
          picked = true;
          // Let the ripple show before the sheet goes away.
          await Future.delayed(const Duration(milliseconds: 110));
          close();
          onSelect(row.$1);
        },
        onLongPress: !longPress || onLongPress == null
            ? null
            : () {
                if (picked) return;
                picked = true;
                // Flutter has no equivalent of Android's
                // HapticFeedbackConstants.LONG_PRESS; heavy is the closest
                // built-in analog.
                Haptics.heavy();
                close();
                onLongPress(row.$1);
              },
      );
      return Container(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        decoration: BoxDecoration(
          color: theme.windowBg,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(20),
            topRight: Radius.circular(20),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SectionLabel(title),
            ),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SurfaceCard(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < rows.length; i++) ...[
                            if (i > 0) const RowDivider(),
                            _InView(active: rows[i].$3, child: tile(rows[i], longPress: true)),
                          ],
                        ],
                      ),
                    ),
                    if (footer != null || extra != null) ...[
                      const SizedBox(height: 14),
                      SurfaceCard(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (footer != null) tile((footer.$1, footer.$2, false), longPress: false),
                            if (footer != null && extra != null) const RowDivider(),
                            if (extra != null) tile((extra.$1, extra.$2, false), longPress: false),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// Scrolls the sheet down to the active row when it opens below the visible
/// part; a list that fits stays put.
class _InView extends StatefulWidget {
  const _InView({required this.active, required this.child});

  final bool active;
  final Widget child;

  @override
  State<_InView> createState() => _InViewState();
}

class _InViewState extends State<_InView> {
  @override
  void initState() {
    super.initState();
    if (!widget.active) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Scrollable.ensureVisible(context, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _PickerRowTile extends StatelessWidget {
  const _PickerRowTile({
    required this.row,
    required this.theme,
    required this.onTap,
    this.onLongPress,
  });

  final PickerRow row;
  final ThemeConfig theme;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final (_, label, ticked) = row;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        splashColor: theme.primaryText.withAlpha(0x2A),
        highlightColor: theme.primaryText.withAlpha(0x2A),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Container(
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          alignment: Alignment.centerLeft,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(fontSize: 15, color: theme.primaryText),
                ),
              ),
              if (ticked)
                Text(
                  '✓',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: theme.btnAccentBg,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
