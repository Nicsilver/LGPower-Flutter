import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../core/button_actions.dart';
import '../../core/haptics.dart';
import '../../theme/theme_config.dart';
import '../../theme/theme_manager.dart';
import '../widgets/app_icon.dart';
import 'board_motion.dart';
import 'board_view.dart';

/// The menu a held button opens: a few swaps, the list, the editor and Remove,
/// over a veil with a hole where the button is.
class HoldMenu extends StatefulWidget {
  const HoldMenu({
    super.key,
    required this.center,
    required this.disc,
    required this.title,
    required this.suggestions,
    required this.look,
    required this.reduceMotion,
    required this.onSwap,
    required this.onAll,
    required this.onEdit,
    required this.onRemove,
    required this.onClosing,
    required this.onGone,
  });

  /// The held button's middle and diameter, on the screen the menu covers.
  final Offset center;
  final double disc;
  final String title;
  final List<RemoteAction> suggestions;
  final ButtonLook look;
  final bool reduceMotion;

  /// Null where the action may not be taken away, as with the only Power.
  final void Function(RemoteAction action)? onSwap;
  final VoidCallback? onAll;
  final VoidCallback onEdit;
  final VoidCallback? onRemove;
  final VoidCallback onClosing;
  final VoidCallback onGone;

  @override
  State<HoldMenu> createState() => HoldMenuState();
}

class HoldMenuState extends State<HoldMenu> with TickerProviderStateMixin {
  late final _scale = AnimationController.unbounded(vsync: this, value: 1);
  late final _alpha = AnimationController(vsync: this, duration: const Duration(milliseconds: 120));
  final _back = ValueNotifier<double>(0);
  bool _closing = false;
  bool _picked = false;

  bool get closing => _closing;

  /// How dark the veil is right now, for the editor to carry on from.
  double get veil => BoardMotion.menuVeil * _alpha.value * (1 - 0.4 * _back.value);

  @override
  void initState() {
    super.initState();
    _alpha.animateTo(1, curve: Curves.decelerate);
    if (!widget.reduceMotion) {
      _scale.value = BoardMotion.menuFrom;
      _scale.animateWith(SpringSimulation(BoardMotion.page, BoardMotion.menuFrom, 1, 0, snapToEnd: true));
    }
  }

  @override
  void dispose() {
    _scale.dispose();
    _alpha.dispose();
    _back.dispose();
    super.dispose();
  }

  Future<void> close() async {
    if (_closing) return;
    widget.onClosing();
    setState(() => _closing = true);
    if (!widget.reduceMotion) {
      unawaited(_scale.animateTo(BoardMotion.menuAway, duration: const Duration(milliseconds: 120)));
    }
    await _alpha.animateBack(0, curve: Curves.decelerate).orCancel.catchError((Object _) {});
    if (mounted) widget.onGone();
  }

  void previewBack(double progress) {
    _back.value = progress.clamp(0, 1);
    if (!widget.reduceMotion) _scale.value = 1 - (1 - BoardMotion.menuBack) * _back.value;
  }

  void cancelBack() {
    _back.value = 0;
    if (!widget.reduceMotion) {
      _scale.animateWith(SpringSimulation(BoardMotion.settle, _scale.value, 1, 0, snapToEnd: true));
    }
  }

