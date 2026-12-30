import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../../core/button_actions.dart';
import '../../widgets/app_icon.dart';
import '../board_motion.dart';
import 'pick_tile.dart';
import 'picker_colors.dart';
import 'picker_model.dart';
import 'picker_page.dart' show pickerAppColor;
import 'tile_layout.dart';

/// The line at the bottom that says what landed, with Undo. It goes after six
/// seconds or when swiped down; one already showing keeps its box and only what
/// is in it changes over.
class PickerMessageBar extends StatefulWidget {
  const PickerMessageBar({super.key, required this.model, required this.colors, required this.reduceMotion});

  final PickerModel model;
  final PickerColors colors;
  final bool Function() reduceMotion;

  @override
  State<PickerMessageBar> createState() => _PickerMessageBarState();
}

class _PickerMessageBarState extends State<PickerMessageBar> with TickerProviderStateMixin {
  late final _alpha = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 120),
    animationBehavior: AnimationBehavior.preserve,
  );
  late final _rise = AnimationController.unbounded(vsync: this);
  Timer? _expire;
  PickerNote? _shown;
  double _dragged = 0;

  @override
  void initState() {
    super.initState();
    widget.model.note.addListener(_changed);
    _alpha.addStatusListener((status) {
      if (status == AnimationStatus.dismissed && widget.model.note.value == null && mounted) {
        setState(() => _shown = null);
      }
    });
    _changed();
  }

  @override
  void dispose() {
    widget.model.note.removeListener(_changed);
    _expire?.cancel();
    _alpha.dispose();
    _rise.dispose();
    super.dispose();
  }

  void _changed() {
    final note = widget.model.note.value;
    _expire?.cancel();
    if (note == null) {
      _alpha.animateBack(0, curve: Curves.decelerate);
      return;
    }
    _expire = Timer(BoardMotion.messageTime, () => widget.model.note.value = null);
    final fresh = _shown == null || _alpha.value < 0.5;
    setState(() => _shown = note);
    if (!fresh) {
      _alpha.animateTo(1, curve: Curves.decelerate);
      return;
    }
    _alpha.forward(from: 0);
    if (widget.reduceMotion()) {
      _rise.value = 0;
    } else {
      _rise.animateWith(SpringSimulation(BoardMotion.settle, BoardMotion.messageRise, 0, 0, snapToEnd: true));
    }
  }

  @override
  Widget build(BuildContext context) {
    final note = _shown;
    if (note == null) return const SizedBox.shrink();
    final colors = widget.colors;
    final text = TileText.of(context);
    final words = text.style(15, FontWeight.w400, colors.onMessage);
    return FadeTransition(
      opacity: _alpha,
      child: AnimatedBuilder(
        animation: _rise,
        builder: (context, child) => Transform.translate(offset: Offset(0, _rise.value), child: child),
        child: IgnorePointer(
          ignoring: widget.model.note.value == null,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onVerticalDragStart: (_) => _dragged = 0,
            onVerticalDragUpdate: (details) {
              _dragged += details.delta.dy;
              if (_dragged > 20) widget.model.note.value = null;
            },
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.message,
                borderRadius: BorderRadius.circular(16),
                boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 16, offset: Offset(0, 4))],
              ),
              child: Semantics(
                container: true,
                liveRegion: true,
                explicitChildNodes: true,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 52),
                  child: Padding(
                    padding: const EdgeInsets.only(left: 12, right: 6),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 120),
                      // The old words are gone before the new ones show
                      switchInCurve: const Interval(0.5, 1),
                      switchOutCurve: const Interval(0.5, 1),
                      layoutBuilder: (current, previous) => Stack(
                        alignment: Alignment.center,
                        children: [...previous, ?current],
                      ),
                      child: Row(
                        key: ObjectKey(note),
                        children: [
                          if (note.entry case final entry?) ...[
                            ExcludeSemantics(
                              child: _Disc(
                                model: widget.model,
                                colors: colors,
                                text: text,
                                id: entry.id,
                                name: entry.name,
                                still: widget.reduceMotion(),
                              ),
                            ),
                            const SizedBox(width: 12),
                          ] else
                            const SizedBox(width: 4),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Text(note.text, style: words),
                            ),
                          ),
                          if (note.undo case final undo?)
                            Semantics(
                              container: true,
                              button: true,
                              label: 'Undo',
                              onTap: undo,
                              excludeSemantics: true,
                              child: PickPress(
                                scale: 1,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                ripple: colors.onMessage.withAlpha(0x33),
                                reduceMotion: widget.reduceMotion,
                                onTap: undo,
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(minHeight: 48),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 14),
                                    child: Center(
                                      widthFactor: 1,
                                      heightFactor: 1,
                                      child: Text('Undo', style: words.copyWith(fontWeight: FontWeight.bold)),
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
        ),
      ),
    );
  }
}

/// The button that landed, small. It pops in a moment after its message.
class _Disc extends StatefulWidget {
  const _Disc({
    required this.model,
    required this.colors,
    required this.text,
    required this.id,
    required this.name,
    required this.still,
  });

  final PickerModel model;
  final PickerColors colors;
  final TileText text;
  final String id;
  final String name;
  final bool still;

  @override
  State<_Disc> createState() => _DiscState();
}

class _DiscState extends State<_Disc> with SingleTickerProviderStateMixin {
  late final _scale = AnimationController.unbounded(vsync: this, value: widget.still ? 1 : 0);
  Timer? _wait;

  @override
  void initState() {
    super.initState();
    if (widget.still) return;
    _wait = Timer(const Duration(milliseconds: 60), () {
      _scale.animateWith(
        SpringSimulation(
          BoardMotion.pop,
          0,
          1,
          0,
          tolerance: const Tolerance(distance: 0.002, velocity: 0.04),
          snapToEnd: true,
        ),
      );
    });
  }

  @override
  void dispose() {
    _wait?.cancel();
    _scale.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = widget.colors;
    final id = widget.id;
    var fill = colors.tile;
    Widget letters(String value, Color color) => MediaQuery.withNoTextScaling(
      child: Text(value, maxLines: 1, softWrap: false, style: widget.text.style(12, FontWeight.bold, color)),
    );
    Widget icon(String name, [Color? color]) => AppIcon(name, size: 16, color: color);
    final Widget inside;
    if (id.startsWith(ButtonActions.appPrefix)) {
      final brand = pickerAppColor(widget.model, id.substring(ButtonActions.appPrefix.length));
      fill = brand ?? colors.tile;
      inside = letters(widget.name.characters.take(1).toString().toUpperCase(), brand == null ? colors.text : Colors.white);
    } else if (id.startsWith(ButtonActions.inputPrefix)) {
      inside = icon('ic_input', colors.text);
    } else if (id.startsWith(ButtonActions.soundPrefix)) {
      inside = icon('ic_sound', colors.text);
    } else if (id.startsWith(ButtonActions.picturePrefix)) {
      inside = icon('ic_picture', colors.text);
    } else {
      final action = ButtonActions.fixed.firstWhere((a) => a.id == id);
      final own = action.fill;
      if (own != null) fill = Color(own);
      final ink = own == null ? colors.text : Colors.white;
      inside = switch (action.icon) {
        SvgActionIcon(:final name) => icon(name, name == 'ic_colors' ? null : ink),
        WordActionIcon(:final text) => letters(text, colors.text),
        _ => const SizedBox.shrink(),
      };
    }
    return ScaleTransition(
      scale: _scale,
      child: Container(
        width: 28,
        height: 28,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
        child: inside,
      ),
    );
  }
}
