import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/layout_store.dart';
import '../main/widgets/circle_button.dart';
import '../main/widgets/scroll_lock.dart';
import '../widgets/app_icon.dart';
import 'big_dial_body.dart';
import 'layout_host.dart';
import 'layout_math.dart';
import 'slabs_body.dart';

/// What a layout puts under the shared header.
class LayoutBody {
  const LayoutBody({required this.minHeight, required this.build, this.cornerPower = true});

  /// With less room than this the body scrolls instead of squeezing further.
  final double minHeight;
  final Widget Function(Size size) build;

  /// False for a layout that has its own power button.
  final bool cornerPower;
}

LayoutBody layoutBody(RemoteLayout layout, LayoutHost host) => switch (layout) {
  RemoteLayout.full => throw ArgumentError('The full remote is the main screen'),
  RemoteLayout.bigDial => LayoutBody(
    minHeight: bigDialMinHeight.toDouble(),
    build: (size) => BigDialBody(host: host, size: size),
  ),
  RemoteLayout.slabs => LayoutBody(
    minHeight: slabsMinHeight.toDouble(),
    build: (_) => SlabsBody(host: host),
  ),
};

/// A layout on screen: the header all of them share (power in the corner, the TV
/// name) with the body under it. The connection dot and the gear are the full
/// remote's own, drawn above this.
class RemoteLayoutView extends StatelessWidget {
  const RemoteLayoutView({super.key, required this.layout, required this.host, required this.title});

  final RemoteLayout layout;
  final LayoutHost host;

  /// The TV name that opens the TV picker.
  final Widget title;

  /// A tablet gets one phone-wide column in the middle.
  static const maxColumn = 480.0;

  @override
  Widget build(BuildContext context) {
    final body = layoutBody(layout, host);
    return LayoutBuilder(
      builder: (context, screen) {
        final column = math.min(screen.maxWidth, maxColumn);
        final side = (screen.maxWidth - column) / 2;
        return Padding(
          padding: EdgeInsets.fromLTRB(side, 0, side, 10 + MediaQuery.paddingOf(context).bottom),
          child: Column(
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: 75, minWidth: column),
                child: Stack(
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 16, bottom: 8),
                      child: Align(
                        alignment: Alignment.topCenter,
                        heightFactor: 1,
                        // Stays clear of the power button on one side and the dot
                        // and gear on the other
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: column - 160),
                          child: title,
                        ),
                      ),
                    ),
                    if (body.cornerPower) Positioned(left: 16, top: 5, child: _power()),
                  ],
                ),
              ),
              Expanded(child: _room(body)),
            ],
          ),
        );
      },
    );
  }

  Widget _power() => CircleButton(
    size: 56,
    color: const Color(0xFFE53935),
    semanticLabel: 'Power',
    onTap: () => unawaited(host.controller.tapPower()),
    onLongPress: host.onPowerIr,
    child: const AppIcon('ic_power', size: 26),
  );

  Widget _room(LayoutBody body) => LayoutBuilder(
    builder: (context, box) {
      final scrolls = box.maxHeight < body.minHeight;
      final size = Size(box.maxWidth, scrolls ? body.minHeight : box.maxHeight);
      final content = SizedBox.fromSize(size: size, child: body.build(size));
      if (!scrolls) return content;
      return ScrollLock(
        builder: (context, locked) => SingleChildScrollView(
          physics: locked ?? const ClampingScrollPhysics(),
          child: content,
        ),
      );
    },
  );
}
