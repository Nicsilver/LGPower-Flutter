import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lgpower/core/prefs.dart';
import 'package:lgpower/net/keyboard.dart';
import 'package:lgpower/net/keyboard_logic.dart';
import 'package:lgpower/net/webos_client.dart';

/// Runs nothing by itself: each test answers the call in flight when it likes.
class _Calls {
  _Calls() {
    queue = TypeQueue((op, done) {
      sent.add(op);
      _done = done;
    }, (_, result) {
      if (result is! Typed) failures.add(result);
    });
  }

  final sent = <TypeOp>[];
  final failures = <TypeResult>[];
  late final TypeQueue queue;
  void Function(TypeResult)? _done;

  bool get inFlight => _done != null;

  void answer([TypeResult result = const Typed()]) {
    final done = _done!;
    _done = null;
    done(result);
  }
}

/// A field on a TV [roundTrip] ms away, on a clock that only moves when
/// something waits.
class _Field {
  _Field(this.text, {this.roundTrip = 5});

  String text;
  int roundTrip;
  int time = 10000;

  /// Deletes to lose whatever their timing, by number.
  Set<int> lose = {};
  void Function()? onSleep;
  int reports = 0;
  final sent = <int>[];
  final slept = <int>[];
  int? _arrivedAt;

  late final pacer = EditPacer(() => time, (wait) async {
    slept.add(wait.inMilliseconds);
    time += wait.inMilliseconds;
    onSleep?.call();
  });

  TextLength get field => (length: text.length, reports: reports, rises: 0);

  Future<TypeResult> delete(int count) async {
    expect(count, 1);
    sent.add(time);
    // A delete under 50 ms after the last one is lost, as on webOS 1.4
    final early = _arrivedAt != null && time - _arrivedAt! < 50;
    _arrivedAt = time;
    if (!early && !lose.contains(sent.length) && text.isNotEmpty) {
      text = text.substring(0, TvBackspace.from(text, text.length));
      reports++;
    }
    time += roundTrip;
    return const Typed();
  }

  Future<void> insert(String added) async {
    await pacer.awaitGap();
    sent.add(time);
    text += added;
    reports++;
    time += roundTrip;
  }

  Future<TypeResult> run(int count, {bool Function()? followed, String? Function()? stop}) =>
      pacer.deleteOnTv(count,
          stopReason: stop ?? () => null, send: delete, field: () => field, followed: followed);

  List<int> get gaps => [for (var i = 1; i < sent.length; i++) sent[i] - sent[i - 1]];
}

