import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable, listEquals;
import 'package:flutter/material.dart';

import '../../core/action_finder.dart';
import '../../core/button_actions.dart';
import '../../core/button_layout.dart';
import '../../core/haptics.dart';
import '../../core/remote_actions.dart';
import '../../theme/theme_config.dart';
import '../buttons/slots.dart';
import '../layouts/layout_math.dart';
import '../widgets/app_icon.dart';
import 'dims.dart';
import 'key_hold.dart';
import 'remote_controller.dart';
import 'widgets/circle_button.dart';
import 'widgets/claim_drag.dart';
import 'widgets/press_scale.dart';
import 'widgets/touchpad_overlay.dart';

/// One place of the remote as drawn: what the editor lays its own controls over.
/// An empty dial place has one too.
class RemoteSlot {
  const RemoteSlot(this.pos, this.button, this.cell);

  final ButtonPos pos;
  final LayoutButton button;

  /// On the button with its name; follows the button when it moves.
  final GlobalKey cell;
}

/// Builds the full remote's buttons from a [ButtonLayout], for one build of the
/// screen. The default layout comes out as the remote always was; only fuller
/// rows and buttons that are not where they used to be are sized differently.
class RemoteButtons {
  RemoteButtons({
    required this.context,
    required this.theme,
    required this.dims,
    required this.controller,
    required this.touchpad,
    required this.layout,
    required this.resolve,
    required this.actions,
    required this.hasIr,
    required this.mediaOpen,
    required this.onDpad,
    required this.cellKeys,
    required this.tourKeys,
    required this.dpadTourKey,
    this.plan,
    this.covered,
    this.onEdit,
    this.onMaybeEdit,
    this.live,
    this.riseOnHold = true,
  });

  final BuildContext context;
  final ThemeConfig theme;
  final MainDims dims;
  final RemoteController controller;
  final TouchpadController touchpad;
  final ButtonLayout layout;
  final ResolvedAction Function(String id) resolve;
  final RemoteActions actions;
  final bool hasIr;
  final bool mediaOpen;

  /// The button that stands where Touchpad does while the pad replaces the
  /// arrows.
  final VoidCallback onDpad;

  /// By [LayoutButton.key], kept by the screen across builds.
  final Map<int, GlobalKey> cellKeys;

  /// By action id; the first button of an action gets it, as that is the one the
  /// tour rings.
  final Map<String, GlobalKey> tourKeys;
  final GlobalKey dpadTourKey;

  /// Where [slots] puts a layout that is not the default, which is what names
  /// its buttons.
  final Board? plan;

  /// While true the buttons keep their room but are not drawn, as the board draws
  /// them.
  final ValueListenable<bool>? covered;

  /// Holding a button that has no hold job of its own.
  final void Function(ButtonPos pos, LayoutButton button, HeldPress? held)? onEdit;

  /// True while [onEdit] may be on its way.
  final ValueChanged<bool>? onMaybeEdit;

  /// False once the editor has the remote: a finger that was already down on
  /// another button when it arrived must not reach the TV.
  final bool Function()? live;

  VoidCallback _ifLive(VoidCallback run) => () {
    if (live?.call() ?? true) run();
  };

  /// Off where motion is reduced: the held button then just stays down.
  final bool riseOnHold;

  /// Filled as the rows are built.
  final List<RemoteSlot> cells = [];

  final _claimed = <String>{};

  static const _rowGap = 10.0;
  static const _topSize = 68.0;
  static const _dialSize = 52.0;
  static const _bottomSize = 56.0;

  double get _screenWidth => MediaQuery.sizeOf(context).width;

  Widget _padded(Widget child, [double? side]) => Padding(
    padding: EdgeInsets.symmetric(horizontal: side ?? dims.mainPadH),
    child: child,
  );

