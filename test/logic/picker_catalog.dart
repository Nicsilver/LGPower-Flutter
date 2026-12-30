import 'package:flutter_test/flutter_test.dart';
import 'package:lgpower/core/button_actions.dart';
import 'package:lgpower/core/picker_catalog.dart';

List<PickerEntry> _build({bool hasIr = false}) => PickerCatalog.build(
  apps: const [('youtube.leanback.v4', 'YouTube'), ('netflix', 'Netflix'), ('com.webos.app.browser', 'Web Browser')],
  inputs: const [('HDMI_1', 'PlayStation 5'), ('HDMI_2', 'HDMI 2'), ('com.webos.app.livetv', 'TV')],
  pictureModes: const [('vivid', 'Vivid')],
  soundModes: const [('standard', 'Standard')],
  hasIr: hasIr,
);

void main() {
  test('every entry is a button the remote can draw, each listed once', () {
    final entries = _build(hasIr: true);
    for (final entry in entries) {
      final action = ButtonActions.find(
        entry.id,
        hasIr: true,
        appTitle: (_) => 'app',
        inputLabel: (_) => 'input',
        pictureLabel: (_) => 'mode',
      );
      expect(action, isNotNull, reason: entry.id);
    }
    final ids = [for (final e in entries) e.id];
    expect(ids.toSet().length, ids.length);
    expect(ids.toSet(), containsAll([for (final a in ButtonActions.fixed) a.id]));
  });

  test('without an IR blaster nothing mentions one', () {
    final entries = _build();
    expect(entries.map((e) => e.id), isNot(contains('power_ir')));
    for (final query in ['ir power', 'infrared', 'blaster', 'power by']) {
      expect(searchButtons(entries, query), isEmpty, reason: query);
    }
    expect(searchButtons(_build(hasIr: true), 'blaster').single.entry.id, 'power_ir');
  });

  test('inputs are named by their port, with the TV\'s own name under it', () {
    final entries = {for (final e in _build()) e.id: e};
    expect((entries['input:HDMI_1']!.tile, entries['input:HDMI_1']!.sub), ('HDMI 1', 'PlayStation 5'));
    expect(entries['input:HDMI_2']!.sub, isNull);
    expect(entries['input:com.webos.app.livetv']!.tile, 'TV');
  });

  test('search finds by name first, then by the other words people use', () {
    final entries = _build();
    List<String> ids(String q) => [for (final hit in searchButtons(entries, q)) hit.entry.id];

    expect(ids('net'), ['app:netflix', 'app:com.webos.app.browser']);
    expect(searchButtons(entries, 'internet').single.alias, 'internet');
    expect(searchButtons(entries, 'two').single.entry.id, 'digit_2');
    expect(searchButtons(entries, 'two').single.alias, 'two');
    expect(ids('2').first, 'digit_2');
    final two = entries.firstWhere((e) => e.id == 'digit_2');
    expect((two.name, two.tile, two.called), ('2', '2', 'Two'));
    expect(ids('tv guide'), ['guide']);
    expect(ids('PlayStation'), ['input:HDMI_1']);
    expect(ids('captions'), ['subtitles']);
    expect(ids('louder'), ['volume_up']);
    // Every word somewhere about the entry
    expect(ids('mode movie'), isEmpty);
    expect(ids('sound stand'), ['sound_mode:standard']);
    expect(ids('  '), isEmpty);
    expect(ids('hulu'), isEmpty);
    final vol = searchButtons(entries, 'vol');
    expect(vol.map((h) => h.entry.id).take(2), ['volume_up', 'volume_down']);
  });

  test('white text stays readable on any app colour', () {
    for (final color in [0xFFFFFFFF, 0xFFFFFF00, 0xFF00FFCC, 0xFFCC0000]) {
      expect(contrastWithWhite(readableUnderWhite(color)), greaterThanOrEqualTo(4.5));
    }
    expect(readableUnderWhite(0xFF101010), 0xFF101010);
  });

  test('columns are even while the words fit, wider where they need it, or given up', () {
    expect(fitColumns(208, 8, [50, 60], [50, 60], bySize: false), [100, 100]);
    expect(fitColumns(208, 8, [50, 130], [50, 90], bySize: true), [60, 140]);
    expect(fitColumns(208, 8, [50, 130], [50, 90], bySize: false), [100, 100]);
    expect(fitColumns(208, 8, [50, 130], [50, 90], bySize: false, wrap: false), isNull);
    expect(fitColumns(208, 8, [150, 150], [130, 90], bySize: false), isNull);
  });
}
