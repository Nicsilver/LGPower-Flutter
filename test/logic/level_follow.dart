// The volume and brightness sliders following the TV: what the TV's own remote
// or a picture mode switch does, without moving a level under the finger.
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lgpower/core/prefs.dart';
import 'package:lgpower/core/right_pill.dart';
import 'package:lgpower/net/tv_ip_heal.dart';
import 'package:lgpower/net/webos_client.dart';
import 'package:lgpower/ui/main/level_sync.dart';
import 'package:lgpower/ui/main/remote_controller.dart';

import '../widget/main_screen_test.dart' show FakeWebOsClient;

/// A TV with a brightness per picture mode, which pushes only when a test says so.
class _Tv extends FakeWebOsClient {
  _Tv(super.prefs);

  String mode = 'expert1';
  final brightnessByMode = {'expert1': 70, 'eco': 55};
  int volume = 18;

  /// Answers to the next reads of both levels, given when a test completes them.
  Completer<void>? slowRead;
  Completer<Result>? slowSwitch;
  int polls = 0;
  bool keysThrow = false;
  bool steps = false;

  @override
  bool get volumeNeedsKeys => steps;

  /// While set, reads still answer with this mode, like a TV mid-switch.
  String? stillReports;

  int get brightness => brightnessByMode[stillReports ?? mode]!;

  @override
  Future<int?> getBrightness() async => brightness;

  @override
  Future<VolumeState?> getVolume() async => VolumeState(volume, false);

  @override
  Future<TvState?> getTvState() async {
    polls++;
    final state = TvState(brightness, volume, false);
    await slowRead?.future;
    return state;
  }

  @override
  Future<Result> setPictureMode(String next) async {
    mode = next;
    return slowSwitch?.future ?? const Success();
  }

  @override
  Future<Result> setBrightness(int level) async {
    brightnessByMode[mode] = level;
    return super.setBrightness(level);
  }

  @override
  Future<Result> pressKey(String keyCode, {Object? hold}) async {
    if (keysThrow) throw StateError('socket');
    if (keyCode == 'VOLUMEUP') volume++;
    return super.pressKey(keyCode);
  }

