import 'dart:math';

import '../core/prefs.dart';
import 'webos_client.dart' show TypeFailed, TypeResult, Typed;

/// [send] writes on the phone first ("Type and send"), [direct] types each
/// letter on the TV.
enum KeyboardMode {
  send('send'),
  direct('direct');

  const KeyboardMode(this.pref);
  final String pref;

  static const _key = 'keyboard_mode';

  static KeyboardMode load(Prefs prefs) =>
      values.firstWhere((m) => m.pref == prefs.getString(_key), orElse: () => send);

  static Future<void> save(Prefs prefs, KeyboardMode mode) => prefs.setString(_key, mode.pref);
}

/// [deletes] backspaces from the end of the old text, then [insert].
class TextEdit {
  const TextEdit(this.deletes, this.insert);
  final int deletes;
  final String insert;

  @override
  bool operator ==(Object other) =>
      other is TextEdit && other.deletes == deletes && other.insert == insert;

  @override
  int get hashCode => Object.hash(deletes, insert);

  @override
  String toString() => 'TextEdit($deletes, "$insert")';
}

int _codePointAt(String s, int i) {
  final high = s.codeUnitAt(i);
  if (high >= 0xD800 && high < 0xDC00 && i + 1 < s.length) {
    final low = s.codeUnitAt(i + 1);
    if (low >= 0xDC00 && low < 0xE000) return 0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00);
  }
  return high;
}

int _unitsOf(int codePoint) => codePoint > 0xFFFF ? 2 : 1;

int _codePointBefore(String s, int i) {
  final low = s.codeUnitAt(i - 1);
  if (low >= 0xDC00 && low < 0xE000 && i >= 2) {
    final high = s.codeUnitAt(i - 2);
    if (high >= 0xD800 && high < 0xDC00) return 0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00);
  }
  return low;
}

/// What one backspace takes on the TV. Its fields are Chromium's, which delete a
/// flag or a joined emoji in one press but letters with loose accents mark by
/// mark (measured on webOS 24). A press too many would eat the text before the
/// emoji. Not Dart's grapheme clusters: the TV differs from them.
class TvBackspace {
  static const _zwj = 0x200D;
  static const _keycap = 0x20E3;
  static const _variation = [(0xFE00, 0xFE0F), (0xE0100, 0xE01EF)];
  static const _skinTone = [(0x1F3FB, 0x1F3FF)];
  static const _regional = [(0x1F1E6, 0x1F1FF)];
  static const _keycapBase = '0123456789#*';
  // Only looked at next to a joiner, so blocks that also hold other symbols do no harm
  static const _emoji = [(0x2190, 0x2BFF), (0x3030, 0x303D), (0x3297, 0x3299), (0x1F000, 0x1FAFF)];
  // Unicode's Emoji_Modifier_Base
  static const _takesSkinTone = [
    (0x261D, 0x261D), (0x26F9, 0x26F9), (0x270A, 0x270D), (0x1F385, 0x1F385),
    (0x1F3C2, 0x1F3C4), (0x1F3C7, 0x1F3C7), (0x1F3CA, 0x1F3CC), (0x1F442, 0x1F443),
    (0x1F446, 0x1F450), (0x1F466, 0x1F478), (0x1F47C, 0x1F47C), (0x1F481, 0x1F483),
    (0x1F485, 0x1F487), (0x1F48F, 0x1F48F), (0x1F491, 0x1F491), (0x1F4AA, 0x1F4AA),
    (0x1F574, 0x1F575), (0x1F57A, 0x1F57A), (0x1F590, 0x1F590), (0x1F595, 0x1F596),
    (0x1F645, 0x1F647), (0x1F64B, 0x1F64F), (0x1F6A3, 0x1F6A3), (0x1F6B4, 0x1F6B6),
    (0x1F6C0, 0x1F6C0), (0x1F6CC, 0x1F6CC), (0x1F90C, 0x1F90C), (0x1F90F, 0x1F90F),
    (0x1F918, 0x1F91F), (0x1F926, 0x1F926), (0x1F930, 0x1F939), (0x1F93C, 0x1F93E),
    (0x1F977, 0x1F977), (0x1F9B5, 0x1F9B6), (0x1F9B8, 0x1F9B9), (0x1F9BB, 0x1F9BB),
    (0x1F9CD, 0x1F9CF), (0x1F9D1, 0x1F9DD), (0x1FAC3, 0x1FAC5), (0x1FAF0, 0x1FAF8), //
  ];

