import 'package:flutter/material.dart';

import '../../core/layout_store.dart';
import '../../core/tv_store.dart';
import '../../net/webos_client.dart';
import '../../theme/color_util.dart';
import '../../theme/theme_config.dart';
import '../../theme/theme_manager.dart';
import '../layouts/layout_math.dart';
import '../layouts/layout_picture.dart';
import '../widgets/app_icon.dart';
import '../widgets/ios_back_button.dart';

/// "(TV name) layout": the full remote and a picture of every other layout.
class TvLayoutScreen extends StatefulWidget {
  const TvLayoutScreen({
    super.key,
    required this.client,
    required this.tvId,
    this.backLabel = 'Settings',
    this.onEditRemote,
  });

  /// The pencil on the full remote, for the TV that is in front.
  final VoidCallback? onEditRemote;

  final WebOsClient client;
  final String tvId;
  final String backLabel;

  @override
  State<TvLayoutScreen> createState() => _TvLayoutScreenState();
}

// Shorter pictures when the thumb choice has to fit under them
const _picture = 222.0;
const _pictureWithThumb = 196.0;
const _pictureLeast = 150.0;

class _TvLayoutScreenState extends State<TvLayoutScreen> {
  final _contentKey = GlobalKey();
  double _fitted = _pictureWithThumb;

  // The thumb choice under the pictures would otherwise be off the screen on a
  // shorter phone
  void _fit(double room, int rows) {
    final content = _contentKey.currentContext?.size?.height;
    if (!mounted || content == null || rows == 0) return;
    final height = fittedPicture(
      room,
      content,
      _fitted,
      rows: rows,
      least: _pictureLeast,
      most: _pictureWithThumb,
    );
    if ((height - _fitted).abs() > 0.5) setState(() => _fitted = height);
  }

