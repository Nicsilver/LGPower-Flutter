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

  test('whoever had the old switch on keeps their choices', () {
    final a = tv('Living room', '10.0.0.1');
    final b = tv('Bedroom', '10.0.0.2');
    prefs.setBool('remote_layouts', true);
    prefs.setString('remote_layout_${a.id}', 'slabs');
    prefs.setBool('remote_layout_left_${a.id}', true);
    prefs.setString('remote_layout_${b.id}', 'big');
    expect(LayoutStore.shown(prefs), RemoteLayout.bigDial);
    expect(LayoutStore.chosen(prefs, a.id), RemoteLayout.slabs);
    expect(LayoutStore.leftHanded(prefs, a.id), isTrue);
    expect(prefs.containsKey('remote_layouts'), isFalse);
  });

  test('whoever had the old switch off stays on the full remote until picking', () {
    final a = tv('Living room', '10.0.0.1');
    final b = tv('Bedroom', '10.0.0.2');
    prefs.setBool('remote_layouts', false);
    prefs.setString('remote_layout_${a.id}', 'slabs');
    prefs.setString('remote_layout_${b.id}', 'big');
    expect(LayoutStore.shown(prefs), RemoteLayout.full);
    expect(LayoutStore.chosen(prefs, a.id), RemoteLayout.full);
    expect(LayoutStore.anyInUse(prefs), isFalse);
    LayoutStore.choose(prefs, a.id, RemoteLayout.touch);
    expect(LayoutStore.chosen(prefs, a.id), RemoteLayout.touch);
    expect(LayoutStore.anyInUse(prefs), isTrue);
  });

  test('a choice made before anything was read survives the old switch', () {
    final a = tv('Living room', '10.0.0.1');
    prefs.setBool('remote_layouts', false);
    LayoutStore.choose(prefs, a.id, RemoteLayout.slabs);
    expect(LayoutStore.shown(prefs), RemoteLayout.slabs);
  });

  test('an install from before saved TVs starts on the full remote', () {
    prefs.setTvIp('10.0.0.1');
    prefs.setClientKey('k');
    expect(LayoutStore.shown(prefs), RemoteLayout.full);
    final id = TvStore.activeId(prefs)!;
    expect(LayoutStore.leftHanded(prefs, id), isFalse);
    LayoutStore.choose(prefs, id, RemoteLayout.bigDial);
    expect(LayoutStore.shown(prefs), RemoteLayout.bigDial);
  });

  test('no TV and an unknown id are the full remote', () {
    expect(LayoutStore.shown(prefs), RemoteLayout.full);
    final a = tv('Living room', '10.0.0.1');
    prefs.setString('remote_layout_${a.id}', 'from-a-newer-build');
    expect(LayoutStore.shown(prefs), RemoteLayout.full);
  });

  test('each TV has its own and switching follows', () {
    final a = tv('Living room', '10.0.0.1');
    final b = tv('Bedroom', '10.0.0.2');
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
    LayoutStore.fullForNow = a.id;
    LayoutStore.choose(prefs, a.id, RemoteLayout.slabs);
    expect(LayoutStore.shown(prefs), RemoteLayout.slabs);
  });
}