  static bool _has(List<(int, int)> ranges, int c) => ranges.any((r) => c >= r.$1 && c <= r.$2);

  /// Where the text ends after one backspace at [end].
  static int from(String text, int end) {
    if (end <= 0) return 0;
    int at(int i) => i > 0 ? _codePointBefore(text, i) : -1;
    int prev(int i) => i - _unitsOf(_codePointBefore(text, i));
    int skipVariation(int i) => _has(_variation, at(i)) ? prev(i) : i;

    final last = at(end);
    final start = prev(end);
    if (_has(_regional, last)) {
      var i = start;
      var before = 0;
      while (_has(_regional, at(i))) {
        i = prev(i);
        before++;
      }
      return before.isOdd ? prev(start) : start;
    }
    if (last == _keycap) {
      final base = skipVariation(start);
      return base > 0 && _keycapBase.codeUnits.contains(at(base)) ? prev(base) : start;
    }
    // With a skin tone the press ends there, even when the emoji is joined to one before it
    if (_has(_skinTone, last)) {
      final base = skipVariation(start);
      return _has(_takesSkinTone, at(base)) ? prev(base) : start;
    }
    int i;
    if (_has(_variation, last)) {
      if (start == 0 || _has(_variation, at(start))) return start;
      final base = prev(start);
      if (!_has(_emoji, at(start))) return base;
      i = base;
    } else if (_has(_emoji, last)) {
      i = start;
    } else {
      return start;
    }
    while (at(i) == _zwj) {
      final j = skipVariation(prev(i));
      if (_has(_skinTone, at(j))) {
        final base = skipVariation(prev(j));
        return _has(_takesSkinTone, at(base)) ? prev(base) : prev(j);
      }
      if (!_has(_emoji, at(j))) break;
      i = prev(j);
    }
    return i;
  }
}

class TextDiff {
  static TextEdit between(String old, String now) {
    var same = 0;
    while (same < old.length && same < now.length) {
      final c = _codePointAt(old, same);
      if (c != _codePointAt(now, same)) break;
      same += _unitsOf(c);
    }
    // A press can take more than what differs, and the rest of that emoji is then typed again
    var end = old.length;
    var deletes = 0;
    while (end > same) {
      end = TvBackspace.from(old, end);
      deletes++;
    }
    return TextEdit(deletes, now.substring(end));
  }
}

class ComposingText {
  // Hangul, kana, bopomofo, Han and the full-width forms a romaji keyboard composes in
  static const _held = [
    (0x1100, 0x11FF), (0x2E80, 0x9FFF), (0xA960, 0xA97F), (0xAC00, 0xD7FF),
    (0xF900, 0xFAFF), (0xFF00, 0xFFEF), (0x20000, 0x3FFFF),
  ];

  /// What of the field may go to the TV now. A Japanese, Chinese or Korean
  /// syllable still being composed waits for the commit; a Latin keyboard
  /// composes whole words, which must not wait.
  static String ready(String text, int start, int end, String sent) {
    final from = min(start, end).clamp(0, text.length);
    final to = max(start, end).clamp(0, text.length);
    if (min(start, end) < 0 || from == to) return text;
    var i = from;
    var held = false;
    while (i < to && !held) {
      final c = _codePointAt(text, i);
      held = _held.any((r) => c >= r.$1 && c <= r.$2);
      i += _unitsOf(c);
    }
    // A keyboard may reopen a syllable the TV already has; leaving it out would delete it there
    return !held || sent.startsWith(text.substring(0, to)) ? text : text.replaceRange(from, to, '');
  }
}

/// A keyboard whose Enter ends a composed word can commit the two as one string
/// ("ok" and a line break). A pasted text that ends in a line break is not a
/// press.
bool commitIsEnter(String commit, String composing) {
  if (!commit.endsWith('\n')) return false;
  final word = commit.substring(0, commit.length - 1);
  return word.isEmpty || word == composing;
}

enum BackspaceSource { ime, key }

