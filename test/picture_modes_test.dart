// Which picture modes the picker offers for a given model name and webOS version.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lgpower/core/prefs.dart';
import 'package:lgpower/core/tv_store.dart';
import 'package:lgpower/net/picture_modes.dart';

List<String> ids(String? model, [String? software]) =>
    [for (final m in pictureModesFor(model, software)) m.$1];

List<String> idsAt(String model, String osRelease) =>
    [for (final m in pictureModesFor(model, null, osRelease: osRelease)) m.$1];

String labelOf(String model, String id) =>
    pictureModesFor(model, null).firstWhere((m) => m.$1 == id).$2;

const modern = ['vivid', 'normal', 'eco', 'cinema', 'expert1', 'expert2', 'game', 'filmMaker', 'sports'];
const technicolor = ['vivid', 'normal', 'eco', 'cinema', 'sports', 'game', 'technicolor', 'expert1', 'expert2'];
const noTechnicolor = ['vivid', 'normal', 'eco', 'cinema', 'sports', 'game', 'expert1', 'expert2'];
const y2026 = ['vivid', 'normal', 'eco', 'cinema', 'expert1', 'expert2', 'game', 'filmMaker', 'personalized'];
const y2020 = ['vivid', 'normal', 'eco', 'cinema', 'sports', 'game', 'filmMaker', 'expert1', 'expert2'];