  Widget topRows() {
    final usual = ButtonLayout.defaultTop.length;
    final gap = SizedBox(width: MainDims.powerRowGap(context));
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (r, row) in layout.topRows.indexed) ...[
          if (r > 0) const SizedBox(height: _rowGap),
          () {
            // A row of your own gets cells of one width, so a long name cannot
            // push buttons about
            final asEver = listEquals(layout.top[r], ButtonLayout.defaultTop);
            final fit = asEver
                ? null
                : rowFit(row.length, usual, _screenWidth, dims.mainPadH, _topSize) ??
                      (button: _topSize, gap: MainDims.powerRowGap(context), side: dims.mainPadH);
            // Flexible: at large font sizes a label wraps instead of
            // overflowing the row
            return _padded(
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                // A wrapped label must not lift its button
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (i, button) in row.indexed)
                    if (fit == null) ...[
                      if (i > 0) gap,
                      Flexible(child: _cell(ButtonPos.top(i, r), button, _topSize, 5)),
                    ] else
                      // The gap is part of the cell, which gives the name under
                      // the button that much more room
                      SizedBox(
                        width: fit.button + fit.gap,
                        child: _cell(ButtonPos.top(i, r), button, fit.button, 5),
                      ),
                ],
              ),
              fit == null ? null : fit.side - fit.gap / 2,
            );
          }(),
        ],
      ],
    );
  }

  /// The three places above the circle.
  Widget dialAbove() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox(width: dims.pillMirror),
        _place(0),
        SizedBox(width: dims.dpadTopGap),
        _place(1),
        SizedBox(width: dims.dpadTopGap),
        _place(2),
        SizedBox(width: dims.pillMirror),
      ],
    );
  }

  /// The three below it; the middle one sits in the gap under the circle.
  Widget dialBelow() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox(width: dims.pillMirror),
        _place(3),
        SizedBox(width: dims.dpadBottomGap, child: Center(child: _place(4))),
        _place(5),
        SizedBox(width: dims.pillMirror),
      ],
    );
  }

  Widget _place(int index) {
    final button = layout.dialPlaces[index];
    // Another name may be wider than the button, and must not push the other
    // places aside
    final moved = button.id != ButtonLayout.defaultDial[index];
    return _cell(
      ButtonPos.dial(index),
      button,
      _dialSize,
      4,
      labelWidth: moved ? _dialSize + dims.dpadTopGap : null,
    );
  }

  /// [slideRow] takes the place of the last row while it is in.
  Widget bottomRows({Widget? slideRow, required Key slideRowKey}) {
    final usual = ButtonLayout.defaultBottom.length;
    final rows = layout.bottomRows;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (r, row) in rows.indexed) ...[
          if (r > 0) const SizedBox(height: _rowGap),
          if (r == rows.length - 1 && slideRow != null)
            _padded(KeyedSubtree(key: slideRowKey, child: slideRow))
          else
            _bottomRow(r, row, usual, r == rows.length - 1 ? slideRowKey : null),
        ],
      ],
    );
  }

  Widget _bottomRow(int r, List<LayoutButton> row, int usual, Key? key) {
    final fit = rowFit(row.length, usual, _screenWidth, dims.mainPadH, _bottomSize);
    // A row with fewer keeps the usual spacing and stays together in the middle
    final spare = row.length < usual ? usual - row.length : 0;
    final asEver = listEquals(layout.bottom[r], ButtonLayout.defaultBottom);
    return _padded(
      KeyedSubtree(
        key: key,
        child: Row(
          // Where a name wraps, the buttons of a row of your own still line up
          crossAxisAlignment: asEver ? CrossAxisAlignment.center : CrossAxisAlignment.start,
          children: [
            if (spare > 0) Spacer(flex: spare),
            for (final (i, button) in row.indexed)
              Expanded(
                flex: spare > 0 ? 2 : 1,
                child: _cell(ButtonPos.bottom(i, r), button, fit?.button ?? _bottomSize, 5),
              ),
            if (spare > 0) Spacer(flex: spare),
          ],
        ),
      ),
      fit?.side,
    );
  }

  Widget _cell(
    ButtonPos pos,
    LayoutButton button,
    double size,
    double labelGap, {
    double? labelWidth,
  }) {
    final key = cellKeys.putIfAbsent(button.key, GlobalKey.new);
    cells.add(RemoteSlot(pos, button, key));
    return KeyedSubtree(
      key: key,
      child: ValueListenableBuilder(
        valueListenable: covered ?? const AlwaysStoppedAnimation(false),
        builder: (context, hidden, child) => Visibility(
          visible: !hidden,
          maintainSize: true,
          maintainState: true,
          maintainAnimation: true,
          child: child!,
        ),
        child: button.id.isEmpty
            ? _emptyPlace(size, labelGap)
            : _button(pos, button, size, labelGap, labelWidth: labelWidth),
      ),
    );
  }

  // Holds the room a button would take
  Widget _emptyPlace(double size, double labelGap) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      SizedBox(width: size, height: size),
      SizedBox(height: labelGap),
      const ExcludeSemantics(child: Text(' ', style: TextStyle(fontSize: 11))),
    ],
  );

  Widget _button(
    ButtonPos pos,
    LayoutButton button,
    double size,
    double labelGap, {
    required double? labelWidth,
  }) {
    final found = resolve(button.id);
    final action = found.action;
    final first = _claimed.add(action.id);
    final tourKey = first ? tourKeys[action.id] : null;
    final hold = action.holdOn(hasIr: hasIr);
    final name = plan?.at(pos)?.name;
    // A row that gave up its names for the height has none
    final label = plan == null ? action.label : name?.text;
    final labelSize = name?.sp ?? nameSize;
    final oneLine = name?.oneLine ?? false;
    if (hold is TouchpadHold) {
      return _touchpad(action, size, labelGap, label: label, labelSize: labelSize, first: first);
    }

    final (background, tint) = buttonColors(action, theme, controller, mediaOpen: mediaOpen);
    final child = buttonIcon(action, size, background, tint, theme, controller);
    final Widget result;
    if (hold is RepeatHold) {
      result = _RepeatButton(
        controller: controller,
        keyCode: hold.key,
        size: size,
        color: background,
        label: label,
        labelColor: theme.secondaryText,
        labelFontSize: labelSize,
        labelTopMargin: labelGap,
        semanticLabel: action.description,
        oneLine: oneLine,
        labelWidth: labelWidth,
        circleKey: tourKey,
        child: child,
      );
    } else {
      final edit = hold == null ? onEdit : null;
      result = CircleButton(
        circleKey: tourKey,
        size: size,
        color: background,
        label: label,
        labelColor: theme.secondaryText,
        labelFontSize: labelSize,
        labelTopMargin: labelGap,
        labelOneLine: oneLine,
        labelWidth: labelWidth,
        labelIsRead: action.group != ActionGroup.numbers,
        semanticLabel: action.description,
        holdRise: edit != null && riseOnHold,
        onTap: found.unknown ? null : _ifLive(() => action.tap(actions)),
        onLongPress: hold is LongPressHold ? _ifLive(() => hold.run(actions)) : null,
        onHeld: edit == null ? null : (held) => edit(pos, button, held),
        onMaybeHeld: edit == null ? null : onMaybeEdit,
        child: child,
      );
    }
    // Alone in a wide cell the circle must not stretch to fill it
    final sized = label == null ? Column(mainAxisSize: MainAxisSize.min, children: [result]) : result;
    return found.missing ? Opacity(opacity: 0.4, child: sized) : sized;
  }

  // Not a CircleButton: it answers to the finger itself, so it has neither the
  // press scale nor a ripple
  Widget _touchpad(
    RemoteAction action,
    double size,
    double labelGap, {
    required String? label,
    required double labelSize,
    required bool first,
  }) {
    if (controller.padInsteadOfDpad) {
      return CircleButton(
        circleKey: first ? dpadTourKey : null,
        size: size,
        color: theme.circleBtnBg,
        label: label == null || label == action.label ? 'D-pad' : label,
        labelColor: theme.secondaryText,
        labelFontSize: labelSize,
        labelTopMargin: labelGap,
        semanticLabel: 'D-pad',
        onTap: () {
          Haptics.light();
          onDpad();
        },
        child: AppIcon('ic_dpad', size: 28, color: theme.circleBtnIconTint),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClaimDrag(
          child: TouchpadButton(key: first ? tourKeys[action.id] : null, controller: touchpad, size: size),
        ),
        if (label != null) ...[
          SizedBox(height: labelGap),
          Text(label, style: TextStyle(fontSize: labelSize, color: theme.secondaryText)),
        ],
      ],
    );
  }
}

