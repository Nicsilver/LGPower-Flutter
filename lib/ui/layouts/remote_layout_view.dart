import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/layout_store.dart';
import '../../theme/theme_manager.dart';
import '../main/widgets/scroll_lock.dart';
import 'big_dial_body.dart';
import 'layout_host.dart';
import 'layout_math.dart';
import 'layout_parts.dart';
import 'live_tv_body.dart';
import 'one_hand_body.dart';
import 'slabs_body.dart';
import 'streaming_body.dart';
import 'touch_body.dart';

/// What a layout puts under the shared header.
class LayoutBody {
  const LayoutBody({required this.minHeight, required this.build, this.cornerPower = true});

  /// With less room than this the body scrolls instead of squeezing further.
  final double minHeight;
  final Widget Function(Size size) build;

  /// False for a layout that has its own power button.
  final bool cornerPower;
}

/// [onDigit] takes each digit typed on a number pad, for the header to echo.
LayoutBody layoutBody(RemoteLayout layout, LayoutHost host, ValueChanged<String> onDigit) => switch (layout) {
  RemoteLayout.full => throw ArgumentError('The full remote is the main screen'),
  RemoteLayout.bigDial => LayoutBody(
    minHeight: bigDialMinHeight.toDouble(),
    build: (size) => BigDialBody(host: host, size: size),
  ),
  RemoteLayout.slabs => LayoutBody(
    minHeight: slabsMinHeight.toDouble(),
    build: (_) => SlabsBody(host: host),
  ),
  RemoteLayout.streaming => LayoutBody(
    minHeight: streamMinHeight(StreamingBody.rows(host)).toDouble(),
    build: (size) => StreamingBody(host: host, size: size),
  ),
  RemoteLayout.oneHand => LayoutBody(
    minHeight: handMinHeight(OneHandBody.rows(host)).toDouble(),
    build: (size) => OneHandBody(host: host, size: size),
    cornerPower: false,
  ),
  RemoteLayout.liveTv => LayoutBody(
    minHeight: liveMinHeight.toDouble(),
    build: (size) => LiveTvBody(host: host, size: size, onDigit: onDigit),
  ),
  RemoteLayout.touch => LayoutBody(
    minHeight: touchMinHeight.toDouble(),
    build: (size) => TouchBody(host: host, size: size),
  ),
};

/// A layout on screen: the header all of them share (power in the corner, the TV
/// name) with the body under it. The connection dot and the gear are the full
/// remote's own, drawn above this.
class RemoteLayoutView extends StatefulWidget {
  const RemoteLayoutView({super.key, required this.layout, required this.host, required this.title});

  final RemoteLayout layout;
  final LayoutHost host;

  /// The TV name that opens the TV picker.
  final Widget title;

  /// A tablet gets one phone-wide column in the middle.
  static const maxColumn = 480.0;

  @override
  State<RemoteLayoutView> createState() => _RemoteLayoutViewState();
}

class _RemoteLayoutViewState extends State<RemoteLayoutView> {
  // Shown in place of the TV name. Held here rather than by the number pad,
  // which is built anew when the body starts or stops scrolling
  String _typed = '';
  Timer? _clearTyped;

  void _echo(String digit) {
    setState(() => _typed = typedAfter(_typed, digit));
    _clearTyped?.cancel();
    _clearTyped = Timer(const Duration(seconds: 2), () => setState(() => _typed = ''));
  }

  @override
  void dispose() {
    _clearTyped?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final body = layoutBody(widget.layout, widget.host, _echo);
    return LayoutBuilder(
      builder: (context, screen) {
        final column = math.min(screen.maxWidth, RemoteLayoutView.maxColumn);
        final side = (screen.maxWidth - column) / 2;
        return Padding(
          padding: EdgeInsets.fromLTRB(side, 0, side, 10 + MediaQuery.viewPaddingOf(context).bottom),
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
                          child: _title(context, column - 160),
                        ),
                      ),
                    ),
                    if (body.cornerPower) Positioned(left: 16, top: 5, child: powerButton(widget.host)),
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

  // The TV name keeps its room while something else is shown in its place
  Widget _title(BuildContext context, double width) => Stack(
    clipBehavior: Clip.none,
    children: [
      Visibility(
        visible: _typed.isEmpty,
        maintainSize: true,
        maintainAnimation: true,
        maintainState: true,
        child: widget.title,
      ),
      if (_typed.isNotEmpty)
        Positioned.fill(
          child: OverflowBox(
            maxWidth: width,
            maxHeight: double.infinity,
            child: Text(
              _typed,
              maxLines: 1,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.w300,
                letterSpacing: 3.6,
                color: AppTheme.of(context).primaryText,
              ),
            ),
          ),
        ),
    ],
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
