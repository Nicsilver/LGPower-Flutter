import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../widgets/app_icon.dart';
import '../board_motion.dart';
import 'picker_colors.dart';
import 'tile_layout.dart';

/// Which buttons are on the remote; [tapped] is the one that just landed, whose
/// tiles bounce even if they had a check.
@immutable
class PickerMarks {
  const PickerMarks(this.on, {this.tapped, this.animate = false});

  final Set<String> on;
  final String? tapped;
  final bool animate;
}

/// Scales down under the finger and shows where it landed. Inside a scrolling
/// page both wait until it is clear that the finger is not scrolling.
class PickPress extends StatefulWidget {
  const PickPress({
    super.key,
    required this.child,
    required this.onTap,
    required this.shape,
    required this.ripple,
    required this.reduceMotion,
    this.scale = 0.96,
  });

  final Widget child;
  final VoidCallback onTap;
  final ShapeBorder shape;
  final Color ripple;
  final bool Function() reduceMotion;
  final double scale;

  @override
  State<PickPress> createState() => _PickPressState();
}

class _PickPressState extends State<PickPress> with TickerProviderStateMixin {
  // Made on the first press: a page has two hundred of these
  AnimationController? _scale;
  AnimationController? _spread;
  AnimationController? _ink;
  Offset _at = Offset.zero;
  bool _release = false;

  void _down(TapDownDetails details) {
    _at = details.localPosition;
    _release = false;
    if (_spread == null) {
      setState(() {
        _spread = AnimationController(vsync: this, duration: const Duration(milliseconds: 225));
        _ink = AnimationController(vsync: this, duration: const Duration(milliseconds: 150));
      });
    }
    _ink!.value = 1;
    _spread!.forward(from: 0);
    if (widget.scale == 1 || widget.reduceMotion()) return;
    if (_scale == null) {
      setState(() => _scale = AnimationController(vsync: this, value: 1, lowerBound: widget.scale, upperBound: 1));
    }
    // A tap shorter than the dip still shows all of it
    _scale!.animateTo(widget.scale, duration: const Duration(milliseconds: 70)).whenComplete(() {
      if (mounted && _release) _grow();
    });
  }

  void _grow() => _scale?.animateTo(1, duration: const Duration(milliseconds: 150));

  void _up() {
    _ink?.animateBack(0);
    final scale = _scale;
    if (scale == null) return;
    if (scale.isAnimating && scale.velocity < 0) {
      _release = true;
    } else {
      _grow();
    }
  }

  @override
  void dispose() {
    _scale?.dispose();
    _spread?.dispose();
    _ink?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final spread = _spread;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTapDown: _down,
      onTapUp: (_) => _up(),
      onTapCancel: _up,
      onTap: widget.onTap,
      child: ScaleTransition(
        scale: _scale ?? kAlwaysCompleteAnimation,
        child: CustomPaint(
          foregroundPainter: spread == null
              ? null
              : _InkPainter(spread, _ink!, () => _at, widget.ripple, widget.shape),
          child: widget.child,
        ),
      ),
    );
  }
}

class _InkPainter extends CustomPainter {
  _InkPainter(this.spread, this.ink, this.at, this.color, this.shape) : super(repaint: Listenable.merge([spread, ink]));

  final Animation<double> spread;
  final Animation<double> ink;
  final Offset Function() at;
  final Color color;
  final ShapeBorder shape;

  @override
  void paint(Canvas canvas, Size size) {
    if (ink.value == 0) return;
    final bounds = Offset.zero & size;
    final reach = math.sqrt(size.width * size.width + size.height * size.height);
    canvas
      ..save()
      ..clipPath(shape.getOuterPath(bounds))
      ..drawCircle(
        at(),
        reach * (0.3 + 0.7 * Curves.easeOut.transform(spread.value)),
        Paint()..color = color.withValues(alpha: color.a * ink.value),
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_InkPainter old) => old.color != color || old.shape != shape;
}

/// One tile, key or row of the page, at the size [tile_layout] worked out.
class PickTile extends StatefulWidget {
  const PickTile({
    super.key,
    required this.place,
    required this.colors,
    required this.text,
    required this.marks,
    required this.reduceMotion,
    required this.onTap,
  });