/// The button's fill and what tints its icon, which shows the state of Mute,
/// Screen Off and Media on every button that has one of them.
(Color, Color?) buttonColors(
  RemoteAction action,
  ThemeConfig theme,
  RemoteController controller, {
  bool mediaOpen = false,
}) {
  final active = switch (action.id) {
    'mute' => controller.currentMuted,
    'screen_off' => controller.currentScreenOff,
    _ => false,
  };
  if (active) return (theme.btnAccentBg, theme.btnAccentText);
  // Inverted from the theme: on light themes the resting button is already
  // white, so a fixed white would not show
  if (action.id == 'media' && mediaOpen) return (theme.primaryText, theme.windowBg);
  final fill =
      action.fill ??
      switch (action.icon) {
        AppActionIcon(:final appId) => controller.client.loadCachedColor(appId),
        _ => null,
      };
  return (fill == null ? theme.circleBtnBg : Color(fill), theme.circleBtnIconTint);
}

/// What is inside a button's circle of [size].
Widget buttonIcon(
  RemoteAction action,
  double size,
  Color background,
  Color? tint,
  ThemeConfig theme,
  RemoteController controller,
) {
  Widget word(String text, {Color? color, double? fontSize, TextScaler? scaler}) => Text(
    text,
    textScaler: scaler,
    // Longer words would not fit inside the circle at the size "123" has
    style: TextStyle(
      fontSize: fontSize ?? (text.length > 3 ? 11 : 15),
      fontWeight: FontWeight.bold,
      color: color ?? theme.primaryText,
    ),
  );

  switch (action.icon) {
    case SvgActionIcon(:final name, size: final iconSize, :final tinted):
      return AppIcon(name, size: iconSize, color: tinted && action.fill == null ? tint : null);
    case WordActionIcon(:final text):
      // A digit or the dash is the whole button, so it fills the disc; the disc
      // does not grow with the text size, so neither does it
      return action.group == ActionGroup.numbers
          // The button's own label says it
          ? ExcludeSemantics(child: word(text, fontSize: size * 0.44, scaler: TextScaler.noScaling))
          : word(text);
    case BlankActionIcon():
      return const SizedBox.shrink();
    case AppActionIcon(:final appId):
      final file = controller.client.cachedIconFile(appId);
      final letter = action.name.characters.take(1).toString().toUpperCase();
      final onFill = background == theme.circleBtnBg ? null : Colors.white;
      if (file == null) return word(letter, color: onFill, fontSize: 20);
      return Image.file(
        file,
        width: size - 24,
        height: size - 24,
        errorBuilder: (_, _, _) => word(letter, color: onFill, fontSize: 20),
      );
  }
}

