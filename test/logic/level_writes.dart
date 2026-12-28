// Volume and brightness levels go to the TV one at a time, and the last one
// chosen is the one it ends on.
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lgpower/core/prefs.dart';
import 'package:lgpower/core/tv_store.dart';
import 'package:lgpower/net/tv_ip_heal.dart';
import 'package:lgpower/net/webos_client.dart';
import 'package:lgpower/ui/main/level_writes.dart';
import 'package:lgpower/ui/main/remote_controller.dart';

import '../widget/main_screen_test.dart' show FakeWebOsClient;

/// A TV that applies and answers a level when a test finishes the write, in
/// whatever order.
class _SlowTv extends FakeWebOsClient {
  _SlowTv(super.prefs);

  final writes = <(int, Completer<Result>)>[];
  int level = 0;

  Future<Result> _write(int to) {
    final answer = Completer<Result>();
    writes.add((to, answer));
    return answer.future;
  }

  void finish(int index) {
    final (to, answer) = writes[index];
    level = to;
    answer.complete(const Success());
  }

  List<int> get asked => [for (final (level, _) in writes) level];

  @override
  Future<Result> setBrightness(int level) => _write(level);

  @override
  Future<Result> setVolume(int level) => _write(level);

  @override
  Future<int?> getBrightness() async => level;

  @override
  Future<VolumeState?> getVolume() async => VolumeState(level, false);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Prefs prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({'tv_ip': 'fake-tv'});
    prefs = await Prefs.load();
  });

  group('the queue', () {
    late String tv;
    late LevelWrites writes;
    late List<int> sent;
    setUp(() {
      tv = 'living room';
      writes = LevelWrites(() => tv);
      sent = [];
    });
    Future<void> write(int level) => writes.write((_) async => sent.add(level));

    test('a level with a newer one behind it is skipped but still done', () async {
      await Future.wait([write(20), write(25), write(30)]);
      expect(sent, [30]);
    });

    test('dropping an older level keeps the newer one', () async {
      final drag = write(20);
      final turn = writes.turn;
      final end = write(25);
      writes.drop(turn);
      await Future.wait([drag, end]);
      expect(sent, [25]);
    });

    test('a level for the TV before a switch is not sent to the new one', () async {
      final old = write(20);
      tv = 'bedroom';
      await old;
      await write(30);
      expect(sent, [30]);
    });

    test('a failed send does not block the next', () async {
      late Future<void> next;
      final failed = writes.write((_) async {
        next = write(30);
        throw StateError('socket');
      });
      await expectLater(failed, throwsStateError);
      await next;
      expect(sent, [30]);
    });

    test('a level is no longer wanted once a newer one waits', () async {
      final seen = <bool>[];
      late Future<void> next;
      await writes.write((wanted) async {
        seen.add(wanted());
        next = write(60);
        seen.add(wanted());
      });
      await next;
      expect(seen, [true, false]);
    });
  });

  void withRemote(void Function(FakeAsync, RemoteController, _SlowTv) body) {
    fakeAsync((async) {
      final tv = _SlowTv(prefs);
      final remote = RemoteController(
        client: tv,
        prefs: prefs,
        heal: TvIpHeal(prefs, fingerprint: (_) async => null, discover: () async => []),
        clock: () => async.elapsed,
      );
      async.flushMicrotasks();
      body(async, remote, tv);
      remote.dispose();
    });
  }

  const tick = Duration(milliseconds: 60);
  final sliders = {
    'brightness': (
      move: (RemoteController r, int level) => r.brightnessDragMove(level),
      end: (RemoteController r, int level) => r.brightnessDragEnd(level),
      cancel: (RemoteController r) => r.brightnessDragDropped(),
    ),
    'volume': (
      move: (RemoteController r, int level) => r.volumeDragMove(level),
      end: (RemoteController r, int level) => r.volumeDragEnd(level),
      cancel: (RemoteController r) => r.volumeDragDropped(),
    ),
  };

  for (final MapEntry(key: name, value: slider) in sliders.entries) {
    test('$name: the release waits for the level on its way, however slow', () {
      withRemote((async, remote, tv) {
        slider.move(remote, 57);
        async.elapse(tick);
        slider.end(remote, 60);
        async.elapse(const Duration(seconds: 3));
        expect(tv.asked, [57]);
        tv.finish(0);
        async.flushMicrotasks();
        expect(tv.asked, [57, 60]);
        tv.finish(1);
        async.elapse(const Duration(seconds: 1));
        expect(tv.level, 60);
      });
    });

    test('$name: a drag taken away sends nothing after the level on its way', () {
      withRemote((async, remote, tv) {
        slider.move(remote, 40);
        async.elapse(tick);
        slider.end(remote, 45);
        slider.move(remote, 50);
        tv.finish(0);
        async.elapse(tick);
        // 45 or 50 is on its way now, whichever came first
        final before = tv.asked;
        slider.move(remote, 70);
        slider.cancel(remote);
        tv.finish(1);
        async.elapse(const Duration(seconds: 1));
        expect(tv.asked, before);
      });
    });
  }

  test('brightness: a drag level waiting behind a tap goes with the cancelled drag', () {
    withRemote((async, remote, tv) {
      remote.brightnessTapUp();
      async.flushMicrotasks();
      expect(tv.asked, hasLength(1));
      remote.brightnessDragMove(80);
      async.elapse(tick);
      remote.brightnessDragDropped();
      tv.finish(0);
      async.elapse(const Duration(seconds: 1));
      expect(tv.asked, hasLength(1));
    });
  });

  test('brightness: quick taps end on the last one', () {
    withRemote((async, remote, tv) {
      remote.setBrightnessBar(50);
      for (var i = 0; i < 3; i++) {
        remote.brightnessTapUp();
        async.flushMicrotasks();
      }
      tv.finish(0);
      async.flushMicrotasks();
      tv.finish(1);
      async.elapse(const Duration(seconds: 1));
      expect(tv.asked, [55, 65]);
      expect(remote.currentBrightness, 65);
    });
  });

  test('brightness: the released level is still sent when the remote closes', () {
    withRemote((async, remote, tv) {
      remote.brightnessDragMove(57);
      async.elapse(tick);
      remote.brightnessDragEnd(60);
      remote.onPause();
      tv.finish(0);
      async.flushMicrotasks();
      expect(tv.asked, [57, 60]);
    });
  });

  test('brightness: a level still waiting is not sent to the TV switched to', () {
    final first = TvStore.activeId(prefs)!;
    TvStore.addFromLive(prefs, 'Bedroom');
    withRemote((async, remote, tv) {
      remote.brightnessDragMove(57);
      async.elapse(tick);
      remote.brightnessDragEnd(60);
      unawaited(remote.switchTv(first));
      tv.finish(0);
      async.elapse(const Duration(seconds: 1));
      expect(tv.asked, [57]);
    });
  });

  test('volume: a set that ignores setVolume is not stepped back after a tap', () {
    withRemote((async, remote, tv) {
      remote.volumeDragEnd(20);
      async.flushMicrotasks();
      tv.finish(0);
      tv.level = 10;
      async.elapse(const Duration(milliseconds: 100));
      final settled = tv.pressedKeys.length;
      expect(settled, inInclusiveRange(1, 3));
      remote.volumeTapDown();
      async.elapse(const Duration(seconds: 2));
      expect(tv.pressedKeys.last, 'VOLUMEDOWN');
      expect(tv.pressedKeys, hasLength(settled + 1));
    });
  });
}
