import 'package:flutter_test/flutter_test.dart';

import 'package:lgpower/core/now_playing.dart';
import 'package:lgpower/net/webos_client.dart';

Map<String, dynamic> _media(List<(String, String)> apps) => {
  'foregroundAppInfo': [
    for (final (id, state) in apps) {'appId': id, 'playState': state},
  ],
};

void main() {
  NowLine line(String title, [String detail = '']) => (title: title, detail: detail);

  test('says the app and whether it plays', () {
    expect(nowLine(true, 'disney', 'Disney+', _media([('disney', 'playing')])), line('Disney+', 'Playing'));
    expect(nowLine(true, 'disney', 'Disney+', _media([('disney', 'paused')])), line('Disney+', 'Paused'));
  });

  test('only the app when the TV does not say', () {
    expect(nowLine(true, 'netflix', 'Netflix', null), line('Netflix'));
    expect(nowLine(true, 'netflix', 'Netflix', _media([('netflix', 'loaded')])), line('Netflix'));
    // Another app's sound in the background is not this one's state
    expect(nowLine(true, 'netflix', 'Netflix', _media([('spotify', 'playing')])), line('Netflix'));
  });

  test('home screen, off and not yet known', () {
    expect(nowLine(true, homeApp, null, null), line('Home screen'));
    expect(nowLine(false, 'netflix', 'Netflix', _media([('netflix', 'playing')])), line('TV is off'));
    expect(nowLine(null, 'netflix', 'Netflix', null), noNowLine);
    expect(nowLine(true, null, null, null), noNowLine);
  });

  test('an app without a name is never shown by its id', () {
    expect(appName('com.webos.app.browser', {}, []), isNull);
    expect(nowLine(true, 'com.webos.app.browser', null, null), noNowLine);
    expect(nowLine(true, 'x.y', null, _media([('x.y', 'playing')])), line('Playing'));
  });

  test('names come from the TV, then its inputs', () {
    const inputs = [InputSource('HDMI_2', 'PlayStation 5')];
    expect(appName('io.strem.tv', {'io.strem.tv': 'Stremio'}, inputs), 'Stremio');
    expect(appName('com.webos.app.hdmi2', {}, inputs), 'PlayStation 5');
    expect(appName('com.webos.app.hdmi1', {}, inputs), 'HDMI 1');
    expect(appName('com.webos.app.livetv', {}, inputs), 'Live TV');
    expect(appName(homeApp, {homeApp: 'Home Dashboard'}, inputs), 'Home screen');
  });

  test('the front app falls back to the one playing', () {
    final playing = _media([('a', 'unloaded'), ('netflix', 'playing')]);
    expect(frontApp({'appId': 'youtube'}, playing), 'youtube');
    expect(frontApp(null, playing), 'netflix');
    expect(frontApp({'appId': ''}, playing), 'netflix');
    expect(frontApp(null, _media([('a', 'unloaded')])), isNull);
    expect(frontApp(null, null), isNull);
  });
}
