/// The "Add a button" page itself: header, search, tabs and the sections. What
/// it shows and what a tap does is [PickerModel]'s.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../core/button_actions.dart';
import '../../../core/haptics.dart';
import '../../../core/picker_catalog.dart';
import '../../../theme/theme_manager.dart';
import '../../widgets/app_icon.dart';
import 'pick_tile.dart';
import 'picker_colors.dart';
import 'picker_model.dart';
import 'picker_tabs.dart';
import 'tile_layout.dart';

/// Every tile there is, for a page that is not being built a piece at a time.
const allTiles = 1 << 30;

bool pickerReduceMotion(BuildContext context) =>
    View.of(context).platformDispatcher.accessibilityFeatures.reduceMotion || MediaQuery.disableAnimationsOf(context);

const _hint = 'Search buttons and apps';
const _resultGap = 8.0;

const _colorKeys = {
  'red': Color(0xFFE53935),
  'green': Color(0xFF2E7D32),
  'yellow': Color(0xFFF9A825),
  'blue': Color(0xFF1565C0),
};

final _actions = {for (final action in ButtonActions.fixed) action.id: action};

/// An app's colour, dark enough for its white name.
Color? pickerAppColor(PickerModel model, String appId) {
  final color = model.client.loadCachedColor(appId);
  return color == null ? null : Color(readableUnderWhite(color));
}

class PickerPage extends StatefulWidget {
  const PickerPage({super.key, required this.model});

  final PickerModel model;

  @override
  State<PickerPage> createState() => PickerPageState();
}

