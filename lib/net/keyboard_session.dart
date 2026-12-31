import 'keyboard.dart';
import 'keyboard_logic.dart';
import 'webos_client.dart' show TypeResult, Typed, TypeRefused, TypeNeedsPairing, TypeFailed;

/// The text field as the session sees it.
abstract interface class KeyboardField {
  String get text;
  int get composingStart;
  int get composingEnd;

  /// Replaces the text with the caret at the end, without reporting it back as
  /// typing.
  void replace(String text);
  void render();
  void close();

  /// A call failed; the sheet may already be closed.
  void failed(String message);
}

enum FieldButtons { keys, send, search }

class KeyboardStatus {
  const KeyboardStatus(this.text, {required this.isError});
  final String text;
  final bool isError;

  @override
  bool operator ==(Object other) =>
      other is KeyboardStatus && other.text == text && other.isError == isError;

  @override
  int get hashCode => Object.hash(text, isError);

  @override
  String toString() => 'KeyboardStatus("$text", isError: $isError)';
}

/// The keyboard sheet's behaviour. [searchOnly] is a TV that refuses typing: no
/// modes, and Send searches the web on the TV.
class KeyboardSession {
  KeyboardSession({
    required this._mode,
    required this._searchOnly,
    required this.field,
    required void Function(TypeOp, void Function(TypeResult)) run,
    required this._saveMode,
    required this._now,
    required this._later,
    int backspaceGapMs = EmptyBackspace.repeatGapMs,
  }) : _backspace = EmptyBackspace(backspaceGapMs) {
    _queue = TypeQueue(run, _finished);
  }

  // A focus report can flicker while the TV redraws or its keyboard opens
  static const fieldGoneMs = 700;
  static const doubleTapMs = 300;
  static const repeatMs = 55;
  static final _lineBreaks = RegExp('\r\n|\r|\n');

  final KeyboardField field;
  final void Function(KeyboardMode) _saveMode;
  final int Function() _now;
  final void Function(Duration, void Function()) _later;
  late final TypeQueue _queue;
  final EmptyBackspace _backspace;

  KeyboardMode _mode;
  bool _searchOnly;
  bool _sending = false;
  KeyboardFocus _focus = KeyboardFocus.unknown;
  int _focusChanges = 0;
  bool _fieldSeen = false;
  bool _noFieldSettled = false;
  String? _error;
  String _draft = '';
  // What the TV has been given of the Direct echo, waiting calls included
  String _sent = '';
  String _lastText = '';
  int _draftSentAt = -(1 << 52);
  // Which press of the sheet's Backspace may still repeat
  int _hold = 0;
  // The held Backspace skipped its turn, so a delete is wanted that the queue does not show
  bool _holdWaits = false;
  int _shortenedAt = -(1 << 52);

  KeyboardMode get mode => _mode;
  bool get searchOnly => _searchOnly;
  bool get sending => _sending;

  /// More typing waits behind the call that is out.
  bool get typingWaits => _queue.backlog || _holdWaits;

  bool get direct => _mode == KeyboardMode.direct && !_searchOnly;

  FieldButtons get buttons {
    if (_searchOnly) return FieldButtons.search;
    return direct || field.text.isEmpty ? FieldButtons.keys : FieldButtons.send;
  }

  String get placeholder {
    if (_searchOnly) return 'Search the web on the TV…';
    if (!direct) return 'Type here…';
    return _focus == KeyboardFocus.none ? 'Waiting for a text field' : 'Letters go to the TV';
  }

  KeyboardStatus? get status {
    final error = _error;
    if (error != null) return KeyboardStatus(error, isError: true);
    if (_searchOnly) return const KeyboardStatus(keyboardSearchOnlyLine, isError: false);
    if (_focus == KeyboardFocus.none) {
      return const KeyboardStatus(keyboardNoFocusHint, isError: false);
    }
    return null;
  }

  /// The field's text or composing region changed by the user's keyboard.
  void textChanged() {
    final text = field.text;
    if (text != _lastText) {
      _error = null;
      if (text.isEmpty) _phoneEmptied();
      _lastText = text;
    }
    if (direct) _sync(field.composingStart, field.composingEnd);
    field.render();
  }

  /// The keyboard's action or Enter key, and the send button.
  void action() {
    if (_searchOnly) {
      field.text.isEmpty ? field.close() : _send();
    } else if (direct || field.text.isEmpty) {
      enter();
    } else {
      _send();
    }
  }

  void enter() {
    if (_searchOnly) return;
    // The second tap of a double tap on Send lands here, on a field that was just cleared
    if (!direct && _now() - _draftSentAt < doubleTapMs) return;
    _error = null;
    if (direct) {
      _sync(-1, -1);
      _sent = '';
      _show('');
    }
    _queue.add(const EnterOp());
    field.render();
  }

  /// Backspace from the phone's keyboard, pressed [at]. False leaves it to the
  /// field.
  bool emptyBackspace(BackspaceSource source, [int? at]) {
    if (_searchOnly || field.text.isNotEmpty) return false;
    // Emptied by the keyboard before textChanged has run
    if (_lastText.isNotEmpty) _phoneEmptied();
    if (_backspace.press(source, at ?? _now())) _pressOnTv();
    return true;
  }

  void backspaceButton() {
    if (_searchOnly) return;
    final text = field.text;
    if (direct && text.isNotEmpty) {
      _error = null;
      _show(text.substring(0, TvBackspace.from(text, text.length)));
      _sync(-1, -1);
      field.render();
    } else {
      _pressOnTv();
    }
  }

