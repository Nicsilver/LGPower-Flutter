/// The picture modes a TV's own menu offers. The TV refuses to list them and
/// accepts an id it does not have without complaint, so the list is picked from
/// the model year: a wrong entry is a button that silently does nothing.
library;

typedef PictureMode = (String id, String label);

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

/// 2021 and newer, and any TV that cannot be placed.
const List<PictureMode> _modern = [
  _vivid, _standard, _eco, _cinema,
  ('expert1', 'Expert (Bright Room)'),
  ('expert2', 'Expert (Dark Room)'),
  ('game', 'Game Optimizer'),
  _filmMaker, _sports,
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

/// [model] is `modelName` from getSystemInfo, [software] the string
/// TypingSupport stored for the TV, used only when the model says nothing.
/// A [current] mode missing from the list is appended.
List<PictureMode> pictureModesFor(String? model, String? software, [String? current]) {
  final modes = _forTv(model, software);
  if (current == null || current.isEmpty || modes.any((m) => m.$1 == current) || _isHdr(current)) {
    return modes;
  }
  return [...modes, (current, _labelFor(current))];
}

List<PictureMode> _forTv(String? model, String? software) {
  final webOs = _webOsVersion(software);
  // No 2018-2020 set ever got webOS 6, so this also catches newer sets that
  // reuse an older LCD code.
  if (webOs != null && webOs >= 60) return _modern;
  final name = (model ?? '').trim().toUpperCase();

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

/// `webOSTV 4.5 ...` or `<firmware> <sdkVersion>` as major*10+minor.
int? _webOsVersion(String? software) {
  if (software == null) return null;
  final m = RegExp(r'^webOSTV (\d+)(?:\.(\d))?').firstMatch(software) ??
      RegExp(r'^\d+\.\d+\.\d+ (\d+)\.(\d)\.\d+$').firstMatch(software);
  if (m == null) return null;
  return int.parse(m[1]!) * 10 + int.parse(m[2] ?? '0');
}

bool _isHdr(String id) =>
    id.startsWith('hdr') || id.startsWith('dolby') || id.startsWith('technicolorHdr');

String _labelFor(String id) {
  for (final m in [..._modern, ..._y2018to19Technicolor]) {
    if (m.$1 == id) return m.$2;
  }
  if (id == 'personalized') return 'Personalized Picture';
  final spaced = id.replaceAllMapped(RegExp(r'([a-z])([A-Z0-9])'), (m) => '${m[1]} ${m[2]}');
  return spaced[0].toUpperCase() + spaced.substring(1);
}
