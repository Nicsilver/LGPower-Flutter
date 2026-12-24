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

/// Which layout each saved TV uses, behind the experimental switch.
class LayoutStore {
  LayoutStore._();

  static const _feature = 'remote_layouts';
  static const _layout = 'remote_layout';
  static const _left = 'remote_layout_left';

  /// Saved as `<key>_<tv id>`, the way shortcuts are; [TvStore.remove] drops
  /// them with the TV.
  static const perTvKeys = [_layout, _left];

  /// The TV showing the full remote for now. Held in memory only, so the next
  /// app start forgets it.
  static String? fullForNow;

  static bool featureOn(Prefs prefs) => prefs.getBool(_feature) ?? false;

  static void setFeatureOn(Prefs prefs, bool on) {
    fullForNow = null;
    prefs.setBool(_feature, on);
  }

  /// The saved choice, which is kept while the feature is off.
  static RemoteLayout chosen(Prefs prefs, String? tvId) =>
      tvId == null ? RemoteLayout.full : RemoteLayout.of(prefs.getString('${_layout}_$tvId'));

  static void choose(Prefs prefs, String tvId, RemoteLayout layout) {
    fullForNow = null;
    prefs.setString('${_layout}_$tvId', layout.id);
  }

  static bool leftHanded(Prefs prefs, String? tvId) =>
      tvId != null && (prefs.getBool('${_left}_$tvId') ?? false);

  static void setLeftHanded(Prefs prefs, String tvId, bool left) {
    prefs.setBool('${_left}_$tvId', left);
  }

  /// What the active TV's choice amounts to right now, ignoring [fullForNow].
  static RemoteLayout active(Prefs prefs) =>
      featureOn(prefs) ? chosen(prefs, TvStore.activeId(prefs)) : RemoteLayout.full;

  /// What the remote screen draws.
  static RemoteLayout shown(Prefs prefs) {
    // Belongs to one visit to one TV: switching away ends it
    if (fullForNow != TvStore.activeId(prefs)) fullForNow = null;
    return fullForNow != null ? RemoteLayout.full : active(prefs);
  }

  /// What the Experimental page says once the switch is off and a TV had picked
  /// a layout.
  static String? switchedOffNote(Prefs prefs) {
    if (featureOn(prefs)) return null;
    final had = [
      for (final tv in TvStore.list(prefs))
        if (chosen(prefs, tv.id) != RemoteLayout.full) (tv.name, chosen(prefs, tv.id)),
    ];
    return switch (had) {
      [] => null,
      [(final name, final layout)] =>
        '$name is back on the full remote. Turn this on again to get ${layout.label} back.',
      _ => 'All TVs are back on the full remote. Turn this on again to get your layouts back.',
    };
  }
}
