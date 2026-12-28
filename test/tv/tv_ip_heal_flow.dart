// The heal running under a real RemoteController and WebOsClient against a
// local fake TV: the add-TV and typed-address cases that a unit test on the
// stores alone does not reach.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lgpower/core/prefs.dart';
import 'package:lgpower/core/tv_store.dart';
import 'package:lgpower/net/command_session.dart';
import 'package:lgpower/net/pointer_session.dart';
import 'package:lgpower/net/tv_discovery.dart';
import 'package:lgpower/net/tv_ip_heal.dart';
import 'package:lgpower/net/webos_client.dart';
import 'package:lgpower/ui/main/remote_controller.dart';

/// One server stands in for every address: the path says which TV was dialled.
Future<HttpServer> _fakeTvs({Set<String> prompt = const {}}) async {
  final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  s.listen((r) async {
    final ip = r.uri.path.substring(1);
    final ws = await WebSocketTransformer.upgrade(r);
    ws.listen((raw) {
      final m = jsonDecode(raw as String);
      final t = m['type'];
      if (t == 'register') {
        ws.add(jsonEncode(prompt.contains(ip)
            ? {'type': 'response', 'id': m['id'], 'payload': {'pairingType': 'PROMPT', 'returnValue': true}}
            : {'type': 'registered', 'id': m['id'], 'payload': {}}));
      } else if (t != 'unsubscribe') {
        ws.add(jsonEncode({'type': 'response', 'id': m['id'], 'payload': {'returnValue': true, 'state': 'Active'}}));
      }
    });
  });
  return s;
}

RemoteController _remote(Prefs p, HttpServer s, Map<String, String> net) {
  Future<WebSocket> conn(String url) => WebSocket.connect('ws://127.0.0.1:${s.port}/${Uri.parse(url).host}');
  final c = WebOsClient(
    p,
    commandSessionFactory: (ip, p) => CommandSession(ip, p, connector: conn),
    pointerSessionFactory: (ip, p) => PointerSession(ip, p, connector: conn),
  );
  return RemoteController(
    client: c,
    prefs: p,
    heal: TvIpHeal(
      p,
      fingerprint: (ip) async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return net[ip];
      },
      discover: () async => [for (final e in net.entries) FoundTv(e.key, e.value)],
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => HttpOverrides.global = null);

  test('adding a second TV does not give the first one the new TV UDN', () async {
    SharedPreferences.setMockInitialValues({'tv_ip': '10.0.0.5', 'client_key': 'ka', 'tv_mac': 'AA,BB'});
    final p = await Prefs.load();
    final a = TvStore.list(p).single;
    final s = await _fakeTvs();
    // A does not answer SSDP while it is connected
    final rc = _remote(p, s, {'10.0.0.9': 'udn-b'});
    addTearDown(() async {
      rc.onPause();
      TvStore.cancelAdd(p);
      await s.close(force: true);
    });
    await rc.onResume();
    await Future<void>.delayed(const Duration(milliseconds: 2500));
    expect(rc.tvConnected, isTrue);
    // SetupScreen.initState(addMode), then pairing stores key and address
    TvStore.beginAdd(p);
    await p.setClientKey('kb');
    await rc.client.saveTvIp('10.0.0.9');
    await rc.client.getMacFromDevice();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    TvStore.addFromLive(p, 'B', udn: 'udn-b');
    final tvs = TvStore.list(p);
    expect(tvs.firstWhere((t) => t.id == a.id).udn, '');
    expect(tvs.firstWhere((t) => t.id == a.id).ip, '10.0.0.5');
    expect(tvs.firstWhere((t) => t.id == a.id).clientKey, 'ka');
    final b = tvs.firstWhere((t) => t.id != a.id);
    expect((b.ip, b.clientKey, b.udn), ('10.0.0.9', 'kb', 'udn-b'));
  });

  test('an address typed in for a replacement TV is not walked back', () async {
    SharedPreferences.setMockInitialValues({'tv_ip': '10.0.0.5', 'client_key': 'ka', 'tv_mac': 'AA,BB'});
    final p = await Prefs.load();
    final a = TvStore.list(p).single;
    TvStore.fillUdn(p, a.id, '10.0.0.5', 'udn-a');
    final s = await _fakeTvs(prompt: {'10.0.0.9'});
    // The old TV still answers at .5; the replacement at .9 asks for pairing
    final rc = _remote(p, s, {'10.0.0.5': 'udn-a', '10.0.0.9': 'udn-new'});
    addTearDown(() async {
      rc.onPause();
      await s.close(force: true);
    });
    TvStore.update(p, a.id, name: 'TV', ip: '10.0.0.9', mac: 'AA,BB');
    await rc.onResume();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(p.tvIp, '10.0.0.9');
    expect(TvStore.active(p)!.ip, '10.0.0.9');
  });

  test('pausing and resuming under Settings does not restart the search', () async {
    SharedPreferences.setMockInitialValues({'tv_ip': '10.0.0.5', 'client_key': 'ka'});
    final p = await Prefs.load();
    TvStore.fillUdn(p, TvStore.list(p).single.id, '10.0.0.5', 'udn-a');
    final s = await _fakeTvs(prompt: {'10.0.0.5'});
    // Another TV sits at the old address and asks for pairing; A moved to .9
    final rc = _remote(p, s, {'10.0.0.9': 'udn-a'});
    addTearDown(() async {
      rc.onPause();
      await s.close(force: true);
    });
    rc.suspendHeal();
    await rc.onResume();
    rc.onPause();
    await rc.onResume();
    await Future<void>.delayed(const Duration(milliseconds: 1000));
    expect(rc.status, TvStatus.pairing);
    expect(p.tvIp, '10.0.0.5');
    rc.releaseHeal();
    await rc.onResume();
    await Future<void>.delayed(const Duration(milliseconds: 1000));
    expect(p.tvIp, '10.0.0.9');
  });

  test('no sweep starts once the app has left the foreground', () async {
    SharedPreferences.setMockInitialValues({'tv_ip': '10.0.0.5', 'client_key': 'ka'});
    final p = await Prefs.load();
    TvStore.fillUdn(p, TvStore.list(p).single.id, '10.0.0.5', 'udn-a');
    var swept = false;
    final h = TvIpHeal(
      p,
      fingerprint: (_) async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        return null;
      },
      discover: () async {
        swept = true;
        return const [];
      },
    )..begin();
    h.onPresence(const PresenceUnreachable(), neverOpened: true, onMoved: () {});
    await Future<void>.delayed(const Duration(milliseconds: 20));
    h.end();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(swept, isFalse);
  });
}
