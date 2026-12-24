import 'package:flutter_test/flutter_test.dart';
import 'package:lgpower/core/play_toggle.dart';

Map<String, dynamic> report([List<(String, String)> apps = const []]) => {
  'foregroundAppInfo': [
    for (final (id, state) in apps) {'appId': id, 'playState': state},
  ],
};

void main() {
  test('reported state decides whatever was sent last', () {
    for (final last in [null, 'PLAY', 'PAUSE']) {
      expect(playPauseKey(PlayState.playing, last), 'PAUSE');
      expect(playPauseKey(PlayState.paused, last), 'PLAY');
    }
  });

  test('without a state the keys take turns starting with pause', () {
    final toggle = PlayToggle();
    expect([for (var i = 0; i < 3; i++) toggle.press()], ['PAUSE', 'PLAY', 'PAUSE']);
  });

  test('a rejected call takes turns', () {
    final toggle = PlayToggle();
    toggle.report(null);
    expect(toggle.press(), 'PAUSE');
    toggle.report(null);
    expect(toggle.press(), 'PLAY');
  });

  test('a quick second press does the opposite', () {
    final toggle = PlayToggle();
    toggle.report(report([('youtube', 'paused')]));
    expect(toggle.press(), 'PLAY');
    expect(toggle.press(), 'PAUSE');
  });

  test('the next report wins over the assumed state', () {
    final toggle = PlayToggle();
    toggle.report(report([('youtube', 'playing')]));
    expect(toggle.press(), 'PAUSE');
    toggle.report(report([('youtube', 'playing')]));
    expect(toggle.press(), 'PAUSE');
  });

  test('loading steps are not a state', () {
    final toggle = PlayToggle();
    toggle.report(report([('drtv', 'paused')]));
    expect(toggle.press(), 'PLAY');
    for (final step in ['unloaded', 'starting', 'loaded']) {
      toggle.report(report([('drtv', step)]));
    }
    expect(toggle.press(), 'PAUSE');
  });

  test('loading steps keep the same app\'s state', () {
    final toggle = PlayToggle();
    toggle.report(report([('drtv', 'paused')]));
    toggle.report(report([('drtv', 'loaded')]));
    expect(toggle.press(), 'PLAY');
  });

  test('a state from an app no longer in front is dropped', () {
    for (final next in [report(), report([('netflix', 'loaded')])]) {
      final toggle = PlayToggle();
      toggle.report(report([('youtube', 'paused')]));
      toggle.report(next);
      expect(toggle.press(), 'PAUSE');
    }
  });

  test('a new app starts with pause again', () {
    final toggle = PlayToggle();
    toggle.report(report([('youtube', 'playing')]));
    expect(toggle.press(), 'PAUSE');
    toggle.report(report());
    expect(toggle.press(), 'PAUSE');
  });

  test('repeated empty reports keep taking turns', () {
    final toggle = PlayToggle();
    toggle.report(report());
    expect(toggle.press(), 'PAUSE');
    toggle.report(report());
    expect(toggle.press(), 'PLAY');
  });

  test('a key that never reached the TV does not flip the state', () {
    final toggle = PlayToggle();
    toggle.report(report([('youtube', 'playing')]));
    // The second waits behind the first and fails with it
    final keys = [toggle.press(), toggle.press()];
    for (final key in keys) {
      toggle.settled(key, delivered: false);
    }
    expect(toggle.press(), 'PAUSE');
  });

  test('a failed key falls back to the last delivered one', () {
    final toggle = PlayToggle();
    toggle.report(report([('youtube', 'playing')]));
    final first = toggle.press();
    final second = toggle.press();
    toggle.settled(first, delivered: true);
    toggle.settled(second, delivered: false);
    expect(toggle.press(), 'PLAY');
  });

  test('a delivered key leaves later presses alone', () {
    final toggle = PlayToggle();
    final first = toggle.press();
    toggle.press();
    toggle.settled(first, delivered: true);
    expect(toggle.press(), 'PAUSE');
  });

  test('a second player in the same app is not another app', () {
    final toggle = PlayToggle();
    toggle.report(report([('youtube', 'paused')]));
    toggle.report(report([('youtube', 'loaded'), ('youtube', 'loaded')]));
    expect(toggle.press(), 'PLAY');
  });
}
