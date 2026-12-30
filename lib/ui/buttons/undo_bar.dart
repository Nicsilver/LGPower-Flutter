import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../core/haptics.dart';
import '../../theme/theme_manager.dart';
import 'board_motion.dart';

/// A message, with a way back when it is about a change.
class UndoNote {
  const UndoNote(this.text, [this.undo]);

  final String text;
  final VoidCallback? undo;
}

/// The strip under the bottom row. It goes after six seconds, on Undo, or when
/// swiped down; a new message only changes the text.
class UndoBar extends StatefulWidget {
  const UndoBar({super.key, required this.note, required this.reduceMotion});

  final ValueNotifier<UndoNote?> note;
  final bool Function() reduceMotion;

  @override
  State<UndoBar> createState() => _UndoBarState();
}

class _UndoBarState extends State<UndoBar> with TickerProviderStateMixin {
  late final _alpha = AnimationController(vsync: this, duration: const Duration(milliseconds: 120));
  late final _rise = AnimationController.unbounded(vsync: this);
  Timer? _enter;
  Timer? _leave;
  UndoNote? _shown;

  @override
  void initState() {
    super.initState();
    widget.note.addListener(_changed);
    _alpha.addStatusListener((status) {
      if (status == AnimationStatus.dismissed && widget.note.value == null && mounted) {
        setState(() => _shown = null);
      }
    });
    _changed();
  }

  @override
  void didUpdateWidget(UndoBar old) {
    super.didUpdateWidget(old);
    if (old.note == widget.note) return;
    old.note.removeListener(_changed);
    widget.note.addListener(_changed);
    _changed();
  }

  void _changed() {
    final note = widget.note.value;
    _leave?.cancel();
    if (note == null) {
      _enter?.cancel();
      _alpha.animateBack(0, curve: Curves.decelerate);
      return;
    }
    _leave = Timer(BoardMotion.messageTime, () => widget.note.value = null);
    if (_shown != null && _alpha.value > 0) {
      setState(() => _shown = note);
      _alpha.animateTo(1, curve: Curves.decelerate);
      return;
    }
    // It comes a moment after the change it is about has started
    _enter?.cancel();
    _enter = Timer(const Duration(milliseconds: 120), () {
      if (!mounted) return;
      setState(() => _shown = note);
      _alpha.animateTo(1, curve: Curves.decelerate);
      if (widget.reduceMotion()) {
        _rise.value = 0;
      } else {
        _rise.value = BoardMotion.messageRise;
        _rise.animateWith(
          SpringSimulation(BoardMotion.settle, BoardMotion.messageRise, 0, 0, snapToEnd: true),
        );
      }
    });
  }

  @override
  void dispose() {
    widget.note.removeListener(_changed);
    _enter?.cancel();
    _leave?.cancel();
    _alpha.dispose();
    _rise.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final note = _shown;
    if (note == null) return const SizedBox.shrink();
    final theme = AppTheme.of(context);
    return FadeTransition(
      opacity: _alpha,
      child: AnimatedBuilder(
        animation: _rise,
        builder: (context, child) => Transform.translate(offset: Offset(0, _rise.value), child: child),
        child: IgnorePointer(
          ignoring: widget.note.value == null,
          child: GestureDetector(
            onVerticalDragUpdate: (details) {
              if (details.delta.dy > 0) widget.note.value = null;
            },
            child: Material(
              color: Color.lerp(theme.windowBg, theme.primaryText, 0.2),
              borderRadius: BorderRadius.circular(16),
              child: Semantics(
                container: true,
                liveRegion: true,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Row(
                    children: [
                      const SizedBox(width: 18),
                      Expanded(
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 120),
                          layoutBuilder: (current, previous) => Stack(
                            alignment: Alignment.centerLeft,
                            children: [...previous, ?current],
                          ),
                          child: Padding(
                            key: ValueKey(note.text),
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Text(note.text, style: TextStyle(fontSize: 15, color: theme.primaryText)),
                          ),
                        ),
                      ),
                      // Its place is kept, so that it fades with the words
                      IgnorePointer(
                        ignoring: note.undo == null,
                        child: ExcludeSemantics(
                          excluding: note.undo == null,
                          child: AnimatedOpacity(
                            opacity: note.undo == null ? 0 : 1,
                            duration: const Duration(milliseconds: 120),
                            child: TextButton(
                              onPressed: () {
                                Haptics.light();
                                widget.note.value = null;
                                note.undo?.call();
                              },
                              style: TextButton.styleFrom(
                                foregroundColor: theme.primaryText,
                                minimumSize: const Size(64, 44),
                                // The strip has 48 to lie in, under the last row's names
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: const Text('Undo', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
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
