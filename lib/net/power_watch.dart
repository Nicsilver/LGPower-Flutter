// Following the TV's power state on one command session, including TVs that
// cannot report one.
import 'dart:async';

import '../core/prefs.dart';
import 'command_session.dart';
import 'ssap_messages.dart';
import 'webos_client.dart'
    show CmdError, Presence, PresenceAssumedOff, PresenceAssumedOn, PresenceReported, PresenceUnknown, Result;

class PowerTiming {
  const PowerTiming({
    this.confirm = const Duration(milliseconds: 500),
    this.askAgain = const Duration(seconds: 5),
    this.reply = const Duration(seconds: 5),
    this.shutdown = const Duration(seconds: 10),
  });

  /// Between the first "no such service" and the ask that confirms it.
  final Duration confirm;

  /// Between later asks of a TV without the service.
  final Duration askAgain;

  /// How long such a TV has to answer one of those before it counts as gone.
  final Duration reply;

  /// How long such a TV may still take connections after our turnOff.
  final Duration shutdown;
}

const String noScreenOffMessage = "This TV can't turn off only its screen";

Result screenOffResult(Result result) =>
    result is CmdError && isSsapMissingService(result.message)
        ? const CmdError(noScreenOffMessage)
        : result;

const String noSettingsMessage = "This TV can't change picture or sound settings from an app";

Result settingsResult(Result result) =>
    result is CmdError && isSsapMissingService(result.message)
        ? const CmdError(noSettingsMessage)
        : result;

/// What a session assumes about a TV with no power service. Such a TV never
/// says it is going off, so our own turnOff is taken as the sign. It holds for
/// as long as the session does, since a TV can keep its socket open in standby.
/// A later session counts as on again, except before [offUntil]: a TV on its
/// way down may still take one.
class AssumedPower {
  AssumedPower({this.offUntil});

  final DateTime? offUntil;
  bool _assuming = false;
  bool _turnedOff = false;

  bool get isOff => _turnedOff || (offUntil?.isAfter(DateTime.now()) ?? false);

  Presence assume() {
    _assuming = true;
    return isOff ? const PresenceAssumedOff() : const PresenceAssumedOn();
  }

  void reported() {
    _assuming = false;
    _turnedOff = false;
  }

  /// The TV took our turnOff. True when that is all there is to go by.
  bool tookTurnOff() => _turnedOff = _assuming;
}

const String _powerSeenKey = 'power_state_seen';
const perTvPowerKeys = [_powerSeenKey];

/// Remembers which saved TVs have a power service. Filed with the pairing key,
/// which another TV put under the same entry would not share.
class PowerServiceMemory {
  PowerServiceMemory(this._prefs, String? tv) : _key = tv == null ? _powerSeenKey : '${_powerSeenKey}_$tv';

  final Prefs _prefs;
  final String _key;

  bool get seen {
    final pairing = _prefs.clientKey ?? '';
    return pairing.isNotEmpty && _prefs.getString(_key) == pairing;
  }

  void note() {
    final pairing = _prefs.clientKey ?? '';
    if (pairing.isEmpty || seen) return;
    unawaited(_prefs.setString(_key, pairing));
  }
}

/// What a frame of the power subscription says about the TV.
Presence powerPresence(Map<String, dynamic> frame) {
  final payload = frame['type'] == 'response' ? frame['payload'] : null;
  // A failed update has no state; read as a state it would count as "on"
  final state = payload is Map ? payload['state'] : null;
  if (state is! String || state.isEmpty) return const PresenceUnknown();
  final processing = (payload as Map)['processing'];
  return PresenceReported(state, processing is String && processing.isNotEmpty ? processing : null);
}

/// Returns once [session] is gone or [cancelled] completes.
///
/// webOS 1.x has no power service and answers 404, which would leave presence
/// unknown for good. Such a TV counts as on for as long as it keeps answering.
/// One 404 is not proof (a TV can say it before its services are up), so it
/// takes two, and the TV is still asked afterwards so that a real state takes
/// over. Nothing is ever pushed by such a TV, so those repeat asks are also how
/// one that went silent is noticed ahead of the ping.
///
/// A TV that [reportsPower] is never assumed on, nor dropped for a late answer:
/// its 404 stays unknown until the state arrives.
Future<void> followPowerState(
  CommandSession session,
  String uri, {
  required void Function(Presence) publish,
  required Future<void> cancelled,
  required bool Function() reportsPower,
  required void Function() onReported,
  PowerTiming timing = const PowerTiming(),
}) async {
  // One listener for the whole session: one per ask would pile up on a remote
  // that is left open for days
  var over = false;
  Completer<void>? waiting;
  void wake() {
    if (waiting != null && !waiting!.isCompleted) waiting!.complete();
  }

  void end(_) {
    over = true;
    wake();
  }

  unawaited(cancelled.then(end));
  unawaited(session.awaitDeath().then(end));

  Future<void> wait(Duration? max) async {
    if (over) return;
    waiting = Completer<void>();
    final timer = max == null ? null : Timer(max, wake);
    await waiting!.future;
    timer?.cancel();
  }

  bool done() => over || session.state == CmdState.dead;

  var refusals = 0;
  Presence? assumed;
  while (true) {
    var answered = false;
    var noService = false;
    final id = session.subscribe(uri, (_) {}, onFrame: (frame) {
      if (over) return;
      // Only the first answer decides; an error after a state means that state
      // no longer holds
      if (!answered && frame['type'] == 'error' && isSsapMissingService(ssapErrorText(frame))) {
        noService = true;
      } else {
        final presence = powerPresence(frame);
        if (presence is PresenceReported) {
          session.power.reported();
          onReported();
        }
        publish(presence);
      }
      if (!answered) {
        answered = true;
        wake();
      }
    });
    if (id == null) {
      await wait(null);
      return;
    }
    try {
      // The first answer may take as long as it likes; a repeat that gets
      // none means the TV is gone
      await wait(refusals == 0 || reportsPower() ? null : timing.reply);
      if (done()) return;
      if (!answered) {
        session.close(why: 'no answer to the power state');
        return;
      }
      if (!noService) {
        await wait(null);
        return;
      }
    } finally {
      session.unsubscribe(id, tellTv: !noService);
    }
    refusals++;
    if (reportsPower()) {
      if (refusals == 1) publish(const PresenceUnknown());
    } else if (refusals >= 2) {
      final now = session.power.assume();
      if (now != assumed) publish(now);
      assumed = now;
    }
    await wait(refusals < 2 ? timing.confirm : timing.askAgain);
    if (done()) return;
  }
}
