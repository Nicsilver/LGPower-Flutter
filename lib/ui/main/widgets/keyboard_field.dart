import 'package:flutter/material.dart';

import '../../../net/keyboard_logic.dart';

/// The keyboard sheet's text, which always starts with one space the user never
/// sees. In an empty field iOS drops Backspace before Flutter hears of it
/// (flutter/flutter#191015), and so do Android keyboards that send no DEL key;
/// deleting that space is reported by both. A space, not a zero-width
/// character, so autocapitalisation and swipe typing see the start of a text.
class KeyboardFieldController extends TextEditingController {
  KeyboardFieldController() : super.fromValue(_holding(''));

  static const sentinel = ' ';
  static final _lineBreaks = RegExp('\r\n|\r|\n');

  /// The keyboard changed the text or the composing region.
  VoidCallback? onTyped;

  /// Backspace with nothing typed.
  VoidCallback? onEmptyBackspace;
  VoidCallback? onEnter;

  /// Keeps the caret at the end while true.
  bool Function() pinCaret = () => false;

  /// What a screen reader hears for the empty field.
  String emptyLabel = '';

  bool _replacing = false;

  static TextEditingValue _holding(String typed) => TextEditingValue(
        text: '$sentinel$typed',
        selection: TextSelection.collapsed(offset: typed.length + 1),
      );

  /// The text without the sentinel, which is all anything else may see.
  String get typed => text.substring(sentinel.length);

  int get composingStart => value.composing.isValid ? value.composing.start - 1 : -1;
  int get composingEnd => value.composing.isValid ? value.composing.end - 1 : -1;

  /// Tells a text field that has just taken this controller over to start its
  /// cursor, which it otherwise does only at the first change.
  void refresh() => notifyListeners();

  void replace(String typed) {
    _replacing = true;
    value = _holding(typed);
    _replacing = false;
  }

  @override
  set value(TextEditingValue incoming) {
    if (_replacing) {
      super.value = incoming;
      return;
    }
    final old = value;
    var text = incoming.text;
    var selection = incoming.selection;
    var composing = incoming.composing;
    var backspaced = false;
    var enter = false;

    if (old.text == sentinel && text.isEmpty) {
      backspaced = true;
      text = sentinel;
      selection = const TextSelection.collapsed(offset: 1);
      composing = TextRange.empty;
    } else if (old.selection.isCollapsed &&
        old.selection.baseOffset == 1 &&
        selection.isCollapsed &&
        selection.baseOffset == 0 &&
        text == old.text.substring(1)) {
      // The sentinel was deleted in front of typed text, which is nothing for the TV
      text = old.text;
      selection = old.selection;
      composing = old.composing;
    } else if (!text.startsWith(sentinel)) {
      text = '$sentinel$text';
      if (selection.isValid) {
        selection = selection.copyWith(
            baseOffset: selection.baseOffset + 1, extentOffset: selection.extentOffset + 1);
      }
      if (composing.isValid) {
        composing = TextRange(start: composing.start + 1, end: composing.end + 1);
      }
    }

    if (text.contains(_lineBreaks)) {
      final at = _enterAt(old, text);
      if (at != null) {
        enter = true;
        text = text.replaceRange(at, at + 1, '');
      }
      String flat(String s) => s.replaceAll(_lineBreaks, ' ');
      int moved(int offset) {
        final kept = at != null && offset > at ? offset - 1 : offset;
        return flat(text.substring(0, kept.clamp(0, text.length))).length;
      }

      if (selection.isValid) {
        selection = selection.copyWith(
            baseOffset: moved(selection.baseOffset), extentOffset: moved(selection.extentOffset));
      }
      text = flat(text);
      composing = TextRange.empty;
    }

    if (selection.isValid) {
      selection = selection.copyWith(
          baseOffset: selection.baseOffset.clamp(1, text.length),
          extentOffset: selection.extentOffset.clamp(1, text.length));
    }
    if (composing.isValid) {
      final start = composing.start.clamp(1, text.length);
      final end = composing.end.clamp(1, text.length);
      composing = start == end ? TextRange.empty : TextRange(start: start, end: end);
    }
    if (pinCaret() && selection.isValid && selection.isCollapsed && !composing.isValid) {
      selection = TextSelection.collapsed(offset: text.length);
    }

    final fixed = TextEditingValue(text: text, selection: selection, composing: composing);
    final typedSomething = fixed.text != old.text || fixed.composing != old.composing;
    super.value = fixed;
    // The platform still holds what the keyboard sent; without a change nothing tells it
    if (fixed != incoming && fixed == old) notifyListeners();
    if (typedSomething) onTyped?.call();
    if (backspaced) onEmptyBackspace?.call();
    if (enter) onEnter?.call();
  }

  /// Where the line break that stands for an Enter press is, null for none.
  int? _enterAt(TextEditingValue old, String now) {
    var head = 0;
    while (head < old.text.length && head < now.length && old.text[head] == now[head]) {
      head++;
    }
    var tail = 0;
    while (tail < old.text.length - head &&
        tail < now.length - head &&
        old.text[old.text.length - 1 - tail] == now[now.length - 1 - tail]) {
      tail++;
    }
    final commit = now.substring(head, now.length - tail);
    final composing = old.composing.isValid ? old.composing.textInside(old.text) : '';
    return commitIsEnter(commit, composing) ? now.length - tail - 1 : null;
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final space = TextPainter(
      text: TextSpan(text: sentinel, style: style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = space.width;
    space.dispose();
    final composing = withComposing && value.isComposingRangeValid ? value.composing : null;
    return TextSpan(
      style: style,
      children: [
        TextSpan(
          text: sentinel,
          // Takes the space's own width back, so the caret sits where the text starts. Not all
          // of it: the text painter cannot place a caret after a glyph with no width at all
          style: TextStyle(letterSpacing: (style?.letterSpacing ?? 0) - width + 0.1),
          semanticsLabel: typed.isEmpty ? emptyLabel : '',
        ),
        if (composing == null)
          TextSpan(text: typed)
        else ...[
          TextSpan(text: text.substring(1, composing.start)),
          TextSpan(
              text: composing.textInside(text),
              style: const TextStyle(decoration: TextDecoration.underline)),
          TextSpan(text: composing.textAfter(text)),
        ],
      ],
    );
  }
}
