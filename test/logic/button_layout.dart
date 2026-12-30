import 'package:flutter_test/flutter_test.dart';

import 'package:lgpower/core/button_actions.dart';
import 'package:lgpower/core/button_layout.dart';

const _top = ButtonPos.top;
const _bottom = ButtonPos.bottom;
const _place = ButtonPos.dial;

void main() {
  final base = ButtonLayout.defaults;

  test('every default button is an action', () {
    for (final id in base.ids) {
      expect(ButtonActions.find(id, hasIr: false), isNotNull, reason: id);
    }
  });

  test('replace changes one place and remembers a name', () {
    final changed = base.replace(_top(1), 'app:netflix', 'Netflix');
    expect(changed.top[0], ['power', 'app:netflix', 'keyboard', 'play_pause']);
    expect(changed.names['app:netflix'], 'Netflix');
    expect(base.replace(_place(4), 'guide').dial[4], 'guide');
    expect(base.replace(_top(9), 'guide'), same(base));
    expect(base.replace(_top(1), 'touchpad'), same(base));
  });

  test('power can move or be there twice but never be gone', () {
    expect(base.remove(_top(0)), same(base));
    expect(base.replace(_top(0), 'guide'), same(base));
    final twice = base.replace(_top(3), 'power');
    expect(twice.remove(_top(0)).top[0], ['touchpad', 'keyboard', 'power']);
    expect(base.move(_top(0), _bottom(0)).$1.bottom[0].first, 'power');
  });

  test('the same button may be there twice, each with its own key', () {
    final twice = base.add(Zone.top, 0, 4, 'keyboard');
    expect(twice.top[0], ['power', 'touchpad', 'keyboard', 'play_pause', 'keyboard']);
    expect(twice.topRows[0][2].key, isNot(twice.topRows[0][4].key));
    expect(twice.topRows[0][2].key, base.topRows[0][2].key);
  });

  test('a row takes six, a zone two rows', () {
    final full = base.add(Zone.bottom, 0, 0, 'guide');
    expect(full.bottom[0].length, 6);
    expect(full.add(Zone.bottom, 0, 0, 'info'), same(full));
    final two = full.add(Zone.bottom, 1, 0, 'info');
    expect(two.bottom[1], ['info']);
    expect(full.add(Zone.bottom, 2, 0, 'info'), same(full));
    expect(two.add(Zone.bottom, 2, 0, 'guide'), same(two));
    expect(two.move(_top(1), _bottom(0, 2)).$1, same(two));
  });

  test('adding to an emptied zone fills its row', () {
    var layout = base;
    for (var i = 0; i < 5; i++) {
      layout = layout.remove(_bottom(0));
    }
    expect(layout.bottom, [<String>[]]);
    expect(layout.add(Zone.bottom, 1, 0, 'guide').bottom, [
      ['guide'],
    ]);
    final (moved, landed) = layout.move(_top(1), _bottom(0, 1));
    expect(moved.bottom, [
      ['touchpad'],
    ]);
    expect(landed, _bottom(0));
  });

  test('dropping on a full row trades places', () {
    final full = base.add(Zone.bottom, 0, 0, 'guide');
    final (traded, landed) = full.move(_top(1), _bottom(2));
    expect(traded.top[0], ['power', 'picture', 'keyboard', 'play_pause']);
    expect(traded.bottom[0], ['guide', 'screen_off', 'touchpad', 'numpad', 'colors', 'sound']);
    expect(landed, _bottom(2));
    expect(full.move(_place(0), _bottom(6)).$1.dial[0], 'sound');
    expect(full.move(_place(0), _bottom(6)).$1.bottom[0].last, 'home');
  });

  test('moving in a row makes room and says where it landed', () {
    final (right, at) = base.move(_bottom(0), _bottom(2));
    expect(right.bottom[0], ['picture', 'numpad', 'screen_off', 'colors', 'sound']);
    expect(at, _bottom(2));
    expect(base.move(_bottom(4), _bottom(0)).$1.bottom[0], ['sound', 'screen_off', 'picture', 'numpad', 'colors']);
    expect(base.move(_bottom(0), _bottom(9)).$2, _bottom(4));
  });

  test('moving between rows makes room and an emptied row goes', () {
    final (moved, _) = base.move(_top(2), _bottom(1));
    expect(moved.top[0], ['power', 'touchpad', 'play_pause']);
    expect(moved.bottom[0], ['screen_off', 'keyboard', 'picture', 'numpad', 'colors', 'sound']);
    final two = base.add(Zone.bottom, 1, 0, 'guide');
    final (one, landed) = two.move(_bottom(0, 1), _bottom(0));
    expect(one.bottom.length, 1);
    expect(landed, _bottom(0));
    expect(two.remove(_bottom(0, 1)).bottom.length, 1);
    // The row above empties and goes, so the landing row has moved up
    final alone = ButtonLayout(top: [['power'], ['keyboard']], dial: base.dial, bottom: base.bottom);
    final (joined, there) = alone.move(_top(0), _top(1, 1));
    expect(joined.top, [
      ['keyboard', 'power'],
    ]);
    expect(there, _top(1));
  });

  test('a dial place empties and fills', () {
    final emptied = base.remove(_place(1));
    expect(emptied.dial, ['home', '', 'input', 'back', 'media', 'menu']);
    expect(emptied.at(_place(1)), isNull);
    expect(emptied.add(Zone.dial, 0, 1, 'guide').dial[1], 'guide');
    expect(base.add(Zone.dial, 0, 1, 'guide'), same(base));
  });

  test('a button from a row changes places with the one in the dial', () {
    final (moved, landed) = base.move(_top(2), _place(0));
    expect(moved.dial[0], 'keyboard');
    expect(moved.top[0], ['power', 'touchpad', 'home', 'play_pause']);
    expect(landed, _place(0));
    final filled = base.remove(_place(2)).move(_top(2), _place(2)).$1;
    expect(filled.dial[2], 'keyboard');
    expect(filled.top[0], ['power', 'touchpad', 'play_pause']);
  });

  test('a button leaving the dial leaves its place empty', () {
    final (moved, _) = base.move(_place(0), _bottom(5));
    expect(moved.dial[0], '');
    expect(moved.bottom[0].last, 'home');
  });

  test('keys follow their buttons', () {
    final keyboard = base.topRows[0][2].key;
    var layout = base.move(_top(2), _bottom(0)).$1;
    expect(layout.positionOf(keyboard), _bottom(0));
    layout = layout.swap(_bottom(0), _place(3));
    expect(layout.positionOf(keyboard), _place(3));
  });

  test('what changes nothing returns the same layout', () {
    expect(base.move(_top(1), _top(1)).$1, same(base));
    expect(base.move(_place(1), _place(1)).$1, same(base));
    expect(base.move(_top(9), _top(0)).$1, same(base));
    expect(base.move(_top(0), _place(7)).$1, same(base));
    expect(base.swap(_top(1), _top(1)), same(base));
    expect(base.remove(_top(7)), same(base));
    expect(base.reset(), same(base));
    final alone = ButtonLayout(top: [['power']], dial: base.dial, bottom: base.bottom);
    expect(alone.move(_top(0), _top(0, 1)).$1, same(alone));
  });

  test('swap and reset', () {
    final swapped = base.swap(_top(0), _place(3));
    expect(swapped.top[0][0], 'back');
    expect(swapped.dial[3], 'power');
    expect(swapped.reset(), base);
  });
}
