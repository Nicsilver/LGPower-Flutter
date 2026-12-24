import 'dart:async';

import 'package:flutter/material.dart';

import '../../theme/theme_manager.dart';
import '../main/widgets/press_scale.dart';
import '../widgets/app_icon.dart';
import 'layout_dial.dart';
import 'layout_host.dart';
import 'layout_math.dart';
import 'layout_parts.dart';
import 'layout_slider.dart';
import 'shortcut_tiles.dart';

const _most = 8;
const _columns = 4;

/// App shortcuts on top, the dial with a key in each corner, the volume and the
/// media keys.
class StreamingBody extends StatelessWidget {
  const StreamingBody({super.key, required this.host, required this.size});

  final LayoutHost host;
  final Size size;

  static int rows(LayoutHost host) =>
      ShortcutTiles.rowCount(host.controller.shortcuts.length, most: _most, columns: _columns);

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final controller = host.controller;
    final count = rows(host);
    final s = streamSizes(size.width.floor(), size.height.floor(), rows: count);
    final muted = controller.currentMuted;
    const gap = SizedBox(height: 14);

    Widget corner(
      Alignment at,
      String icon,
      String label,
      VoidCallback onTap, {
      VoidCallback? onLongPress,
      bool active = false,
    }) => Align(
      alignment: at,
      child: roundKey(
        theme,
        icon: icon,
        label: label,
        active: active,
        onTap: onTap,
        onLongPress: onLongPress,
      ),
    );

    Widget media(String icon, double iconSize, String label, VoidCallback onTap) => Expanded(
      child: PressScale(
        pressedScale: tileScale,
        rippleShape: tileShape,
        semanticLabel: label,
        onTap: onTap,
        child: ColoredBox(
          color: Colors.transparent,
          child: Center(child: AppIcon(icon, size: iconSize, color: theme.circleBtnIconTint)),
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ShortcutTiles(host: host, most: _most, columns: _columns, rowHeight: s.tile.toDouble()),
          gap,
          SizedBox(
            height: s.dial.toDouble(),
            child: Stack(
              children: [
                Center(
                  child: SizedBox.square(
                    dimension: s.dial.toDouble(),
                    child: LayoutDial(
                      host: host,
                      okSize: 200,
                      arrowSize: count == 1 ? 36 : 34,
                      okShare: 0.43,
                    ),
                  ),
                ),
                corner(Alignment.topLeft, 'ic_home', 'Home', () => unawaited(controller.pressSimple('HOME'))),
                corner(
                  Alignment.topRight,
                  'ic_mute',
                  'Mute',
                  () => unawaited(controller.toggleMute()),
                  active: muted,
                ),
                corner(
                  Alignment.bottomLeft,
                  'ic_back',
                  'Back',
                  () => unawaited(controller.pressSimple('BACK')),
                  onLongPress: () => unawaited(controller.pressSimple('EXIT')),
                ),
                corner(Alignment.bottomRight, 'ic_keyboard', 'Keyboard', host.openKeyboard),
              ],
            ),
          ),
          gap,
          SizedBox(
            height: s.volume.toDouble(),
            child: LayoutSlider(host: host, vertical: false, radius: 999, iconSize: 28),
          ),
          gap,
          Container(
            height: s.strip.toDouble(),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: theme.circleBtnBg,
              borderRadius: BorderRadius.circular(tileRadius),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                media('ic_rewind', 34, 'Rewind', () => unawaited(controller.pressSimple('REWIND'))),
                media('ic_play_pause', 42, 'Play/Pause', () => unawaited(controller.tapPlayPause())),
                media('ic_fast_forward', 34, 'Forward', () => unawaited(controller.pressSimple('FASTFORWARD'))),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
