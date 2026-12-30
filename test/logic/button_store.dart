import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lgpower/core/button_layout.dart';
import 'package:lgpower/core/button_store.dart';
import 'package:lgpower/core/prefs.dart';
import 'package:lgpower/core/tv_store.dart';

void main() {
  late Prefs prefs;
  final base = ButtonLayout.defaults;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await Prefs.load();
  });

  Tv tv(String name, String ip) {
    prefs.setTvIp(ip);
    prefs.setClientKey('k-$name');
    return TvStore.addFromLive(prefs, name);
  }

  Future<Set<String>> keys() async => (await SharedPreferences.getInstance()).getKeys();

  test('nothing saved is the default and saving the default writes nothing', () async {
    final a = tv('Living room', '10.0.0.1');
    final before = await keys();
    expect(ButtonStore.load(prefs, a.id), base);
    expect(ButtonStore.load(prefs, null), base);
    ButtonStore.save(prefs, a.id, base);
    expect(await keys(), before);
  });

  test('each TV keeps its own until reset or removed', () async {
    final a = tv('Living room', '10.0.0.1');
    final b = tv('Bedroom', '10.0.0.2');
    final mine = base.replace(const ButtonPos.top(2), 'app:netflix', 'Netflix').remove(const ButtonPos.dial(1));
    ButtonStore.save(prefs, a.id, mine);
    expect(ButtonStore.load(prefs, a.id), mine);
    expect(ButtonStore.load(prefs, b.id), base);
    ButtonStore.reset(prefs, a.id);
    expect(ButtonStore.load(prefs, a.id), base);
    ButtonStore.save(prefs, b.id, mine);
    TvStore.remove(prefs, b.id);
    expect((await keys()).where((k) => k.endsWith(b.id)), isEmpty);
  });

  test('what cannot be read is the default', () {
    for (final saved in [null, '', 'not json', '[]', '{}', '{"v":1,"top":7,"dial":"x","bottom":{}}']) {
      expect(ButtonStore.decode(saved), base, reason: saved);
    }
  });

  test('a newer version keeps what is known and unknown ids', () {
    final read = ButtonStore.decode(
      '{"v":9,"top":[["power","teleport",4],"junk"],"dial":["home"],'
      '"bottom":[["a","b","c","d","e","f","g","h"]],"new":true}',
    );
    expect(read.top, [
      ['power', 'teleport'],
    ]);
    expect(read.dial, ['home', '', '', '', '', '']);
    expect(read.bottom, [
      ['a', 'b', 'c', 'd', 'e', 'f'],
      ['g', 'h'],
    ]);
    expect(ButtonStore.decode(ButtonStore.encode(read)), read);
  });

  // The Android app writes the same keys and shape
  test('the saved format', () {
    final layout = base.replace(const ButtonPos.top(2), 'app:netflix', 'Netflix').remove(const ButtonPos.dial(1));
    expect(
      ButtonStore.encode(layout),
      '{"v":1,"top":[["power","touchpad","app:netflix","play_pause"]],'
      '"dial":["home","","input","back","media","menu"],'
      '"bottom":[["screen_off","picture","numpad","colors","sound"]],'
      '"names":{"app:netflix":"Netflix"}}',
    );
  });

  test('power comes back', () {
    final read = ButtonStore.decode('{"top":[["keyboard"]],"dial":["home"],"bottom":[[]]}');
    expect(read.top, [
      ['power', 'keyboard'],
    ]);
    final crowded = ButtonStore.decode('{"top":[["a","b","c","d","e","f"]]}');
    expect(crowded.top[0], ['power']);
    expect(crowded.top[1].length, 6);
  });

  test('names of buttons that are gone are not kept', () {
    final layout = base.replace(const ButtonPos.top(2), 'app:netflix', 'Netflix').replace(const ButtonPos.top(2), 'keyboard');
    expect(ButtonStore.encode(layout), isNot(contains('Netflix')));
  });

  test('the edit switch is off until turned on', () {
    expect(ButtonStore.editingOn(prefs), isFalse);
    ButtonStore.setEditingOn(prefs, true);
    expect(ButtonStore.editingOn(prefs), isTrue);
  });

  test('locked, the remote does not lead to the editor and the layout stays', () async {
    final a = tv('Living room', '10.0.0.1');
    final mine = base.replace(const ButtonPos.top(2), 'guide');
    ButtonStore.setEditingOn(prefs, true);
    ButtonStore.save(prefs, a.id, mine);
    expect(ButtonStore.locked(prefs), isFalse);
    expect(ButtonStore.remoteEdits(prefs), isTrue);
    ButtonStore.setLocked(prefs, true);
    expect(ButtonStore.remoteEdits(prefs), isFalse);
    expect(ButtonStore.shown(prefs, a.id), mine);
    // Kept while Edit buttons is off, and after the app is closed
    ButtonStore.setEditingOn(prefs, false);
    expect(ButtonStore.remoteEdits(prefs), isFalse);
    ButtonStore.setEditingOn(prefs, true);
    expect(ButtonStore.locked(await Prefs.load()), isTrue);
    expect(ButtonStore.remoteEdits(prefs), isFalse);
    ButtonStore.setLocked(prefs, false);
    expect(ButtonStore.remoteEdits(prefs), isTrue);
  });
}
