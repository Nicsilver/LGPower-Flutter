import 'package:flutter_test/flutter_test.dart';

import 'package:lgpower/net/field_watch.dart';

// The report sequences are the ones an LG C4 sends
void main() {
  late int time;
  late FieldWatch watch;
  setUp(() {
    time = 10000;
    watch = FieldWatch(() => time);
  });

  bool report(int? length, {bool moved = false, bool focus = true}) => watch.report({
        'currentWidget': {'focus': focus, 'surroundingTextLength': ?length},
        'focusChanged': moved,
      }, moved: moved);

  void delete() {
    time += 55;
    watch.deleting();
  }

  test('the length is only trusted once our text has shown', () {
    expect(watch.textLength(), isNull);
    report(6);
    time += 1000;
    expect(watch.textLength(), (length: 6, stalls: 1));
    for (final edit in [watch.inserting, watch.entering]) {
      edit();
      time += 299;
      expect(watch.textLength(), isNull);
      time += 1;
      expect(watch.textLength()?.length, 6);
    }
    delete();
    report(5);
    expect(watch.textLength(), (length: 5, stalls: 1));
    report(5);
    report(8);
    expect(watch.textLength(), (length: 8, stalls: 3));
    report(null);
    expect(watch.textLength(), isNull);
    report(8, focus: false);
    expect(watch.textLength(), isNull);
  });

  test("the address bar's claims after our deletes are no move", () {
    report(26);
    for (var length = 25; length >= 0; length--) {
      delete();
      // Either a plain report and a claim with the same length, or the claim alone
      if (length.isEven) expect(report(length), isFalse);
      expect(report(length, moved: true), isFalse);
    }
    expect(watch.changes, 0);
  });

  test('nor are an emoji and a fast run with reports left out', () {
    report(40);
    delete();
    expect(report(38, moved: true), isFalse);
    for (var i = 0; i < 6; i++) {
      watch.deleting();
    }
    expect(report(37, moved: true), isFalse);
    expect(report(32, moved: true), isFalse);
  });

  test('nor are letters typed right after a delete', () {
    report(20);
    delete();
    watch.inserting();
    expect(report(19, moved: true), isFalse);
    expect(report(26), isFalse);
    expect(report(26, moved: true), isFalse);
  });

  test('a move during our deletes is seen once the new field reports', () {
    report(26);
    delete();
    expect(report(25), isFalse);
    delete();
    expect(report(24, moved: true), isFalse);
    expect(report(3), isTrue);
    expect(watch.changes, 1);
  });

  test('leaving the address bar for a page field is a move', () {
    report(27);
    delete();
    expect(report(24, moved: true), isTrue);
  });

  test('from an empty field to one with text', () {
    report(1);
    delete();
    report(0);
    for (var i = 0; i < 20; i++) {
      delete();
    }
    expect(report(0, moved: true), isFalse);
    expect(report(3), isTrue);
  });

  test('without a delete of ours a claim is a move', () {
    report(6);
    expect(report(6, moved: true), isTrue);
    expect(report(9), isFalse);
    delete();
    expect(report(8), isFalse);
    time += 500;
    expect(report(8, moved: true), isTrue);
  });

  test('a field that takes over without a length is a move', () {
    report(6);
    delete();
    expect(report(5, moved: true), isFalse);
    expect(report(null), isTrue);
    // Reports that never have a length say nothing against our own delete
    delete();
    expect(report(null, moved: true), isFalse);
  });

  test('no field left always counts', () {
    report(6);
    delete();
    expect(report(null, focus: false), isTrue);
  });

  test('letters reported late are no move', () {
    report(6);
    delete();
    expect(report(7), isFalse);
    expect(report(6), isFalse);
  });
}