  // The ripple is seen before the menu goes
  Future<void> _choose(VoidCallback then, {bool tick = true}) async {
    if (_picked || _closing) return;
    _picked = true;
    if (tick) Haptics.light();
    if (!widget.reduceMotion) await Future<void>.delayed(const Duration(milliseconds: 110));
    if (!mounted) return;
    then();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final media = MediaQuery.of(context);
    return IgnorePointer(
      ignoring: _closing,
      child: LayoutBuilder(
        builder: (context, box) {
          final pivot = Alignment(
            widget.center.dx / box.maxWidth * 2 - 1,
            widget.center.dy / box.maxHeight * 2 - 1,
          );
          return Stack(
            children: [
              Positioned.fill(
                child: Semantics(
                  label: 'Close menu',
                  button: true,
                  onTap: close,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    onTap: close,
                    child: CustomPaint(
                      painter: _HoleVeil(_alpha, _back, theme.windowBg, widget.center, widget.disc / 2 + 3),
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: FadeTransition(
                  opacity: _alpha,
                  child: ScaleTransition(
                    scale: _scale,
                    alignment: pivot,
                    child: CustomMultiChildLayout(
                      delegate: _Place(widget.center, widget.disc / 2, media.viewPadding),
                      children: [
                        LayoutId(
                          id: _Part.arrow,
                          child: Transform.rotate(
                            angle: math.pi / 4,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: _surface(theme),
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                          ),
                        ),
                        LayoutId(id: _Part.menu, child: _menu(theme)),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  static Color _surface(ThemeConfig theme) => Color.lerp(theme.windowBg, theme.primaryText, 0.15)!;

  Widget _menu(ThemeConfig theme) {
    final line = Divider(height: 1, thickness: 1, color: theme.primaryText.withValues(alpha: 0.12));
    Widget row(String text, VoidCallback then, {bool chevron = false}) => InkWell(
      onTap: () => unawaited(_choose(then)),
      splashColor: theme.primaryText.withAlpha(0x22),
      highlightColor: theme.primaryText.withAlpha(0x22),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              Expanded(child: Text(text, style: TextStyle(fontSize: 15, color: theme.primaryText))),
              if (chevron) AppIcon('ic_chevron_right', size: 18, color: theme.secondaryText),
            ],
          ),
        ),
      ),
    );

    final rows = [
      if (widget.onAll != null) row('All buttons', widget.onAll!, chevron: true),
      row('Edit whole remote', widget.onEdit, chevron: true),
      if (widget.onRemove != null) row('Remove', widget.onRemove!),
    ];
    return Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      label: widget.title,
      child: Material(
        color: _surface(theme),
        elevation: 12,
        shadowColor: Colors.black,
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 0, 6, 10),
                child: Text(
                  widget.title,
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: theme.primaryText),
                ),
              ),
              if (widget.onSwap != null && widget.suggestions.isNotEmpty) ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [for (final action in widget.suggestions) Expanded(child: _suggestion(theme, action))],
                ),
                const SizedBox(height: 10),
              ],
              for (final r in rows) ...[line, r],
            ],
          ),
        ),
      ),
    );
  }

  Widget _suggestion(ThemeConfig theme, RemoteAction action) {
    final (background, tint) = widget.look.colors(action);
    return Semantics(
      button: true,
      label: 'Swap for ${action.name}',
      excludeSemantics: true,
      onTap: () => unawaited(_choose(() => widget.onSwap!(action))),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        splashColor: theme.primaryText.withAlpha(0x22),
        highlightColor: theme.primaryText.withAlpha(0x22),
        onTap: () => unawaited(_choose(() => widget.onSwap!(action))),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 48,
              height: 48,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: background, shape: BoxShape.circle),
              child: widget.look.icon(action, 48, background, tint),
            ),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(action.label, style: TextStyle(fontSize: 11, color: theme.secondaryText)),
            ),
          ],
        ),
      ),
    );
  }
}

enum _Part { menu, arrow }

/// Below the button where there is room, else above, and 10 from the sides.
class _Place extends MultiChildLayoutDelegate {
  _Place(this.center, this.radius, this.safe);

  final Offset center;
  final double radius;
  final EdgeInsets safe;

  @override
  void performLayout(Size size) {
    final double width = math.min(296.0, size.width - 20);
    final floor = size.height - math.max(safe.bottom, 0) - 10;
    final under = center.dy + radius + 14;
    final over = center.dy - radius - 14;
    final room = math.max(floor - under, over - safe.top - 10);
    final menu = layoutChild(
      _Part.menu,
      BoxConstraints(minWidth: width, maxWidth: width, maxHeight: math.max(120, room)),
    );
    final below = under + menu.height <= floor;
    final double top = below ? under : math.max(safe.top + 10, over - menu.height);
    final double left = (center.dx - width / 2).clamp(10.0, math.max(10.0, size.width - width - 10));
    positionChild(_Part.menu, Offset(left, top));
    layoutChild(_Part.arrow, const BoxConstraints.tightFor(width: 14, height: 14));
    positionChild(
      _Part.arrow,
      Offset(center.dx.clamp(left + 22, left + width - 22) - 7, below ? top - 6 : top + menu.height - 8),
    );
  }

  @override
  bool shouldRelayout(_Place old) => old.center != center || old.radius != radius || old.safe != safe;
}

class _HoleVeil extends CustomPainter {
  _HoleVeil(this.alpha, this.back, this.color, this.center, this.radius)
    : super(repaint: Listenable.merge([alpha, back]));

  final Animation<double> alpha;
  final ValueNotifier<double> back;
  final Color color;
  final Offset center;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addOval(Rect.fromCircle(center: center, radius: radius));
    final opacity = BoardMotion.menuVeil * alpha.value * (1 - 0.4 * back.value);
    canvas.drawPath(path, Paint()..color = color.withValues(alpha: opacity.clamp(0, 1)));
  }

  @override
  bool shouldRepaint(_HoleVeil old) => old.color != color || old.center != center;
}
