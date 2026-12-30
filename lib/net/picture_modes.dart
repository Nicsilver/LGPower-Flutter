/// The picture modes a TV's own menu offers. The TV refuses to list them and
/// accepts an id it does not have without complaint, so the list is picked from
/// the model year: a wrong entry is a button that silently does nothing. A mode
/// the TV is seen in that the list lacks is kept for that TV.
library;

import '../core/prefs.dart';
import 'typing_support.dart';

typedef PictureMode = (String id, String label);

const _modelKey = 'tv_model';
const _osReleaseKey = 'tv_os';
const _learnedKey = 'tv_modes';
const perTvPictureKeys = [_modelKey, _osReleaseKey, _learnedKey];

// SDR ids only; HDR and Dolby Vision signals have their own id groups (hdr*,
// dolbyHdr*, technicolorHdr*).
const PictureMode _vivid = ('vivid', 'Vivid');
const PictureMode _standard = ('normal', 'Standard');
const PictureMode _eco = ('eco', 'Eco');
const PictureMode _cinema = ('cinema', 'Cinema');
const PictureMode _sports = ('sports', 'Sports');
const PictureMode _game = ('game', 'Game');
const PictureMode _filmMaker = ('filmMaker', 'Filmmaker Mode');
const PictureMode _technicolor = ('technicolor', 'Technicolor Expert');
const PictureMode _isfBright = ('expert1', 'ISF Expert (Bright Room)');
const PictureMode _isfDark = ('expert2', 'ISF Expert (Dark Room)');
const PictureMode _personalized = ('personalized', 'Personalized Picture');

/// 2021 to 2025, and any TV that cannot be placed.
const List<PictureMode> _modern = [
  _vivid, _standard, _eco, _cinema,
  ('expert1', 'Expert (Bright Room)'),
  ('expert2', 'Expert (Dark Room)'),
  ('game', 'Game Optimizer'),
  _filmMaker, _sports,
];
// 2026 menus have Personalized Picture where Sports used to be.
final List<PictureMode> _y2026 = [
  for (final m in _modern)
    if (m != _sports) m,
  _personalized,
];
const List<PictureMode> _y2018to19 = [
  _vivid, _standard, _eco, _cinema, _sports, _game, _isfBright, _isfDark,
];
const List<PictureMode> _y2018to19Technicolor = [
  _vivid, _standard, _eco, _cinema, _sports, _game, _technicolor, _isfBright, _isfDark,
];
const List<PictureMode> _y2020 = [
  _vivid, _standard, _eco, _cinema, _sports, _game, _filmMaker, _isfBright, _isfDark,
];

// OLED55B9SLA, OLED65CXPUA: series letter then year digit, X for 2020.
final _oled = RegExp(r'^OLED\d{2}[BCEGRWZ]([89X])');
// 43UK6300PLB, 55SM8600PUA: two letters after the size give the year.
final _lcd = RegExp(r'^\d{2}(UK|LK|SK|UM|LM|SM|UN)(\d)');
// 55NANO906NA, 65NANO81ANA: the 2020 letter N sits next to last.
final _nano2020 = RegExp(r'^\d{2}NANO\d{2,3}[A-Z]?N[A-Z]$');
// No W6 existed in 2016, while B6, C6 and G6 name both a 2016 and a 2026 set.
final _oledW6 = RegExp(r'^OLED\d{2}W6');
final _oled6 = RegExp(r'^OLED\d{2}[BCG]6');
// 65QNED86B6B, 43NU700BPUC, 86MRGB96B6B, 65LX7BPUA: B is the 2026 letter.
final _lcd2026 = RegExp(r'^\d{2,3}(QNED\d{2}|NU\d{3}|MRGB\d{2}|LX7)B');

/// [model] is `modelName` from getSystemInfo, [software] the string
/// TypingSupport stored for the TV and [osRelease] the webOS version from its
/// greeting. [learned] ids missing from the list are appended.
List<PictureMode> pictureModesFor(
  String? model,
  String? software, {
  String? osRelease,
  List<String> learned = const [],
}) {
  final modes = _forTv(model, software, osRelease);
  return [
    ...modes,
    for (final id in learned)
      if (_isSdr(id) && !modes.any((m) => m.$1 == id)) (id, _labelFor(id)),
  ];
}

/// Whether only the webOS version can say which year [model] is, and none is
/// stored yet.
bool pictureModesNeedOsRelease(String? model, String? software, String? osRelease) =>
    _oled6.hasMatch(_normalized(model)) && _releaseVersion(osRelease) == null && _webOsVersion(software) == null;

/// What is remembered about the saved TV [tv] to choose its list.
class PictureModeMemory {
  PictureModeMemory(this._prefs, this._tv);

  // A TV that gave no version would otherwise cost the wait on every opening.
  static final _askedOsRelease = <String>{};

  final Prefs _prefs;
  final String? _tv;

  String _key(String name) => _tv == null ? name : '${name}_$_tv';

