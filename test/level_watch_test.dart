// The volume and picture settings subscriptions of the real client against a local fake TV.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lgpower/core/prefs.dart';
import 'package:lgpower/net/command_session.dart';
import 'package:lgpower/net/webos_client.dart';

class _Tv {
  late HttpServer _server;
  WebSocket? _socket;

  /// Every subscribe and unsubscribe of the two level reports, as received.
  final frames = <Map<String, dynamic>>[];
  final _subscriptions = <String, Object?>{};

  /// Answers both subscriptions with a permission error.
  bool refuse = false;

  int count(String type) => frames.where((f) => f['type'] == type).length;
  Map<String, dynamic> subscribeTo(String uri) =>
      frames.lastWhere((f) => f['type'] == 'subscribe' && f['uri'] == uri);

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((request) async {
      final ws = await WebSocketTransformer.upgrade(request);
      ws.listen((raw) {
        final frame = jsonDecode(raw as String) as Map<String, dynamic>;
        final uri = frame['uri'] as String?;
        if (frame['type'] == 'register') {
          _socket = ws;
          ws.add(jsonEncode({'type': 'registered', 'id': frame['id'], 'payload': {}}));
        } else if (frame['type'] == 'subscribe' && _isLevel(uri)) {
          frames.add(frame);
          _subscriptions[uri!] = frame['id'];
          if (refuse) {
            ws.add(jsonEncode({'type': 'error', 'id': frame['id'], 'error': '401 insufficient permissions'}));
          }
        } else if (frame['type'] == 'unsubscribe' && _subscriptions.containsValue(frame['id'])) {
          frames.add(frame);
        }
      });
    });
  }

  static bool _isLevel(String? uri) =>
      uri == 'ssap://audio/getVolume' || uri == 'ssap://settings/getSystemSettings';

  void push(String uri, Map<String, dynamic> payload) => _socket!.add(jsonEncode(
      {'type': 'response', 'id': _subscriptions[uri], 'payload': {'returnValue': true, ...payload}}));

  WebOsClient client(Prefs prefs) => WebOsClient(prefs,
      commandSessionFactory: (ip, p) =>
          CommandSession(ip, p, connector: (_) => WebSocket.connect('ws://127.0.0.1:${_server.port}/')));

  Future<void> stop() => _server.close(force: true);
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 1000 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue);
}

void main() {
  late _Tv tv;
  late WebOsClient client;
  final volumes = <VolumeState>[];
  final levels = <int>[];

  setUp(() async {
    SharedPreferences.setMockInitialValues({'tv_ip': '10.0.0.5', 'client_key': 'key'});
    tv = _Tv();
    await tv.start();
    client = tv.client(await Prefs.load());
    volumes.clear();
    levels.clear();
  });

  tearDown(() async {
    client.resetConnection();
    await tv.stop();
  });

  (void Function(), void Function()) watch() {
    final stopVolume = client.watchVolume(volumes.add);
    final stopBrightness = client.watchBrightness(levels.add);
    // The watches ride a session something else brings up, as the power watcher does
    client.getVolume().ignore();
    return (stopVolume, stopBrightness);
  }

  test('one subscription each, parsed, renewed after a reconnect and dropped on stop', () async {
    final (stopVolume, stopBrightness) = watch();
    await _until(() => tv.count('subscribe') == 2);
    expect(tv.subscribeTo('ssap://settings/getSystemSettings')['payload'],
        {'category': 'picture', 'keys': ['backlight']});

    tv.push('ssap://audio/getVolume', {
      'volumeStatus': {'volume': 12, 'muteStatus': true, 'soundOutput': 'external_arc'},
    });
    tv.push('ssap://settings/getSystemSettings', {'settings': {'backlight': '35'}});
    tv.push('ssap://settings/getSystemSettings', {'settings': {'backlight': 40}});
    await _until(() => volumes.length == 1 && levels.length == 2);
    expect((volumes.single.volume, volumes.single.muted), (12, true));
    expect(client.volumeNeedsKeys, isTrue);
    expect(levels, [35, 40]);

    client.resetConnection();
    client.getVolume().ignore();
    await _until(() => tv.count('subscribe') == 4);

    stopVolume();
    stopBrightness();
    await _until(() => tv.count('unsubscribe') >= 2);
    expect(tv.count('subscribe'), 4);
  });

  test('a TV that refuses is asked once and reports nothing', () async {
    tv.refuse = true;
    final (stopVolume, stopBrightness) = watch();
    await _until(() => tv.count('subscribe') == 2);
    // Longer than the wait between tries while there is no session
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(tv.count('subscribe'), 2);
    expect(volumes, isEmpty);
    expect(levels, isEmpty);
    stopVolume();
    stopBrightness();
  });
}