  final TilePlace place;
  final PickerColors colors;
  final TileText text;
  final ValueNotifier<PickerMarks> marks;
  final bool Function() reduceMotion;
  final VoidCallback onTap;

  @override
  State<PickTile> createState() => _PickTileState();
}

class _PickTileState extends State<PickTile> with TickerProviderStateMixin {
  late bool _on = _marked;
  AnimationController? _check;

  String get _id => widget.place.spec.entry.id;
  bool get _marked => widget.marks.value.on.contains(_id);

  @override
  void initState() {
    super.initState();
    widget.marks.addListener(_changed);
  }

  @override
  void didUpdateWidget(PickTile old) {
    super.didUpdateWidget(old);
    if (old.marks != widget.marks) {
      old.marks.removeListener(_changed);
      widget.marks.addListener(_changed);
    }
    // A row of the results is used again for another entry
    if (old.place.spec.entry.id != _id || old.marks != widget.marks) {
      _check?.dispose();
      _check = null;
      _on = _marked;
    }
  }

  @override
  void dispose() {
    widget.marks.removeListener(_changed);
    _check?.dispose();
    super.dispose();
  }

  void _changed() {
    final marks = widget.marks.value;
    final on = _marked;
    final again = on && marks.tapped == _id;
    if (on == _on && !again) return;
    final was = _on;
    setState(() => _on = on);
    if (!marks.animate || widget.reduceMotion()) {
      _check?.dispose();
      _check = null;
      return;
    }
    final check = _check ??= AnimationController.unbounded(vsync: this, value: was ? 1 : 0);
    if (!on) {
      check.animateTo(0, duration: const Duration(milliseconds: 120), curve: Curves.decelerate);
    } else if (again && was) {
      check
          .animateTo(1.3, duration: const Duration(milliseconds: 70))
          .whenComplete(() {
            if (mounted && _on && identical(check, _check)) _pop(check);
          });
    } else {
      _pop(check);
    }
  }

