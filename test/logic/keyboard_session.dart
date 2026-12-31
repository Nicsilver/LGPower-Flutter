import 'package:flutter_test/flutter_test.dart';

import 'package:lgpower/net/keyboard.dart';
import 'package:lgpower/net/keyboard_logic.dart';
import 'package:lgpower/net/keyboard_session.dart';
import 'package:lgpower/net/webos_client.dart';

class _Field implements KeyboardField {
  @override
  String text = '';
  @override
  int composingStart = -1;
  @override
  int composingEnd = -1;
  bool closed = false;
  final failures = <String>[];

  @override
  void replace(String text) {
    this.text = text;
    composingStart = -1;
    composingEnd = -1;
  }

  @override
  void render() {}
  @override
  void close() => closed = true;
  @override
  void failed(String message) => failures.add(message);
}

class _Sheet {
  _Sheet([KeyboardMode mode = KeyboardMode.send, bool searchOnly = false,
      int backspaceGapMs = EmptyBackspace.repeatGapMs]) {
    session = KeyboardSession(
      mode: mode,
      searchOnly: searchOnly,
      field: field,
      run: (op, done) {
        sent.add(op);
        _done = done;
      },
      saveMode: saved.add,
      now: () => time,
      later: (delay, action) => _timers.add((time + delay.inMilliseconds, action)),
      backspaceGapMs: backspaceGapMs,
    );
  }

  final field = _Field();
  final sent = <TypeOp>[];
  final saved = <KeyboardMode>[];
  var time = 10000;
  void Function(TypeResult)? _done;
  final _timers = <(int, void Function())>[];
  late final KeyboardSession session;

  void type(String text, {int composingFrom = -1}) {
    field.text = text;
    field.composingStart = composingFrom;
    field.composingEnd = composingFrom < 0 ? -1 : text.length;
    session.textChanged();
  }

  void pass(int ms) {
    time += ms;
    final due = _timers.where((t) => t.$1 <= time).toList();
    _timers.removeWhere((t) => t.$1 <= time);
    for (final t in due) {
      t.$2();
    }
  }

  void answer([TypeResult result = const Typed()]) {
    final done = _done!;
    _done = null;
    done(result);
  }

  void drain() {
    while (_done != null) {
      answer();
    }
  }

  /// What the TV's field holds after the calls so far, starting from [initial].
  String tv([String initial = '']) {
    var tv = initial;
    for (final op in sent) {
      tv = switch (op) {
        InsertOp(:final text) || SendDraftOp(:final text) => tv + text,
        DeleteOp(:final count) => Iterable<int>.generate(count)
            .fold(tv, (t, _) => t.substring(0, TvBackspace.from(t, t.length))),
        _ => tv,
      };
    }
    return tv;
  }
}

