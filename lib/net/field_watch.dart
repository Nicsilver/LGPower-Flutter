import 'dart:math';

import 'keyboard.dart';
import 'keyboard_logic.dart';
import 'typing_support.dart';

/// Follows the TV's keyboard reports and tells when typing no longer goes to
/// the same field.
///
/// Moving from one field to the next, the TV first claims a move with the old
/// field's length, then reports the new field without claiming one. The
/// browser's address bar also claims a move after each of our own backspaces,
/// so a claim shortly after one only counts once a length turns up that our own
/// edits do not explain.
class FieldWatch {
  FieldWatch(this._now);

  // The address bar's claim came up to 115 ms after the call on webOS 24
  static const _ownEditMs = 500;
  static const _never = -(1 << 52);

  final int Function() _now;

  KeyboardFocus get focus => _focus;
  KeyboardFocus _focus = KeyboardFocus.unknown;

  /// Length of the focused field's text as last reported, null when the TV gave
  /// none.
  int? get length => _length;
  int? _length;

  /// How often another field took over, or none was left.
  int get changes => _changes;
  int _changes = 0;

  int _deletedAt = _never;
  int _insertedAt = _never;
  int _enteredAt = _never;
  int _reports = 0;
  int _rises = 0;
  // Deletes sent that no report has shown yet
  int _unseenDeletes = 0;
  bool _claimed = false;

  /// One backspace of ours is about to be sent.
  void deleting() {
    if (!_recent(_deletedAt)) _unseenDeletes = 0;
    _unseenDeletes++;
    _deletedAt = _now();
  }

  /// Text of ours is about to be sent, or was just taken.
  void inserting() => _insertedAt = _now();

  /// An Enter of ours is about to be sent; in some fields it adds a line.
  void entering() => _enteredAt = _now();

  /// The focused field's length, null while unknown or while text or an Enter
  /// of ours may not show in it yet.
  TextLength? textLength() {
    final length = _length;
    if (length == null || _focus != KeyboardFocus.focused) return null;
    if (_now() - max(_insertedAt, _enteredAt) < leftoverSettle.inMilliseconds) return null;
    return (length: length, reports: _reports, rises: _rises);
  }

  /// The reports ended.
  void reset() {
    _focus = KeyboardFocus.unknown;
    _length = null;
    _claimed = false;
  }

  /// True when [payload] means another field took over, or none is left.
  /// [moved]: it claims so.
  bool report(Map<String, dynamic> payload, {required bool moved}) {
    final focus = parseKeyboardFocus(payload);
    final length = keyboardTextLengthOf(payload);
    final ours = _recent(_deletedAt);
    final changed = switch (focus) {
      KeyboardFocus.none => true,
      KeyboardFocus.unknown => false,
      KeyboardFocus.focused => ours ? (moved || _claimed) && !_explained(length) : moved,
    };
    _claimed = moved && ours && !changed;
    if (changed) _changes++;
    if (focus != KeyboardFocus.unknown) _focus = focus;
    if (length != null) {
      final gone = max(0, (_length ?? length) - length);
      _unseenDeletes = length == 0 ? 0 : max(0, _unseenDeletes - gone);
      _reports++;
      if (length > (_length ?? length)) _rises++;
      _length = length;
    } else if (focus != KeyboardFocus.unknown) {
      // A focused field without a length is a hidden one; the last field's length is not its own
      _length = null;
    }
    return changed;
  }

  bool _recent(int at) => _now() - at < _ownEditMs;

  bool _explained(int? length) {
    final before = _length;
    if (length == null || before == null) return length == before;
    // Two for one backspace: an emoji
    return length > before
        ? _recent(_insertedAt)
        : before - length <= max(2, _unseenDeletes + 1);
  }
}
