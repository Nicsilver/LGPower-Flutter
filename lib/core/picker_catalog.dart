/// Everything the "Add a button" page lists, how it is searched and how its
/// tiles share a width. The same as `PickerData.kt` in the Android app.
library;

import 'dart:math' as math;

import 'button_actions.dart';
import 'input_choices.dart';

/// The sections of the page, in page order; each has a tab.
enum PickerGroup {
  numbers('Numbers'),
  apps('Apps'),
  channels('Channels'),
  playback('Playback'),
  sound('Sound'),
  picture('Picture'),
  inputs('Inputs'),
  colors('Colors'),
  panels('Panels'),
  tv('TV');

  const PickerGroup(this.title);

  final String title;
}

/// One thing on the page. [name] is what a screen reader and a search result
/// call it, [tile] what its tile says, [also] other words people look for it by.
/// [called] is its name on the remote, where the list has another.
class PickerEntry {
  const PickerEntry(this.id, this.group, this.name, {String? tile, this.sub, this.also = const [], String? called})
    : tile = tile ?? name,
      called = called ?? name;

  final String id;
  final PickerGroup group;
  final String name;
  final String tile;
  final String? sub;
  final List<String> also;
  final String called;
}

/// Everything a button can be, per section.
abstract final class PickerCatalog {
  static const numberPad = [
    'digit_1', 'digit_2', 'digit_3', 'digit_4', 'digit_5', 'digit_6', 'digit_7', 'digit_8', 'digit_9', //
    'dash', 'digit_0', 'channel_list',
  ];
  static const channelRocker = ['channel_up', 'channel_down'];
  static const channelSide = ['guide', 'info', 'live_tv', 'channel_list', 'subtitles'];
  static const playbackStrip = ['rewind', 'play', 'pause', 'forward', 'play_pause'];
  static const volumeRocker = ['volume_up', 'volume_down'];
  static const soundSide = ['mute', 'sound'];
  static const brightnessRocker = ['brightness_up', 'brightness_down'];
  static const pictureSide = ['picture', 'screen_off'];
  static const colorBars = ['red', 'green', 'yellow', 'blue'];
  static const panels = ['touchpad', 'keyboard', 'numpad', 'colors', 'media'];

  /// Up, left, OK, right, down: read row by row in the little dial.
  static const dial = ['up', 'left', 'ok', 'right', 'down'];

  static List<String> tvSide({required bool hasIr}) => [
    'power',
    if (hasIr) 'power_ir',
    'home',
    'back',
    'exit',
    'menu',
    'service_menu',
  ];

  static const _tiles = {
    'channel_up': 'Channel +',
    'channel_down': 'Channel −',
    'channel_list': 'Channels',
    'forward': 'Forward',
    'volume_up': 'Volume +',
    'volume_down': 'Volume −',
    'brightness_up': 'Brighter',
    'brightness_down': 'Darker',
    'dash': '–',
  };

  static const _names = {'dash': 'Dash', 'channel_list': 'Channels', 'forward': 'Forward'};

  static const _also = <String, List<String>>{
    'power': ['on off', 'standby', 'turn off', 'turn on'],
    'power_ir': ['infrared', 'blaster'],
    'screen_off': ['black screen', 'blank screen', 'display off'],
    'input': ['source', 'hdmi', 'input list'],
    'home': ['dashboard', 'start'],
    'menu': ['settings'],
    'back': ['return', 'previous'],
    'exit': ['close app', 'quit', 'leave'],
    'service_menu': ['factory', 'svc', 'repair'],
    'up': ['arrow up'],
    'down': ['arrow down'],
    'left': ['arrow left'],
    'right': ['arrow right'],
    'ok': ['enter', 'select', 'confirm'],
    'guide': ['tv guide', 'epg', 'programme', 'schedule', "what's on"],
    'info': ['information', 'about the programme', 'details'],
    'live_tv': ['television', 'antenna', 'tuner', 'broadcast'],
    'channel_list': ['channel list', 'list'],
    'channel_up': ['next channel', 'ch +', 'programme up'],
    'channel_down': ['previous channel', 'ch -', 'programme down'],
    'subtitles': ['captions', 'cc', 'text'],
    'dash': ['minus', 'hyphen', '-'],
    'play_pause': ['playback'],
    'rewind': ['skip back', 'backwards'],
    'forward': ['fast forward', 'skip ahead'],
    'mute': ['silence', 'quiet', 'sound off'],
    'volume_up': ['louder', 'vol +', 'sound up'],
    'volume_down': ['quieter', 'softer', 'vol -', 'sound down'],
    'sound': ['sound mode', 'audio'],
    'picture': ['picture mode', 'image'],
    'brightness_up': ['brightness up', 'backlight', 'lighter'],
    'brightness_down': ['brightness down', 'backlight', 'dim'],
    'touchpad': ['mouse', 'pointer', 'trackpad', 'cursor'],
    'keyboard': ['type', 'typing', 'write'],
    'numpad': ['number pad', 'keypad', 'digits'],
    'colors': ['colour keys', 'color buttons', 'teletext'],
    'media': ['media keys', 'playback keys'],
    'red': ['colour key', 'color key'],
    'green': ['colour key', 'color key'],
    'yellow': ['colour key', 'color key'],
    'blue': ['colour key', 'color key'],
  };

