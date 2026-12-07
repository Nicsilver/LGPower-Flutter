// Decision logic for finding a saved TV again after its address changed:
// which found TV counts, how the stores follow, when a search may start.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lgpower/core/prefs.dart';
import 'package:lgpower/core/tv_store.dart';
import 'package:lgpower/net/tv_discovery.dart';
import 'package:lgpower/net/tv_ip_heal.dart';
import 'package:lgpower/net/webos_client.dart';

Future<Prefs> _prefs([Map<String, Object> initial = const {}]) async {
  SharedPreferences.setMockInitialValues(initial);
  return Prefs.load();
}

/// Two saved TVs, B active.
Future<(Prefs, Tv, Tv)> _twoTvs() async {
  final p = await _prefs();
  p.setTvIp('10.0.0.5');
  p.setTvMac('AA');
  p.setClientKey('key-a');
  final a = TvStore.addFromLive(p, 'A', udn: 'udn-a');
  p.setTvIp('10.0.0.6');
  p.setTvMac('BB');
  p.setClientKey('key-b');
  final b = TvStore.addFromLive(p, 'B', udn: 'udn-b');
  return (p, a, b);
}

Tv _tv(Prefs p, String id) => TvStore.list(p).firstWhere((t) => t.id == id);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('healTarget', () {
    test('the saved TV is found at its new address', () {
      expect(healTarget('udn-a', '192.168.1.20', [const FoundTv('192.168.1.31', 'udn-a')]), '192.168.1.31');
    });

    test('no TV with the saved UDN leaves the address alone', () {
      expect(healTarget('udn-a', '192.168.1.20', [const FoundTv('192.168.1.31', 'udn-b')]), isNull);
      expect(healTarget('udn-a', '192.168.1.20', const []), isNull);
    });

    test('a TV without any fingerprint is never taken', () {
      expect(healTarget('udn-a', '192.168.1.20', [const FoundTv('192.168.1.31', null)]), isNull);
    });

    test('several TVs found: only the matching one', () {
      expect(
        healTarget('udn-b', '192.168.1.20', [
          const FoundTv('192.168.1.30', 'udn-a'),
          const FoundTv('192.168.1.31', 'udn-b'),
          const FoundTv('192.168.1.32', null),
          const FoundTv('192.168.1.33', 'udn-c'),
        ]),
        '192.168.1.31',
      );
    });

    test('a TV still at its saved address stays put', () {
      expect(
        healTarget('udn-a', '192.168.1.20', [
          const FoundTv('192.168.1.20', 'udn-a'),
          const FoundTv('192.168.1.31', 'udn-a'),
        ]),
        isNull,
      );
    });

    test('no stored UDN means no healing', () {
      expect(healTarget('', '192.168.1.20', [const FoundTv('192.168.1.31', ''), const FoundTv('192.168.1.32', null)]), isNull);
    });

    test('UDNs compare without prefix and case', () {
      expect(sameUdn('uuid:ABC-1', 'abc-1'), isTrue);
      expect(sameUdn('', ''), isFalse);
      expect(sameUdn(null, 'abc'), isFalse);
    });
  });

  group('TvStore.healIp', () {
    test('moves the live pref and the entry of the active TV', () async {
      final (p, _, b) = await _twoTvs();
      expect(TvStore.healIp(p, b.id, '10.0.0.6', '10.0.0.60'), isTrue);
      expect(p.tvIp, '10.0.0.60');
      expect(_tv(p, b.id).ip, '10.0.0.60');
      expect(p.clientKey, 'key-b');
    });

    test('a search for the old TV does not touch the TV switched to', () async {
      final (p, a, b) = await _twoTvs();
      TvStore.switchTo(p, b.id); // search started while A was active
      expect(TvStore.healIp(p, a.id, '10.0.0.5', '10.0.0.50'), isTrue);
      expect(p.tvIp, '10.0.0.6');
      expect(p.clientKey, 'key-b');
      expect(_tv(p, a.id).ip, '10.0.0.50');
      TvStore.switchTo(p, a.id);
      expect(p.tvIp, '10.0.0.50');
      expect(p.clientKey, 'key-a');
    });

    test('an address edited meanwhile wins', () async {
      final (p, _, b) = await _twoTvs();
      p.setTvIp('10.0.0.77');
      expect(TvStore.healIp(p, b.id, '10.0.0.6', '10.0.0.60'), isFalse);
      expect(p.tvIp, '10.0.0.77');
    });

    test('nothing is written while the live prefs are cleared for an add', () async {
      final (p, _, b) = await _twoTvs();
      TvStore.beginAdd(p);
      expect(TvStore.healIp(p, b.id, '10.0.0.6', '10.0.0.60'), isFalse);
      expect(p.tvIp, '');
      TvStore.cancelAdd(p);
      expect(p.tvIp, '10.0.0.6');
    });

    test('a removed TV is ignored', () async {
      final (p, a, b) = await _twoTvs();
      TvStore.remove(p, a.id);
      expect(TvStore.healIp(p, a.id, '10.0.0.5', '10.0.0.50'), isFalse);
      expect(_tv(p, b.id).ip, '10.0.0.6');
    });
  });

  group('TvStore.fillUdn', () {
    test('a missing UDN is filled once, for the matching address', () async {
      final p = await _prefs({'tv_ip': '10.0.0.5', 'client_key': 'k'});
      final tv = TvStore.list(p).single;
      expect(TvStore.fillUdn(p, tv.id, '10.0.0.99', 'udn-x'), isFalse);
      expect(TvStore.fillUdn(p, tv.id, '10.0.0.5', 'udn-x'), isTrue);
      expect(TvStore.fillUdn(p, tv.id, '10.0.0.5', 'udn-y'), isFalse);
      expect(TvStore.list(p).single.udn, 'udn-x');
    });

    test('a UDN another saved TV has is not copied', () async {
      final (p, a, _) = await _twoTvs();
      p.setTvIp('10.0.0.8');
      final c = TvStore.addFromLive(p, 'C');
      expect(TvStore.fillUdn(p, c.id, '10.0.0.8', 'udn-a'), isFalse);
      expect(_tv(p, c.id).udn, '');
      expect(_tv(p, a.id).udn, 'udn-a');
    });
  });

  group('during an add', () {
    // SetupScreen.initState(addMode) clears the live prefs, pairing then
    // writes the new TV's key and address while active_tv is still A.
    test('nothing is written for the active TV once the live prefs hold the new one', () async {
      final (p, a, b) = await _twoTvs();
      TvStore.beginAdd(p);
      addTearDown(() => TvStore.cancelAdd(p));
      await p.setClientKey('key-new');
      await p.setTvIp('10.0.0.9');
      expect(TvStore.healIp(p, b.id, '10.0.0.9', '10.0.0.10'), isFalse);
      expect(TvStore.fillUdn(p, a.id, '10.0.0.9', 'udn-new'), isFalse);
      expect(TvStore.fillUdn(p, b.id, '10.0.0.9', 'udn-new'), isFalse);
      expect(_tv(p, b.id).ip, '10.0.0.6');
      expect(_tv(p, b.id).udn, 'udn-b');
      expect(TvStore.list(p), hasLength(2));
    });

    test('a TV saved without a UDN does not take the new TV one', () async {
      final p = await _prefs({'tv_ip': '10.0.0.5', 'client_key': 'k'});
      final a = TvStore.list(p).single;
      TvStore.beginAdd(p);
      addTearDown(() => TvStore.cancelAdd(p));
      await p.setTvIp('10.0.0.9');
      expect(TvStore.fillUdn(p, a.id, '10.0.0.9', 'udn-new'), isFalse);
      TvStore.addFromLive(p, 'New', udn: 'udn-new');
      expect(_tv(p, a.id).udn, '');
    });

    test('writes work again once the add ended either way', () async {
      final (p, _, b) = await _twoTvs();
      TvStore.beginAdd(p);
      TvStore.cancelAdd(p);
      expect(TvStore.healIp(p, b.id, '10.0.0.6', '10.0.0.60'), isTrue);
      TvStore.beginAdd(p);
      await p.setTvIp('10.0.0.9');
      final c = TvStore.addFromLive(p, 'C');
      expect(TvStore.fillUdn(p, c.id, '10.0.0.9', 'udn-c'), isTrue);
    });
  });

  group('TvStore.update', () {
    test('a changed address drops the fingerprint', () async {
      final (p, a, _) = await _twoTvs();
      TvStore.update(p, a.id, name: 'A', ip: '10.0.0.77', mac: 'AA');
      expect(_tv(p, a.id).ip, '10.0.0.77');
      expect(_tv(p, a.id).udn, '');
    });

    test('the same address, another name or MAC keeps it', () async {
      final (p, a, _) = await _twoTvs();
      TvStore.update(p, a.id, name: 'Den', ip: ' 10.0.0.5 ', mac: 'CC');
      expect(_tv(p, a.id).name, 'Den');
      expect(_tv(p, a.id).mac, 'CC');
      expect(_tv(p, a.id).udn, 'udn-a');
      TvStore.update(p, a.id, name: 'Den', ip: '', mac: 'CC');
      expect(_tv(p, a.id).udn, 'udn-a');
    });

    test('another TV keeps its fingerprint', () async {
      final (p, a, b) = await _twoTvs();
      TvStore.update(p, a.id, name: 'A', ip: '10.0.0.77', mac: 'AA');
      expect(_tv(p, b.id).udn, 'udn-b');
    });
  });

  group('interfaces', () {
    test('mobile data and VPNs are told from the LAN by name', () {
      for (final n in [
        'rmnet_data0', 'v4-rmnet_data0', 'r_rmnet_data0', 'RMNET0', 'ccmni1', 'v4-ccmni1', //
        'pdp_ip0', 'ccinet0', 'seth_lte0', 'wwan0', 'tun0', 'ppp0', 'utun3', 'ipsec0',
      ]) {
        expect(isLanInterface(n), isFalse, reason: n);
      }
      for (final n in ['wlan0', 'v4-wlan0', 'eth0', 'en0', 'swlan0', 'ap0', 'bridge100']) {
        expect(isLanInterface(n), isTrue, reason: n);
      }
    });
  });

  group('HealBudget', () {
    test('sweeps are spaced and stop after the last', () {
      final b = HealBudget(gapsMs: const [10, 20])..reset(0);
      expect(b.tryStart(0), isTrue);
      expect(b.tryStart(9), isFalse);
      expect(b.tryStart(10), isTrue);
      expect(b.tryStart(29), isFalse);
      expect(b.tryStart(30), isTrue);
      expect(b.tryStart(10000), isFalse);
      b.reset(10000, firstDelayMs: 8);
      expect(b.tryStart(10007), isFalse);
      expect(b.tryStart(10008), isTrue);
    });

    test('a good connection refills it, but only once per refill gap', () {
      final b = HealBudget(gapsMs: const [10], refillGapMs: 1000)..reset(0);
      expect(b.tryStart(0), isTrue);
      expect(b.tryStart(10), isTrue);
      expect(b.tryStart(20), isFalse);
      b.refill();
      expect(b.tryStart(500), isFalse);
      expect(b.tryStart(1000), isTrue);
      expect(b.tryStart(1010), isTrue);
      expect(b.tryStart(1020), isFalse);
      // A TV that keeps connecting and dropping: refills keep being asked for
      var started = 0;
      for (var t = 1030; t < 10000; t += 30) {
        b.refill();
        if (b.tryStart(t)) started++;
      }
      expect(started, lessThanOrEqualTo(9 * 2));
    });

    test('a refill asked for too early is given once the gap is over, one time', () {
      final b = HealBudget(gapsMs: const [10], refillGapMs: 1000)..reset(0);
      expect(b.tryStart(0), isTrue);
      expect(b.tryStart(10), isTrue);
      b.refill();
      expect(b.tryStart(999), isFalse);
      expect(b.tryStart(5000), isTrue);
      expect(b.tryStart(5010), isTrue);
      expect(b.tryStart(5020), isFalse);
      expect(b.tryStart(50000), isFalse);
    });
  });

  group('TvIpHeal', () {
    const dead = '10.0.0.99';
    const fakeUdn = 'udn-fake';

    Future<(Prefs, TvIpHeal, List<String>)> setUp({
      String ip = dead,
      String udn = fakeUdn,
      List<FoundTv> found = const [FoundTv('10.0.0.2', fakeUdn)],
      Future<String?> Function(String)? fingerprint,
      Future<List<FoundTv>> Function()? discover,
    }) async {
      final p = await _prefs({'tv_ip': ip, 'client_key': 'k'});
      final id = TvStore.list(p).single.id;
      if (udn.isNotEmpty) TvStore.fillUdn(p, id, ip, udn);
      final asked = <String>[];
      final heal = TvIpHeal(
        p,
        discover: discover ?? () async => found,
        fingerprint: (ip) {
          asked.add(ip);
          return fingerprint?.call(ip) ?? Future.value(null);
        },
        now: () => 0,
      )..begin();
      return (p, heal, asked);
    }

    Future<bool> run(TvIpHeal heal, Presence p, {bool neverOpened = true}) async {
      var moved = false;
      heal.onPresence(p, neverOpened: neverOpened, onMoved: () => moved = true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      return moved;
    }

    test('an unreachable TV found elsewhere is moved', () async {
      final (p, heal, _) = await setUp();
      expect(await run(heal, const PresenceUnreachable()), isTrue);
      expect(p.tvIp, '10.0.0.2');
      expect(TvStore.active(p)!.ip, '10.0.0.2');
      expect(p.clientKey, 'k');
    });

    test('a TV with another UDN at the new address is left alone', () async {
      final (p, heal, _) = await setUp(found: const [FoundTv('10.0.0.2', 'someone-elses')]);
      expect(await run(heal, const PresenceUnreachable()), isFalse);
      expect(p.tvIp, dead);
    });

    test('a port-scan hit without UDN is asked unicast and matched', () async {
      final (p, heal, asked) = await setUp(
        found: const [FoundTv('10.0.0.2', null)],
        fingerprint: (ip) async => ip == '10.0.0.2' ? fakeUdn : null,
      );
      expect(await run(heal, const PresenceUnreachable()), isTrue);
      expect(p.tvIp, '10.0.0.2');
      expect(asked, containsAll([dead, '10.0.0.2']));
    });

    test('a TV that still answers at its saved address starts no sweep', () async {
      var swept = false;
      final (p, heal, _) = await setUp(
        fingerprint: (_) async => fakeUdn,
        discover: () async {
          swept = true;
          return const [FoundTv('10.0.0.2', fakeUdn)];
        },
      );
      expect(await run(heal, const PresenceUnreachable()), isFalse);
      expect(swept, isFalse);
      expect(p.tvIp, dead);
    });

    test('a socket that opened (TV in standby) is not a moved TV', () async {
      final (p, heal, asked) = await setUp();
      expect(await run(heal, const PresenceUnreachable(), neverOpened: false), isFalse);
      expect(asked, isEmpty);
      expect(p.tvIp, dead);
    });

    test('a TV saved without a UDN is not searched for', () async {
      final (p, heal, asked) = await setUp(udn: '');
      expect(await run(heal, const PresenceUnreachable()), isFalse);
      expect(asked, isEmpty);
      expect(p.tvIp, dead);
    });

    test('a pairing prompt at the old address also triggers the search, but only with a stored key', () async {
      final (p, heal, _) = await setUp();
      expect(await run(heal, const PresenceNeedsPairing()), isTrue);
      expect(p.tvIp, '10.0.0.2');
      final p2 = await _prefs({'tv_ip': dead});
      TvStore.fillUdn(p2, TvStore.list(p2).single.id, dead, fakeUdn);
      final heal2 = TvIpHeal(p2, discover: () async => const [FoundTv('10.0.0.2', fakeUdn)], fingerprint: (_) async => null, now: () => 0)..begin();
      expect(await run(heal2, const PresenceNeedsPairing()), isFalse);
    });

    test('a TV switched to while the search ran keeps its own address', () async {
      final (p, _, b) = await _twoTvs();
      final gate = Completer<List<FoundTv>>();
      final a = TvStore.list(p).first;
      TvStore.switchTo(p, a.id);
      final heal = TvIpHeal(p, discover: () => gate.future, fingerprint: (_) async => null, now: () => 0)..begin();
      var moved = false;
      heal.onPresence(const PresenceUnreachable(), neverOpened: true, onMoved: () => moved = true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      TvStore.switchTo(p, b.id);
      gate.complete(const [FoundTv('10.0.0.50', 'udn-a')]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(moved, isTrue);
      expect(p.tvIp, '10.0.0.6');
      expect(p.clientKey, 'key-b');
      expect(_tv(p, a.id).ip, '10.0.0.50');
      expect(_tv(p, b.id).ip, '10.0.0.6');
    });

    test('a result that arrives after the app left the foreground is dropped', () async {
      final gate = Completer<List<FoundTv>>();
      final (p, heal, _) = await setUp(discover: () => gate.future);
      var moved = false;
      heal.onPresence(const PresenceUnreachable(), neverOpened: true, onMoved: () => moved = true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      heal.end();
      gate.complete(const [FoundTv('10.0.0.2', fakeUdn)]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(moved, isFalse);
      expect(p.tvIp, dead);
    });

    test('a result that arrives after the app left the foreground during the fingerprint starts no sweep', () async {
      final gate = Completer<String?>();
      var swept = false;
      final (p, heal, _) = await setUp(
        fingerprint: (_) => gate.future,
        discover: () async {
          swept = true;
          return const [FoundTv('10.0.0.2', fakeUdn)];
        },
      );
      var moved = false;
      heal.onPresence(const PresenceUnreachable(), neverOpened: true, onMoved: () => moved = true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      heal.end();
      gate.complete(null);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(swept, isFalse);
      expect(moved, isFalse);
      expect(p.tvIp, dead);
    });

    test('nothing is searched or filled while the heal is ended, and begin starts it again', () async {
      final (p, heal, asked) = await setUp();
      heal.end();
      expect(await run(heal, const PresenceUnreachable()), isFalse);
      expect(await run(heal, const PresenceNeedsPairing()), isFalse);
      expect(await run(heal, const PresenceReported('Active', null)), isFalse);
      expect(asked, isEmpty);
      heal.begin();
      expect(await run(heal, const PresenceUnreachable()), isTrue);
      expect(p.tvIp, '10.0.0.2');
    });

    test('no search starts while an add is in progress, even with a running heal', () async {
      final (p, heal, asked) = await setUp(found: const [FoundTv('10.0.0.9', fakeUdn)]);
      TvStore.beginAdd(p);
      addTearDown(() => TvStore.cancelAdd(p));
      await p.setTvIp('10.0.0.9');
      expect(await run(heal, const PresenceUnreachable()), isFalse);
      expect(await run(heal, const PresenceReported('Active', null)), isFalse);
      expect(asked, isEmpty);
      expect(TvStore.active(p)!.ip, dead);
    });

    test('no search starts without a network but mobile data, and the budget is kept', () async {
      var lan = false;
      var sweeps = 0;
      final p = await _prefs({'tv_ip': dead, 'client_key': 'k'});
      TvStore.fillUdn(p, TvStore.list(p).single.id, dead, fakeUdn);
      final heal = TvIpHeal(
        p,
        discover: () async {
          sweeps++;
          return const [FoundTv('10.0.0.2', fakeUdn)];
        },
        fingerprint: (_) async => null,
        hasLan: () async => lan,
        now: () => 0,
      )..begin();
      for (var i = 0; i < 6; i++) {
        expect(await run(heal, const PresenceUnreachable()), isFalse);
      }
      expect(sweeps, 0);
      lan = true;
      expect(await run(heal, const PresenceUnreachable()), isTrue);
      expect(sweeps, 1);
    });

    test('a good connection gives a spent budget a new start, at most once per gap', () async {
      var t = 0;
      var sweeps = 0;
      final p = await _prefs({'tv_ip': dead, 'client_key': 'k'});
      TvStore.fillUdn(p, TvStore.list(p).single.id, dead, fakeUdn);
      final heal = TvIpHeal(
        p,
        discover: () async {
          sweeps++;
          return const [];
        },
        fingerprint: (_) async => null,
        now: () => t,
      )..begin();
      for (final at in [0, 15000, 45000, 105000, 200000]) {
        t = at;
        await run(heal, const PresenceUnreachable());
      }
      expect(sweeps, 4);
      // A reconnect inside the gap changes nothing
      t = 300000;
      await run(heal, const PresenceReported('Active', null));
      t = 300100;
      await run(heal, const PresenceUnreachable());
      expect(sweeps, 4);
      // After a quiet while it does
      t = 700000;
      await run(heal, const PresenceReported('Active', null));
      await run(heal, const PresenceUnreachable());
      expect(sweeps, 5);
    });

    test('sweeps stop after the budget and start over on a wake', () async {
      var t = 0;
      var sweeps = 0;
      final p = await _prefs({'tv_ip': dead, 'client_key': 'k'});
      TvStore.fillUdn(p, TvStore.list(p).single.id, dead, fakeUdn);
      final heal = TvIpHeal(
        p,
        discover: () async {
          sweeps++;
          return const [];
        },
        fingerprint: (_) async => null,
        now: () => t,
      )..begin();
      for (final at in [0, 1000, 15000, 45000, 105000, 200000, 400000]) {
        t = at;
        await run(heal, const PresenceUnreachable());
      }
      expect(sweeps, 4);
      heal.onWake();
      t = 400100;
      await run(heal, const PresenceUnreachable());
      expect(sweeps, 4);
      t = 408000;
      await run(heal, const PresenceUnreachable());
      expect(sweeps, 5);
    });

    test('a registered connection fills in a missing UDN once per foreground session', () async {
      var asks = 0;
      final (p, heal, _) = await setUp(
        ip: '10.0.0.5',
        udn: '',
        fingerprint: (_) async {
          asks++;
          return asks == 1 ? null : 'udn-x';
        },
      );
      await run(heal, const PresenceReported('Active', null));
      expect(TvStore.active(p)!.udn, '');
      await run(heal, const PresenceReported('Active', null));
      expect(asks, 1);
      heal.begin();
      await run(heal, const PresenceReported('Active', null));
      expect(TvStore.active(p)!.udn, 'udn-x');
    });
  });
}