void main() {
  test('2018 OLED and premium LCD have Technicolor', () {
    for (final m in ['OLED55C8PLA', 'OLED65B8PUA', 'OLED77W8PLA', '55SK8500PLA']) {
      expect(ids(m), technicolor, reason: m);
    }
  });

  test('2018 and 2019 entry LCDs have no Technicolor', () {
    for (final m in ['43UK6300PLB', '32LK6100PLB', '43UM7400PLB', '32LM6300PLA']) {
      expect(ids(m), noTechnicolor, reason: m);
    }
  });

  test("2019 B9 matches the TV's own list", () {
    expect([for (final m in pictureModesFor('OLED55B9SLA', null)) m.$2], [
      'Vivid', 'Standard', 'Eco', 'Cinema', 'Sports', 'Game', 'Technicolor Expert',
      'ISF Expert (Bright Room)', 'ISF Expert (Dark Room)',
    ]);
    for (final m in ['OLED65C9PUA', '55SM8600PLA']) {
      expect(ids(m), technicolor, reason: m);
    }
  });

  test('2020 has Filmmaker and Game', () {
    for (final m in ['OLED55CX6LA', 'OLED65BXPUA', '43UN7100PTA', '55NANO906NA', '65NANO81ANA']) {
      expect(ids(m), y2020, reason: m);
    }
    expect(labelOf('OLED55CX6LA', 'game'), 'Game');
  });

  test('2021 to 2025 keep the full list', () {
    for (final m in [
      'OLED55C14LB', 'OLED48A16LA', '55NANO756PA', '43UP75006LF', 'OLED55CS6LA',
      'OLED65C24LA', 'OLED55C34LA', 'OLED65C44LA', 'OLED55B56LA', 'OLED42LX3QKNA', '55QNED816QA',
      '65QNED86A6A', '65QNED996QB',
    ]) {
      expect(ids(m, 'webOSTV 24 4 30 24'), modern, reason: m);
    }
  });

  test('2026 C6 has Personalized Picture and no Sports', () {
    for (final m in ['OLED65C6PUA', 'OLED65C64LA', 'OLED55C6V', 'OLED48B66LB', 'OLED77G6WUA', 'OLED83C6HUA']) {
      expect(idsAt(m, '11.1.0'), y2026, reason: m);
    }
    expect(ids('OLED65C6PUA', '43.22.38 11.1.0'), y2026);
    final modes = pictureModesFor('OLED65C6PUA', null, osRelease: '11.1.0');
    expect(modes.firstWhere((m) => m.$1 == 'game').$2, 'Game Optimizer');
    expect(modes.last.$2, 'Personalized Picture');
  });

  test('2016 C6 is not taken for the 2026 one', () {
    for (final m in ['OLED55C6V', 'OLED65C6P', 'OLED55B6P', 'OLED65G6V', 'OLED55E6V']) {
      expect(idsAt(m, '3.4.0'), modern, reason: m);
    }
    expect(ids('OLED55C6P', 'webOSTV 3.0 05 70.30'), modern);
  });

  test('a 6-series OLED without a webOS version keeps the full list', () {
    for (final s in [null, '43.22.38', 'webOS 04 40.43']) {
      expect(ids('OLED65C6PUA', s), modern, reason: '$s');
    }
  });

  test('W6 and 2026 LCD names need no version', () {
    for (final m in [
      'OLED77W6WUA', '65QNED86B6B', '65QNED86BSA', '43QNED75BUA', '43NU700BPUC', '65NU850BAUA',
      '86MRGB96B6B', '65LX7BPUA',
    ]) {
      expect(ids(m), y2026, reason: m);
    }
  });

  test('the version is only asked for where the name is shared by two years', () {
    expect(pictureModesNeedOsRelease('OLED65C6PUA', null, null), isTrue);
    expect(pictureModesNeedOsRelease('OLED65C6PUA', '43.22.38', null), isTrue);
    expect(pictureModesNeedOsRelease('OLED65C6PUA', 'webOSTV 3.0 05 70.30', null), isFalse);
    expect(pictureModesNeedOsRelease('OLED65C6PUA', null, '11.1.0'), isFalse);
    for (final m in ['OLED65C4PUA', 'OLED77W6WUA', 'OLED55CS6LA', '65QNED86B6B', null]) {
      expect(pictureModesNeedOsRelease(m, null, null), isFalse, reason: '$m');
    }
  });

  test('unknown or unread model keeps the full list', () {
    for (final m in [null, '', 'HU80KG']) {
      expect(ids(m), modern, reason: '$m');
    }
    expect(ids(null, 'webOS 04 40.43'), modern);
    expect(ids(null, '04.50.60'), modern);
  });

  test('webOS version stands in for an unread model', () {
    expect(ids(null, 'webOSTV 4.0 05 30.00'), noTechnicolor);
    expect(ids('', '04.50.60 4.5.0'), noTechnicolor);
    expect(ids(null, 'webOSTV 5.0 03 10.20'), y2020);
    expect(ids(null, 'webOSTV 24 4 30 24'), modern);
  });

  test('a newer webOS outranks an older looking model code', () {
    expect(ids('32LM637BPLA', 'webOSTV 6.0 03 20.00'), modern);
  });

  /// Two saved TVs, the first one active.
  Future<(Prefs, String, String)> twoTvs() async {
    SharedPreferences.setMockInitialValues({'tv_ip': '10.0.0.1'});
    final prefs = await Prefs.load();
    final first = TvStore.activeId(prefs)!;
    await prefs.setTvIp('10.0.0.2');
    final second = TvStore.addFromLive(prefs, 'Other').id;
    TvStore.switchTo(prefs, first);
    await PictureModeMemory(prefs, first).noteModel('OLED65C4PUA');
    await PictureModeMemory(prefs, second).noteModel('OLED65C4PUA');
    return (prefs, first, second);
  }

  Future<List<String>> shown(Prefs prefs, String? current) async => [
        for (final m in await PictureModeMemory(prefs, TvStore.activeId(prefs)).modesFor(current)) m.$1,
      ];

  test('a mode outside the list stays once another one is active', () async {
    final (prefs, first, _) = await twoTvs();
    expect(await shown(prefs, 'personalized'), [...modern, 'personalized']);
    expect(await shown(prefs, 'cinema'), [...modern, 'personalized']);
    expect(await shown(prefs, 'cinemaHome'), [...modern, 'personalized', 'cinemaHome']);
    expect(await shown(prefs, null), [...modern, 'personalized', 'cinemaHome']);
    final modes = await PictureModeMemory(prefs, first).modesFor('cinema');
    expect([for (final m in modes.skip(modern.length)) m.$2], ['Personalized Picture', 'Cinema Home']);
  });

  test('learned modes belong to one TV', () async {
    final (prefs, first, second) = await twoTvs();
    await shown(prefs, 'personalized');
    TvStore.switchTo(prefs, second);
    expect(await shown(prefs, 'cinema'), modern);
    expect(await shown(prefs, 'cinemaHome'), [...modern, 'cinemaHome']);
    TvStore.switchTo(prefs, first);
    expect(await shown(prefs, 'cinema'), [...modern, 'personalized']);
  });

  test('removing a TV drops what was remembered about it', () async {
    final (prefs, first, _) = await twoTvs();
    await shown(prefs, 'personalized');
    await PictureModeMemory(prefs, first).noteOsRelease('9.2.2');
    TvStore.remove(prefs, first);
    for (final key in perTvPictureKeys) {
      expect(prefs.containsKey('${key}_$first'), isFalse, reason: key);
    }
  });

  test('another model on the same entry forgets the old modes', () async {
    final (prefs, first, _) = await twoTvs();
    await shown(prefs, 'personalized');
    await PictureModeMemory(prefs, first).noteModel('OLED65C4PUA');
    expect(await shown(prefs, 'cinema'), [...modern, 'personalized']);
    await PictureModeMemory(prefs, first).noteModel('OLED65C34LA');
    expect(await shown(prefs, 'cinema'), modern);
  });

  test('HDR ids are not remembered', () async {
    final (prefs, _, _) = await twoTvs();
    for (final c in [null, '', 'expert1', 'hdrCinema', 'hdrTechnicolor', 'dolbyHdrGame', 'technicolorHdrVivid']) {
      expect(await shown(prefs, c), modern, reason: '$c');
    }
    expect(await shown(prefs, 'cinema'), modern);
  });

  test('hdrEffect is an SDR mode', () async {
    final (prefs, first, _) = await twoTvs();
    await PictureModeMemory(prefs, first).noteModel('OLED55B9SLA');
    await shown(prefs, 'hdrEffect');
    final modes = await PictureModeMemory(prefs, first).modesFor('cinema');
    expect(modes.last, ('hdrEffect', 'HDR Effect'));
  });
}