  String? get model => _prefs.getString(_key(_modelKey));

  bool get needsOsRelease => pictureModesNeedOsRelease(
      model, TypingSupport.softwareVersion(_prefs), _prefs.getString(_key(_osReleaseKey)));

  Future<void> noteModel(String name) async {
    final old = model;
    if (old == name) return;
    // The saved entry now points at another set.
    final stale = old == null
        ? const <String>[]
        : [_key(_osReleaseKey), _key(_learnedKey), ...TypingSupport.keysFor(_tv)];
    if (old != null) _askedOsRelease.remove(_tv ?? '');
    // No await in between: the picker may read these before the disk has them.
    await Future.wait([
      for (final key in stale) _prefs.remove(key),
      _prefs.setString(_key(_modelKey), name),
    ]);
  }

  Future<void> noteOsRelease(String release) => _prefs.setString(_key(_osReleaseKey), release);

  /// Runs [read] where only the webOS version can place this TV's model, at
  /// most once per app run.
  Future<void> askOsRelease(Future<String?> Function() read) async {
    if (!needsOsRelease || !_askedOsRelease.add(_tv ?? '')) return;
    final release = await read();
    if (release != null) await noteOsRelease(release);
  }

  List<String> get _learned => _prefs.getString(_key(_learnedKey))?.split(',') ?? const <String>[];

  /// The list as far as this TV has been heard from, without asking it.
  List<PictureMode> get known => pictureModesFor(
    model,
    TypingSupport.softwareVersion(_prefs),
    osRelease: _prefs.getString(_key(_osReleaseKey)),
    learned: _learned,
  );

  /// The list for this TV, which must be the active one, after remembering a
  /// [current] mode it lacks.
  Future<List<PictureMode>> modesFor(String? current) async {
    final learned = _learned;
    final modes = known;
    if (current == null || current.isEmpty || !_isSdr(current) || modes.any((m) => m.$1 == current)) {
      return modes;
    }
    await _prefs.setString(_key(_learnedKey), [...learned, current].join(','));
    return [...modes, (current, _labelFor(current))];
  }
}

String _normalized(String? model) => (model ?? '').trim().toUpperCase();

List<PictureMode> _forTv(String? model, String? software, String? osRelease) {
  final webOs = _releaseVersion(osRelease) ?? _webOsVersion(software);
  final name = _normalized(model);
  // No 2016 set got past webOS 3.
  final newer = webOs != null && webOs >= 60;
  if (_oledW6.hasMatch(name) || _lcd2026.hasMatch(name) || (newer && _oled6.hasMatch(name))) {
    return _y2026;
  }
  // No 2018-2020 set ever got webOS 6, so this also catches newer sets that
  // reuse an older LCD code.
  if (newer) return _modern;

  final oled = _oled.firstMatch(name);
  if (oled != null) return oled[1] == 'X' ? _y2020 : _y2018to19Technicolor;
  final lcd = _lcd.firstMatch(name);
  if (lcd != null) {
    final code = lcd[1]!;
    if (code == 'UN') return _y2020;
    // Of the LCDs only the premium lines carry Technicolor.
    final premium = (code == 'SK' || code == 'SM') && lcd[2]!.compareTo('8') >= 0;
    return premium ? _y2018to19Technicolor : _y2018to19;
  }
  if (_nano2020.hasMatch(name)) return _y2020;

  if (webOs == null || webOs < 40) return _modern;
  return webOs < 50 ? _y2018to19 : _y2020;
}

/// `11.2.0` as major*10+minor.
int? _releaseVersion(String? release) {
  final m = release == null ? null : RegExp(r'^(\d+)\.(\d)').firstMatch(release);
  return m == null ? null : int.parse(m[1]!) * 10 + int.parse(m[2]!);
}

/// `webOSTV 4.5 ...` or `<firmware> <sdkVersion>` as major*10+minor.
int? _webOsVersion(String? software) {
  if (software == null) return null;
  final m = RegExp(r'^webOSTV (\d+)(?:\.(\d))?').firstMatch(software) ??
      RegExp(r'^\d+\.\d+\.\d+ (\d+)\.(\d)\.\d+$').firstMatch(software);
  if (m == null) return null;
  return int.parse(m[1]!) * 10 + int.parse(m[2] ?? '0');
}

// hdrEffect is named like the HDR group but is a mode for SDR signals on
// 2018-2020 sets.
bool _isSdr(String id) =>
    id == 'hdrEffect' || !(id.startsWith('hdr') || id.startsWith('dolby') || id.startsWith('technicolorHdr'));

String _labelFor(String id) {
  for (final m in [..._y2026, ..._modern, ..._y2018to19Technicolor]) {
    if (m.$1 == id) return m.$2;
  }
  if (id == 'hdrEffect') return 'HDR Effect';
  final spaced = id.replaceAllMapped(RegExp(r'([a-z])([A-Z0-9])'), (m) => '${m[1]} ${m[2]}');
  return spaced[0].toUpperCase() + spaced.substring(1);
}
