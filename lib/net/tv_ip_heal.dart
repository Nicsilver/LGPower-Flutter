import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;

import '../core/prefs.dart';
import '../core/tv_store.dart';
import 'tv_discovery.dart';
import 'webos_client.dart';

/// Where the saved TV now is, or null when it should stay put. Only a TV
/// that carries the same UDN counts: an address alone says nothing about
/// which TV answers there, and the key must never go to one that has not been
/// identified. A TV saved without a UDN is never healed.
String? healTarget(String savedUdn, String savedIp, List<FoundTv> found) {
  if (savedUdn.isEmpty) return null;
  final same = <String>{
    for (final f in found)
      if (sameUdn(f.udn, savedUdn)) f.ip,
  }.toList();
  if (same.isEmpty || same.contains(savedIp)) return null;
  return same.first;
}

/// Paces the searches so an unreachable TV costs a few sweeps, not a
/// permanent one: one at once the TV is found unreachable, then after each
/// gap in [gapsMs], then no more until [reset].
class HealBudget {
  HealBudget({
    this.gapsMs = const [15000, 30000, 60000],
    this.refillGapMs = 600000,
  });

  final List<int> gapsMs;

  /// Least time between a reset and the one a [refill] gives.
  final int refillGapMs;
  int _started = 0;
  int _notBefore = 0;
  int _lastReset = 0;
  bool _refillDue = false;

  void reset(int now, {int firstDelayMs = 0}) {
    _started = 0;
    _notBefore = now + firstDelayMs;
    _lastReset = now;
    _refillDue = false;
  }

  /// A good connection proves the TV is where it is saved, so a later move
  /// deserves fresh sweeps. Rate-limited: a TV that keeps connecting and
  /// dropping at its own address gets at most one budget per [refillGapMs],
  /// not one per reconnect. Only noted here and given by [tryStart]: a steady
  /// connection reports once, possibly long before the gap is over.
  void refill() => _refillDue = true;

  bool tryStart(int now) {
    if (_refillDue && now - _lastReset >= refillGapMs) reset(now);
    if (_started > gapsMs.length || now < _notBefore) return false;
    _notBefore = now + (_started < gapsMs.length ? gapsMs[_started] : 0);
    _started++;
    return true;
  }
}

/// Finds a saved TV again when its router handed it another address. Runs
/// only while the remote is in front, off the connect path, and never
/// registers: the TV is recognised by the UDN it reports over SSDP and its
/// description, and only then is the saved address changed. The existing
/// watcher connects with the stored client key as it always does.
class TvIpHeal {
  TvIpHeal(
    this.prefs, {
    Future<List<FoundTv>> Function()? discover,
    Future<String?> Function(String ip)? fingerprint,
    Future<bool> Function()? hasLan,
    int Function()? now,
  }) : _discover = discover ?? (() => discoverTvsDetailed(lanOnly: true)),
       _fingerprint = fingerprint ?? fingerprintTv,
       // An injected discovery stands in for the whole network stack
       _hasLan = hasLan ?? (discover == null ? lanAvailable : (() async => true)),
       _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  final Prefs prefs;
  final Future<List<FoundTv>> Function() _discover;
  final Future<String?> Function(String ip) _fingerprint;
  final Future<bool> Function() _hasLan;
  final int Function() _now;

  // A TV woken over the network needs a few seconds before it answers at all
  static const wakeFirstDelayMs = 8000;
  static const _maxAsked = 8;

  final _budget = HealBudget();
  int _generation = 0;
  bool _active = false;
  bool _searching = false;
  bool _filling = false;
  final _fillTried = <String>{};

  void begin() {
    _generation++;
    _active = true;
    _budget.reset(_now());
    _fillTried.clear();
  }

  /// A result that arrives after this is dropped, and presence reports are
  /// ignored until the next [begin]. The remote ends it before pushing
  /// Settings or Add TV, which can leave the live prefs holding another TV.
  void end() {
    _generation++;
    _active = false;
  }

  /// A TV that wakes up may well have a new address, so the sweeps start over
  /// once it has had time to boot.
  void onWake() => _budget.reset(_now(), firstDelayMs: wakeFirstDelayMs);

  /// Called for every report of the power watcher. [neverOpened] is true when
  /// the connection never got past connect/TLS; a TV in standby opens the
  /// socket and closes it again, so it is not a moved TV. [onMoved] runs after
  /// the saved address was changed.
  void onPresence(Presence p, {required bool neverOpened, required void Function() onMoved}) {
    if (!_active) return;
    switch (p) {
      // A different LG TV at the old address would ask for pairing, which
      // also needs a search
      case PresenceUnreachable():
        if (neverOpened) unawaited(_search(requireKey: false, onMoved: onMoved));
      case PresenceNeedsPairing():
        unawaited(_search(requireKey: true, onMoved: onMoved));
      case PresenceReported():
        _budget.refill();
        unawaited(_fillUdn());
      case PresenceUnknown():
        break;
    }
  }

  Future<void> _search({required bool requireKey, required void Function() onMoved}) async {
    if (TvStore.isAdding) return;
    final tv = TvStore.active(prefs);
    final ip = prefs.tvIp;
    if (tv == null || ip.isEmpty || tv.udn.isEmpty) return;
    if (requireKey && (prefs.clientKey ?? '').isEmpty) return;
    if (_searching) return;
    _searching = true;
    final gen = _generation;
    try {
      // Checked before the budget is spent: sweeps used up on mobile data
      // would be missing once Wi-Fi is back
      if (!await _hasLan() || gen != _generation) return;
      if (!_budget.tryStart(_now())) return;
      // A TV that answers at its saved address is where it was; the trouble
      // is something else
      if (sameUdn(await _fingerprint(ip), tv.udn)) return;
      // The fingerprint takes up to a second, in which the app can have left
      // the foreground
      if (gen != _generation) return;
      final found = await _withUdns(await _discover());
      final target = healTarget(tv.udn, ip, found);
      if (target == null || gen != _generation) return;
      if (TvStore.healIp(prefs, tv.id, ip, target)) onMoved();
    } catch (e) {
      debugPrint('TvIpHeal search failed: ${e.runtimeType}');
    } finally {
      _searching = false;
    }
  }

  // The multicast reply carries the UDN; TVs only the port scan saw get a
  // unicast ask
  Future<List<FoundTv>> _withUdns(List<FoundTv> found) async {
    final missing = [for (final f in found) if (f.udn == null) f].take(_maxAsked).toList();
    if (missing.isEmpty) return found;
    final asked = await Future.wait([for (final f in missing) _fingerprint(f.ip)]);
    final byIp = {for (var i = 0; i < missing.length; i++) missing[i].ip: asked[i]};
    return [for (final f in found) byIp.containsKey(f.ip) ? FoundTv(f.ip, byIp[f.ip]) : f];
  }

  /// A TV saved without a fingerprint gets one once a registered connection
  /// proves which device is at its address.
  Future<void> _fillUdn() async {
    if (TvStore.isAdding) return;
    final tv = TvStore.active(prefs);
    final ip = prefs.tvIp;
    if (tv == null || ip.isEmpty || tv.udn.isNotEmpty) return;
    if (_filling) return;
    if (!_fillTried.add('${tv.id}|$ip')) return;
    _filling = true;
    final gen = _generation;
    try {
      final udn = await _fingerprint(ip);
      if (udn != null && gen == _generation) TvStore.fillUdn(prefs, tv.id, ip, udn);
    } catch (e) {
      debugPrint('TvIpHeal udn fill failed: ${e.runtimeType}');
    } finally {
      _filling = false;
    }
  }
}