  /// The sheet's Backspace held: one letter now, then more for as long as
  /// [held] says so.
  void holdBackspace(bool Function() held) => _repeatBackspace(++_hold, held);

  void _repeatBackspace(int press, bool Function() held) {
    // Skipped rather than queued while the TV is behind, so nothing runs on after the release
    _holdWaits = _queue.deletePending;
    if (!_holdWaits) backspaceButton();
    _later(const Duration(milliseconds: repeatMs), () {
      if (press == _hold && held()) {
        _repeatBackspace(press, held);
      } else {
        _holdWaits = false;
      }
    });
  }

  void switchMode(KeyboardMode to) {
    if (_searchOnly || to == _mode) return;
    if (direct) {
      _sync(-1, -1);
    } else {
      _draft = field.text;
    }
    _mode = to;
    _sent = '';
    _error = null;
    _show(to == KeyboardMode.direct ? '' : _draft);
    _backspace.reset();
    _saveMode(to);
    field.render();
  }

  /// [moved]: the TV says another field took over, which it reports without a
  /// "no field" in between.
  void focusChanged(KeyboardFocus value, {bool moved = false}) {
    // Unknown after a known state: the connection is gone, and the next delete would open a new one
    if (moved ||
        value == KeyboardFocus.none ||
        (value == KeyboardFocus.unknown && value != _focus)) {
      _hold++;
    }
    if (value != _focus) {
      _focus = value;
      final change = ++_focusChanges;
      if (value == KeyboardFocus.focused) {
        _fieldSeen = true;
        // Letters typed with no field on the TV are not in the one that opened now, and
        // deleting them would eat into what it holds
        if (_noFieldSettled) _dropEcho();
        _noFieldSettled = false;
      }
      if (value == KeyboardFocus.none) {
        _later(const Duration(milliseconds: fieldGoneMs), () {
          if (change == _focusChanges) _fieldGone();
        });
      }
    }
    if (moved && value == KeyboardFocus.focused) _dropEcho();
    field.render();
  }

  void _fieldGone() {
    _noFieldSettled = true;
    if (_fieldSeen) _dropEcho();
    _fieldSeen = false;
    field.render();
  }

  void _dropEcho() {
    if (!direct) return;
    _sent = '';
    if (field.text.isNotEmpty) _show('');
  }

  void _phoneEmptied() {
    if (!_searchOnly) _backspace.phoneEmptied(_now());
  }

  void refusalLifted() {
    if (!_searchOnly) return;
    _searchOnly = false;
    if (direct) {
      if (field.text.isNotEmpty) _draft = field.text;
      _sent = '';
      _show('');
    }
    field.render();
  }

  void _show(String text) {
    // Backspace may be held down while the sheet clears the field
    if (text.isEmpty && _lastText.isNotEmpty) {
      _backspace.phoneEmptied(_now(), EmptyBackspace.repeatGapMs);
    }
    _lastText = text;
    field.replace(text);
  }

  void _pressOnTv() {
    _error = null;
    _queue.add(const DeleteOp(1, backspace: true));
    field.render();
  }

  void _sync(int composingStart, int composingEnd) {
    // A pasted line break would submit the TV's field
    final target = ComposingText.ready(field.text, composingStart, composingEnd, _sent)
        .replaceAll(_lineBreaks, ' ');
    final edit = TextDiff.between(_sent, target);
    _sent = target;
    final shortens = edit.deletes > 0 && edit.insert.isEmpty;
    // A keyboard's held Backspace may go on to take several letters or a word per repeat
    final press = shortens && (edit.deletes == 1 || _now() - _shortenedAt < _backspace.gapMs);
    if (shortens) _shortenedAt = _now();
    if (edit.deletes > 0) _queue.add(DeleteOp(edit.deletes, backspace: press));
    if (edit.insert.isNotEmpty) _queue.add(InsertOp(edit.insert));
  }

  void _send() {
    if (_sending) return;
    _sending = true;
    _error = null;
    final text = field.text;
    _queue.add(_searchOnly ? SearchOp(text) : SendDraftOp(text));
    field.render();
  }

  void _finished(TypeOp op, TypeResult result) {
    if (result is! Typed) _hold++;
    if (result is! Typed || op is SendDraftOp || op is SearchOp) _sending = false;
    switch (result) {
      case Typed():
        if (op is SearchOp) field.close();
        if (op is SendDraftOp) _clearSent(op.text);
      // The text stays in the field, so it can be searched instead
      case TypeRefused():
        final echoEmpty = direct && field.text.isEmpty;
        _searchOnly = true;
        _error = null;
        _sent = '';
        if (echoEmpty) _show(_draft);
      case TypeNeedsPairing():
        _fail('Accept pairing on your TV, then try again');
      case TypeFailed(:final message):
        _fail(message.isEmpty ? 'The TV rejected the text' : message);
    }
    field.render();
  }

  void _fail(String message) {
    _error = message;
    // The echo must not claim text the TV never got
    if (direct) {
      _sent = '';
      _show('');
    }
    field.failed(message);
  }

  // More may have been typed while the text was on its way
  void _clearSent(String text) {
    _draftSentAt = _now();
    if (direct) {
      if (_draft.startsWith(text)) _draft = _draft.substring(text.length);
    } else if (field.text.startsWith(text)) {
      _show(field.text.substring(text.length));
    }
  }
}
