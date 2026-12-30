import 'package:flutter/foundation.dart' show immutable, listEquals, mapEquals;

import 'button_actions.dart';

/// The three places buttons live: rows above the dial, the six places round it,
/// rows below.
enum Zone { top, dial, bottom }

/// One button's place. In [Zone.dial] the row is 0 and the index is one of the
/// six places.
@immutable
class ButtonPos {
  const ButtonPos(this.zone, this.row, this.index);

  const ButtonPos.top(int index, [int row = 0]) : this(Zone.top, row, index);
  const ButtonPos.dial(int index) : this(Zone.dial, 0, index);
  const ButtonPos.bottom(int index, [int row = 0]) : this(Zone.bottom, row, index);

  final Zone zone;
  final int row;
  final int index;

  @override
  bool operator ==(Object other) =>
      other is ButtonPos && other.zone == zone && other.row == row && other.index == index;

  @override
  int get hashCode => Object.hash(zone, row, index);

  @override
  String toString() => '${zone.name}[$row][$index]';
}

/// A button where it sits. [key] follows it through every change, so a view of it
/// can too, also with the same action there twice. It is never saved.
class LayoutButton {
  LayoutButton(this.id) : key = _keys++;

  static int _keys = 0;

  /// An action id (see [ButtonActions]); "" is an empty dial place.
  final String id;
  final int key;
}

/// What is on the full remote. Every operation returns a new layout, or this one
/// where nothing changes, including where it is not allowed: a row holds
/// [maxPerRow], a zone [maxRows] rows and at least one, and Power can move and be
/// there twice but never be gone.
///
/// The dial is read left to right, above the circle and then below it. [names]
/// holds the titles of apps and inputs, so they can be drawn without asking the
/// TV.
class ButtonLayout {
  ButtonLayout({
    required List<List<String>> top,
    required List<String> dial,
    required List<List<String>> bottom,
    Map<String, String> names = const {},
  }) : this._(_buttonRows(top), [for (final id in dial) LayoutButton(id)], _buttonRows(bottom), names);

  ButtonLayout._(this.topRows, this.dialPlaces, this.bottomRows, this.names);

  static const maxPerRow = 6;

  /// A layout from a newer version may hold more, and keeps them.
  static const maxRows = 2;
  static const dialSize = 6;

  static const defaultTop = ['power', 'touchpad', 'keyboard', 'play_pause'];
  static const defaultDial = ['home', 'mute', 'input', 'back', 'media', 'menu'];
  static const defaultBottom = ['screen_off', 'picture', 'numpad', 'colors', 'sound'];

  /// The full remote as it has always been.
  static ButtonLayout get defaults =>
      ButtonLayout(top: const [defaultTop], dial: defaultDial, bottom: const [defaultBottom]);

  final List<List<LayoutButton>> topRows;
  final List<LayoutButton> dialPlaces;
  final List<List<LayoutButton>> bottomRows;
  final Map<String, String> names;

  List<List<String>> get top => _ids(topRows);
  List<String> get dial => [for (final b in dialPlaces) b.id];
  List<List<String>> get bottom => _ids(bottomRows);

  /// Every action on the remote, in reading order.
  List<String> get ids => [for (final (_, b) in buttons) if (b.id.isNotEmpty) b.id];

  /// Every button and empty dial place with where it is.
  Iterable<(ButtonPos, LayoutButton)> get buttons sync* {
    for (var r = 0; r < topRows.length; r++) {
      for (var i = 0; i < topRows[r].length; i++) {
        yield (ButtonPos(Zone.top, r, i), topRows[r][i]);
      }
    }
    for (var i = 0; i < dialPlaces.length; i++) {
      yield (ButtonPos(Zone.dial, 0, i), dialPlaces[i]);
    }
    for (var r = 0; r < bottomRows.length; r++) {
      for (var i = 0; i < bottomRows[r].length; i++) {
        yield (ButtonPos(Zone.bottom, r, i), bottomRows[r][i]);
      }
    }
  }

  String? at(ButtonPos pos) => _buttonAt(pos)?.id;

  ButtonPos? positionOf(int key) => buttons.where((b) => b.$2.key == key).firstOrNull?.$1;

