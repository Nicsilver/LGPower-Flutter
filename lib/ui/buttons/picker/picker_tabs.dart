import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';

import '../board_motion.dart';
import 'picker_colors.dart';
import 'tile_layout.dart';

/// Which tab is lit; [slide] is false where the line should just be there.
typedef TabChoice = ({int index, bool slide});

/// The text tabs, with a line that slides to the section in view.
class PickerTabs extends StatefulWidget {
  const PickerTabs({
    super.key,
    required this.titles,
    required this.chosen,
    required this.colors,
    required this.text,
    required this.reduceMotion,
    required this.onTap,
  });

  final List<String> titles;
  final ValueNotifier<TabChoice> chosen;
  final PickerColors colors;
  final TileText text;
  final bool Function() reduceMotion;
  final ValueChanged<int> onTap;

  @override
  State<PickerTabs> createState() => PickerTabsState();
}

class PickerTabsState extends State<PickerTabs> with SingleTickerProviderStateMixin {
  static const _side = 5.0;
  static const _pad = 11.0;

  final _scroll = ScrollController();
  final _left = Anim(0);
  final _right = Anim(0);
  final _moved = ValueNotifier(0);
  late final Ticker _ticker = createTicker(_tick);

  /// Each tab's left edge and width; as wide as its word in bold, so that
  /// selecting it moves nothing.
  var _tabs = const <(double, double)>[];
  double _clock = 0;

  /// Where the line is drawn, for tests.
  @visibleForTesting
  (double, double) get line => (_left.value, _right.value);

  @override
  void initState() {
    super.initState();
    widget.chosen.addListener(_choose);
  }

  @override
  void didUpdateWidget(PickerTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chosen == widget.chosen) return;
    oldWidget.chosen.removeListener(_choose);
    widget.chosen.addListener(_choose);
  }

  @override
  void dispose() {
    widget.chosen.removeListener(_choose);
    _ticker.dispose();
    _scroll.dispose();
    _moved.dispose();
    super.dispose();
  }

  void _measure() {
    var x = _side;
    _tabs = [
      for (final title in widget.titles)
        () {
          final width = widget.text.width(title, 16, FontWeight.bold) + 2 * _pad;
          final at = (x, width);
          x += width;
          return at;
        }(),
    ];
  }

  (double, double) _lineOf(int index) {
    final (left, width) = _tabs[index];
    return (left + _pad, left + width - _pad);
  }

  void _choose() {
    final choice = widget.chosen.value;
    setState(() {});
    final (left, right) = _lineOf(choice.index);
    final slide = choice.slide && !widget.reduceMotion();
    if (slide) {
      // A stopped ticker starts again at its own zero
      if (!_ticker.isActive) _clock = 0;
      _left.spring(left, BoardMotion.settle, _clock);
      _right.spring(right, BoardMotion.settle, _clock);
      if (!_ticker.isActive) unawaited(_ticker.start());
    } else {
      _ticker.stop();
      _left.jump(left);
      _right.jump(right);
      _moved.value++;
    }
    _keepInView(choice.index, slide);
  }

  // Keeps it in view, with the next one along peeking
  void _keepInView(int index, bool slide) {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final (left, width) = _tabs[index];
    final view = position.viewportDimension;
    final at = position.pixels;
    final target = (left - 40).clamp(0.0, position.maxScrollExtent);
    if (!widget.chosen.value.slide) {
      _scroll.jumpTo(index > 1 ? target : 0);
    } else if (left < at + 16 || left + width > at + view - 40) {
      if (slide) {
        _scroll.animateTo(target, duration: const Duration(milliseconds: 250), curve: Curves.easeInOut);
      } else {
        _scroll.jumpTo(target);
      }
    }
  }

  void _tick(Duration elapsed) {
    _clock = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    _left.step(_clock);
    _right.step(_clock);
    _moved.value++;
    if (!_left.active && !_right.active) _ticker.stop();
  }

  @override
  Widget build(BuildContext context) {
    _measure();
    final chosen = widget.chosen.value.index;
    if (!_ticker.isActive) {
      final (left, right) = _lineOf(chosen);
      _left.jump(left);
      _right.jump(right);
    }
    final height = math.max(48.0, widget.text.scaler.scale(16) * 1.4 + 16);
    final total = _tabs.last.$1 + _tabs.last.$2 + _side;
    final localizations = MaterialLocalizations.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: widget.colors.line)),
      ),
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: SingleChildScrollView(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: total,
            child: CustomPaint(
              foregroundPainter: _LinePainter(_left, _right, _moved, widget.colors.text),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: _side),
                child: Semantics(
                  role: SemanticsRole.tabBar,
                  container: true,
                  explicitChildNodes: true,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (i, title) in widget.titles.indexed)
                        SizedBox(
                          width: _tabs[i].$2,
                          child: Semantics(
                            container: true,
                            role: SemanticsRole.tab,
                            selected: i == chosen,
                            label: '$title\n${localizations.tabLabel(tabIndex: i + 1, tabCount: widget.titles.length)}',
                            onTap: () => widget.onTap(i),
                            excludeSemantics: true,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              excludeFromSemantics: true,
                              onTap: () => widget.onTap(i),
                              child: Center(
                                child: Text(
                                  title,
                                  maxLines: 1,
                                  softWrap: false,
                                  style: widget.text.style(
                                    16,
                                    i == chosen ? FontWeight.bold : FontWeight.w400,
                                    i == chosen ? widget.colors.text : widget.colors.muted,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LinePainter extends CustomPainter {
  _LinePainter(this.left, this.right, Listenable moved, this.color) : super(repaint: moved);

  final Anim left;
  final Anim right;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromLTRBAndCorners(
        left.value,
        size.height - 3,
        right.value,
        size.height,
        topLeft: const Radius.circular(2),
        topRight: const Radius.circular(2),
      ),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_LinePainter old) => old.color != color;
}