class PickerPageState extends State<PickerPage> with SingleTickerProviderStateMixin {
  final _search = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  final _results = ScrollController();
  final _column = GlobalKey();
  final _sections = {for (final group in PickerGroup.values) group: GlobalKey()};
  final _tab = ValueNotifier<TabChoice>((index: 0, slide: false));
  late final _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 120),
    animationBehavior: AnimationBehavior.preserve,
  );
  late var _data = widget.model.data.value;
  late var _entries = widget.model.entriesOf(_data);
  String _query = '';

  /// The last thing searched for, which is what fades out when it is cleared.
  String _found = '';

  // A keystroke, or the page moving from where it was built ahead, rebuilds the
  // page; a section that would come out the same is handed back as it was
  final _built = <PickerGroup, (Object, Widget)>{};
  (Object, TileText)? _measure;
  (Object, PickerColors)? _paint;
  Timer? _wait;
  bool _nothing = false;

  /// A tab's trip down the page, during which the line stays on that tab.
  int _jump = 0;
  bool _jumping = false;

  /// The section being read and how far into it, to be kept when the list
  /// changes above.
  (PickerGroup, double)? _keep;

  bool get _searching => _query.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    _listen(widget.model);
    _scroll.addListener(_spy);
    _fade.addStatusListener((status) {
      // The results leave the tree once they have faded out
      if (status == AnimationStatus.dismissed && mounted) setState(() => _nothing = false);
    });
  }

  void _listen(PickerModel model) {
    model.data.addListener(_newData);
    model.opening.addListener(_reset);
  }

  void _unlisten(PickerModel model) {
    model.data.removeListener(_newData);
    model.opening.removeListener(_reset);
  }

  @override
  void didUpdateWidget(PickerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.model == widget.model) return;
    _unlisten(oldWidget.model);
    _listen(widget.model);
    _newData();
  }

  @override
  void dispose() {
    _unlisten(widget.model);
    _wait?.cancel();
    _search.dispose();
    _focus.dispose();
    _scroll.dispose();
    _results.dispose();
    _tab.dispose();
    _fade.dispose();
    super.dispose();
  }

  void _newData() {
    final data = widget.model.data.value;
    if (data == _data) return;
    // A section above can grow or shrink, so the place is kept within the
    // section being read
    _keep = null;
    if (_scroll.hasClients && _scroll.offset > 0) {
      final y = _scroll.offset;
      for (final group in PickerGroup.values) {
        final top = _topOf(group);
        if (top != null && top <= y) _keep = (group, y - top);
      }
    }
    setState(() {
      _data = data;
      _entries = widget.model.entriesOf(data);
      // The app just looked for may be among them
      _checkNothing();
    });
  }

  /// Back to how a freshly opened page looks.
  void _reset() {
    _jump++;
    _jumping = false;
    _wait?.cancel();
    _focus.unfocus();
    _search.clear();
    _fade.value = 0;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _tab.value = (index: 0, slide: false);
    widget.model.typed.value = false;
    setState(() {
      _query = '';
      _nothing = false;
    });
  }

  void hideKeyboard() => _focus.unfocus();

  void clearSearch() {
    _search.clear();
    _onQuery('');
  }

  // ---------------------------------------------------------------------
  // Tabs and scrolling
  // ---------------------------------------------------------------------

  double? _topOf(PickerGroup group) {
    final box = _sections[group]!.currentContext?.findRenderObject();
    final column = _column.currentContext?.findRenderObject();
    if (box is! RenderBox || column is! RenderBox || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero, ancestor: column).dy;
  }

  void _spy() {
    if (_jumping || !_scroll.hasClients) return;
    final position = _scroll.position;
    final end = position.maxScrollExtent;
    final y = position.pixels.clamp(0.0, end);
    var current = 0;
    for (final group in PickerGroup.values) {
      final top = _topOf(group);
      if (top != null && top <= y + 60) current = group.index;
    }
    if (y >= end - 4 && y > 40) current = PickerGroup.values.length - 1;
    if (current != _tab.value.index) _tab.value = (index: current, slide: true);
  }

  void _jumpTo(int index) {
    Haptics.light();
    final top = _topOf(PickerGroup.values[index]);
    if (top == null || !_scroll.hasClients) return;
    _tab.value = (index: index, slide: true);
    final position = _scroll.position;
    final target = index == 0 ? 0.0 : math.min(top, position.maxScrollExtent);
    final run = ++_jump;
    _jumping = true;
    void done() {
      if (run == _jump) _jumping = false;
    }

    if (pickerReduceMotion(context)) {
      _scroll.jumpTo(target);
      done();
      return;
    }
    // A far tab starts one screen short, so the trip is never a blur of
    // everything between
    final view = position.viewportDimension;
    if ((target - position.pixels).abs() > view * 1.5) {
      _scroll.jumpTo(target > position.pixels ? target - view : target + view);
    }
    // A finger on the page stops it, which completes the future too
    unawaited(
      _scroll.animateTo(target, duration: const Duration(milliseconds: 350), curve: const _Decelerate()).whenComplete(done),
    );
  }

  void _placeAfterLayout() {
    final keep = _keep;
    if (keep == null || !_scroll.hasClients) return;
    final top = _topOf(keep.$1);
    if (top == null) return;
    _keep = null;
    _scroll.position.correctPixels(math.max(0, top + keep.$2));
  }

  // ---------------------------------------------------------------------
  // Search
  // ---------------------------------------------------------------------

  void _onQuery(String raw) {
    final was = _searching;
    widget.model.typed.value = raw.isNotEmpty;
    setState(() {
      _query = raw;
      if (_searching) _found = raw;
    });
    if (_results.hasClients) _results.jumpTo(0);
    // The sections stay laid out underneath, at the place they were left
    if (was != _searching) {
      _searching
          ? _fade.animateTo(1, curve: Curves.decelerate)
          : _fade.animateBack(0, curve: Curves.decelerate);
    }
    _checkNothing();
  }

  void _checkNothing() {
    if (_searching && searchButtons(_entries, _query).isEmpty) {
      if (!_nothing && !(_wait?.isActive ?? false)) {
        _wait = Timer(const Duration(milliseconds: 150), () => setState(() => _nothing = true));
      }
    } else {
      _wait?.cancel();
      // A cleared search takes its message along as it fades
      if (_searching) _nothing = false;
    }
  }

  // ---------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    if (_paint?.$1 != theme) _paint = (theme, PickerColors(theme));
    final colors = _paint!.$2;
    final style = (Theme.of(context).textTheme.bodyMedium, MediaQuery.textScalerOf(context), MediaQuery.boldTextOf(context));
    if (_measure?.$1 != style) _measure = (style, TileText.of(context));
    final text = _measure!.$2;
    final model = widget.model;
    return Material(
      color: colors.page,
      child: ListenableBuilder(
        listenable: model.opening,
        builder: (context, child) => Semantics(
          scopesRoute: true,
          namesRoute: true,
          label: model.title,
          explicitChildNodes: true,
          child: child,
        ),
        child: _Insets(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(colors, text),
              Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: _searchPill(colors, text)),
              Expanded(child: _body(colors, text)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(PickerColors colors, TileText text) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 56),
    child: Padding(
      padding: const EdgeInsets.only(left: 16, right: 6),
      child: Row(
        children: [
          Expanded(
            child: ListenableBuilder(
              listenable: widget.model.opening,
              builder: (context, _) => Semantics(
                header: true,
                child: Text(
                  widget.model.title,
                  style: text.style(22, FontWeight.bold, colors.text).copyWith(letterSpacing: -0.22),
                ),
              ),
            ),
          ),
          _iconButton(colors, 'ic_close', 24, 'Close', () {
            Haptics.light();
            widget.model.close?.call();
          }),
        ],
      ),
    ),
  );

  Widget _iconButton(PickerColors colors, String icon, double size, String label, VoidCallback onTap) => Semantics(
    container: true,
    button: true,
    label: label,
    onTap: onTap,
    excludeSemantics: true,
    child: Tooltip(
      message: label,
      triggerMode: TooltipTriggerMode.manual,
      excludeFromSemantics: true,
      child: PickPress(
        scale: 1,
        shape: const CircleBorder(),
        ripple: colors.ripple,
        reduceMotion: () => pickerReduceMotion(context),
        onTap: onTap,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: AppIcon(icon, size: size, color: Color.lerp(colors.page, colors.text, 0.78)),
          ),
        ),
      ),
    ),
  );

  Widget _searchPill(PickerColors colors, TileText text) => GestureDetector(
    excludeFromSemantics: true,
    onTap: _focus.requestFocus,
    child: Container(
      constraints: const BoxConstraints(minHeight: 50),
      decoration: BoxDecoration(color: colors.tile, borderRadius: BorderRadius.circular(25)),
      padding: const EdgeInsets.only(left: 16, right: 4),
      child: Row(
        children: [
          ExcludeSemantics(child: AppIcon('ic_search', size: 20, color: colors.muted)),
          const SizedBox(width: 10),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) => TextField(
                controller: _search,
                focusNode: _focus,
                onChanged: _onQuery,
                onSubmitted: (_) => _focus.unfocus(),
                style: text.style(16, FontWeight.w400, colors.text),
                cursorColor: colors.text,
                textInputAction: TextInputAction.search,
                autocorrect: false,
                enableSuggestions: false,
                keyboardAppearance: colors.light ? Brightness.light : Brightness.dark,
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  // A large font or a narrow phone has no room for all of it,
                  // and a hint cut mid-word reads as broken
                  hintText: text.width(_hint, 16) + 4 <= constraints.maxWidth ? _hint : 'Search',
                  hintStyle: text.style(16, FontWeight.w400, colors.muted),
                ),
              ),
            ),
          ),
          if (_query.isEmpty)
            const SizedBox(width: 44, height: 44)
          else
            _iconButton(colors, 'ic_close', 18, 'Clear search', () {
              Haptics.light();
              clearSearch();
            }),
        ],
      ),
    ),
  );

  Widget _body(PickerColors colors, TileText text) {
    final showResults = _searching || !_fade.isDismissed;
    return Stack(
      fit: StackFit.expand,
      children: [
        IgnorePointer(
          ignoring: _searching,
          child: ExcludeSemantics(
            excluding: _searching,
            child: FadeTransition(opacity: ReverseAnimation(_fade), child: _browse(colors, text)),
          ),
        ),
        if (showResults)
          IgnorePointer(
            ignoring: !_searching,
            child: FadeTransition(opacity: _fade, child: _resultList(colors, text)),
          ),
        if (_nothing && showResults)
          IgnorePointer(
            ignoring: !_searching,
            child: FadeTransition(opacity: _fade, child: _nothingCalled(colors, text)),
          ),
      ],
    );
  }

  Widget _browse(PickerColors colors, TileText text) {
    final model = widget.model;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: PickerTabs(
            titles: [for (final group in PickerGroup.values) group.title],
            chosen: _tab,
            colors: colors,
            text: text,
            reduceMotion: () => pickerReduceMotion(context),
            onTap: _jumpTo,
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            key: const ValueKey('picker-sections'),
            controller: _scroll,
            child: _AfterLayout(
              onLayout: _placeAfterLayout,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: ListenableBuilder(
                  listenable: model.budget,
                  builder: (context, _) {
                    var before = 0;
                    return Column(
                      key: _column,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final group in PickerGroup.values)
                          () {
                            final mine = [
                              for (final e in _entries)
                                if (e.group == group) e,
                            ];
                            final allowed = model.budget.value - before;
                            before += mine.length;
                            return KeyedSubtree(
                              key: _sections[group],
                              child: RepaintBoundary(
                                child: allowed <= 0 ? const SizedBox.shrink() : _section(group, mine, allowed, colors, text),
                              ),
                            );
                          }(),
                        Builder(
                          builder: (context) => SizedBox(height: 36 + MediaQuery.paddingOf(context).bottom),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _section(PickerGroup group, List<PickerEntry> entries, int allowed, PickerColors colors, TileText text) {
    // A budget past the section's own tiles changes nothing in it; the odd few
    // are the tiles a section draws twice
    final shown = math.min(allowed, entries.length + 8);
    final key = (widget.model, _data, colors, text, shown);
    final built = _built[group];
    if (built != null && built.$1 == key) return built.$2;
    Widget section() => _Section(
      model: widget.model,
      data: _data,
      entries: entries,
      colors: colors,
      text: text,
      limit: allowed,
      group: group,
    );
    // Only the app tiles change colour as icons arrive
    final widgetBuilt = group != PickerGroup.apps
        ? section()
        : ValueListenableBuilder(valueListenable: widget.model.icons, builder: (context, _, _) => section());
    _built[group] = (key, widgetBuilt);
    return widgetBuilt;
  }

  // ---------------------------------------------------------------------
  // Results
  // ---------------------------------------------------------------------

  Widget _resultList(PickerColors colors, TileText text) {
    final query = _found.trim();
    final hits = searchButtons(_entries, query);
    final model = widget.model;
    return Builder(
      builder: (context) => ListView.builder(
        key: const ValueKey('picker-results'),
        controller: _results,
        // Dragging the list puts the keyboard away, as iPhone lists do
        keyboardDismissBehavior: defaultTargetPlatform == TargetPlatform.iOS
            ? ScrollViewKeyboardDismissBehavior.onDrag
            : ScrollViewKeyboardDismissBehavior.manual,
        padding: EdgeInsets.fromLTRB(16, 14, 16, 36 + MediaQuery.paddingOf(context).bottom),
        itemCount: hits.length,
        itemBuilder: (context, i) => Padding(
          padding: const EdgeInsets.only(bottom: _resultGap),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final spec = _resultSpec(hits[i], query, colors);
              final layout = layoutGrid([spec], constraints.maxWidth, text, columns: const [1]);
              return SizedBox(
                height: layout.height,
                child: PickTile(
                  place: layout.places.single,
                  colors: colors,
                  text: text,
                  marks: model.marks,
                  reduceMotion: () => pickerReduceMotion(context),
                  onTap: () => model.pick(hits[i].entry),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  TileSpec _resultSpec(PickerHit hit, String query, PickerColors colors) {
    final entry = hit.entry;
    final picture = _pictureOf(widget.model, entry, colors);
    final app = entry.group == PickerGroup.apps;
    final first = entry.sub ?? entry.group.title;
    final alias = hit.alias;
    return TileSpec(
      entry: entry,
      title: entry.name,
      titleSpan: _marked(entry.name, query, colors),
      titleColor: colors.soft,
      titleSize: 17,
      sub: alias == null ? first : '$first, $alias',
      subSpan: alias == null
          ? _marked(first, query, colors)
          : TextSpan(children: [TextSpan(text: '$first, '), _marked(alias, query, colors)]),
      subSize: 14,
      arrange: TileArrange.row,
      check: CheckPlace.end,
      fill: colors.tile,
      radius: 18,
      picture: picture,
      iconSize: app ? 32 : 24,
      iconBox: 36,
      minHeight: 64,
      start: 14,
      end: 14,
      gap: 14,
    );
  }

  TextSpan _marked(String value, String query, PickerColors colors) {
    final at = value.toLowerCase().indexOf(query.toLowerCase());
    if (at < 0 || at + query.length > value.length) return TextSpan(text: value);
    return TextSpan(
      children: [
        TextSpan(text: value.substring(0, at)),
        TextSpan(
          text: value.substring(at, at + query.length),
          style: TextStyle(color: colors.text, fontWeight: FontWeight.bold),
        ),
        TextSpan(text: value.substring(at + query.length)),
      ],
    );
  }

  Widget _nothingCalled(PickerColors colors, TileText text) => _FadeIn(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 56, 24, 24),
      child: Semantics(
        liveRegion: true,
        container: true,
        explicitChildNodes: true,
        child: Column(
          children: [
            AppIcon('ic_search', size: 34, color: colors.faint),
            const SizedBox(height: 14),
            Text(
              'Nothing called ${_found.trim()}',
              textAlign: TextAlign.center,
              style: text.style(20, FontWeight.bold, colors.text),
            ),
            const SizedBox(height: 8),
            Text(
              'An app shows up here once it is installed on the TV.',
              textAlign: TextAlign.center,
              style: text.style(16, FontWeight.w400, colors.muted).copyWith(height: 1.4),
            ),
            const SizedBox(height: 20),
            _SolidButton(
              label: 'Show everything',
              height: 48,
              colors: colors,
              text: text,
              onTap: () {
                Haptics.light();
                clearSearch();
              },
            ),
          ],
        ),
      ),
    ),
  );
}

/// The entry's picture: the same drawing its button has on the remote.
TilePicture _pictureOf(PickerModel model, PickerEntry entry, PickerColors colors) {
  final id = entry.id;
  if (id.startsWith(ButtonActions.appPrefix)) {
    return TilePicture(
      glyph: entry.name.characters.take(1).toString().toUpperCase(),
      badge: pickerAppColor(model, id.substring(ButtonActions.appPrefix.length)) ?? colors.message,
    );
  }
  if (id.startsWith(ButtonActions.inputPrefix)) return const TilePicture(icon: 'ic_input');
  if (id.startsWith(ButtonActions.soundPrefix)) return const TilePicture(icon: 'ic_sound');
  if (id.startsWith(ButtonActions.picturePrefix)) return const TilePicture(icon: 'ic_picture');
  return switch (_actions[id]!.icon) {
    // The colour dots keep their own colours; a white drawing with a red button
    // behind it on the remote takes the text colour here, or a light theme would
    // lose it
    SvgActionIcon(:final name) => TilePicture(icon: name, tinted: name != 'ic_colors'),
    WordActionIcon(:final text) => TilePicture(glyph: text, glyphSize: text.length > 2 ? 15 : 18),
    BlankActionIcon() => TilePicture(badge: _colorKeys[id]),
    AppActionIcon() => const TilePicture(),
  };
}

/// One group of the page, drawn like that part of a real remote.
class _Section extends StatelessWidget {
  const _Section({
    required this.model,
    required this.data,
    required this.entries,
    required this.colors,
    required this.text,
    required this.limit,
    required this.group,
  });

  final PickerModel model;
  final PickerData data;
  final List<PickerEntry> entries;
  final PickerColors colors;
  final TileText text;
  final int limit;
  final PickerGroup group;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(top: group.index == 0 ? 16 : 24, bottom: 12),
          child: Semantics(
            header: true,
            child: Text(group.title, style: text.style(17, FontWeight.bold, colors.text)),
          ),
        ),
        ..._content(context, constraints.maxWidth),
      ],
    ),
  );

  List<Widget> _content(BuildContext context, double width) {
    final byId = {for (final e in entries) e.id: e};
    var left = limit;
    Widget grid(GridLayout layout) {
      final shown = math.max(0, math.min(left, layout.places.length));
      left -= layout.places.length;
      return SizedBox(
        width: layout.width,
        height: layout.height,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            for (final place in layout.places.take(shown))
              Positioned.fromRect(
                key: ValueKey(place.spec.entry.id),
                rect: place.rect,
                child: PickTile(
                  place: place,
                  colors: colors,
                  text: text,
                  marks: model.marks,
                  reduceMotion: () => pickerReduceMotion(context),
                  onTap: () => model.pick(place.spec.entry),
                ),
              ),
          ],
        ),
      );
    }

    /// Keys in one block with hairlines between them: a rocker or the playback
    /// strip.
    Widget block(GridLayout layout, double radius) => ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: ColoredBox(color: colors.page, child: grid(layout)),
    );

    GridLayout blockLayout(List<String> ids, double width, List<int> columns, double height, double spacing, [double? fill]) =>
        layoutGrid(
          [for (final id in ids) _stacked(byId[id]!, height, spacing)],
          width,
          text,
          columns: columns,
          gap: 1,
          stretchLast: true,
          height: fill,
        );

    Widget rocker(List<String> ids, List<TileSpec> side, {required List<int> columns, bool bySize = false}) {
      final sideWidth = (104 * text.scaler.scale(1).clamp(1.0, 1.35)).roundToDouble();
      GridLayout keys([double? fill]) => blockLayout(ids, sideWidth, const [1], 52, 4, fill);
      GridLayout others([double? fill]) => layoutGrid(
        side,
        width - sideWidth - 8,
        text,
        columns: columns,
        bySize: bySize,
        stretchLast: true,
        height: fill,
      );
      final tall = math.max(keys().height, others().height);
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          block(keys(tall), 26),
          const SizedBox(width: 8),
          grid(others(tall)),
        ],
      );
    }

    Widget caption(String value) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 8),
      child: Text(value, style: text.style(14, FontWeight.w400, colors.muted)),
    );

    Widget chips(List<PickerEntry> modes) => Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final mode in modes)
          () {
            final spec = _chip(mode);
            final wide = math.min(text.want(spec, false), width);
            final layout = layoutGrid([spec], wide, text, columns: const [1]);
            return grid(layout);
          }(),
      ],
    );

    List<PickerEntry> modes(String prefix) => [
      for (final e in entries)
        if (e.id.startsWith(prefix)) e,
    ];

    switch (group) {
      case PickerGroup.numbers:
        return [
          grid(layoutGrid([for (final id in PickerCatalog.numberPad) _number(byId[id] ?? _channelList)], width, text,
              columns: const [3])),
        ];

      case PickerGroup.apps:
        final apps = [for (final e in entries) _app(e)];
        final allOn = data.offline && entries.isNotEmpty;
        return [
          if (data.offline) _offlineCard(),
          if (apps.isNotEmpty) ...[
            if (data.offline) const SizedBox(height: 12),
            grid(layoutGrid(apps, width, text, columns: const [3, 2, 1])),
          ],
          if (allOn)
            ValueListenableBuilder(
              valueListenable: model.marks,
              builder: (context, marks, _) => entries.every((e) => marks.on.contains(e.id))
                  ? Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                        'These are on your remote already.',
                        style: text.style(14, FontWeight.w400, colors.muted),
                      ),
                    )
                  : const SizedBox.shrink(),
            )
          else if (!data.offline && apps.isEmpty)
            Text('Looking for the apps on the TV…', style: text.style(14, FontWeight.w400, colors.muted)),
        ];

      case PickerGroup.channels:
        // Guide, Info and the rest belong to this section; so does Channels,
        // which the number pad has too
        final side = [for (final id in PickerCatalog.channelSide) _row(byId[id]!, end: 8)];
        return [rocker(PickerCatalog.channelRocker, side, columns: const [2, 1], bySize: true)];

      case PickerGroup.playback:
        return [
          block(blockLayout(PickerCatalog.playbackStrip, width, const [5, 3, 2, 1], 70, 5), 22),
        ];

      case PickerGroup.sound:
        final sound = modes(ButtonActions.soundPrefix);
        return [
          rocker(
            PickerCatalog.volumeRocker,
            [for (final id in PickerCatalog.soundSide) _row(byId[id]!, height: 56)],
            columns: const [1],
          ),
          if (sound.isNotEmpty) ...[caption('Switch straight to a sound mode'), chips(sound)],
        ];

      case PickerGroup.picture:
        final pictures = modes(ButtonActions.picturePrefix);
        return [
          rocker(
            PickerCatalog.brightnessRocker,
            [for (final id in PickerCatalog.pictureSide) _row(byId[id]!, height: 56)],
            columns: const [1],
          ),
          if (pictures.isNotEmpty) ...[caption('Switch straight to a picture mode'), chips(pictures)],
        ];

      case PickerGroup.inputs:
        return [
          grid(layoutGrid([for (final e in entries) _row(e)], width, text, columns: const [2, 1])),
        ];

      case PickerGroup.colors:
        return [
          grid(layoutGrid([for (final id in PickerCatalog.colorBars) _colorBar(byId[id]!)], width, text,
              columns: const [4, 2, 1])),
        ];

      case PickerGroup.panels:
        return [
          grid(layoutGrid([for (final id in PickerCatalog.panels) _row(byId[id]!, icon: 24)], width, text,
              columns: const [2, 1])),
        ];

      case PickerGroup.tv:
        return [_tv(context, width, byId, grid, () => left, (n) => left -= n)];
    }
  }

  // The little dial beside the rest; where the words would lose their columns
  // there, it goes on top and they get the whole width
  Widget _tv(
    BuildContext context,
    double width,
    Map<String, PickerEntry> byId,
    Widget Function(GridLayout) grid,
    int Function() left,
    void Function(int) used,
  ) {
    const dial = 148.0;
    const cell = dial / 3;
    const places = [(1, 0), (0, 1), (1, 1), (2, 1), (1, 2)];
    final side = [
      for (final id in PickerCatalog.tvSide(hasIr: model.hasIr))
        _row(byId[id]!, size: 13, start: 9, end: 4, gap: 6, check: CheckPlace.edge),
    ];
    GridLayout rows(double width, [double? fill]) =>
        layoutGrid(side, width, text, columns: const [2, 1], bySize: true, stretchLast: true, height: fill);
    final beside = rows(width - dial - 8);
    final stacked = beside.columns < 2;
    final keys = Container(
      width: dial,
      height: dial,
      decoration: BoxDecoration(color: colors.tile, shape: BoxShape.circle),
      child: Stack(
        children: [
          for (final (i, id) in PickerCatalog.dial.take(math.max(0, left())).indexed)
            Positioned(
              left: places[i].$1 * cell,
              top: places[i].$2 * cell,
              width: cell,
              height: cell,
              child: PickTile(
                place: TilePlace(_dialKey(byId[id]!), const Rect.fromLTWH(0, 0, cell, cell), false, 1),
                colors: colors,
                text: text,
                marks: model.marks,
                reduceMotion: () => pickerReduceMotion(context),
                onTap: () => model.pick(byId[id]!),
              ),
            ),
        ],
      ),
    );
    used(PickerCatalog.dial.length);
    if (stacked) {
      return Column(
        children: [keys, const SizedBox(height: 8), grid(rows(width))],
      );
    }
    final tall = math.max(beside.height, dial);
    return Row(
      children: [keys, const SizedBox(width: 8), grid(rows(width - dial - 8, tall))],
    );
  }

  // ---------------------------------------------------------------------
  // Tiles
  // ---------------------------------------------------------------------

  static const _channelList = PickerEntry('channel_list', PickerGroup.channels, 'Channels');

  TileSpec _number(PickerEntry entry) {
    final list = entry.id == 'channel_list';
    return TileSpec(
      entry: entry,
      title: entry.tile,
      titleColor: list ? colors.label : colors.text,
      titleSize: list ? 12 : 23,
      titleWeight: list ? FontWeight.w400 : FontWeight.w500,
      arrange: list ? TileArrange.stack : TileArrange.center,
      picture: list ? _pictureOf(model, entry, colors) : null,
      iconSize: list ? 22 : 0,
      gap: 3,
      fill: colors.tile,
      shrinkTo: 0.6,
    );
  }

  TileSpec _app(PickerEntry entry) {
    final color = pickerAppColor(model, entry.id.substring(ButtonActions.appPrefix.length));
    return TileSpec(
      entry: entry,
      title: entry.tile,
      titleColor: color == null ? colors.text : Colors.white,
      titleWeight: FontWeight.bold,
      check: CheckPlace.edge,
      fill: color ?? colors.tile,
      shrinkTo: 0.75,
    );
  }

  TileSpec _stacked(PickerEntry entry, double height, double spacing) => TileSpec(
    entry: entry,
    title: entry.tile,
    titleColor: colors.label,
    titleSize: spacing > 4 ? 12 : 13,
    arrange: TileArrange.stack,
    picture: _pictureOf(model, entry, colors),
    iconSize: 24,
    gap: spacing,
    start: 1,
    end: 1,
    minHeight: height,
    fill: colors.tile,
    radius: 0,
  );

  TileSpec _row(
    PickerEntry entry, {
    double height = 52,
    double icon = 22,
    double size = 14,
    double start = 13,
    double end = 10,
    double gap = 10,
    CheckPlace? check,
  }) => TileSpec(
    entry: entry,
    title: entry.tile,
    titleColor: colors.text,
    titleSize: size,
    sub: entry.sub,
    arrange: TileArrange.row,
    // Large words reach up to where the check sits inside the tile
    check: check ?? (text.scaler.scale(1) > 1.2 ? CheckPlace.edge : CheckPlace.inset),
    picture: _pictureOf(model, entry, colors),
    iconSize: icon,
    start: start,
    end: end,
    gap: gap,
    minHeight: height,
    fill: colors.tile,
  );

  TileSpec _chip(PickerEntry entry) => TileSpec(
    entry: entry,
    title: entry.tile,
    titleColor: colors.text,
    minHeight: 44,
    start: 16,
    end: 16,
    fill: colors.tile,
    radius: 22,
  );

  TileSpec _colorBar(PickerEntry entry) => TileSpec(
    entry: entry,
    title: entry.tile,
    titleColor: entry.id == 'yellow' ? Colors.black : Colors.white,
    titleWeight: FontWeight.bold,
    minHeight: 48,
    fill: _colorKeys[entry.id],
    radius: 12,
  );

  TileSpec _dialKey(PickerEntry entry) {
    final ok = entry.id == 'ok';
    return TileSpec(
      entry: entry,
      title: ok ? 'OK' : '',
      titleColor: colors.text,
      titleSize: 17,
      titleWeight: FontWeight.bold,
      picture: ok ? null : _pictureOf(model, entry, colors),
      iconSize: 24,
      start: 0,
      end: 0,
      minHeight: 0,
      radius: null,
      pressScale: 0.82,
    );
  }

  Widget _offlineCard() => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(color: colors.tile, borderRadius: BorderRadius.circular(22)),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 8, right: 14),
          child: ExcludeSemantics(child: AppIcon('ic_tv_off', size: 28, color: colors.text)),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${data.tvName} is not connected', style: text.style(16, FontWeight.bold, colors.text)),
              const SizedBox(height: 2),
              Text('Turn it on to see all its apps.', style: text.style(15, FontWeight.w400, colors.mutedOnTile)),
              const SizedBox(height: 12),
              // The card stays until the TV answers, or the page would jump
              // twice
              _SolidButton(
                label: 'Try again',
                height: 44,
                colors: colors,
                text: text,
                onTap: () {
                  Haptics.light();
                  unawaited(model.refresh());
                },
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _SolidButton extends StatelessWidget {
  const _SolidButton({
    required this.label,
    required this.height,
    required this.colors,
    required this.text,
    required this.onTap,
  });

  final String label;
  final double height;
  final PickerColors colors;
  final TileText text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    label: label,
    onTap: onTap,
    excludeSemantics: true,
    child: PickPress(
      scale: 0.96,
      shape: const StadiumBorder(),
      ripple: const Color(0x55888888),
      reduceMotion: () => pickerReduceMotion(context),
      onTap: onTap,
      child: Container(
        constraints: BoxConstraints(minHeight: height),
        padding: const EdgeInsets.symmetric(horizontal: 21, vertical: 8),
        decoration: ShapeDecoration(color: colors.text, shape: const StadiumBorder()),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [Text(label, style: text.style(14, FontWeight.bold, colors.page))],
        ),
      ),
    ),
  );
}