  /// Puts [id] where the button at [pos] is, or into the empty dial place there.
  ButtonLayout replace(ButtonPos pos, String id, [String? name]) {
    final empty = pos.zone == Zone.dial && pos.row == 0 && pos.index >= 0 && pos.index < dialPlaces.length &&
        dialPlaces[pos.index].id.isEmpty;
    if (id.isEmpty || (_buttonAt(pos) == null && !empty)) return this;
    if (at(pos) == id) return _named(id, name);
    return _set(pos, LayoutButton(id))._named(id, name)._keepingPower(this);
  }

  /// A new button before [index] in a row, where [row] one past the last starts a
  /// new row. In the dial it only goes into an empty place.
  ButtonLayout add(Zone zone, int row, int index, String id, [String? name]) {
    if (id.isEmpty) return this;
    if (zone == Zone.dial) {
      final empty = row == 0 && index >= 0 && index < dialPlaces.length && dialPlaces[index].id.isEmpty;
      return empty ? _set(ButtonPos(zone, 0, index), LayoutButton(id))._named(id, name) : this;
    }
    return _insert(zone, row, index, LayoutButton(id))?._named(id, name) ?? this;
  }

  ButtonLayout remove(ButtonPos pos) {
    if (_buttonAt(pos) == null) return this;
    final removed = pos.zone == Zone.dial
        ? _set(pos, LayoutButton(''))
        : _delete(pos)._dropIfEmpty(pos.zone, pos.row);
    return removed._keepingPower(this);
  }

  /// Takes the button at [from] to [to], and says where it landed. In a row the
  /// others make room. A dial place and a full row cannot, so the button there
  /// changes places with it.
  (ButtonLayout, ButtonPos) move(ButtonPos from, ButtonPos to) {
    final button = _buttonAt(from);
    if (button == null) return (this, from);
    final moved = _moved(button, from, to);
    return (moved, identical(moved, this) ? from : moved.positionOf(button.key)!);
  }

  /// [move] as it looks while the button is still in the air: the row it left
  /// stays, even with nothing in it.
  ButtonLayout preview(ButtonPos from, ButtonPos to) {
    final button = _buttonAt(from);
    return button == null ? this : _moved(button, from, to, keepRows: true);
  }

  /// This layout made of [other]'s buttons where the ids match, preferably the
  /// one in the same place, so whatever follows a button follows it here too.
  ButtonLayout keeping(ButtonLayout other) {
    final free = {for (final (pos, b) in other.buttons) pos: b};
    final taken = <ButtonPos, LayoutButton>{};
    for (final (pos, b) in buttons) {
      if (free[pos]?.id == b.id) taken[pos] = free.remove(pos)!;
    }
    LayoutButton pick(ButtonPos pos, LayoutButton b) {
      final same = taken[pos];
      if (same != null) return same;
      final match = free.entries.where((e) => e.value.id == b.id).firstOrNull;
      return match == null ? b : free.remove(match.key)!;
    }

    List<List<LayoutButton>> rows(Zone zone, List<List<LayoutButton>> mine) => [
      for (final (r, row) in mine.indexed) [for (final (i, b) in row.indexed) pick(ButtonPos(zone, r, i), b)],
    ];
    return ButtonLayout._(
      rows(Zone.top, topRows),
      [for (final (i, b) in dialPlaces.indexed) pick(ButtonPos.dial(i), b)],
      rows(Zone.bottom, bottomRows),
      {...other.names, ...names},
    );
  }

  ButtonLayout _moved(LayoutButton button, ButtonPos from, ButtonPos to, {bool keepRows = false}) {
    ButtonLayout tidy(ButtonLayout layout) => keepRows ? layout : layout._dropIfEmpty(from.zone, from.row);
    if (to.zone == Zone.dial) {
      if (to.row != 0 || to.index < 0 || to.index >= dialPlaces.length) return this;
      if (_buttonAt(to) != null) return swap(from, to);
      final gone = from.zone == Zone.dial ? _set(from, LayoutButton('')) : tidy(_delete(from));
      return gone._set(to, button);
    }
    final sameRow = from.zone == to.zone && from.row == to.row;
    final rows = _rows(to.zone);
    final target = to.row >= 0 && to.row < rows.length ? rows[to.row] : null;
    if (!sameRow && target != null && target.length >= maxPerRow) {
      return swap(from, ButtonPos(to.zone, to.row, to.index.clamp(0, target.length - 1)));
    }
    if (from.zone == Zone.dial) {
      return _set(from, LayoutButton(''))._insert(to.zone, to.row, to.index, button) ?? this;
    }
    var moved = _delete(from)._insert(to.zone, to.row, to.index, button);
    if (moved == null) return this;
    if (!sameRow) moved = tidy(moved);
    // Back where it was, or alone in a row that only got another number
    return moved._sameButtons(this) ? this : moved;
  }

