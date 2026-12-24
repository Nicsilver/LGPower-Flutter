import 'dart:async';

import 'package:flutter/material.dart';

import '../../theme/theme_manager.dart';
import '../main/remote_controller.dart';
import 'layout_dial.dart';
import 'layout_host.dart';
import 'layout_math.dart';
import 'layout_parts.dart';
import 'layout_slider.dart';
import 'shortcut_tiles.dart';

const _most = 4;
const _columns = 2;

/// What is on and power at the top, then everything else within a thumb's reach,
/// the dial and the volume changing sides for the left hand.
class OneHandBody extends StatefulWidget {
  const OneHandBody({super.key, required this.host, required this.size});

  final LayoutHost host;
  final Size size;

  static int rows(LayoutHost host) =>
      ShortcutTiles.rowCount(host.controller.shortcuts.length, most: _most, columns: _columns);

  @override
  State<OneHandBody> createState() => _OneHandBodyState();
}

class _OneHandBodyState extends State<OneHandBody> {
  RemoteController? _watched;

  // Tickers are off under a screen that covers the remote, where nothing shows
  // the answers
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _watch(TickerMode.valuesOf(context).enabled ? widget.host.controller : null);
  }

  void _watch(RemoteController? controller) {
    if (identical(controller, _watched)) return;
    _watched?.releaseNowPlaying();
    _watched = controller?..retainNowPlaying();
  }

  @override
  void dispose() {
    _watch(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final host = widget.host;
    final controller = host.controller;
    final now = controller.nowPlaying;
    final count = OneHandBody.rows(host);
    final s = handSizes(widget.size.width.floor(), widget.size.height.floor(), rows: count);
    const gap = SizedBox(height: 14);
    const space = SizedBox(width: 14);

    final dial = Expanded(child: LayoutDial(host: host, okSize: 128, arrowSize: 36));
    final volume = SizedBox(
      width: handVolume.toDouble(),
      child: LayoutSlider(host: host, vertical: true, radius: 999, iconSize: 28, endPadding: 18),
    );
    final back = Expanded(flex: 10, child: backKey(host, iconSize: 32));
    final playPause = Expanded(flex: 17, child: playPauseKey(host, iconSize: 36));

    Widget line(String text, double size, Color color, [FontWeight? weight]) => Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: size, height: 1.25, color: color, fontWeight: weight),
    );

    Widget row(int height, List<Widget> children) => SizedBox(
      height: height.toDouble(),
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: handTop.toDouble(),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  Expanded(
                    // A large font setting must not push the lines out of the row
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: SizedBox(
                        width: widget.size.width - 32 - 8 - 16 - handTop,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            line(now.title, 30, theme.primaryText, FontWeight.bold),
                            if (now.detail.isNotEmpty) line(now.detail, 17, theme.secondaryText),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  powerButton(host, size: handTop.toDouble(), iconSize: 36),
                ],
              ),
            ),
          ),
          gap,
          ShortcutTiles(host: host, most: _most, columns: _columns, rowHeight: s.tile.toDouble()),
          gap,
          // The small keys take what the sized rows leave
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: LayoutKey(
                    icon: 'ic_home',
                    iconSize: 30,
                    label: 'Home',
                    onTap: () => unawaited(controller.pressSimple('HOME')),
                  ),
                ),
                space,
                Expanded(
                  child: LayoutKey(
                    icon: 'ic_mute',
                    iconSize: 30,
                    label: 'Mute',
                    active: controller.currentMuted,
                    onTap: () => unawaited(controller.toggleMute()),
                  ),
                ),
                space,
                Expanded(
                  child: LayoutKey(icon: 'ic_input', iconSize: 30, label: 'Input', onTap: host.openInputs),
                ),
              ],
            ),
          ),
          gap,
          row(s.dial, host.leftHanded ? [volume, space, dial] : [dial, space, volume]),
          gap,
          row(s.bottom, host.leftHanded ? [playPause, space, back] : [back, space, playPause]),
        ],
      ),
    );
  }
}