  void _pop(AnimationController check) => check.animateWith(
    SpringSimulation(
      BoardMotion.pop,
      check.value,
      1,
      0,
      tolerance: const Tolerance(distance: 0.002, velocity: 0.04),
      snapToEnd: true,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final place = widget.place;
    final spec = place.spec;
    final size = place.rect.size;
    final ShapeBorder shape = spec.radius == null
        ? const CircleBorder()
        : RoundedRectangleBorder(borderRadius: BorderRadius.circular(spec.radius!));
    final check = _check;
    final label = [spec.entry.name, ?spec.sub, if (_on) 'on your remote'].join(', ');
    return Semantics(
      container: true,
      button: true,
      label: label,
      onTap: widget.onTap,
      excludeSemantics: true,
      child: PickPress(
        scale: spec.pressScale,
        shape: shape,
        ripple: widget.colors.ripple,
        reduceMotion: widget.reduceMotion,
        onTap: widget.onTap,
        child: SizedBox.fromSize(
          size: size,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: DecoratedBox(
                  decoration: ShapeDecoration(color: spec.fill, shape: shape),
                  child: _content(),
                ),
              ),
              if (_on || (check != null && check.value > 0.01)) _badge(size),
            ],
          ),
        ),
      ),
    );
  }

  Widget _badge(Size size) {
    final spec = widget.place.spec;
    const r = checkSize / 2;
    final center = switch (spec.check) {
      CheckPlace.inset => Offset(size.width - 5 - r, 5 + r),
      CheckPlace.edge => Offset(size.width + 4 - r, -5 + r),
      CheckPlace.end => Offset(size.width - spec.endPad(widget.place.compact) - r, size.height / 2),
    };
    return Positioned.fromRect(
      rect: Rect.fromCircle(center: center, radius: r + 2),
      child: ScaleTransition(
        scale: _check ?? kAlwaysCompleteAnimation,
        child: CustomPaint(painter: CheckPainter(widget.colors.page, widget.colors.text)),
      ),
    );
  }

  Widget _content() {
    final spec = widget.place.spec;
    final compact = widget.place.compact;
    final start = spec.startPad(compact);
    final room = math.max(1.0, widget.place.rect.width - spec.beside(compact));
    final align = spec.arrange == TileArrange.row ? TextAlign.start : TextAlign.center;

    Widget words() {
      final style = widget.text.style(spec.titleSize * widget.place.shrink, spec.titleWeight, spec.titleColor);
      return SizedBox(
        width: room,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (spec.title.isNotEmpty)
              Text.rich(
                spec.titleSpan ?? TextSpan(text: spec.title),
                style: style,
                textAlign: align,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            if (spec.sub != null) ...[
              const SizedBox(height: 2),
              Text.rich(
                spec.subSpan ?? TextSpan(text: spec.sub),
                style: widget.text.style(spec.subSize, FontWeight.w400, widget.colors.mutedOnTile),
                textAlign: align,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ],
        ),
      );
    }

    final picture = spec.picture == null ? null : _picture();
    final hasWords = spec.title.isNotEmpty || spec.sub != null;
    switch (spec.arrange) {
      case TileArrange.stack:
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (picture != null) ...[picture, SizedBox(height: spec.space(compact))],
            if (hasWords) words(),
          ],
        );
      case TileArrange.row:
        return Padding(
          padding: EdgeInsets.only(left: start),
          child: Row(
            children: [
              if (picture != null) ...[
                // "123" may be a little wider than the icons it lines up with
                SizedBox(
                  width: spec.iconWidth,
                  height: widget.place.rect.height,
                  child: OverflowBox(minWidth: 0, maxWidth: double.infinity, minHeight: 0, child: picture),
                ),
                SizedBox(width: spec.space(compact)),
              ],
              words(),
            ],
          ),
        );
      case TileArrange.center:
        // A round key cannot grow with the text
        if (spec.radius == null) {
          return Center(
            child: picture ??
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    spec.title,
                    maxLines: 1,
                    softWrap: false,
                    style: widget.text.style(spec.titleSize, spec.titleWeight, spec.titleColor),
                  ),
                ),
          );
        }
        return Center(child: picture ?? words());
    }
  }

  Widget _picture() {
    final spec = widget.place.spec;
    final picture = spec.picture!;
    final side = spec.iconSize;
    final icon = picture.icon;
    if (icon != null) {
      return AppIcon(icon, size: side, color: picture.tinted ? widget.colors.text : null);
    }
    final glyph = picture.glyph;
    if (glyph == null) {
      return Container(
        width: side,
        height: side,
        decoration: BoxDecoration(color: picture.badge, shape: BoxShape.circle),
      );
    }
    final letters = Text(
      glyph,
      maxLines: 1,
      softWrap: false,
      style: widget.text.style(
        picture.glyphSize,
        FontWeight.bold,
        picture.badge == null ? widget.colors.text : Colors.white,
      ),
    );
    if (picture.badge == null) return MediaQuery.withClampedTextScaling(maxScaleFactor: 1.3, child: letters);
    return Container(
      width: side,
      height: side,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: picture.badge, borderRadius: BorderRadius.circular(9)),
      // The square does not grow, so neither does the letter in it
      child: MediaQuery.withNoTextScaling(child: letters),
    );
  }
}

/// The check on a tile: a disc in the text colour with a ring of the page's.
class CheckPainter extends CustomPainter {
  const CheckPainter(this.page, this.ink);

  final Color page;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    const r = checkSize / 2;
    canvas
      ..drawCircle(center, r + 2, Paint()..color = page)
      ..drawCircle(center, r, Paint()..color = ink);
    // ic_check's path, 11 wide
    const k = 11 / 24;
    Offset at(double x, double y) => center + Offset((x - 12) * k, (y - 12) * k);
    canvas.drawPath(
      Path()
        ..moveTo(at(4.5, 12.5).dx, at(4.5, 12.5).dy)
        ..lineTo(at(9.5, 17.5).dx, at(9.5, 17.5).dy)
        ..lineTo(at(19.5, 7.5).dx, at(19.5, 7.5).dy),
      Paint()
        ..color = page
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.6 * k
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(CheckPainter old) => old.page != page || old.ink != ink;
}