  ButtonLayout swap(ButtonPos a, ButtonPos b) {
    final first = _buttonAt(a);
    final second = _buttonAt(b);
    if (first == null || second == null || a == b) return this;
    return _set(a, second)._set(b, first);
  }

  ButtonLayout reset() => this == defaults ? this : defaults;

  /// The same actions in the same places, whatever they are called.
  bool sameIds(ButtonLayout other) =>
      _sameRows(top, other.top) && listEquals(dial, other.dial) && _sameRows(bottom, other.bottom);

  @override
  bool operator ==(Object other) => other is ButtonLayout && sameIds(other) && mapEquals(names, other.names);

  @override
  int get hashCode => Object.hashAll([...ids, ...names.keys]);

  bool _sameButtons(ButtonLayout other) {
    final mine = [for (final (pos, b) in buttons) (pos, b.key)];
    final theirs = [for (final (pos, b) in other.buttons) (pos, b.key)];
    return listEquals(mine, theirs);
  }

  static bool _sameRows(List<List<String>> a, List<List<String>> b) =>
      a.length == b.length && [for (var i = 0; i < a.length; i++) listEquals(a[i], b[i])].every((same) => same);

  static List<List<LayoutButton>> _buttonRows(List<List<String>> rows) => [
    for (final row in rows) [for (final id in row) LayoutButton(id)],
  ];

  static List<List<String>> _ids(List<List<LayoutButton>> rows) => [
    for (final row in rows) [for (final b in row) b.id],
  ];

  List<List<LayoutButton>> _rows(Zone zone) => zone == Zone.top ? topRows : bottomRows;

  LayoutButton? _buttonAt(ButtonPos pos) {
    if (pos.row < 0 || pos.index < 0) return null;
    if (pos.zone == Zone.dial) {
      if (pos.row != 0 || pos.index >= dialPlaces.length) return null;
      final place = dialPlaces[pos.index];
      return place.id.isEmpty ? null : place;
    }
    final rows = _rows(pos.zone);
    if (pos.row >= rows.length || pos.index >= rows[pos.row].length) return null;
    return rows[pos.row][pos.index];
  }

  ButtonLayout _withRows(Zone zone, List<List<LayoutButton>> rows) => zone == Zone.top
      ? ButtonLayout._(rows, dialPlaces, bottomRows, names)
      : ButtonLayout._(topRows, dialPlaces, rows, names);

  ButtonLayout _set(ButtonPos pos, LayoutButton button) {
    if (pos.zone == Zone.dial) {
      return ButtonLayout._(topRows, [...dialPlaces]..[pos.index] = button, bottomRows, names);
    }
    final rows = [..._rows(pos.zone)];
    rows[pos.row] = [...rows[pos.row]]..[pos.index] = button;
    return _withRows(pos.zone, rows);
  }

  ButtonLayout _delete(ButtonPos pos) {
    final rows = [..._rows(pos.zone)];
    rows[pos.row] = [...rows[pos.row]]..removeAt(pos.index);
    return _withRows(pos.zone, rows);
  }

  ButtonLayout? _insert(Zone zone, int row, int index, LayoutButton button) {
    final rows = [..._rows(zone)];
    // An emptied zone still has its row, which fills before another one starts
    if (row == 1 && rows.length == 1 && rows[0].isEmpty) row = 0;
    if (row < 0 || row > rows.length || (row == rows.length && rows.length >= maxRows)) return null;
    final target = row == rows.length ? <LayoutButton>[] : [...rows[row]];
    if (target.length >= maxPerRow) return null;
    target.insert(index.clamp(0, target.length), button);
    if (row == rows.length) {
      rows.add(target);
    } else {
      rows[row] = target;
    }
    return _withRows(zone, rows);
  }

  ButtonLayout _dropIfEmpty(Zone zone, int row) {
    final rows = _rows(zone);
    return rows.length > 1 && rows[row].isEmpty ? _withRows(zone, [...rows]..removeAt(row)) : this;
  }

  ButtonLayout _named(String id, String? name) => name == null || names[id] == name
      ? this
      : ButtonLayout._(topRows, dialPlaces, bottomRows, {...names, id: name});

  ButtonLayout _keepingPower(ButtonLayout before) => ids.contains(ButtonActions.power) ? this : before;
}