/// Which Backspace presses on an empty phone field belong to the TV. A keyboard
/// can report one press twice (a delete call and a DEL key), and a held
/// Backspace that just cleared the phone's text must not run on into what was on
/// the TV before.
class EmptyBackspace {
  EmptyBackspace([this.gapMs = repeatGapMs]);

  final int gapMs;

  static const samePressMs = 50;
  // Longer than the delay before a held key starts to repeat
  static const afterEmptyMs = 500;
  // Longer than the gap between two repeats
  static const repeatGapMs = 200;
  // iOS gives no time or repeat flag for a soft key, waits about half a second before the first
  // repeat, and later slows down to delete word by word. Apple publishes none of these numbers, so
  // this errs towards losing a quick new press over deleting text that was on the TV before
  static const iosGapMs = 800;
  static const _never = -(1 << 52);

  int _ignoreUntil = _never;
  int _swallowedAt = _never;
  int _countedAt = _never;
  BackspaceSource? _countedFrom;

  void phoneEmptied(int now, [int ignoreMs = afterEmptyMs]) =>
      _ignoreUntil = now + max(ignoreMs, gapMs);

  void reset() {
    _ignoreUntil = _never;
    _swallowedAt = _never;
  }

  /// True when this press should delete on the TV.
  bool press(BackspaceSource source, int now) {
    if (source != _countedFrom && now - _countedAt < samePressMs) return false;
    if (now < _ignoreUntil || now - _swallowedAt < gapMs) {
      _swallowedAt = now;
      return false;
    }
    _countedAt = now;
    _countedFrom = source;
    return true;
  }
}

const deleteFieldChanged = 'Stopped deleting, the field on the TV changed';
const deleteKeyboardClosed = 'Stopped deleting, the keyboard was closed';

/// webOS 1.x drops a delete, or keeps a letter, when the next delete or text
/// comes sooner than this after one.
const deleteGap = Duration(milliseconds: 70);

/// How long the TV gets to report the field after a run of deletes.
const leftoverSettle = Duration(milliseconds: 300);
const _leftoverPoll = Duration(milliseconds: 20);

/// The focused field's text length. [stalls] counts the reports in which it did
/// not drop.
typedef TextLength = ({int length, int stalls});

/// How many of [count] deletes the TV did not take. 0 whenever that is not
/// certain: one delete too many eats text that was meant to stay. [first] is the
/// length once the first delete had its gap, [last] the one right before the
/// last delete.
int missedDeletes(int count, TextLength before, TextLength? first, TextLength? last, TextLength? after) {
  if (first == null || last == null || after == null) return 0;
  // Something else wrote in the field, or the TV put back what a delete took
  if (after.stalls != before.stalls) return 0;
  // Without a drop for the first delete [before] may be old, or only a window of a longer text
  if (first.length >= before.length) return 0;
  // Without one for the last delete its report may just be missing
  if (after.length >= last.length) return 0;
  final int expected = max(before.length - count, 0);
  final missed = after.length - expected;
  // Dropped calls are a few; more than that says the report is not about these deletes
  return missed >= 1 && missed <= max(2, count ~/ 10) ? missed : 0;
}

/// Keeps edits of the TV's field [deleteGap] behind the last delete. The gap
/// counts from when that was sent, so a slow network adds nothing.
class EditPacer {
  EditPacer(this._now, [this._sleep = Future<void>.delayed]);

  /// Milliseconds on a clock that only goes forward.
  final int Function() _now;
  final Future<void> Function(Duration) _sleep;
  int? _deletedAt;
  bool _afterBackspace = false;

  /// Before anything that must not run into a delete.
  Future<void> awaitGap() async {
    final at = _deletedAt;
    if (at == null) return;
    final wait = at + deleteGap.inMilliseconds - _now();
    if (wait > 0) await _sleep(Duration(milliseconds: wait));
  }

