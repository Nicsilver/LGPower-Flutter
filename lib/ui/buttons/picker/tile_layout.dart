/// What a tile of the "Add a button" page is, how big it comes out and how a
/// group of them shares a width. Worked out before building, so a large font
/// size or a narrow phone gets fewer columns and never cut words.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/picker_catalog.dart';

/// The check's diameter.
const checkSize = 17.0;

enum TileArrange {
  /// Icon over the words.
  stack,

  /// Icon before the words.
  row,

  /// The words or the icon alone.
  center,
}

/// Where the check sits: inside the corner, over it, or at the end of a row.
enum CheckPlace { inset, edge, end }

@immutable
class TilePicture {
  const TilePicture({this.icon, this.tinted = true, this.glyph, this.glyphSize = 18, this.badge});

  /// `assets/icons/<icon>.svg`.
  final String? icon;
  final bool tinted;

  /// A few characters where the icon goes: "123", or an app's first letter.
  final String? glyph;
  final double glyphSize;

  /// A square behind [glyph], or a dot when there is none.
  final Color? badge;
}

@immutable
class TileSpec {
  const TileSpec({
    required this.entry,
    required this.title,
    required this.titleColor,
    this.titleSpan,
    this.sub,
    this.subSpan,
    this.arrange = TileArrange.center,
    this.check = CheckPlace.inset,
    this.titleSize = 14,
    this.titleWeight = FontWeight.w400,
    this.subSize = 12,
    this.fill,
    this.radius = 14,
    this.picture,
    this.iconSize = 0,
    this.iconBox = 0,
    this.gap = 4,
    this.start = 6,
    this.end = 6,
    this.minHeight = 52,
    this.pressScale = 0.96,
    this.shrinkTo = 1,
  });

  final PickerEntry entry;
  final String title;
  final Color titleColor;

  /// [title] with the typed letters marked.
  final InlineSpan? titleSpan;
  final String? sub;
  final InlineSpan? subSpan;
  final TileArrange arrange;
  final CheckPlace check;
  final double titleSize;
  final FontWeight titleWeight;
  final double subSize;
  final Color? fill;

  /// Null for a round key.
  final double? radius;
  final TilePicture? picture;
  final double iconSize;

  /// The width the icon is centred in, when rows have to line up.
  final double iconBox;
  final double gap;
  final double start;
  final double end;
  final double minHeight;
  final double pressScale;

  /// How small the words may get, as a share of their size, to keep a place in
  /// more columns: the number pad never loses one, and one long app name should
  /// not put 80 tiles in a single file.
  final double shrinkTo;

  double startPad(bool compact) => compact ? math.min(start, 9) : start;
  double endPad(bool compact) => compact ? math.min(end, 6) : end;
  double space(bool compact) => compact ? math.min(gap, 7) : gap;
  double get iconWidth => iconBox > 0 ? iconBox : iconSize;

  double beside(bool compact) =>
      startPad(compact) +
      endPad(compact) +
      (arrange == TileArrange.row && iconWidth > 0 ? iconWidth + space(compact) : 0) +
      (check == CheckPlace.end ? checkSize + 8 : 0);
}

/// Measures tile text exactly as the tiles then draw it.
class TileText {
  TileText(this.base, this.scaler, {this.boldText = false});

  factory TileText.of(BuildContext context) => TileText(
    // What a Material gives its text, also for a caller above the page's own
    Theme.of(context).textTheme.bodyMedium!,
    MediaQuery.textScalerOf(context),
    boldText: MediaQuery.boldTextOf(context),
  );

  final TextStyle base;
  final TextScaler scaler;
  final bool boldText;

  // Shared by every build: shaping a page's worth of words takes several frames
  static final _measured = <(String, double, FontWeight, String?, TextScaler, double?), double>{};

  double _remember(String text, double size, FontWeight weight, double? maxWidth, double Function() measure) {
    if (_measured.length > 6000) _measured.clear();
    final drawn = boldText ? FontWeight.bold : weight;
    return _measured.putIfAbsent((text, size, drawn, base.fontFamily, scaler, maxWidth), measure);
  }

  TextStyle style(double size, [FontWeight weight = FontWeight.w400, Color? color]) => base.copyWith(
    fontSize: size,
    fontWeight: boldText ? FontWeight.bold : weight,
    color: color,
    height: 1.2,
    letterSpacing: 0,
  );

  TextPainter _painter(String text, double size, FontWeight weight, {int? maxLines}) => TextPainter(
    text: TextSpan(text: text, style: style(size, weight)),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
    maxLines: maxLines,
    ellipsis: maxLines == null ? null : '…',
  );

  /// The width of [text] on one line.
  double width(String text, double size, [FontWeight weight = FontWeight.w400]) =>
      _remember(text, size, weight, null, () {
        final painter = _painter(text, size, weight)..layout();
        final width = painter.maxIntrinsicWidth.ceilToDouble();
        painter.dispose();
        return width;
      });

  double longestWord(String text, double size, [FontWeight weight = FontWeight.w400]) =>
      text.split(' ').fold(0.0, (w, word) => math.max(w, width(word, size, weight)));

  double height(String text, double size, FontWeight weight, double maxWidth) =>
      _remember(text, size, weight, maxWidth, () {
        final painter = _painter(text, size, weight, maxLines: 3)..layout(maxWidth: math.max(1, maxWidth));
        final height = painter.height;
        painter.dispose();
        return height;
      });

  FontWeight _titleWeight(TileSpec t) => t.titleSpan == null ? t.titleWeight : FontWeight.bold;

