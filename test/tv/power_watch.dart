// A TV with no power service (webOS 1.x) against an in-process fake speaking
// plain ws://.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lgpower/core/prefs.dart';
import 'package:lgpower/net/command_session.dart';
import 'package:lgpower/net/power_watch.dart';
import 'package:lgpower/net/webos_client.dart';

const _powerUri = 'ssap://com.webos.service.tvpower/power/getPowerState';

Map<String, dynamic> _error(String text) => {'type': 'error', 'error': text, 'payload': {}};
Map<String, dynamic> get _noService => _error('404 no such service or method');
Map<String, dynamic> _state(String state) => {
      'type': 'response',
      'payload': {'returnValue': true, 'state': state},
    };

class _FakeTv {
  late HttpServer _server;
  final _sockets = <WebSocket>[];

  /// What each getPowerState ask gets, in order; the last one repeats.
  List<Map<String, dynamic>?> power = [_noService];

  /// Stops answering anything on any socket, pings aside.
  bool silent = false;

  /// Accepts the upgrade and hangs up, like a TV in standby.
  bool refusing = false;

  /// Hangs up right after the next power ask is answered.
  int? hangUpAfterAsk;

  int powerAsks = 0;
  int connections = 0;
  final uris = <String>[];
  int unsubscribes = 0;
  Object? lastPowerId;

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((req) async {
      final ws = await WebSocketTransformer.upgrade(req);
      if (refusing) {
        await ws.close();
        return;
      }
      connections++;
      _sockets.add(ws);
      ws.listen((raw) {
        if (silent) return;
        final msg = jsonDecode(raw as String) as Map<String, dynamic>;
        final id = msg['id'];
        if (msg['uri'] case final String uri) uris.add(uri);
        void send(Map<String, dynamic> m) => ws.add(jsonEncode({...m, 'id': id}));
        if (msg['type'] == 'register') {
          send({
            'type': 'registered',
            'payload': {'client-key': 'key'},
          });
        } else if (msg['type'] == 'unsubscribe') {
          unsubscribes++;
        } else if (msg['uri'] == _powerUri) {
          final reply = power.length > 1 ? power.removeAt(0) : power.single;
          powerAsks++;
          lastPowerId = id;
          if (reply != null) send(reply);
          if (powerAsks == hangUpAfterAsk) {
            refusing = true;
            ws.close();
          }
        } else if ('${msg['uri']}'.contains('tvpower') || '${msg['uri']}'.contains('createAlert')) {
          send(_noService);
        } else {
          send({
            'type': 'response',
            'payload': {'returnValue': true},
          });
        }
      });
    });
  }

  void push(Map<String, dynamic> frame) => _sockets.last.add(jsonEncode({...frame, 'id': lastPowerId}));

  void drop() {
    refusing = true;
    for (final s in _sockets) {
      s.close();
    }
  }

  Future<void> stop() => _server.close(force: true);

  Future<WebSocket> connect(String url) =>
      WebSocket.connect('ws://127.0.0.1:${_server.port}${Uri.parse(url).path}');
}

Future<void> _until(bool Function() cond) async {
  final end = DateTime.now().add(const Duration(seconds: 5));
  while (!cond() && DateTime.now().isBefore(end)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(cond(), isTrue, reason: 'condition not met within 5 s');
}

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 250));

