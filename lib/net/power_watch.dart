// Following the TV's power state on one command session, including TVs that
// cannot report one.
import 'dart:async';

import 'command_session.dart';
import 'ssap_messages.dart';
import 'webos_client.dart' show CmdError, Presence, PresenceAssumedOn, PresenceReported, PresenceUnknown, Result;

class PowerTiming {
  const PowerTiming({
    this.confirm = const Duration(milliseconds: 500),
    this.askAgain = const Duration(seconds: 5),
    this.reply = const Duration(seconds: 5),
  });

  /// Between the first "no such service" and the ask that confirms it.
  final Duration confirm;

  /// Between later asks of a TV without the service.
  final Duration askAgain;

  /// How long such a TV has to answer one of those before it counts as gone.
  final Duration reply;
}

const String noScreenOffMessage = "This TV can't turn off only its screen";

Result screenOffResult(Result result) =>
    result is CmdError && isSsapMissingService(result.message)
        ? const CmdError(noScreenOffMessage)
        : result;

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
Future<void> followPowerState(
  CommandSession session,
  String uri, {
  required void Function(Presence) publish,
  required Future<void> cancelled,
  PowerTiming timing = const PowerTiming(),
}) async {
  var stopped = false;
  unawaited(cancelled.then((_) => stopped = true));
  final gone = Future.any([session.awaitDeath(), cancelled]);
  bool done() => stopped || session.state == CmdState.dead;

  var refusals = 0;
  while (true) {
    var noService = false;
    final answered = Completer<void>();
    final id = session.subscribe(uri, (_) {}, onFrame: (frame) {
      if (stopped) return;
      noService = frame['type'] == 'error' && isSsapMissingService(ssapErrorText(frame));
      if (!noService) publish(powerPresence(frame));
      if (!answered.isCompleted) answered.complete();
    });
    if (id == null) break;
    try {
      // The first answer may take as long as it likes; a repeat that gets
      // none means the TV is gone
      var reply = Future.any([answered.future, gone]);
      if (refusals > 0) reply = reply.timeout(timing.reply, onTimeout: () {});
      await reply;
      if (done()) return;
      if (!answered.isCompleted) {
        session.close(why: 'no answer to the power state');
        return;
      }
      if (!noService) {
        await gone;
        return;
      }
    } finally {
      session.unsubscribe(id, tellTv: !noService);
    }
    if (++refusals == 2) publish(const PresenceAssumedOn());
    await gone.timeout(refusals < 2 ? timing.confirm : timing.askAgain, onTimeout: () {});
    if (done()) return;
  }
  await gone;
}
