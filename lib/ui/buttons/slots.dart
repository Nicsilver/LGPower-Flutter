/// Where the full remote's buttons rest, worked out without any widgets. It
/// repeats what [MainScreen]'s column and rows do, so the editor can draw over
/// the remote and move buttons to exactly where the remote will put them;
/// `test/widget/button_editor_test.dart` holds the two together.
library;

import 'dart:math' as math;
import 'dart:ui' show Offset, Size;

import 'package:flutter/foundation.dart' show immutable, listEquals;

import '../../core/button_layout.dart';
import '../layouts/layout_math.dart';

/// A top, bottom and dial button as the default remote has them.
const topButton = 68.0;
const bottomButton = 56.0;
const dialButton = 52.0;
const rowGap = 10.0;
const nameSize = 11.0;
const _nameSizes = [11.0, 10.0, 9.0];

/// What the scroll content keeps above the title and below the last row.
const contentTop = 16.0;
const contentBottom = 48.0;

/// The room a name takes at [sp] when it may be [maxWidth] wide.
typedef NameMeasure = Size Function(String text, double sp, double maxWidth, int? maxLines);

/// What a button is called under itself: [text] in full, [short] where that does
/// not fit.
typedef ButtonName = ({String text, String short});

/// A name as it is drawn. A blank [text] keeps its line, so the row stays level.
@immutable
class NameText {
  const NameText(this.text, [this.sp = nameSize, this.oneLine = false]);

  static const blank = NameText(' ');

  final String text;
  final double sp;
  final bool oneLine;

  @override
  bool operator ==(Object other) =>
      other is NameText && other.text == text && other.sp == sp && other.oneLine == oneLine;

  @override
  int get hashCode => Object.hash(text, sp, oneLine);

  @override
  String toString() => '"$text" $sp';
}

/// No name is ever cut off: a row's names shrink together, then the ones that
/// still do not fit use their short form, and if even that is too long the whole
/// row goes without. A null name is a button that carries none.
List<NameText> fitNames(List<ButtonName?> names, double width, NameMeasure measure) {
  bool fits(String text, double sp) => measure(text, sp, double.infinity, 1).width <= width;
  NameText named(String? text, double sp) =>
      text == null || text.isEmpty ? NameText(' ', sp, true) : NameText(text, sp, true);

  for (final sp in _nameSizes) {
    if (names.every((n) => n == null || fits(n.text, sp))) return [for (final n in names) named(n?.text, sp)];
  }
  final smallest = _nameSizes.last;
  final mixed = [
    for (final n in names) n == null ? null : (fits(n.text, smallest) ? n.text : n.short),
  ];
  if (mixed.every((t) => t == null || fits(t, smallest))) return [for (final t in mixed) named(t, smallest)];
  return [for (final _ in names) const NameText(' ', nameSize, true)];
}

/// What the remote is made of apart from the button layout.
@immutable
class BoardSpec {
  const BoardSpec({
    required this.width,
    required this.height,
    required this.margin,
    required this.powerGap,
    required this.dpad,
    required this.pillWidth,
    required this.pillGap,
    required this.pillMirror,
    required this.dialTopGap,
    required this.dialBottomGap,
    required this.titleHeight,
    required this.shortcutsHeight,
    required this.pillLabelHeight,
  });

  /// The room the remote scrolls in.
  final double width;
  final double height;
  final double margin;
  final double powerGap;
  final double dpad;
  final double pillWidth;
  final double pillGap;
  final double pillMirror;
  final double dialTopGap;
  final double dialBottomGap;
  final double titleHeight;
  final double shortcutsHeight;
  final double pillLabelHeight;

  @override
  bool operator ==(Object other) =>
      other is BoardSpec &&
      listEquals(_values, other._values);

  @override
  int get hashCode => Object.hashAll(_values);

  List<double> get _values => [
    width, height, margin, powerGap, dpad, pillWidth, pillGap, pillMirror, //
    dialTopGap, dialBottomGap, titleHeight, shortcutsHeight, pillLabelHeight,
  ];
}

/// One button's resting place, or an empty dial place's, in the scroll content.
class Spot {
  const Spot(this.pos, this.button, this.center, this.disc, this.name, this.nameGap, this.nameBox);

