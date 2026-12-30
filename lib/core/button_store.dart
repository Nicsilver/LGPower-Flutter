import 'dart:convert';

import 'button_actions.dart';
import 'button_layout.dart';
import 'prefs.dart';

/// The full remote's buttons as saved on the phone, one [ButtonLayout] per TV.
class ButtonStore {
  ButtonStore._();

  /// The format, shared with the Android app.
  static const version = 1;

  static const _layout = 'button_layout';
  static const _editing = 'edit_buttons';
  static const _locked = 'lock_buttons';

  /// Saved as `<key>_<tv id>`, the way shortcuts are; [TvStore.remove] drops
  /// them with the TV.
  static const perTvKeys = [_layout, 'picker_apps'];

  static bool editingOn(Prefs prefs) => prefs.getBool(_editing) ?? false;

  static void setEditingOn(Prefs prefs, bool on) {
    prefs.setBool(_editing, on);
  }

  static bool locked(Prefs prefs) => prefs.getBool(_locked) ?? false;

  static void setLocked(Prefs prefs, bool on) {
    prefs.setBool(_locked, on);
  }

  /// Whether the remote itself leads to the editor; the row in Settings does
  /// even while locked.
  static bool remoteEdits(Prefs prefs) => editingOn(prefs) && !locked(prefs);

  /// What the remote draws: an edited layout only while editing is switched on.
  static ButtonLayout shown(Prefs prefs, String? tvId) =>
      editingOn(prefs) ? load(prefs, tvId) : ButtonLayout.defaults;

  static ButtonLayout load(Prefs prefs, String? tvId) =>
      decode(tvId == null ? null : prefs.getString('${_layout}_$tvId'));

  /// The default is not written, so a TV on it follows the default if that ever
  /// changes.
  static void save(Prefs prefs, String tvId, ButtonLayout layout) {
    final key = '${_layout}_$tvId';
    if (layout.sameIds(ButtonLayout.defaults)) {
      prefs.remove(key);
    } else {
      prefs.setString(key, encode(layout));
    }
  }

  static void reset(Prefs prefs, String tvId) {
    prefs.remove('${_layout}_$tvId');
  }

  static String encode(ButtonLayout layout) {
    final ids = layout.ids.toSet();
    return jsonEncode({
      'v': version,
      'top': layout.top,
      'dial': layout.dial,
      'bottom': layout.bottom,
      'names': {
        for (final e in layout.names.entries)
          if (ids.contains(e.key)) e.key: e.value,
      },
    });
  }

  /// Reads whatever is there, also from a newer version: a part that cannot be
  /// read is the default's, unknown ids are kept as they are, and Power is put
  /// back if it is missing.
  static ButtonLayout decode(String? saved) {
    final fallback = ButtonLayout.defaults;
    Object? json;
    try {
      json = saved == null ? null : jsonDecode(saved);
    } on FormatException {
      json = null;
    }
    if (json is! Map) return fallback;

    List<String> strings(List<Object?> list) => [for (final e in list) e is String ? e : ''];

    // A longer row than this version can draw wraps onto more rows, so nothing
    // is lost
    List<List<String>> rows(String key, List<List<String>> otherwise) {
      final list = (json as Map)[key];
      if (list is! List) return otherwise;
      final read = <List<String>>[];
      for (final row in list.whereType<List<Object?>>()) {
        final ids = [for (final id in strings(row)) if (id.isNotEmpty) id];
        if (ids.isEmpty) read.add([]);
        for (var from = 0; from < ids.length; from += ButtonLayout.maxPerRow) {
          read.add(ids.skip(from).take(ButtonLayout.maxPerRow).toList());
        }
      }
      return read.isEmpty ? [[]] : read;
    }

    final places = json['dial'];
    final dial = places is List
        ? () {
            final read = strings(places);
            return [for (var i = 0; i < ButtonLayout.dialSize; i++) i < read.length ? read[i] : ''];
          }()
        : fallback.dial;
    final names = json['names'];
    final top = rows('top', fallback.top);
    final bottom = rows('bottom', fallback.bottom);

    final hasPower = [...top, ...bottom, dial].any((row) => row.contains(ButtonActions.power));
    if (!hasPower) {
      if (top.first.length < ButtonLayout.maxPerRow) {
        top[0] = [ButtonActions.power, ...top[0]];
      } else {
        top.insert(0, [ButtonActions.power]);
      }
    }
    return ButtonLayout(
      top: top,
      dial: dial,
      bottom: bottom,
      names: {
        if (names is Map)
          for (final e in names.entries)
            if (e.value case final String name) e.key as String: name,
      },
    );
  }
}