  /// [count] letters as that many deletes of one, each sent once the last was
  /// answered: webOS 1.x takes one per call whatever count says. [stopReason]
  /// is asked before each letter of a run, so the rest never reaches another
  /// field. [backspace]: these are key presses, which follow each other without
  /// the gap, because a held key repeats faster than that and would run on after
  /// the release. Other deletes the TV missed are sent once more, unless
  /// [followed] says that more typing waits. [field] is null when the TV's
  /// report cannot be trusted.
  Future<TypeResult> deleteOnTv(
    int count, {
    required String? Function() stopReason,
    required Future<TypeResult> Function(int count) send,
    bool backspace = false,
    TextLength? Function()? field,
    bool Function()? followed,
  }) async {
    // With two there is no delete between the first and the last that could be known as missed
    final before = count > 2 && !backspace ? field?.call() : null;
    TextLength? first;
    TextLength? last;
    for (var i = 0; i < count; i++) {
      if (!backspace || !_afterBackspace) await awaitGap();
      // A lone Backspace still goes out when the sheet is closed right after it
      final reason = count > 1 ? stopReason() : null;
      if (reason != null) return TypeFailed(reason);
      if (before != null && i == 1) first = field!();
      if (before != null && i == count - 1) last = field!();
      final result = await _delete(backspace, send);
      if (result is! Typed) return result;
    }
    if (before == null) return const Typed();
    bool skip() => (followed?.call() ?? false) || stopReason() != null;
    for (var waited = Duration.zero; waited < leftoverSettle; waited += _leftoverPoll) {
      if (skip()) return const Typed();
      await _sleep(_leftoverPoll);
    }
    final missed = missedDeletes(count, before, first, last, field!());
    for (var i = 0; i < missed; i++) {
      await awaitGap();
      if (skip()) return const Typed();
      final result = await _delete(false, send);
      if (result is! Typed) return result;
    }
    return const Typed();
  }

  Future<TypeResult> _delete(bool backspace, Future<TypeResult> Function(int count) send) {
    _deletedAt = _now();
    _afterBackspace = backspace;
    return send(1);
  }
}

sealed class TypeOp {
  const TypeOp();
  Object? get _value => null;

  @override
  bool operator ==(Object other) =>
      other is TypeOp && other.runtimeType == runtimeType && other._value == _value;

  @override
  int get hashCode => Object.hash(runtimeType, _value);

  @override
  String toString() => '$runtimeType(${_value ?? ''})';
}

class InsertOp extends TypeOp {
  const InsertOp(this.text);
  final String text;
  @override
  Object get _value => text;
}

class DeleteOp extends TypeOp {
  const DeleteOp(this.count, {this.backspace = false});
  final int count;

  /// Presses of Backspace, maybe a held one, not one edit that takes several
  /// letters.
  final bool backspace;
  @override
  Object get _value => (count, backspace);
}

class EnterOp extends TypeOp {
  const EnterOp();
}

/// The written text of "Type and send", never merged so that its own success
/// clears it.
class SendDraftOp extends TypeOp {
  const SendDraftOp(this.text);
  final String text;
  @override
  Object get _value => text;
}

class SearchOp extends TypeOp {
  const SearchOp(this.text);
  final String text;
  @override
  Object get _value => text;
}

/// Calls to the TV strictly in order, one in flight. Waiting letters merge into
/// one insert and waiting deletes into one count; a failure drops everything
/// waiting.
class TypeQueue {
  TypeQueue(this._run, this._finished);

  final void Function(TypeOp, void Function(TypeResult)) _run;
  final void Function(TypeOp, TypeResult) _finished;
  final _waiting = <TypeOp>[];
  TypeOp? _current;

  /// Something waits behind the call that is out.
  bool get backlog => _waiting.isNotEmpty;

  /// A delete the TV has not answered yet, sent or still waiting.
  bool get deletePending => _current is DeleteOp || _waiting.any((op) => op is DeleteOp);

  void add(TypeOp op) {
    final last = _waiting.lastOrNull;
    if (last is InsertOp && op is InsertOp) {
      _waiting.last = InsertOp(last.text + op.text);
    } else if (last is DeleteOp && op is DeleteOp && last.backspace == op.backspace) {
      _waiting.last = DeleteOp(last.count + op.count, backspace: op.backspace);
    } else {
      _waiting.add(op);
    }
    _next();
  }

  void _next() {
    if (_current != null || _waiting.isEmpty) return;
    final op = _waiting.removeAt(0);
    _current = op;
    _run(op, (result) {
      _current = null;
      if (result is! Typed) _waiting.clear();
      _finished(op, result);
      _next();
    });
  }
}