  final ButtonPos pos;
  final LayoutButton button;

  /// The middle of the disc.
  final Offset center;
  final double disc;

  /// Null where the row gave up its names for the height.
  final NameText? name;
  final double nameGap;

  /// The room the name takes, centred under the disc.
  final Size nameBox;

  double get nameTop => center.dy + disc / 2 + nameGap;
}

/// One row above or below the dial, also an empty one.
class RowBox {
  const RowBox(this.zone, this.row, this.top, this.height, this.disc, this.left, this.right, this.count);

  final Zone zone;
  final int row;
  final double top;
  final double height;
  final double disc;

  /// The outer discs' edges; both the middle of the screen in an empty row.
  final double left;
  final double right;
  final int count;

  double get centerY => top + disc / 2;
}

class Board {
  const Board({
    required this.spots,
    required this.rows,
    required this.shortcutsTop,
    required this.shortcutsHeight,
    required this.dialTop,
    required this.dialCenter,
    required this.footerTop,
    required this.bare,
    required this.height,
  });

  final List<Spot> spots;
  final List<RowBox> rows;
  final double shortcutsTop;
  final double shortcutsHeight;
  final double dialTop;

  /// The middle of the d-pad.
  final Offset dialCenter;

  /// Where the content's own bottom padding starts, which is where the editor's
  /// footer lies.
  final double footerTop;

  /// Rows that had to give up their names to fit.
  final Set<Zone> bare;

  /// The viewport this was worked out for.
  final double height;

  double get contentHeight => footerTop + contentBottom;

  Spot? of(int key) => spots.where((s) => s.button.key == key && s.button.id.isNotEmpty).firstOrNull;
  Spot? at(ButtonPos pos) => spots.where((s) => s.pos == pos).firstOrNull;
  RowBox? row(Zone zone, int row) => rows.where((r) => r.zone == zone && r.row == row).firstOrNull;
}

/// Every button's resting place for [layout]. [name] gives what goes under a
/// button, or null for one that carries none. With [moreRows] each area shows a
/// second row, and with [editing] an empty row keeps a button's height.
Board slots(
  ButtonLayout layout,
  BoardSpec spec,
  ButtonName? Function(String id) name,
  NameMeasure measure, {
  bool moreRows = false,
  bool editing = false,
}) {
  final named = _build(layout, spec, name, measure, moreRows, editing, const {});
  // Names give way only where a second row does not fit otherwise, and the
  // editor's empty rows do not count: the remote it goes back to has none
  final tall = {
    if (layout.topRows.length > 1) Zone.top,
    if (layout.bottomRows.length > 1) Zone.bottom,
  };
  if (tall.isEmpty) return named;
  final real = moreRows || editing ? _build(layout, spec, name, measure, false, false, const {}) : named;
  return real.contentHeight > spec.height + 0.5
      ? _build(layout, spec, name, measure, moreRows, editing, tall)
      : named;
}

class _Cell {
  _Cell(this.pos, this.button, this.width, this.disc, this.name, this.nameGap, this.nameBox);

  final ButtonPos pos;
  final LayoutButton button;
  final double width;
  final double disc;
  final NameText? name;
  final double nameGap;
  final Size nameBox;

  double get height => disc + (name == null ? 0 : nameGap + nameBox.height);
}

class _Line {
  _Line(this.cells, this.lefts, this.disc, this.height, {this.centred = false});

  final List<_Cell> cells;
  final List<double> lefts;
  final double disc;
  final double height;
  final bool centred;
}

double _tallest(List<_Cell> cells) => cells.fold(0, (h, c) => math.max(h, c.height));

