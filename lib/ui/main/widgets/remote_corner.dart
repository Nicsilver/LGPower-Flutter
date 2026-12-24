import 'package:flutter/material.dart';

import '../../../theme/theme_manager.dart';
import '../../widgets/app_icon.dart';
import '../remote_controller.dart';
import 'ripple.dart';

Color statusColor(TvStatus status) => switch (status) {
  TvStatus.checking => const Color(0xFF888888),
  TvStatus.connected => const Color(0xFF4CAF50),
  TvStatus.searching => const Color(0xFFFF9800),
  TvStatus.pairing => const Color(0xFFFF9800),
  TvStatus.disconnected => const Color(0xFFF44336),
};

/// The connection dot and the gear in the top right corner, on every remote.
class RemoteCorner extends StatelessWidget {
  const RemoteCorner({super.key, required this.status, required this.onSettings, this.dotKey, this.gearKey});

  final TvStatus status;
  final VoidCallback onSettings;
  final Key? dotKey;
  final Key? gearKey;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          key: dotKey,
          width: 6,
          height: 6,
          margin: const EdgeInsets.only(right: 4),
          decoration: BoxDecoration(color: statusColor(status), shape: BoxShape.circle),
        ),
        GestureDetector(
          key: gearKey,
          onTap: onSettings,
          child: PointerRipple(
            child: Semantics(
              button: true,
              label: 'App Settings',
              child: Opacity(
                opacity: 0.35,
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: Center(child: AppIcon('ic_settings', size: 24, color: theme.primaryText)),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