/// Keeps the page clear of the system bars and ends it above the keyboard. Only
/// this is rebuilt while the keyboard moves.
class _Insets extends StatelessWidget {
  const _Insets({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final bars = MediaQuery.viewPaddingOf(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(bars.left, bars.top, bars.right, MediaQuery.viewInsetsOf(context).bottom),
      child: child,
    );
  }
}

class _FadeIn extends StatefulWidget {
  const _FadeIn({required this.child});

  final Widget child;

  @override
  State<_FadeIn> createState() => _FadeInState();
}

class _FadeInState extends State<_FadeIn> with SingleTickerProviderStateMixin {
  late final _alpha = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 120),
    animationBehavior: AnimationBehavior.preserve,
  )..forward();

  @override
  void dispose() {
    _alpha.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(opacity: _alpha, child: widget.child);
}

/// Runs [onLayout] once its child has its size, before anything is painted.
class _AfterLayout extends SingleChildRenderObjectWidget {
  const _AfterLayout({required this.onLayout, required super.child});

  final VoidCallback onLayout;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderAfterLayout(onLayout);

  @override
  void updateRenderObject(BuildContext context, _RenderAfterLayout renderObject) => renderObject.onLayout = onLayout;
}

class _RenderAfterLayout extends RenderProxyBox {
  _RenderAfterLayout(this.onLayout);

  VoidCallback onLayout;

  @override
  void performLayout() {
    super.performLayout();
    onLayout();
  }
}

/// Android's `DecelerateInterpolator(1.6)`.
class _Decelerate extends Curve {
  const _Decelerate();

  @override
  double transformInternal(double t) => 1 - math.pow(1 - t, 3.2).toDouble();
}
