import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../../core/action_finder.dart';
import '../../../core/button_actions.dart';
import '../../../core/button_store.dart';
import '../../../core/haptics.dart';
import '../../../core/input_choices.dart';
import '../../../core/picker_catalog.dart';
import '../../../core/tv_store.dart';
import '../../../net/picture_modes.dart';
import '../../../net/webos_client.dart';
import '../button_picker.dart';
import 'pick_tile.dart' show PickerMarks;

/// What the page shows that depends on the TV.
@immutable
class PickerData {
  const PickerData({
    required this.tvName,
    required this.apps,
    required this.offline,
    required this.inputs,
    required this.pictureModes,
  });

  final String tvName;

  /// Id and title, in the order the tiles are shown.
  final List<(String, String)> apps;

  /// The TV did not answer, so [apps] is only what was known already.
  final bool offline;
  final List<(String, String)> inputs;
  final List<(String, String)> pictureModes;

  @override
  bool operator ==(Object other) =>
      other is PickerData &&
      other.tvName == tvName &&
      other.offline == offline &&
      listEquals(other.apps, apps) &&
      listEquals(other.inputs, inputs) &&
      listEquals(other.pictureModes, pictureModes);

  @override
  int get hashCode => Object.hash(tvName, offline, apps.length, inputs.length, pictureModes.length);
}

/// The line at the bottom of the page. [entry] is the button that landed, drawn
/// small beside it.
class PickerNote {
  PickerNote(this.text, {this.entry, this.undo});

  final String text;
  final PickerEntry? entry;
  final VoidCallback? undo;
}

/// What the page knows, apart from how it looks. One serves every opening of the
/// page for a TV.
class PickerModel {
  PickerModel({required this.client, required this.tvId, required this.hasIr, this.onApps}) {
    data = ValueNotifier(_read());
  }

  final WebOsClient client;
  final String? tvId;
  final bool hasIr;
  void Function(Iterable<TvApp> apps)? onApps;

  late final ValueNotifier<PickerData> data;
  final marks = ValueNotifier(const PickerMarks({}));
  final note = ValueNotifier<PickerNote?>(null);

  /// Whether the search field holds anything, which Back clears first.
  final typed = ValueNotifier(false);

  /// Bumped as icons arrive: an app's colour comes with its icon.
  final icons = ValueNotifier(0);

  /// Bumped for each opening; the page goes back to how it starts.
  final opening = ValueNotifier(0);

  /// How many tiles the page may build; it grows frame by frame while the page
  /// is built ahead.
  final budget = ValueNotifier(0);

  PickRequest? request;

  /// Set by the route: takes the page away.
  VoidCallback? close;

  bool _swapping = false;
  bool _moving = false;
  bool _fetching = false;
  bool _disposed = false;
  Timer? _seen;
  Timer? _iconTimer;

  /// The TV that did not answer when last asked for its apps; the page opens
  /// saying so.
  static String? _silentTv;

  static const _appsKey = 'picker_apps';
  String get _cacheKey => '${_appsKey}_${tvId ?? ''}';

  void begin(PickRequest next) {
    _seen?.cancel();
    request = next;
    onApps = next.onApps;
    _swapping = false;
    note.value = null;
    data.value = _read();
    markRemote(animate: false);
    opening.value++;
  }

  // The app shortcuts sit on the full remote too, so their apps get a check like
  // any button
  Set<String> _onRemote() => {
    ...?request?.onRemote(),
    for (final app in client.loadShortcuts(tvId)) '${ButtonActions.appPrefix}${app.id}',
  };

  void markRemote({required bool animate, String? tapped}) =>
      marks.value = PickerMarks(_onRemote(), tapped: tapped, animate: animate);

  /// The data is not swapped under a moving page.
  set moving(bool value) {
    if (_moving == value) return;
    _moving = value;
    if (!value && !_disposed) data.value = _read();
  }

  /// The page was taken out without coming to rest. Nothing is published: the
  /// tree is being torn down.
  void removed() => _moving = false;

  String get title {
    final mode = request?.mode;
    if (mode is! PickSwap || mode.current.isEmpty) return 'Add a button';
    final name = nameOf(mode.current);
    return name == null ? 'Swap button' : 'Swap $name';
  }

  /// What the page calls the action [id].
  String? nameOf(String id) {
    final found = ActionFinder(
      client: client,
      tvId: tvId,
      layout: ButtonStore.load(client.prefs, tvId),
      hasIr: hasIr,
      installed: {for (final app in _lastList() ?? const <(String, String)>[]) app.$1: app.$2},
    ).resolve(id);
    return found.unknown ? null : found.action.name;
  }