  /// Room for the content with every text on one line.
  double want(TileSpec t, bool compact) {
    final text = math.max(
      width(t.title, t.titleSize, _titleWeight(t)),
      t.sub == null ? 0.0 : width(t.sub!, t.subSize),
    );
    return math.max(text + t.beside(compact), t.iconWidth + t.startPad(compact) + t.endPad(compact));
  }

  /// Room for it with its words wrapped.
  double least(TileSpec t, bool compact) {
    final text = math.max(
      longestWord(t.title, t.titleSize, _titleWeight(t)) * t.shrinkTo,
      t.sub == null ? 0.0 : longestWord(t.sub!, t.subSize),
    );
    return math.max(text + t.beside(compact), t.iconWidth + t.startPad(compact) + t.endPad(compact));
  }

  double shrink(TileSpec t, double width, bool compact) {
    if (t.shrinkTo >= 1) return 1;
    final word = longestWord(t.title, t.titleSize, _titleWeight(t));
    final room = width - t.beside(compact);
    return word > room ? math.max(t.shrinkTo, room / word) : 1;
  }

  double tileHeight(TileSpec t, double width, bool compact, double shrunk) {
    final room = width - t.beside(compact);
    var words = t.title.isEmpty ? 0.0 : height(t.title, t.titleSize * shrunk, _titleWeight(t), room);
    if (t.sub != null) words += height(t.sub!, t.subSize, FontWeight.w400, room) + 2;
    final pictured = t.picture != null;
    // A digit or "123" grows with the text and needs its own room
    var icon = pictured ? t.iconSize : 0.0;
    if (pictured && t.picture!.glyph != null && t.picture!.badge == null) {
      icon = math.max(icon, scaler.scale(t.picture!.glyphSize) * 1.2);
    }
    final content = switch (t.arrange) {
      TileArrange.stack => (pictured ? icon + t.space(compact) : 0) + words,
      TileArrange.row || TileArrange.center => math.max(icon, words),
    };
    return math.max(t.minHeight, (content + 12).ceilToDouble());
  }
}

@immutable
class TilePlace {
  const TilePlace(this.spec, this.rect, this.compact, this.shrink);

  final TileSpec spec;
  final Rect rect;
  final bool compact;
  final double shrink;
}

class GridLayout {
  const GridLayout(this.columns, this.width, this.height, this.places);

  final int columns;
  final double width;
  final double height;
  final List<TilePlace> places;
}

/// Tiles in rows of equal height, with as many columns of [columns] as the words
/// allow. [bySize] makes columns as wide as their words need, [stretchLast]
/// lets a last row with room to spare share all of it, and [height] makes the
/// rows fill that much.
GridLayout layoutGrid(
  List<TileSpec> tiles,
  double width,
  TileText text, {
  required List<int> columns,
  double gap = 8,
  bool bySize = false,
  bool stretchLast = false,
  double? height,
}) {
  // What stays where nothing fits: one column, padded as tightly as it gets
  var compact = true;
  var widths = [width];
  search:
  for (final n in columns) {
    // Words on one line beat wide padding, and wrapped words beat fewer columns
    for (var pass = 0; pass < 4; pass++) {
      final tight = pass.isOdd;
      // A lone tile on the last row takes the whole row, so its words widen no
      // column
      final spanning = stretchLast && n > 1 && tiles.length % n == 1 ? tiles.length - 1 : -1;
      final want = List.filled(n, 0.0);
      final least = List.filled(n, 0.0);
      for (final (i, tile) in tiles.indexed) {
        if (i == spanning) continue;
        want[i % n] = math.max(want[i % n], text.want(tile, tight));
        least[i % n] = math.max(least[i % n], text.least(tile, tight));
      }
      final fit = fitColumns(width, gap, want, least, bySize: bySize, wrap: pass > 1);
      if (fit != null) {
        widths = fit;
        compact = tight;
        break search;
      }
    }
  }
  final n = widths.length;
  final rows = (tiles.length + n - 1) ~/ n;
  final boxes = <(double, double, double, double)>[];
  final shrinks = <double>[];
  var y = 0.0;
  for (var row = 0; row < rows; row++) {
    final inRow = tiles.sublist(row * n, math.min((row + 1) * n, tiles.length));
    final sizes = stretchLast && inRow.length < n
        ? List.filled(inRow.length, (width - gap * (inRow.length - 1)) / inRow.length)
        : widths;
    var tallest = 0.0;
    for (final (i, tile) in inRow.indexed) {
      final shrunk = text.shrink(tile, sizes[i], compact);
      shrinks.add(shrunk);
      tallest = math.max(tallest, text.tileHeight(tile, sizes[i], compact, shrunk));
    }
    var x = 0.0;
    for (var i = 0; i < inRow.length; i++) {
      boxes.add((x, y, sizes[i], tallest));
      x += sizes[i] + gap;
    }
    y += tallest + gap;
  }
  var total = math.max(0.0, y - gap);
  // A container taller than its rows (a rocker beside a long list) shares the
  // spare
  final spare = height != null && rows > 0 ? math.max(0.0, height - total) / rows : 0.0;
  total += spare * rows;
  return GridLayout(n, width, total, [
    for (final (i, tile) in tiles.indexed)
      TilePlace(
        tile,
        Rect.fromLTWH(boxes[i].$1, boxes[i].$2 + (i ~/ n) * spare, boxes[i].$3, boxes[i].$4 + spare),
        compact,
        shrinks[i],
      ),
  ]);
}

