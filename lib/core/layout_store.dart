import 'prefs.dart';
import 'tv_store.dart';

/// The remotes a TV can be shown with, in the order the Layout page lists them.
/// [full] is the main screen itself; every other one is built by `layoutBody`.
/// The ids are what gets saved, shared with the Android app.
enum RemoteLayout {
  full('full', 'Full remote'),
  bigDial('big', 'Big dial'),
  slabs('slabs', 'Slabs'),
  streaming('stream', 'Streaming'),
  oneHand('hand', 'One hand', hasThumbSide: true),
  liveTv('live', 'Live TV'),
  touch('touch', 'Touch');

  const RemoteLayout(this.id, this.label, {this.hasThumbSide = false});

  final String id;
  final String label;

  /// Whether the Layout page asks which thumb holds the phone.
  final bool hasThumbSide;

  static RemoteLayout of(String? id) => values.firstWhere((l) => l.id == id, orElse: () => full);
}

/// Which layout each saved TV uses.
class LayoutStore {
  LayoutStore._();

  static const _oldSwitch = 'remote_layouts';
  static const _layout = 'remote_layout';
  static const _left = 'remote_layout_left';

  /// Saved as `<key>_<tv id>`, the way shortcuts are; [TvStore.remove] drops
  /// them with the TV.
  static const perTvKeys = [_layout, _left];

  /// The TV showing the full remote for now. Held in memory only, so the next
  /// app start forgets it.
  static String? fullForNow;

  // Layouts were behind a switch up to 1.45, and a choice stayed saved while it
  // was off. Whoever had it off has been on the full remote, so their old
  // choices go instead of coming back unasked.
  static void _dropOldSwitch(Prefs prefs) {
    if (!prefs.containsKey(_oldSwitch)) return;
    final on = prefs.getBool(_oldSwitch) ?? false;
    prefs.remove(_oldSwitch);
    if (on) return;
    for (final tv in TvStore.list(prefs)) {
      prefs.remove('${_layout}_${tv.id}');
    }
  }

  static RemoteLayout chosen(Prefs prefs, String? tvId) {
    _dropOldSwitch(prefs);
    return tvId == null ? RemoteLayout.full : RemoteLayout.of(prefs.getString('${_layout}_$tvId'));
  }

  static void choose(Prefs prefs, String tvId, RemoteLayout layout) {
    _dropOldSwitch(prefs);
    fullForNow = null;
    prefs.setString('${_layout}_$tvId', layout.id);
  }

  static bool leftHanded(Prefs prefs, String? tvId) =>
      tvId != null && (prefs.getBool('${_left}_$tvId') ?? false);

  static void setLeftHanded(Prefs prefs, String tvId, bool left) {
    prefs.setBool('${_left}_$tvId', left);
  }

  /// What the active TV's choice amounts to right now, ignoring [fullForNow].
  static RemoteLayout active(Prefs prefs) => chosen(prefs, TvStore.activeId(prefs));

  /// Whether any saved TV shows something other than the full remote.
  static bool anyInUse(Prefs prefs) =>
      TvStore.list(prefs).any((tv) => chosen(prefs, tv.id) != RemoteLayout.full);

  /// What the remote screen draws.
  static RemoteLayout shown(Prefs prefs) {
    // Belongs to one visit to one TV: switching away ends it
    if (fullForNow != TvStore.activeId(prefs)) fullForNow = null;
    return fullForNow != null ? RemoteLayout.full : active(prefs);
  }
}