  static PickerEntry _fixed(PickerGroup group, String id) {
    final action = ButtonActions.fixed.firstWhere((a) => a.id == id);
    final digit = id.startsWith('digit_') ? int.tryParse(id.substring(6)) : null;
    if (digit != null) {
      return PickerEntry(
        id,
        group,
        '$digit',
        also: [action.name.toLowerCase(), 'number $digit'],
        called: action.name,
      );
    }
    final name = _names[id] ?? action.name;
    return PickerEntry(id, group, name, tile: _tiles[id] ?? name, also: _also[id] ?? const []);
  }

  /// The whole list, in the order a search shows equal matches. [apps] are id
  /// and title, [inputs] id and the TV's label, [pictureModes] the modes this TV
  /// has, [soundModes] id and label.
  static List<PickerEntry> build({
    List<(String, String)> apps = const [],
    List<(String, String)> inputs = const [],
    List<(String, String)> pictureModes = const [],
    List<(String, String)> soundModes = const [],
    required bool hasIr,
  }) {
    Iterable<PickerEntry> all(PickerGroup group, List<String> ids) => ids.map((id) => _fixed(group, id));
    return [
      ...all(PickerGroup.numbers, numberPad.where((id) => id != 'channel_list').toList()),
      for (final (id, title) in apps)
        PickerEntry(
          '${ButtonActions.appPrefix}$id',
          PickerGroup.apps,
          title,
          also: id == 'com.webos.app.browser' ? const ['internet', 'web browser'] : const [],
        ),
      ...all(PickerGroup.channels, [...channelRocker, ...channelSide]),
      ...all(PickerGroup.playback, playbackStrip),
      ...all(PickerGroup.sound, [...volumeRocker, ...soundSide]),
      for (final (mode, label) in soundModes)
        PickerEntry('${ButtonActions.soundPrefix}$mode', PickerGroup.sound, 'Sound: $label', tile: label),
      ...all(PickerGroup.picture, [...brightnessRocker, ...pictureSide]),
      for (final (mode, label) in pictureModes)
        PickerEntry('${ButtonActions.picturePrefix}$mode', PickerGroup.picture, 'Picture: $label', tile: label),
      const PickerEntry(
        'input',
        PickerGroup.inputs,
        'Input',
        tile: 'Input list',
        also: ['source', 'hdmi', 'input list'],
      ),
      for (final (id, label) in inputs) _input(id, label),
      ...all(PickerGroup.colors, colorBars),
      ...all(PickerGroup.panels, panels),
      ...all(PickerGroup.tv, [...tvSide(hasIr: hasIr), ...dial]),
    ];
  }

  static PickerEntry _input(String id, String label) {
    // The antenna is an app, so it has no port to be named by
    final port = id == liveTvApp ? label : id.replaceAll('_', ' ');
    String plain(String s) => s.replaceAll(' ', '').toLowerCase();
    return PickerEntry(
      '${ButtonActions.inputPrefix}$id',
      PickerGroup.inputs,
      label,
      tile: port,
      sub: plain(label) == plain(port) ? null : label,
      also: [port, 'input', 'source'],
    );
  }
}