  void pick(PickerEntry entry) {
    final current = request;
    if (current == null || _swapping) return;
    final named = entry.group == PickerGroup.apps || entry.id.startsWith(ButtonActions.inputPrefix);
    // The caller gives the haptic: it knows whether the button landed
    if (current.onPick(entry.id, named ? entry.name : null) == PickResult.rowFull) {
      note.value = PickerNote('This row is full. Six is the most.');
      return;
    }
    markRemote(animate: true, tapped: entry.id);
    if (current.mode is PickSwap) {
      _swapping = true;
      // Long enough to see which tile was taken
      _seen = Timer(const Duration(milliseconds: 110), () => close?.call());
      return;
    }
    final takeBack = current.onUndo;
    note.value = PickerNote(
      '${entry.called} is on your remote',
      entry: entry,
      undo: takeBack == null
          ? null
          : () {
              Haptics.light();
              takeBack();
              markRemote(animate: true);
              note.value = PickerNote('Removed');
            },
    );
  }

  // ---------------------------------------------------------------------
  // What the TV has
  // ---------------------------------------------------------------------

  /// The TV's apps as it last listed them, so the page is complete before it
  /// answers.
  List<(String, String)>? _lastList() {
    final saved = client.prefs.getString(_cacheKey);
    if (saved == null) return null;
    try {
      return [
        for (final app in jsonDecode(saved) as List<dynamic>)
          ((app as Map<String, dynamic>)['id'] as String, app['title'] as String),
      ];
    } catch (_) {
      return null;
    }
  }

  PickerData _read() {
    final offline = tvId != null && tvId == _silentTv;
    final shortcuts = client.loadShortcuts(tvId);
    final listed = offline ? null : _lastList();
    final List<(String, String)> apps;
    if (listed != null) {
      // The person's own shortcuts first, then the rest by name as the TV list
      // comes
      final here = {for (final app in listed) app.$1: app};
      final first = [for (final app in shortcuts) ?here[app.id]];
      final taken = first.toSet();
      apps = [...first, ...listed.where((app) => !taken.contains(app))];
    } else {
      final titles = <String, String>{
        for (final e in ButtonStore.load(client.prefs, tvId).names.entries)
          if (e.key.startsWith(ButtonActions.appPrefix)) e.key.substring(ButtonActions.appPrefix.length): e.value,
        for (final app in _lastList() ?? const <(String, String)>[]) app.$1: app.$2,
      };
      for (final app in shortcuts) {
        titles.putIfAbsent(app.id, () => app.title);
      }
      final ids = {
        for (final app in shortcuts) app.id,
        for (final id in request?.onRemote() ?? const <String>[])
          if (id.startsWith(ButtonActions.appPrefix)) id.substring(ButtonActions.appPrefix.length),
      };
      apps = [
        for (final id in ids)
          if (titles[id] case final title?) (id, title),
      ];
    }
    return PickerData(
      tvName: TvStore.activeName(client.prefs),
      apps: apps,
      offline: offline,
      inputs: [for (final input in inputChoices(client.cachedInputs(tvId))) (input.id, input.label)],
      pictureModes: PictureModeMemory(client.prefs, tvId).known,
    );
  }

  List<PickerEntry> entriesOf(PickerData data) => PickerCatalog.build(
    apps: data.apps,
    inputs: data.inputs,
    pictureModes: data.pictureModes,
    soundModes: WebOsClient.soundModes,
    hasIr: hasIr,
  );

  Future<void> refresh() async {
    // Only the active TV can be asked
    if (_fetching || _disposed || TvStore.activeId(client.prefs) != tvId) return;
    _fetching = true;
    try {
      final (apps, error) = await client.listApps();
      final failed = error != null || apps.isEmpty;
      if (TvStore.activeId(client.prefs) != tvId) return;
      if (!failed) {
        await client.getInputs();
        await client.prefs.setString(
          _cacheKey,
          jsonEncode([for (final app in apps) {'id': app.id, 'title': app.title}]),
        );
      }
      if (_disposed) return;
      if (failed) {
        _silentTv = tvId;
      } else if (_silentTv == tvId) {
        _silentTv = null;
      }
      if (!failed) onApps?.call(apps);
      if (!_moving) data.value = _read();
      // Icons give the unbranded apps their colour, and the remote its picture of
      // a picked app
      if (!failed) unawaited(client.cacheMissingIcons(apps, onCached: (_) => _iconArrived()));
    } finally {
      _fetching = false;
    }
  }

  // A TV full of apps sends many icons at once; the tiles are repainted together
  void _iconArrived() {
    if (_disposed) return;
    _iconTimer ??= Timer(const Duration(milliseconds: 250), () {
      _iconTimer = null;
      if (!_disposed) icons.value++;
    });
  }

  @visibleForTesting
  static void forgetSilentTv() => _silentTv = null;

  void dispose() {
    _disposed = true;
    _seen?.cancel();
    _iconTimer?.cancel();
  }
}
