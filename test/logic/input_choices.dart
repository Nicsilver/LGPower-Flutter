// When the Input picker adds its TV entry.
import 'package:flutter_test/flutter_test.dart';

import 'package:lgpower/core/input_choices.dart';
import 'package:lgpower/net/webos_client.dart';

const _hdmi = [InputSource('HDMI_2', 'PlayStation 5'), InputSource('HDMI_1', 'TV', 'com.webos.app.hdmi1')];

void main() {
  test('TV comes first, and the names and order of the TV itself stay', () {
    final rows = inputChoices(_hdmi);
    expect((rows.first.id, rows.first.label), (liveTvApp, 'TV'));
    expect(rows.skip(1), _hdmi);
  });

  test('a tuner the TV lists itself is not shown twice', () {
    for (final tuner in const [
      InputSource('TV', 'Antenna'),
      InputSource('DTV_1', 'Digital'),
      InputSource('INPUT_9', 'Antenna', liveTvApp),
    ]) {
      expect(inputChoices([..._hdmi, tuner]), [..._hdmi, tuner]);
    }
  });
}