void main() {
  test('the diff is backspaces to the shared start, then an insert', () {
    expect(TextDiff.between('ab', 'abc'), const TextEdit(0, 'c'));
    expect(TextDiff.between('abc', 'ab'), const TextEdit(1, ''));
    expect(TextDiff.between('teh', 'the '), const TextEdit(2, 'he '));
    expect(TextDiff.between('', 'pasted text'), const TextEdit(0, 'pasted text'));
    expect(TextDiff.between('same', 'same'), const TextEdit(0, ''));
    // Editing in the middle retypes the tail, since the TV only deletes backwards
    expect(TextDiff.between('hello', 'hXllo'), const TextEdit(4, 'Xllo'));
  });

  test('the diff counts an emoji as one backspace and never splits it', () {
    expect(TextDiff.between('a😀', 'a'), const TextEdit(1, ''));
    expect(TextDiff.between('a😀', 'a😁'), const TextEdit(1, '😁'));
  });

  // Counted on an LG C4 (webOS 24): backspaces until only the text before is left
  test('backspaces per emoji match the TV', () {
    const presses = {
      '😀': 1, '❤️': 1, '👍🏽': 1, '🇩🇰': 1, '🇩🇰🇸🇪': 2, '👨‍👩‍👧‍👦': 1, '👩🏽‍💻': 1, '1️⃣': 1,
      '🏳️‍🌈': 1, '❤️‍🔥': 1, '😀🏽': 2, '👨🏻‍🤝‍👨🏿': 3, '🫱🏻‍🫲🏿': 3,
      'å': 1, '한': 1, 'e\u0301': 2, 'कि': 2, 'กำ': 2,
      '🏴\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}': 7,
    };
    presses.forEach((emoji, count) {
      expect(TextDiff.between('abc$emoji', 'abc'), TextEdit(count, ''), reason: emoji);
    });
  });

  test('changing part of an emoji types all of it again', () {
    expect(TextDiff.between('a👨‍👩‍👧', 'a👨‍👩‍👦'), const TextEdit(1, '👨‍👩‍👦'));
    expect(TextDiff.between('a👍🏽', 'a👍🏿'), const TextEdit(1, '👍🏿'));
    expect(TextDiff.between('a👨‍👩', 'a👨‍👩‍👧'), const TextEdit(0, '‍👧'));
  });

  test('adding to or taking from a sent emoji leaves the same text on the TV', () {
    const steps = [
      'ab', 'ab👍', 'ab👍🏽', 'ab👍', 'ab👍🏿x', 'ab👍x', 'ab👨', 'ab👨\u200D', 'ab👨‍👩', 'ab👨‍👩‍👧', 'ab👨‍👩',
      'ab👨🏻‍🤝‍👨🏿', 'ab👨🏻', 'ab❤', 'ab❤️', 'ab❤️‍🔥', 'ab❤', 'ab1', 'ab1️⃣', 'ab1', 'ab🇩', 'ab🇩🇰', 'ab🇩🇰🇸',
      'ab🇩🇰', 'ab🇩🇪', 'abe', 'abe\u0301', 'abe', 'ab', //
    ];
    for (final old in steps) {
      for (final now in steps) {
        final edit = TextDiff.between(old, now);
        var end = old.length;
        for (var i = 0; i < edit.deletes; i++) {
          expect(end, greaterThan(0), reason: '$old to $now');
          end = TvBackspace.from(old, end);
        }
        expect(old.substring(0, end) + edit.insert, now, reason: '$old to $now');
        expect(end, greaterThanOrEqualTo(2), reason: '$old to $now');
      }
    }
  });

  test('a move is only what the TV calls one', () {
    expect(keyboardFocusMoved({'currentWidget': {'focus': true}, 'focusChanged': true}), isTrue);
    expect(keyboardFocusMoved({'currentWidget': {'focus': true}, 'focusChanged': false}), isFalse);
    expect(keyboardFocusMoved({'subscribed': true, 'currentWidget': {'focus': true}}), isFalse);
    expect(keyboardFocusMoved(null), isFalse);
  });

  test('a connection error is shown in plain words and an answer is kept', () {
    expect(const CmdError('SocketException: refused', unreachable: true).shown, "Can't reach the TV");
    expect(const CmdError('500 Application error').shown, '500 Application error');
  });

  test('only a reported off state counts as off', () {
    expect(const PresenceReported('Active Standby', null).knownOff, isTrue);
    expect(const PresenceReported('Active', null).knownOff, isFalse);
    expect(const PresenceReported('Screen Off', null).knownOff, isFalse);
    expect(const PresenceUnknown().knownOff, isFalse);
    expect(const PresenceUnreachable().knownOff, isFalse);
    expect(const PresenceNeedsPairing().knownOff, isFalse);
  });

  test('only an answer that names an off state confirms off', () {
    expect(reportsOff({'returnValue': true, 'state': 'Active Standby'}), isTrue);
    expect(reportsOff({'state': 'Active', 'processing': 'Request Power Off'}), isTrue);
    expect(reportsOff({'state': 'Active'}), isFalse);
    expect(reportsOff({'state': 'Screen Off'}), isFalse);
    expect(reportsOff({'returnValue': true}), isFalse);
    expect(reportsOff(null), isFalse);
  });

  test('composing Latin goes at once', () {
    expect(ComposingText.ready('hel', 0, 3, ''), 'hel');
    expect(ComposingText.ready('go straße', 3, 9, 'go '), 'go straße');
  });

  test('composing Korean, Japanese and Chinese waits for the commit', () {
    expect(ComposingText.ready('ㅎ', 0, 1, ''), '');
    expect(ComposingText.ready('안녕', 1, 2, '안'), '안');
    expect(ComposingText.ready('go にほ', 3, 5, 'go '), 'go ');
    expect(ComposingText.ready('ｋ', 0, 1, ''), '');
    expect(ComposingText.ready('你好', 1, 2, '你'), '你');
    expect(ComposingText.ready('안녕', -1, -1, '안'), '안녕');
    // The span can be reported backwards
    expect(ComposingText.ready('a한', 2, 1, 'a'), 'a');
  });

  test('a reopened syllable the TV has is not deleted', () {
    expect(ComposingText.ready('하', 0, 1, '하'), '하');
    expect(ComposingText.ready('한', 0, 1, '하'), '');
  });

  test('Enter committed together with the word is a press, a paste is not', () {
    expect(commitIsEnter('\n', ''), isTrue);
    expect(commitIsEnter('ok\n', 'ok'), isTrue);
    expect(commitIsEnter('ok\n', ''), isFalse);
    expect(commitIsEnter('ok', 'ok'), isFalse);
  });

  test('one press reported twice counts once', () {
    final b = EmptyBackspace();
    expect(b.press(BackspaceSource.ime, 1000), isTrue);
    expect(b.press(BackspaceSource.key, 1010), isFalse);
    expect(b.press(BackspaceSource.key, 1200), isTrue);
    // The same source twice in a hurry is two presses
    expect(b.press(BackspaceSource.key, 1220), isTrue);
  });

  test('a held Backspace that emptied the phone stops there', () {
    final b = EmptyBackspace();
    b.phoneEmptied(1000);
    expect(b.press(BackspaceSource.key, 1400), isFalse);
    var t = 1400;
    for (var i = 0; i < 40; i++) {
      t += 50;
      expect(b.press(BackspaceSource.key, t), isFalse);
    }
    // Letting go and pressing again is meant for the TV
    expect(b.press(BackspaceSource.key, t + 200), isTrue);
  });

  test('taps after the last letter reach the TV once the hold window is over', () {
    final b = EmptyBackspace();
    b.phoneEmptied(1000);
    expect(b.press(BackspaceSource.ime, 1200), isFalse);
    expect(b.press(BackspaceSource.ime, 1400), isFalse);
    expect(b.press(BackspaceSource.ime, 1600), isTrue);
  });

  test('the queue keeps order with one call in flight and merges what waits', () {
    final c = _Calls();
    for (final op in const [
      InsertOp('a'), InsertOp('b'), InsertOp('c'), DeleteOp(1), DeleteOp(2), InsertOp('d'),
      EnterOp(), EnterOp(), //
    ]) {
      c.queue.add(op);
    }
    expect(c.sent.length, 1);
    while (c.inFlight) {
      c.answer();
    }
    expect(c.sent, const [
      InsertOp('a'), InsertOp('bc'), DeleteOp(3), InsertOp('d'), EnterOp(), EnterOp(), //
    ]);
  });

  test('a written draft is never merged with letters', () {
    final c = _Calls();
    for (final op in const [EnterOp(), InsertOp('a'), SendDraftOp('b'), InsertOp('c')]) {
      c.queue.add(op);
    }
    while (c.inFlight) {
      c.answer();
    }
    expect(c.sent, const [EnterOp(), InsertOp('a'), SendDraftOp('b'), InsertOp('c')]);
  });

  test('a failure drops what waits and the queue stays usable', () {
    final c = _Calls();
    c.queue.add(const InsertOp('a'));
    c.queue.add(const InsertOp('b'));
    c.queue.add(const EnterOp());
    c.answer(const TypeFailed('gone'));
    expect(c.inFlight, isFalse);
    expect((c.failures.single as TypeFailed).message, 'gone');
    c.queue.add(const InsertOp('c'));
    expect(c.sent, const [InsertOp('a'), InsertOp('c')]);
  });

  test('a run on a fast TV keeps the gap and loses nothing', () async {
    final tv = _Field('1234567890');
    expect(await tv.run(10), isA<Typed>());
    expect(tv.text, '');
    expect(tv.gaps, List.filled(9, 70));
  });

  test('a slow round trip is not slowed further, a middling one waits the rest of the gap', () async {
    final slow = _Field('abcdef', roundTrip: 120);
    await slow.run(4, followed: () => true);
    expect(slow.gaps, [120, 120, 120]);
    expect(slow.slept, isEmpty);
    final middling = _Field('abc', roundTrip: 30);
    await middling.run(2, followed: () => true);
    expect(middling.slept, [40]);
  });

  test('text after a delete waits across the queue, with no settle before it', () async {
    final tv = _Field('teh ');
    late Future<void> Function() start;
    late TypeQueue queue;
    queue = TypeQueue((op, done) {
      if (op is DeleteOp) {
        start = () async => done(await tv.run(op.count, followed: () => queue.backlog));
      } else if (op is InsertOp) {
        tv.insert(op.text).then((_) => done(const Typed()));
      }
    }, (_, _) {});
    queue.add(const DeleteOp(3));
    queue.add(const InsertOp('he '));
    expect(queue.deletePending, isTrue);
    await start();
    await pumpEventQueue();
    expect(tv.text, 'the ');
    expect(tv.gaps, [70, 70, 70]);
    expect(queue.deletePending, isFalse);
  });

  test('a lone Backspace and unrelated text are not delayed', () async {
    final tv = _Field('ab');
    await tv.insert('c');
    tv.time += 1000;
    await tv.run(1);
    tv.time += 70;
    await tv.run(1);
    tv.time += 70;
    await tv.insert('d');
    expect(tv.slept, isEmpty);
  });

  test('separate backspaces keep the gap too', () async {
    final tv = _Field('abc');
    await tv.run(1);
    await tv.run(1);
    expect(tv.text, 'a');
    expect(tv.gaps, [70]);
  });

  test('a closed sheet or another field during a wait ends the run', () async {
    final tv = _Field('abcdef');
    String? reason;
    tv.onSleep = () {
      if (tv.sent.length == 2) reason = deleteFieldChanged;
    };
    final result = await tv.run(5, stop: () => reason);
    expect((result as TypeFailed).message, deleteFieldChanged);
    expect(tv.text, 'abcd');
  });

  test('a lone Backspace still goes out after the sheet closes', () async {
    final tv = _Field('abc');
    await tv.run(1, stop: () => deleteKeyboardClosed);
    await tv.run(1, stop: () => deleteKeyboardClosed);
    expect(tv.text, 'a');
  });

  test('lost deletes are sent once more, one round only', () async {
    final one = _Field('keep1234567890')..lose = {4};
    await one.run(10);
    expect((one.text, one.sent.length), ('keep', 11));
    final two = _Field('keep1234567890')..lose = {4, 10};
    await two.run(10);
    expect((two.text, two.sent.length, two.gaps.last), ('keep', 12, 70));
    final again = _Field('keep1234567890')..lose = {4, 11};
    await again.run(10);
    expect((again.text, again.sent.length), ('keep1', 11));
  });

  test('typing or a close during the settle ends the check', () async {
    final typing = _Field('keep1234')..lose = {2};
    var typed = false;
    typing.onSleep = () => typed = typing.sent.length == 4;
    await typing.run(4, followed: () => typed);
    // Given up at the next look, not after the whole settle
    expect((typing.sent.length, typing.slept.last), (4, 20));

    final closing = _Field('keep1234')..lose = {2};
    String? reason;
    closing.onSleep = () {
      if (closing.sent.length == 4) reason = deleteKeyboardClosed;
    };
    expect(await closing.run(4, stop: () => reason), isA<Typed>());
    expect(closing.sent.length, 4);
  });

  test('nothing is sent when the field is not known before or after', () async {
    for (final known in [0, 1]) {
      final tv = _Field('keep1234')..lose = {2};
      var asked = 0;
      await tv.pacer.deleteOnTv(4,
          stopReason: () => null, field: () => asked++ < known ? tv.field : null, send: tv.delete);
      expect(tv.sent.length, 4);
    }
  });

  test('only a certain shortfall counts', () {
    const before = (length: 20, reports: 5, rises: 0);
    int missed(int length, {int reports = 9, int rises = 0, int count = 10}) =>
        missedDeletes(count, before, (length: length, reports: reports, rises: rises));
    expect([missed(11), missed(12), missed(10)], [1, 2, 0]);
    // Emoji take more than one unit each
    expect(missed(4), 0);
    // No report since, something else wrote, no drop at all, more than dropped calls explain
    expect(missed(11, reports: 5), 0);
    expect(missed(11, rises: 1), 0);
    expect(missed(20, count: 2), 0);
    expect(missed(13), 0);
    expect(missedDeletes(10, before, null), 0);
    // More deletes than the field had letters: only what is still there
    expect(
        missedDeletes(10, (length: 6, reports: 5, rises: 0), (length: 1, reports: 9, rises: 0)), 1);
  });

  test('the mode is remembered and starts as Type and send', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await Prefs.load();
    expect(KeyboardMode.load(prefs), KeyboardMode.send);
    await KeyboardMode.save(prefs, KeyboardMode.direct);
    expect(prefs.getString('keyboard_mode'), 'direct');
    expect(KeyboardMode.load(prefs), KeyboardMode.direct);
    await KeyboardMode.save(prefs, KeyboardMode.send);
    expect(prefs.getString('keyboard_mode'), 'send');
    expect(KeyboardMode.load(prefs), KeyboardMode.send);
  });
}