Board _build(
  ButtonLayout layout,
  BoardSpec spec,
  ButtonName? Function(String id) name,
  NameMeasure measure,
  bool moreRows,
  bool editing,
  Set<Zone> bare,
) {
  final width = spec.width;
  final margin = spec.margin;
  final lineHeight = measure(' ', nameSize, double.infinity, 1).height;

  _Cell cell(Zone zone, ButtonPos pos, LayoutButton button, double cellWidth, double disc, NameText text, double gap,
      {double? wrap}) {
    if (bare.contains(zone)) return _Cell(pos, button, cellWidth, disc, null, gap, Size.zero);
    final box = measure(text.text, text.sp, wrap ?? cellWidth, text.oneLine ? 1 : null);
    return _Cell(pos, button, cellWidth, disc, text, gap, box);
  }

  NameText plain(String id) {
    final found = name(id);
    return found == null || found.text.isEmpty ? NameText.blank : NameText(found.text);
  }

  double emptyHeight(double disc) => editing ? disc + 5 + lineHeight : 0;

  _Line topLine(int r, List<LayoutButton> row) {
    final ids = [for (final b in row) b.id];
    final usual = ButtonLayout.defaultTop.length;
    final n = row.length;
    if (listEquals(ids, ButtonLayout.defaultTop)) {
      final gap = spec.powerGap;
      final available = width - 2 * margin;
      final share = math.max(0.0, (available - gap * (n - 1)) / n);
      final cells = [
        for (final (i, b) in row.indexed)
          () {
            final text = plain(b.id);
            final disc = math.min(topButton, share);
            final box = measure(text.text, text.sp, share, null);
            return cell(Zone.top, ButtonPos.top(i, r), b, math.max(disc, box.width), disc, text, 5, wrap: share);
          }(),
      ];
      var x = margin + (available - cells.fold(0.0, (w, c) => w + c.width) - gap * (n - 1)) / 2;
      final lefts = <double>[];
      for (final c in cells) {
        lefts.add(x);
        x += c.width + gap;
      }
      return _Line(cells, lefts, math.min(topButton, share), _tallest(cells));
    }
    final fit = rowFit(n, usual, width, margin, topButton) ?? (button: topButton, gap: spec.powerGap, side: margin);
    final each = fit.button + fit.gap;
    final pad = fit.side - fit.gap / 2;
    final names = fitNames([for (final b in row) name(b.id)], each, measure);
    final cells = [
      for (final (i, b) in row.indexed)
        cell(Zone.top, ButtonPos.top(i, r), b, each, math.min(fit.button, each), names[i], 5),
    ];
    final from = pad + (width - 2 * pad - n * each) / 2;
    return _Line(cells, [for (var i = 0; i < n; i++) from + i * each], fit.button,
        n == 0 ? emptyHeight(fit.button) : _tallest(cells));
  }

  _Line bottomLine(int r, List<LayoutButton> row) {
    final ids = [for (final b in row) b.id];
    final usual = ButtonLayout.defaultBottom.length;
    final n = row.length;
    final fit = rowFit(n, usual, width, margin, bottomButton);
    final side = fit?.side ?? margin;
    final available = width - 2 * side;
    final spare = n < usual ? usual - n : 0;
    final each = spare > 0 ? available * 2 / (usual * 2) : available / math.max(1, n);
    final from = side + (spare > 0 ? available * spare / (usual * 2) : 0);
    final asEver = listEquals(ids, ButtonLayout.defaultBottom);
    final disc = math.min(fit?.button ?? bottomButton, each);
    final names = asEver
        ? [for (final b in row) plain(b.id)]
        : fitNames([for (final b in row) name(b.id)], each, measure);
    final cells = [
      for (final (i, b) in row.indexed) cell(Zone.bottom, ButtonPos.bottom(i, r), b, each, disc, names[i], 5),
    ];
    return _Line(cells, [for (var i = 0; i < n; i++) from + i * each], disc,
        n == 0 ? emptyHeight(disc) : _tallest(cells), centred: asEver);
  }

  List<_Line> lines(Zone zone, List<List<LayoutButton>> rows) {
    final line = zone == Zone.top ? topLine : bottomLine;
    return [
      for (final (r, row) in rows.indexed) line(r, row),
      if (moreRows && rows.length == 1) line(1, const []),
    ];
  }

  final top = lines(Zone.top, layout.topRows);
  final bottom = lines(Zone.bottom, layout.bottomRows);

  final places = [
    for (var i = 0; i < ButtonLayout.dialSize; i++)
      () {
        final b = layout.dialPlaces[i];
        final pos = ButtonPos.dial(i);
        if (b.id.isEmpty) {
          return _Cell(pos, b, dialButton, dialButton, NameText.blank, 4, measure(' ', nameSize, dialButton, 1));
        }
        // A button somebody put here keeps inside its own width, or it would
        // move its neighbours
        if (b.id != ButtonLayout.defaultDial[i]) {
          final text = fitNames([name(b.id)], dialButton + spec.dialTopGap, measure).first;
          return _Cell(pos, b, dialButton, dialButton, text, 4,
              measure(text.text, text.sp, dialButton + spec.dialTopGap, 1));
        }
        final text = plain(b.id);
        final box = measure(text.text, text.sp, i == 4 ? spec.dialBottomGap : double.infinity, null);
        return _Cell(pos, b, math.max(dialButton, box.width), dialButton, text, 4, box);
      }(),
  ];
  final above = places.sublist(0, 3);
  final below = places.sublist(3);
  final aboveHeight = _tallest(above);
  final belowHeight = _tallest(below);
  final ringHeight = math.max(spec.dpad, spec.pillLabelHeight + 6 + spec.dpad);
  final dialHeight = aboveHeight + ringHeight + belowHeight;

  double heightOf(List<_Line> lines) => lines.fold(0.0, (h, l) => h + l.height) + rowGap * (lines.length - 1);

  // Four equal spacers share whatever the screen has left over
  final rigid = spec.titleHeight + spec.shortcutsHeight + heightOf(top) + dialHeight + heightOf(bottom);
  final spacer = math.max(0.0, spec.height - contentTop - contentBottom - rigid) / 4;

  final spots = <Spot>[];
  final rows = <RowBox>[];

  void place(_Cell c, double left, double y) {
    final center = Offset(left + c.width / 2, y + c.disc / 2);
    spots.add(Spot(c.pos, c.button, center, c.disc, c.name, c.nameGap, c.nameBox));
  }

  double stack(Zone zone, List<_Line> lines, double from) {
    var y = from;
    for (final (r, line) in lines.indexed) {
      if (r > 0) y += rowGap;
      for (final (i, c) in line.cells.indexed) {
        place(c, line.lefts[i], line.centred ? y + (line.height - c.height) / 2 : y);
      }
      final n = line.cells.length;
      rows.add(RowBox(
        zone,
        r,
        y,
        line.height,
        line.disc,
        n == 0 ? width / 2 : line.lefts.first + line.cells.first.width / 2 - line.disc / 2,
        n == 0 ? width / 2 : line.lefts.last + line.cells.last.width / 2 + line.disc / 2,
        n,
      ));
      y += line.height;
    }
    return y;
  }

  final shortcutsTop = contentTop + spec.titleHeight + spacer;
  var y = stack(Zone.top, top, shortcutsTop + spec.shortcutsHeight + spacer) + spacer;

  final dialTop = y;
  final inner = width - 2 * margin;
  // A row too wide for the screen starts at the margin and runs over on the right
  double dialLeft(double taken) => margin + math.max(0.0, inner - 2 * spec.pillMirror - taken) / 2 + spec.pillMirror;
  var x = dialLeft(above.fold(0.0, (w, c) => w + c.width) + 2 * spec.dialTopGap);
  for (final c in above) {
    // The rows above and below the circle are drawn 8 closer to it than they are
    // laid out
    place(c, x, dialTop + (aboveHeight - c.height) / 2 + 8);
    x += c.width + spec.dialTopGap;
  }
  final belowTop = dialTop + aboveHeight + ringHeight;
  final middle = spec.dialBottomGap;
  x = dialLeft(below[0].width + middle + below[2].width);
  place(below[0], x, belowTop + (belowHeight - below[0].height) / 2 - 8);
  x += below[0].width;
  place(below[1], x + (middle - below[1].width) / 2, belowTop + (belowHeight - below[1].height) / 2 - 8);
  x += middle;
  place(below[2], x, belowTop + (belowHeight - below[2].height) / 2 - 8);

  y = stack(Zone.bottom, bottom, dialTop + dialHeight + spacer);

  return Board(
    spots: spots,
    rows: rows,
    shortcutsTop: shortcutsTop,
    shortcutsHeight: spec.shortcutsHeight,
    dialTop: dialTop,
    dialCenter: Offset(width / 2, dialTop + aboveHeight + spec.pillLabelHeight + 6 + spec.dpad / 2),
    footerTop: y,
    bare: bare,
    height: spec.height,
  );
}