void main() {
  test('Direct sends each change and the TV ends up with the field', () {
    final s = _Sheet(KeyboardMode.direct);
    for (final t in ['h', 'he', 'hel', 'teh', 'the ', 'the cat', 'the ', 'the dog\nnow']) {
      s.type(t);
    }
    s.drain();
    expect(s.tv(), 'the dog now');
  });

  test('Direct: Backspace on an empty echo deletes on the TV', () {
    final s = _Sheet(KeyboardMode.direct);
    expect(s.session.emptyBackspace(BackspaceSource.ime), isTrue);
    s.drain();
    expect(s.sent, const [DeleteOp(1, backspace: true)]);
  });

  test('Direct: emptying the echo does not delete further on the TV', () {
    final s = _Sheet(KeyboardMode.direct);
    s.type('a');
    s.type('');
    // The same press reported again, then the held key's repeats
    s.session.emptyBackspace(BackspaceSource.key);
    for (var i = 0; i < 30; i++) {
      s.time += 50;
      s.session.emptyBackspace(BackspaceSource.key);
    }
    s.drain();
    expect(s.tv('movie'), 'movie');
    s.time += 200;
    s.session.emptyBackspace(BackspaceSource.key);
    s.drain();
    expect(s.tv('movie'), 'movi');
  });

  test('Direct: a hold that empties the echo at once waits out the delay before its repeats', () {
    final s = _Sheet(KeyboardMode.direct);
    s.type('a');
    s.type('');
    for (final gap in [400, 50, 50, 50]) {
      s.time += gap;
      s.session.emptyBackspace(BackspaceSource.ime);
    }
    s.drain();
    expect(s.tv('movie'), 'movie');
  });

  test('on iOS a held Backspace stays off the TV through its slow starts and word deletes', () {
    for (final mode in KeyboardMode.values) {
      final s = _Sheet(mode, false, EmptyBackspace.iosGapMs);
      s.type('a');
      s.type('');
      for (final gap in [600, 100, 100, 400, 600]) {
        s.time += gap;
        s.session.emptyBackspace(BackspaceSource.ime);
      }
      s.drain();
      expect(s.tv('movie'), 'movie');
      s.time += 800;
      s.session.emptyBackspace(BackspaceSource.ime);
      s.drain();
      expect(s.tv('movie'), 'movi');
    }
  });

  test('repeats that arrive late still count as held', () {
    final s = _Sheet(KeyboardMode.direct);
    s.type('a');
    s.type('');
    final emptied = s.time;
    s.time += 900;
    s.session.emptyBackspace(BackspaceSource.key, emptied + 50);
    s.session.emptyBackspace(BackspaceSource.key, emptied + 100);
    s.drain();
    expect(s.tv('movie'), 'movie');
  });

  test('a second delete before the emptied field is reported stays off the TV', () {
    for (final mode in KeyboardMode.values) {
      final s = _Sheet(mode);
      s.type('a');
      s.field.text = '';
      s.session.emptyBackspace(BackspaceSource.key);
      s.session.textChanged();
      s.drain();
      expect(s.tv('movie'), 'movie', reason: '$mode');
    }
  });

  test('a held Backspace stops when a failure clears the echo', () {
    final s = _Sheet(KeyboardMode.direct);
    s.type('abc');
    s.answer(const TypeFailed('gone'));
    for (var i = 0; i < 10; i++) {
      s.time += 50;
      s.session.emptyBackspace(BackspaceSource.key);
    }
    expect(s.sent.length, 1);
  });

  test('losing the TV field clears the echo, a flicker does not', () {
    final s = _Sheet(KeyboardMode.direct);
    s.session.focusChanged(KeyboardFocus.focused);
    s.type('abc');
    s.session.focusChanged(KeyboardFocus.none);
    s.pass(300);
    s.session.focusChanged(KeyboardFocus.focused);
    s.pass(2000);
    expect(s.field.text, 'abc');
    s.session.focusChanged(KeyboardFocus.none);
    s.pass(300);
    // The TV repeating itself does not start the wait over
    s.session.focusChanged(KeyboardFocus.none);
    s.pass(500);
    expect(s.field.text, '');
    s.type('x');
    s.pass(2000);
    expect(s.field.text, 'x');
  });

  test('letters typed with no field are not deleted from the field that opens', () {
    final s = _Sheet(KeyboardMode.direct);
    s.session.focusChanged(KeyboardFocus.none);
    s.type('abc');
    s.pass(2000);
    expect(s.field.text, 'abc');
    s.session.focusChanged(KeyboardFocus.focused);
    expect(s.field.text, '');
    s.type('d');
    s.drain();
    expect(s.sent, const [InsertOp('abc'), InsertOp('d')]);
  });

  test('moving straight to another field clears the echo and deletes nothing there', () {
    final s = _Sheet(KeyboardMode.direct);
    s.session.focusChanged(KeyboardFocus.focused);
    s.type('abc');
    s.drain();
    s.session.focusChanged(KeyboardFocus.focused, moved: true);
    expect(s.field.text, '');
    s.type('d');
    s.drain();
    expect(s.sent, const [InsertOp('abc'), InsertOp('d')]);
  });

  test('moving to another field keeps a draft', () {
    final s = _Sheet();
    s.session.focusChanged(KeyboardFocus.focused);
    s.type('draft');
    s.session.focusChanged(KeyboardFocus.focused, moved: true);
    expect(s.field.text, 'draft');
  });

  test('the Backspace button takes a whole emoji like the TV', () {
    final s = _Sheet(KeyboardMode.direct);
    s.type('abc👨‍👩‍👧‍👦');
    s.session.backspaceButton();
    expect(s.field.text, 'abc');
    s.drain();
    expect(s.tv(), 'abc');
  });

  test('losing the TV field keeps a draft', () {
    final s = _Sheet();
    s.session.focusChanged(KeyboardFocus.focused);
    s.type('draft');
    s.session.focusChanged(KeyboardFocus.none);
    s.pass(2000);
    expect(s.field.text, 'draft');
  });

  test('a double tap on Send does not press Enter', () {
    final s = _Sheet();
    s.type('abc');
    s.session.action();
    s.answer();
    s.time += 200;
    s.session.enter();
    expect(s.sent.length, 1);
    s.time += 200;
    s.session.enter();
    expect(s.sent.last, const EnterOp());
  });

  test('Direct: Enter sends what is pending, then Enter, and clears the echo', () {
    final s = _Sheet(KeyboardMode.direct);
    s.type('ab');
    s.type('ab한', composingFrom: 2);
    s.session.action();
    s.drain();
    expect(s.sent, const [InsertOp('ab'), InsertOp('한'), EnterOp()]);
    expect(s.field.text, '');
  });

  test('Direct holds a composed syllable until it is committed', () {
    final s = _Sheet(KeyboardMode.direct);
    s.type('ㅎ', composingFrom: 0);
    s.type('하', composingFrom: 0);
    expect(s.sent, isEmpty);
    // The commit changes no text
    s.type('하');
    s.drain();
    expect(s.tv(), '하');
  });

  test('deleting the last letter does not also delete on the TV', () {
    final s = _Sheet();
    s.type('a');
    // The keyboard empties the field, then reports the same press as a DEL key
    s.type('');
    expect(s.session.emptyBackspace(BackspaceSource.key), isTrue);
    expect(s.sent, isEmpty);
    s.time += 700;
    expect(s.session.emptyBackspace(BackspaceSource.ime), isTrue);
    s.drain();
    expect(s.sent, const [DeleteOp(1, backspace: true)]);
  });

  test('Backspace with text in the field is left to the field', () {
    final s = _Sheet();
    s.type('ab');
    expect(s.session.emptyBackspace(BackspaceSource.key), isFalse);
    expect(s.sent, isEmpty);
  });

  test('an empty field shows the keys, and Enter presses Enter on the TV', () {
    final s = _Sheet();
    expect(s.session.buttons, FieldButtons.keys);
    s.type('x');
    expect(s.session.buttons, FieldButtons.send);
    s.type('');
    s.session.action();
    expect(s.sent, const [EnterOp()]);
    expect(s.field.closed, isFalse);
  });

  test('a sent draft clears the field and keeps the sheet', () {
    final s = _Sheet();
    s.type('stranger things');
    s.session.action();
    s.session.action();
    expect(s.session.sending, isTrue);
    s.answer();
    expect(s.sent, const [SendDraftOp('stranger things')]);
    expect(s.field.text, '');
    expect(s.session.sending, isFalse);
    expect(s.field.closed, isFalse);
    expect(s.session.buttons, FieldButtons.keys);
  });

  test('letters typed while the draft was on its way stay', () {
    final s = _Sheet();
    s.type('ab');
    s.session.action();
    s.type('abc');
    s.answer();
    expect(s.field.text, 'c');
  });

  test('a failed send keeps the draft and says why', () {
    final s = _Sheet();
    s.type('abc');
    s.session.action();
    s.answer(const TypeFailed('Not connected'));
    expect(s.field.text, 'abc');
    expect(s.session.status, const KeyboardStatus('Not connected', isError: true));
    expect(s.session.sending, isFalse);
    s.type('abcd');
    expect(s.session.status, isNull);
  });

  test('a failure in Direct clears the echo and drops what waits', () {
    final s = _Sheet(KeyboardMode.direct);
    s.type('a');
    s.type('ab');
    s.answer(const TypeNeedsPairing());
    expect(s.field.text, '');
    expect(s.session.status?.text, 'Accept pairing on your TV, then try again');
    expect(s.sent.length, 1);
    s.type('z');
    expect(s.sent.last, const InsertOp('z'));
  });

  test('switching modes keeps the draft and never sends it', () {
    final s = _Sheet();
    s.type('draft');
    s.session.switchMode(KeyboardMode.direct);
    expect(s.field.text, '');
    expect(s.sent, isEmpty);
    s.type('x');
    s.drain();
    s.session.switchMode(KeyboardMode.send);
    expect(s.field.text, 'draft');
    s.drain();
    expect(s.sent, const [InsertOp('x')]);
    expect(s.saved, [KeyboardMode.direct, KeyboardMode.send]);
  });

  test('refused in Direct turns into search with the typed text kept', () {
    final s = _Sheet(KeyboardMode.direct);
    s.type('c');
    s.type('cats');
    s.answer(const TypeRefused());
    expect(s.session.searchOnly, isTrue);
    expect(s.field.text, 'cats');
    expect(s.session.buttons, FieldButtons.search);
    expect(s.session.status?.text, keyboardSearchOnlyLine);
    expect(s.session.placeholder, 'Search the web on the TV…');
    s.type('cats and dogs');
    expect(s.sent.length, 1);
    expect(s.session.emptyBackspace(BackspaceSource.key), isFalse);
    s.session.action();
    expect(s.sent.last, const SearchOp('cats and dogs'));
    s.answer();
    expect(s.field.closed, isTrue);
  });

  test('refused Backspace in Direct brings the draft back', () {
    final s = _Sheet();
    s.type('draft');
    s.session.switchMode(KeyboardMode.direct);
    s.session.backspaceButton();
    s.answer(const TypeRefused());
    expect(s.field.text, 'draft');
  });

  test('Backspace reaches the TV right after switching mode', () {
    final s = _Sheet();
    s.type('draft');
    s.session.switchMode(KeyboardMode.direct);
    s.session.emptyBackspace(BackspaceSource.key);
    expect(s.sent, const [DeleteOp(1, backspace: true)]);
  });

  test('lifting the refusal brings the modes back without claiming an echo', () {
    final s = _Sheet(KeyboardMode.direct, true);
    s.type('cats');
    expect(s.sent, isEmpty);
    s.session.refusalLifted();
    expect(s.session.searchOnly, isFalse);
    expect(s.field.text, '');
    s.session.switchMode(KeyboardMode.send);
    expect(s.field.text, 'cats');
  });

  test('a hint shows in both modes with no field on the TV', () {
    for (final mode in KeyboardMode.values) {
      final s = _Sheet(mode);
      s.session.focusChanged(KeyboardFocus.none);
      expect(s.session.status?.text, 'Select a text field on the TV first');
    }
  });

  test('the Backspace button keeps the echo in step', () {
    final s = _Sheet(KeyboardMode.direct);
    s.type('a😀');
    s.session.backspaceButton();
    expect(s.field.text, 'a');
    s.session.backspaceButton();
    s.session.backspaceButton();
    s.drain();
    expect(s.tv('key'), 'ke');
  });

  test('a held Backspace repeats and sends nothing after the release', () {
    final s = _Sheet(KeyboardMode.direct);
    s.type('abcdef');
    s.drain();
    var held = true;
    s.session.holdBackspace(() => held);
    for (var i = 0; i < 3; i++) {
      s.answer();
      s.pass(KeyboardSession.repeatMs);
    }
    held = false;
    s.answer();
    for (var i = 0; i < 5; i++) {
      s.pass(KeyboardSession.repeatMs);
    }
    expect(s.sent.skip(1), List.filled(4, const DeleteOp(1, backspace: true)));
    expect(s.field.text, 'ab');
    expect(s.tv(), 'ab');
  });

  test('only backspaces on the phone count as presses', () {
    final s = _Sheet(KeyboardMode.direct);
    s.type('one two three four');
    // Held: letters, then a word per repeat
    for (final t in ['one two three fou', 'one two three ', 'one two ']) {
      s.time += 60;
      s.type(t);
    }
    s.time += 1000;
    // Corrected, then cut
    s.type('one too ');
    s.time += 1000;
    s.type('');
    s.drain();
    expect(s.sent.whereType<DeleteOp>(),
        const [DeleteOp(10, backspace: true), DeleteOp(3), DeleteOp(8)]);
  });

  test('a hold that waits for a delete calls off the leftover check', () {
    final s = _Sheet(KeyboardMode.direct);
    s.type('abcdef');
    s.type('abc');
    s.answer();
    expect(s.session.typingWaits, isFalse);
    var held = true;
    s.session.holdBackspace(() => held);
    expect(s.session.typingWaits, isTrue);
    s.answer();
    s.pass(KeyboardSession.repeatMs);
    expect(s.session.typingWaits, isFalse);
    expect(s.sent.last, const DeleteOp(1, backspace: true));
    s.pass(KeyboardSession.repeatMs);
    held = false;
    s.pass(KeyboardSession.repeatMs);
    expect(s.session.typingWaits, isFalse);
  });

  test('a held Backspace skips a turn while the last delete is unanswered', () {
    final s = _Sheet();
    s.session.holdBackspace(() => true);
    for (var i = 0; i < 5; i++) {
      s.pass(KeyboardSession.repeatMs);
    }
    expect(s.sent, hasLength(1));
    s.answer();
    expect(s.sent, hasLength(1));
    s.pass(KeyboardSession.repeatMs);
    expect(s.sent, hasLength(2));
  });

  test('a held Backspace ends on an error or a change of field on the TV', () {
    for (final end in <void Function(_Sheet)>[
      (s) => s.answer(const TypeFailed("Can't reach the TV")),
      (s) => s.session.focusChanged(KeyboardFocus.focused, moved: true),
      (s) => s.session.focusChanged(KeyboardFocus.none),
      // The connection dropped
      (s) => s.session
        ..focusChanged(KeyboardFocus.focused)
        ..focusChanged(KeyboardFocus.unknown),
    ]) {
      final s = _Sheet();
      s.session.holdBackspace(() => true);
      end(s);
      s.drain();
      for (var i = 0; i < 5; i++) {
        s.pass(KeyboardSession.repeatMs);
        s.drain();
      }
      expect(s.sent, hasLength(1));
    }
  });
}
