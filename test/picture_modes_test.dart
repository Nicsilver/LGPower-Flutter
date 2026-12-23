// Which picture modes the picker offers for a given model name and webOS version.
import 'package:flutter_test/flutter_test.dart';

import 'package:lgpower/net/picture_modes.dart';

List<String> ids(String? model, [String? software, String? current]) =>
    [for (final m in pictureModesFor(model, software, current)) m.$1];

String labelOf(String model, String id) =>
    pictureModesFor(model, null).firstWhere((m) => m.$1 == id).$2;

const modern = ['vivid', 'normal', 'eco', 'cinema', 'expert1', 'expert2', 'game', 'filmMaker', 'sports'];
const technicolor = ['vivid', 'normal', 'eco', 'cinema', 'sports', 'game', 'technicolor', 'expert1', 'expert2'];
const noTechnicolor = ['vivid', 'normal', 'eco', 'cinema', 'sports', 'game', 'expert1', 'expert2'];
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

  test('2021 and newer keep the full list', () {
    for (final m in [
      'OLED55C14LB', 'OLED48A16LA', '55NANO756PA', '43UP75006LF',
      'OLED65C24LA', 'OLED55C34LA', 'OLED65C44LA', 'OLED42LX3QKNA', '55QNED816QA',
    ]) {
      expect(ids(m), modern, reason: m);
    }
  });

  test('2026 C6 is not taken for the 2016 one, both keep the full list', () {
    for (final m in ['OLED65C6PUA', 'OLED65C64LA', 'OLED55C6V']) {
      expect(ids(m), modern, reason: m);
    }
    expect(labelOf('OLED65C6PUA', 'game'), 'Game Optimizer');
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

  test('a current mode outside the list is added', () {
    final added = pictureModesFor('OLED55B9SLA', null, 'filmMaker');
    expect(added.last, ('filmMaker', 'Filmmaker Mode'));
    expect(added.length, technicolor.length + 1);
    expect(pictureModesFor(null, null, 'personalized').last, ('personalized', 'Personalized Picture'));
    expect(pictureModesFor(null, null, 'cinemaHome').last, ('cinemaHome', 'Cinema Home'));
  });

  test('listed, empty and HDR current modes add nothing', () {
    for (final c in [null, '', 'expert1', 'hdrCinema', 'hdrEffect', 'dolbyHdrGame', 'technicolorHdrVivid']) {
      expect(ids('OLED55B9SLA', null, c), technicolor, reason: '$c');
    }
  });
}