/// One search result; [alias] is the other word it was found by, when that is
/// why.
class PickerHit {
  const PickerHit(this.entry, this.rank, [this.alias]);

  final PickerEntry entry;
  final int rank;
  final String? alias;
}

final _spaces = RegExp(r'\s+');
final _between = RegExp(r'[ :/]');

/// Best first: the name starts with it, a word of the name does, the name holds
/// it, the line under the tile does, another word for it does, or every typed
/// word starts some word about the entry.
List<PickerHit> searchButtons(List<PickerEntry> entries, String query) {
  final q = query.trim().toLowerCase().replaceAll(_spaces, ' ');
  if (q.isEmpty) return const [];
  Iterable<String> words(String text) => text.toLowerCase().split(_between).where((w) => w.isNotEmpty);
  bool startsWord(String text) => words(text).any((w) => w.startsWith(q)) || text.toLowerCase().startsWith(q);

  final hits = <PickerHit>[];
  for (final entry in entries) {
    final names = [entry.name, entry.tile];
    final alias = entry.also
        .where((a) => startsWord(a) || (q.length > 2 && a.toLowerCase().contains(q)))
        .firstOrNull;
    final int rank;
    if (names.any((n) => n.toLowerCase().startsWith(q))) {
      rank = 0;
    } else if (names.any(startsWord)) {
      rank = 1;
    } else if (names.any((n) => n.toLowerCase().contains(q))) {
      rank = 2;
    } else if (entry.sub != null && startsWord(entry.sub!)) {
      rank = 3;
    } else if (alias != null) {
      rank = 4;
    } else {
      final about = [...names, ?entry.sub, entry.group.title, ...entry.also].expand(words).toList();
      if (!q.split(' ').every((token) => about.any((w) => w.startsWith(token)))) continue;
      rank = 5;
    }
    hits.add(PickerHit(entry, rank, rank == 4 ? alias : null));
  }
  // List.sort is not stable, and equal matches keep the page's order
  return [for (var r = 0; r <= 5; r++) ...hits.where((h) => h.rank == r)];
}

double _channel(int value) {
  final c = value / 255;
  return c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
}

/// How much white text stands out on [argb], by the WCAG ratio.
double contrastWithWhite(int argb) {
  final luminance =
      0.2126 * _channel(argb >> 16 & 0xFF) + 0.7152 * _channel(argb >> 8 & 0xFF) + 0.0722 * _channel(argb & 0xFF);
  return 1.05 / (luminance + 0.05);
}

/// [argb], darkened only as far as white text on it needs to stay readable.
int readableUnderWhite(int argb) {
  var out = argb | 0xFF000000;
  while (contrastWithWhite(out) < 4.5) {
    final r = ((out >> 16 & 0xFF) * 0.92).toInt();
    final g = ((out >> 8 & 0xFF) * 0.92).toInt();
    final b = ((out & 0xFF) * 0.92).toInt();
    out = 0xFF000000 | r << 16 | g << 8 | b;
  }
  return out;
}

/// Column widths for [available] room, or null when they do not fit in this many
/// columns. [want] is each column's widest one-line content, [least] what it
/// needs when its text wraps. Even columns unless [bySize], which lets a column
/// with longer words be the wider one to keep them on one line. Without [wrap]
/// only widths that keep every text on one line count.
List<double>? fitColumns(
  double available,
  double gap,
  List<double> want,
  List<double> least, {
  required bool bySize,
  bool wrap = true,
}) {
  final n = want.length;
  final inner = available - gap * (n - 1);
  final even = inner / n;
  List<double> evened() => List.filled(n, even);
  List<double> grown(List<double> base) {
    final spare = inner - base.fold(0.0, (a, b) => a + b);
    return [for (final w in base) w + spare / n];
  }

  double sum(List<double> list) => list.fold(0.0, (a, b) => a + b);
  if (want.every((w) => w <= even)) return evened();
  if (bySize && sum(want) <= inner) return grown(want);
  if (!wrap) return null;
  if (least.every((w) => w <= even)) return evened();
  if (bySize && sum(least) <= inner) return grown(least);
  return null;
}