  void _pick(RemoteLayout layout) {
    setState(() => LayoutStore.choose(widget.client.prefs, widget.tvId, layout));
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final prefs = widget.client.prefs;
    final tv = TvStore.list(prefs).where((t) => t.id == widget.tvId).firstOrNull;
    if (tv == null) return Scaffold(backgroundColor: theme.windowBg);
    final chosen = LayoutStore.chosen(prefs, tv.id);
    final thumb = chosen.hasThumbSide;
    final left = LayoutStore.leftHanded(prefs, tv.id);
    final others = RemoteLayout.values.where((l) => l != RemoteLayout.full).toList();
    final rows = (others.length + 2) ~/ 3;

    Widget picture(RemoteLayout layout) => RemotePicture(
      client: widget.client,
      tvId: tv.id,
      layout: layout,
      leftHanded: left,
      key: ValueKey((layout, left)),
    );

    return Scaffold(
      backgroundColor: theme.windowBg,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            if (thumb) WidgetsBinding.instance.addPostFrameCallback((_) => _fit(box.maxHeight, rows));
            return SingleChildScrollView(
              child: Padding(
                key: _contentKey,
                padding: EdgeInsets.fromLTRB(16, 0, 16, thumb ? 16 : 40),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(alignment: Alignment.centerLeft, child: IosBackButton(widget.backLabel)),
                    Padding(
                      padding: EdgeInsets.fromLTRB(6, IosBackButton.visible(context) ? 4 : 20, 6, 14),
                      child: Text(
                        '${tv.name} layout',
                        style: TextStyle(fontSize: 30, fontWeight: FontWeight.bold, color: theme.primaryText),
                      ),
                    ),
                    _Card(
                      hasControl: widget.onEditRemote != null,
                      selected: chosen == RemoteLayout.full,
                      label: RemoteLayout.full.label,
                      onTap: () => _pick(RemoteLayout.full),
                      padding: const EdgeInsets.all(6),
                      child: Row(
                        children: [
                          SizedBox(width: 78, height: 148, child: picture(RemoteLayout.full)),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(RemoteLayout.full.label, style: _name(theme, 17)),
                                const SizedBox(height: 3),
                                Text(
                                  'Every button. All TVs start with this one.',
                                  style: TextStyle(fontSize: 15, color: theme.secondaryText),
                                ),
                              ],
                            ),
                          ),
                          if (widget.onEditRemote != null)
                            IconButton(
                              tooltip: 'Edit remote',
                              onPressed: widget.onEditRemote,
                              icon: AppIcon('ic_kb_pen', size: 22, color: theme.primaryText),
                            ),
                        ],
                      ),
                    ),
                    for (var row = 0; row < rows; row++) ...[
                      const SizedBox(height: 10),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (var i = row * 3; i < row * 3 + 3; i++) ...[
                            if (i % 3 != 0) const SizedBox(width: 8),
                            Expanded(
                              child: i >= others.length
                                  ? const SizedBox.shrink()
                                  : _Card(
                                      selected: chosen == others[i],
                                      label: others[i].label,
                                      onTap: () => _pick(others[i]),
                                      padding: const EdgeInsets.fromLTRB(4, 4, 4, 9),
                                      child: Column(
                                        children: [
                                          SizedBox(
                                            height: thumb ? _fitted : _picture,
                                            child: picture(others[i]),
                                          ),
                                          const SizedBox(height: 8),
                                          Text(others[i].label, style: _name(theme, 16)),
                                        ],
                                      ),
                                    ),
                            ),
                          ],
                        ],
                      ),
                    ],
                    if (thumb) ...[
                      const SizedBox(height: 10),
                      ThumbSideRow(
                        left: left,
                        onChanged: (value) => setState(() => LayoutStore.setLeftHanded(prefs, tv.id, value)),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

TextStyle _name(ThemeConfig theme, double size) =>
    TextStyle(fontSize: size, fontWeight: FontWeight.w500, color: theme.primaryText);

/// A tappable card, outlined when its layout is the chosen one.
class _Card extends StatelessWidget {
  const _Card({
    required this.selected,
    required this.label,
    required this.onTap,
    required this.padding,
    required this.child,
    this.hasControl = false,
  });

  final bool hasControl;
  final bool selected;
  final String label;
  final VoidCallback onTap;
  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final radius = BorderRadius.circular(18);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      // A control of the card's own keeps its say
      excludeSemantics: !hasControl,
      onTap: onTap,
      child: Material(
        color: theme.surfaceBg,
        borderRadius: radius,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          // Drawn over the card, so choosing it moves nothing inside
          child: Container(
            foregroundDecoration: selected
                ? BoxDecoration(borderRadius: radius, border: Border.all(color: theme.primaryText, width: 2))
                : null,
            padding: padding,
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Which thumb holds the phone.
class ThumbSideRow extends StatelessWidget {
  const ThumbSideRow({super.key, required this.left, required this.onChanged});

  final bool left;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    Widget side(String label, bool value) {
      final on = left == value;
      return Expanded(
        child: Semantics(
          button: true,
          selected: on,
          label: 'Thumb $label',
          excludeSemantics: true,
          onTap: () => onChanged(value),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onChanged(value),
            child: Container(
              constraints: const BoxConstraints(minHeight: 56),
              alignment: Alignment.center,
              decoration: on
                  ? BoxDecoration(color: theme.btnAccentBg, borderRadius: BorderRadius.circular(13))
                  : null,
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w500,
                  color: on ? theme.btnAccentText : theme.secondaryText,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
      decoration: BoxDecoration(color: theme.surfaceBg, borderRadius: BorderRadius.circular(16)),
      child: Row(
        children: [
          Expanded(child: Text('Thumb', style: TextStyle(fontSize: 17, color: theme.primaryText))),
          Container(
            width: 190,
            decoration: BoxDecoration(
              color: ColorUtil.mix(theme.surfaceBg, theme.primaryText, 0.06),
              borderRadius: BorderRadius.circular(13),
            ),
            child: Row(children: [side('Left', true), side('Right', false)]),
          ),
        ],
      ),
    );
  }
}
