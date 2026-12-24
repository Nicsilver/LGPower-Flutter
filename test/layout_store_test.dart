import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lgpower/core/layout_store.dart';
import 'package:lgpower/core/prefs.dart';
import 'package:lgpower/core/tv_store.dart';

void main() {
  late Prefs prefs;

  setUp(() async {
    LayoutStore.fullForNow = null;
    SharedPreferences.setMockInitialValues({});
    prefs = await Prefs.load();
  });

  Tv tv(String name, String ip) {
    prefs.setTvIp(ip);
    prefs.setClientKey('k-$name');
    return TvStore.addFromLive(prefs, name);
  }

  test('a feature that is off shows the full remote and keeps the choice', () {
    final a = tv('Living room', '10.0.0.1');
    LayoutStore.choose(prefs, a.id, RemoteLayout.slabs);
    expect(LayoutStore.shown(prefs), RemoteLayout.full);
    LayoutStore.setFeatureOn(prefs, true);
    expect(LayoutStore.shown(prefs), RemoteLayout.slabs);
    LayoutStore.setFeatureOn(prefs, false);
    expect(LayoutStore.shown(prefs), RemoteLayout.full);
    expect(LayoutStore.chosen(prefs, a.id), RemoteLayout.slabs);
  });

  test('an install from before saved TVs starts on the full remote', () {
    prefs.setTvIp('10.0.0.1');
    prefs.setClientKey('k');
    LayoutStore.setFeatureOn(prefs, true);
    expect(LayoutStore.shown(prefs), RemoteLayout.full);
    final id = TvStore.activeId(prefs)!;
    expect(LayoutStore.leftHanded(prefs, id), isFalse);
    LayoutStore.choose(prefs, id, RemoteLayout.bigDial);
    expect(LayoutStore.shown(prefs), RemoteLayout.bigDial);
  });

  test('no TV and an unknown id are the full remote', () {
    LayoutStore.setFeatureOn(prefs, true);
    expect(LayoutStore.shown(prefs), RemoteLayout.full);
    final a = tv('Living room', '10.0.0.1');
    prefs.setString('remote_layout_${a.id}', 'from-a-newer-build');
    expect(LayoutStore.shown(prefs), RemoteLayout.full);
  });

  test('each TV has its own and switching follows', () {
    final a = tv('Living room', '10.0.0.1');
    final b = tv('Bedroom', '10.0.0.2');
    LayoutStore.setFeatureOn(prefs, true);
    LayoutStore.choose(prefs, a.id, RemoteLayout.slabs);
    LayoutStore.setLeftHanded(prefs, a.id, true);
    expect(LayoutStore.shown(prefs), RemoteLayout.full); // a newly added TV
    TvStore.switchTo(prefs, a.id);
    expect(LayoutStore.shown(prefs), RemoteLayout.slabs);
    expect(LayoutStore.leftHanded(prefs, a.id), isTrue);
    expect(LayoutStore.leftHanded(prefs, b.id), isFalse);
  });

  test('renaming keeps the choice and removing drops it', () {
    final a = tv('Living room', '10.0.0.1');
    final b = tv('Bedroom', '10.0.0.2');
    LayoutStore.choose(prefs, a.id, RemoteLayout.slabs);
    LayoutStore.choose(prefs, b.id, RemoteLayout.bigDial);
    LayoutStore.setLeftHanded(prefs, b.id, true);
    TvStore.rename(prefs, a.id, 'Den');
    expect(LayoutStore.chosen(prefs, a.id), RemoteLayout.slabs);
    TvStore.remove(prefs, b.id);
    expect(LayoutStore.chosen(prefs, a.id), RemoteLayout.slabs);
    for (final key in LayoutStore.perTvKeys) {
      expect(prefs.containsKey('${key}_${b.id}'), isFalse);
    }
  });

  test('the full remote for now lasts until the TV is switched', () {
    final a = tv('Living room', '10.0.0.1');
    final b = tv('Bedroom', '10.0.0.2');
    LayoutStore.setFeatureOn(prefs, true);
    LayoutStore.choose(prefs, a.id, RemoteLayout.slabs);
    LayoutStore.choose(prefs, b.id, RemoteLayout.bigDial);
    LayoutStore.fullForNow = b.id;
    expect(LayoutStore.shown(prefs), RemoteLayout.full);
    expect(LayoutStore.active(prefs), RemoteLayout.bigDial); // what "Back to" names
    TvStore.switchTo(prefs, a.id);
    expect(LayoutStore.shown(prefs), RemoteLayout.slabs);
    TvStore.switchTo(prefs, b.id);
    expect(LayoutStore.shown(prefs), RemoteLayout.bigDial);
  });

  test('picking a layout ends the full remote for now', () {
    final a = tv('Living room', '10.0.0.1');
    LayoutStore.setFeatureOn(prefs, true);
    LayoutStore.fullForNow = a.id;
    LayoutStore.choose(prefs, a.id, RemoteLayout.slabs);
    expect(LayoutStore.shown(prefs), RemoteLayout.slabs);
  });

  test('the note names what was switched off', () {
    final a = tv('LG TV', '10.0.0.1');
    expect(LayoutStore.switchedOffNote(prefs), isNull);
    LayoutStore.choose(prefs, a.id, RemoteLayout.slabs);
    expect(
      LayoutStore.switchedOffNote(prefs),
      'LG TV is back on the full remote. Turn this on again to get Slabs back.',
    );
    final b = tv('Bedroom', '10.0.0.2');
    LayoutStore.choose(prefs, b.id, RemoteLayout.bigDial);
    expect(
      LayoutStore.switchedOffNote(prefs),
      'All TVs are back on the full remote. Turn this on again to get your layouts back.',
    );
    LayoutStore.setFeatureOn(prefs, true);
    expect(LayoutStore.switchedOffNote(prefs), isNull);
  });
}