  void pushVolume(int level) => volumeListeners.last(VolumeState(level, false));
  void pushBrightness(int level) => brightnessListeners.last(level);
  int get liveVolumeWatches => volumeListeners.length - volumeStops;
  int get liveBrightnessWatches => brightnessListeners.length - brightnessStops;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Prefs prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({'tv_ip': 'fake-tv'});
    prefs = await Prefs.load();
  });

  /// Runs [body] against a remote that is open and connected, on fake time.
  void withRemote(void Function(FakeAsync, RemoteController, _Tv) body) {
    fakeAsync((async) {
      final tv = _Tv(prefs);
      final remote = RemoteController(
        client: tv,
        prefs: prefs,
        heal: TvIpHeal(prefs, fingerprint: (_) async => null, discover: () async => []),
        clock: () => async.elapsed,
      );
      remote.onResume();
      tv.emit(const PresenceReported('Active', null));
      async.flushMicrotasks();
      body(async, remote, tv);
      remote.dispose();
    });
  }

  test('the TV pushes of volume and brightness move the sliders', () {
    withRemote((async, remote, tv) {
      tv.pushVolume(33);
      tv.pushBrightness(61);
      expect((remote.currentVolume, remote.currentBrightness), (33, 61));
    });
  });

  test('a TV that pushes nothing is still read again after the app was in the background', () {
    withRemote((async, remote, tv) {
      remote.onPause();
      tv.volume = 40;
      tv.brightnessByMode['expert1'] = 25;
      remote.onResume();
      tv.emit(const PresenceReported('Active', null));
      async.flushMicrotasks();
      expect((remote.currentVolume, remote.currentBrightness), (40, 25));
      tv.volume = 41;
      async.elapse(const Duration(seconds: 5));
      expect(remote.currentVolume, 41);
    });
  });

  test('the poll stays at one read per 5 s through reports and quick pauses, and stops with the TV', () {
    withRemote((async, remote, tv) {
      expect(tv.polls, 1);
      const on = PresenceReported('Active', null);
      tv.emit(on);
      tv.emit(on);
      async.flushMicrotasks();
      expect(tv.polls, 1);

      // Left and back while a read is still unanswered
      final slow = tv.slowRead = Completer<void>();
      async.elapse(const Duration(seconds: 5));
      expect(tv.polls, 2);
      remote.onPause();
      remote.onResume();
      tv.emit(on);
      tv.slowRead = null;
      slow.complete();
      async.flushMicrotasks();
      final before = tv.polls;
      async.elapse(const Duration(seconds: 15));
      expect(tv.polls - before, 3);

      tv.emit(const PresenceReported('Power Off', null));
      async.elapse(const Duration(seconds: 20));
      expect(tv.polls - before, 3);
      tv.emit(on);
      async.flushMicrotasks();
      expect(tv.polls - before, 4);
      remote.onPause();
      async.elapse(const Duration(seconds: 20));
      expect(tv.polls - before, 4);
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('one watch of each while the remote is open, none in the background', () {
    withRemote((async, remote, tv) {
      expect((tv.liveVolumeWatches, tv.liveBrightnessWatches), (1, 1));
      remote.startWatching();
      remote.onResume();
      async.flushMicrotasks();
      expect((tv.liveVolumeWatches, tv.liveBrightnessWatches), (1, 1));
      remote.onPause();
      expect((tv.liveVolumeWatches, tv.liveBrightnessWatches), (0, 0));
      // A push still queued from the stopped watch is nobody's
      tv.pushVolume(99);
      expect(remote.currentVolume, 18);
    });
  });

  test('no brightness watch while the right pill is channel', () async {
    await RightPill.set(prefs, RightPill.channel);
    withRemote((async, remote, tv) {
      expect((tv.liveVolumeWatches, tv.liveBrightnessWatches), (1, 0));
    });
  });

  test('a picture mode switch shows the new level once the TV reports it', () {
    withRemote((async, remote, tv) {
      tv.stillReports = 'expert1';
      remote.setPictureMode('eco');
      async.elapse(const Duration(milliseconds: 500));
      expect(remote.currentBrightness, 70);
      tv.stillReports = null;
      async.elapse(const Duration(seconds: 1));
      expect(remote.currentBrightness, 55);
    });
  });

  test('taps right after a picture mode pick step from the new mode', () {
    withRemote((async, remote, tv) {
      final switched = tv.slowSwitch = Completer<Result>();
      remote.setPictureMode('eco');
      remote.brightnessTapUp();
      remote.brightnessTapUp();
      async.elapse(const Duration(seconds: 1));
      expect(tv.setBrightnessCalls, isEmpty);
      switched.complete(const Success());
      async.elapse(const Duration(milliseconds: 200));
      expect(tv.setBrightnessCalls, [65]);
      remote.brightnessTapDown();
      async.elapse(const Duration(seconds: 6));
      expect(tv.setBrightnessCalls, [65, 60]);
      expect(remote.currentBrightness, 60);
    });
  });

  test('taps after a pick the TV refused still count, taps before leaving do not', () {
    withRemote((async, remote, tv) {
      final refused = tv.slowSwitch = Completer<Result>();
      remote.setPictureMode('eco');
      remote.brightnessTapDown();
      refused.complete(const CmdError('no'));
      tv.mode = 'expert1';
      async.flushMicrotasks();
      expect(tv.setBrightnessCalls, [65]);

      tv.slowSwitch = null;
      remote.setPictureMode('eco');
      remote.brightnessTapDown();
      remote.onPause();
      remote.onResume();
      async.elapse(const Duration(seconds: 6));
      expect(tv.setBrightnessCalls, [65]);
      remote.brightnessTapDown();
      async.flushMicrotasks();
      expect(tv.setBrightnessCalls, [65, 50]);
    });
  });

  test('a drag the system takes away sends nothing more and follows the TV again', () {
    withRemote((async, remote, tv) {
      remote.volumeDragMove(60);
      remote.volumeDragDropped();
      remote.brightnessDragMove(20);
      remote.brightnessDragDropped();
      async.elapse(const Duration(seconds: 1));
      expect([...tv.setVolumeCalls, ...tv.setBrightnessCalls], isEmpty);
      expect((remote.currentVolume, remote.currentBrightness), (18, 70));
      tv.pushVolume(30);
      expect(remote.currentVolume, 30);
    });
  });

  test('a stepped drag that is taken away stops where it got to', () {
    withRemote((async, remote, tv) {
      tv.steps = true;
      remote.volumeDragMove(60);
      async.elapse(const Duration(milliseconds: 250));
      remote.volumeDragDropped();
      final pressed = tv.pressedKeys.length;
      expect(pressed, greaterThan(0));
      async.elapse(const Duration(seconds: 1));
      expect(tv.pressedKeys.length, pressed);
      expect(remote.currentVolume, tv.volume);
      tv.pushVolume(5);
      expect(remote.currentVolume, 5);
    });
  });

  test('a key that throws does not leave the slider deaf', () {
    withRemote((async, remote, tv) {
      tv.keysThrow = true;
      remote.hardwareVolumeUp().ignore();
      async.elapse(const Duration(seconds: 1));
      tv.pushVolume(12);
      expect(remote.currentVolume, 12);
    });
  });

  test('the poll does not undo a mute that is still settling', () {
    withRemote((async, remote, tv) {
      async.elapse(const Duration(milliseconds: 4500));
      remote.toggleMute();
      async.elapse(const Duration(seconds: 1));
      expect(tv.polls, 2);
      expect(remote.currentMuted, isTrue);
    });
  });

  test('a drag during the switch wins over pushes and reads', () {
    withRemote((async, remote, tv) {
      tv.stillReports = 'expert1';
      remote.setPictureMode('eco');
      remote.brightnessDragMove(80);
      tv.pushBrightness(55);
      async.elapse(const Duration(seconds: 6));
      expect(remote.currentBrightness, 80);
      tv.stillReports = null;
      remote.brightnessDragEnd(82);
      async.elapse(const Duration(seconds: 6));
      expect(remote.currentBrightness, 82);
      expect(tv.brightnessByMode['eco'], 82);
    });
  });

  test('a late echo of the app own taps does not move the slider back', () {
    withRemote((async, remote, tv) {
      remote.volumeTapUp();
      remote.volumeTapUp();
      async.flushMicrotasks();
      tv.pushVolume(19);
      expect(remote.currentVolume, 20);
      async.elapse(LevelSync.echo);
      expect(remote.currentVolume, 20);
      tv.pushVolume(31);
      expect(remote.currentVolume, 31);
    });
  });

  test('the TV remote right after an own change is read once the echo time is over', () {
    withRemote((async, remote, tv) {
      remote.volumeTapUp();
      async.elapse(const Duration(milliseconds: 300));
      tv.volume = 7;
      tv.pushVolume(7);
      expect(remote.currentVolume, 19);
      async.elapse(LevelSync.echo);
      expect(remote.currentVolume, 7);
    });
  });

  test('a mute keeps the pushes of the unsettled state off the button', () {
    withRemote((async, remote, tv) {
      remote.toggleMute();
      async.flushMicrotasks();
      tv.pushVolume(18);
      expect(remote.currentMuted, isTrue);
    });
  });
}