/// A button that sends on touch and goes on while held, as the arrows do.
class _RepeatButton extends StatefulWidget {
  const _RepeatButton({
    required this.controller,
    required this.keyCode,
    required this.size,
    required this.color,
    required this.label,
    required this.labelColor,
    required this.labelFontSize,
    required this.labelTopMargin,
    required this.semanticLabel,
    required this.oneLine,
    required this.labelWidth,
    required this.circleKey,
    required this.child,
  });

  final RemoteController controller;
  final String keyCode;
  final double size;
  final Color color;
  final String? label;
  final Color labelColor;
  final double labelFontSize;
  final double labelTopMargin;
  final String semanticLabel;
  final bool oneLine;
  final double? labelWidth;
  final Key? circleKey;
  final Widget child;

  @override
  State<_RepeatButton> createState() => _RepeatButtonState();
}

class _RepeatButtonState extends State<_RepeatButton> {
  KeyHold? _hold;

  void _down() {
    _hold?.release();
    setState(() => _hold = KeyHold(widget.controller, widget.keyCode));
  }

  void _up() {
    _hold?.release();
    if (mounted) setState(() => _hold = null);
  }

  @override
  void dispose() {
    _hold?.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CircleButton(
      size: widget.size,
      color: widget.color,
      label: widget.label,
      labelColor: widget.labelColor,
      labelFontSize: widget.labelFontSize,
      labelTopMargin: widget.labelTopMargin,
      labelOneLine: widget.oneLine,
      labelWidth: widget.labelWidth,
      circleKey: widget.circleKey,
      circleBuilder: (circle) => ClaimDrag(
        child: Listener(
          onPointerDown: (_) => _down(),
          onPointerUp: (_) => _up(),
          onPointerCancel: (_) => _up(),
          // Only a screen reader gets here: a tap is one press
          child: Semantics(
            button: true,
            label: widget.semanticLabel,
            onTap: () => unawaited(widget.controller.pressSimple(widget.keyCode)),
            child: PressScale(pressed: _hold != null, ripple: true, child: circle),
          ),
        ),
      ),
      child: widget.child,
    );
  }
}