void main() {
  late _FakeTv tv;
  late WebOsClient client;
  late List<Presence> events;

  setUp(() async {
    tv = _FakeTv();
    await tv.start();
    SharedPreferences.setMockInitialValues({});
    final prefs = await Prefs.load();
    await prefs.setTvIp('127.0.0.1');
    await prefs.setClientKey('key');
    client = WebOsClient(prefs,
        powerTiming: const PowerTiming(
          confirm: Duration(milliseconds: 40),
          askAgain: Duration(milliseconds: 60),
          reply: Duration(milliseconds: 150),
          shutdown: Duration(milliseconds: 400),
        ),
        commandSessionFactory: (ip, p) => CommandSession(ip, p, connector: tv.connect));
    events = [];
  });

  tearDown(() async {
    client.resetConnection();
    await tv.stop();
  });

  void watch() {
    final stop = client.watchPower(events.add);
    addTearDown(stop);
  }

  bool on(Presence p) => p is PresenceReported && p.isOn;

  test('a TV without the power service counts as on, once, and is still asked', () async {
    watch();
    await _until(() => tv.powerAsks >= 4);
    expect(events, [isA<PresenceAssumedOn>()]);
    expect(on(await client.awaitPresence(1000)), isTrue);
    // A refused subscription is not one the TV holds
    expect(tv.unsubscribes, 0);
  });

  test('one refusal followed by a real state reports only the state', () async {
    tv.power = [_noService, _state('Active Standby')];
    watch();
    await _until(() => events.isNotEmpty);
    await _settle();
    expect(events.single, isNot(isA<PresenceAssumedOn>()));
    expect((events.single as PresenceReported).state, 'Active Standby');
    expect(tv.powerAsks, 2);
  });

  test('a real state takes over from the assumed one', () async {
    tv.power = [_noService, _noService, _state('Active Standby')];
    watch();
    await _until(() => events.length == 2);
    await _settle();
    expect(events.first, isA<PresenceAssumedOn>());
    expect(on(events.last), isFalse);
    expect(tv.powerAsks, 3);
  });

  test('other errors stay unknown and are not asked again', () async {
    tv.power = [_error('401 insufficient permissions')];
    watch();
    await _until(() => events.isNotEmpty);
    await _settle();
    expect(events, [isA<PresenceUnknown>()]);
    expect(tv.powerAsks, 1);
  });

  test('a dropped socket takes the assumed on back', () async {
    watch();
    await _until(() => events.isNotEmpty);
    tv.drop();
    await _until(() => events.last is PresenceUnreachable);
    expect(on(client.presence), isFalse);
  });

  test('a TV that goes silent is dropped', () async {
    watch();
    await _until(() => tv.powerAsks >= 2);
    tv.silent = true;
    tv.refusing = true;
    await _until(() => events.lastOrNull is PresenceUnreachable);
  });

  test('a hang-up straight after the confirming answer is not left on', () async {
    tv.hangUpAfterAsk = 2;
    watch();
    // The hang-up can land together with the answer; "on" is then never
    // reported and it stays unknown until the next connect
    await _until(() => tv.powerAsks == 2);
    await _settle();
    expect(client.presence, isNot(isA<PresenceAssumedOn>()));
  });

  test('a refusal proves the socket alive on resume', () async {
    watch();
    await _until(() => events.isNotEmpty);
    final accepted = tv.powerAsks;
    await client.resumeConnection();
    await _settle();
    expect(tv.powerAsks, greaterThan(accepted));
    expect(events, everyElement(isA<PresenceAssumedOn>()));
  });

  test('a TV known to report its state is never assumed on, nor dropped for a late answer', () async {
    tv.power = [_state('Active')];
    final stop = client.watchPower(events.add);
    await _until(() => events.isNotEmpty);
    stop();
    client.resetConnection();
    events.clear();
    tv.power = [_noService, _noService, _noService, null];
    watch();
    await _until(() => tv.powerAsks == 5);
    await _settle();
    expect(events, [isA<PresenceUnknown>()]);
    expect(tv.connections, 2);
  });

  test('a service that goes away after a state is unknown again', () async {
    tv.power = [_state('Active')];
    watch();
    await _until(() => events.isNotEmpty);
    tv.push(_noService);
    await _until(() => events.length == 2);
    expect(events.last, isA<PresenceUnknown>());
  });

  test('our turnOff counts as off while the socket stays open, until a wake reconnects', () async {
    watch();
    await _until(() => events.isNotEmpty);
    expect(await client.turnOff(), isA<Success>());
    expect(on(client.presence), isFalse);
    final asks = tv.powerAsks;
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(tv.powerAsks, greaterThan(asks));
    expect(on(client.presence), isFalse);
    expect(tv.connections, 1);

    await client.sendWakeOnLan();
    await _until(() => on(client.presence));
    expect(tv.connections, 2);
  });

  test('a reconnect while the TV goes down stays off, and one that lasts is on', () async {
    watch();
    await _until(() => events.isNotEmpty);
    // A session under 2 s old would send the watcher into its retry pause
    await Future<void>.delayed(const Duration(milliseconds: 2100));
    await client.turnOff();
    events.clear();
    client.resetConnection();
    await _until(() => events.isNotEmpty);
    expect(tv.connections, 2);
    expect(events, everyElement(isA<PresenceAssumedOff>()));
    await _until(() => on(client.presence));
  });

  test('turnOff leaves a TV that reports its state to its own reports', () async {
    tv.power = [_state('Active')];
    watch();
    await _until(() => events.isNotEmpty);
    await client.turnOff();
    await _settle();
    expect(events, hasLength(1));
    expect(on(client.presence), isTrue);
  });

  test('picture and sound settings without the service say so plainly', () async {
    for (final result in [
      await client.setPictureMode('cinema'),
      await client.setSoundMode('movie'),
      await client.setBrightness(40),
    ]) {
      expect((result as CmdError).message, noSettingsMessage);
    }
    const other = CmdError('401 insufficient permissions');
    expect(settingsResult(other), same(other));
  });

  test('screen off without the service says so plainly', () async {
    final result = await client.turnOffScreen();
    expect((result as CmdError).message, noScreenOffMessage);
    const other = CmdError('401 insufficient permissions');
    expect(screenOffResult(other), same(other));
  });
}
