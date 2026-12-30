import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:lgpower/core/button_actions.dart';
import 'package:lgpower/core/remote_actions.dart';

class _Calls implements RemoteActions {
  final calls = <String>[];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    // `Symbol("press")`
    final name = invocation.memberName.toString().split('"')[1];
    calls.add([name, ...invocation.positionalArguments].join(' '));
  }
}

String _calls(void Function(RemoteActions)? run) {
  final calls = _Calls();
  run?.call(calls);
  return calls.calls.join(', ');
}

RemoteAction? _find(String id, {bool hasIr = true}) => ButtonActions.find(id, hasIr: hasIr);

void main() {
  // Ids are on people's phones and shared with the Android app: a failure here
  // means a stored button would turn into a placeholder
  test('stored ids stay as they are', () {
    final stored =
        ('power power_ir screen_off input home menu back exit service_menu up down left right ok '
                'guide info live_tv channel_list channel_up channel_down subtitles '
                'digit_0 digit_1 digit_2 digit_3 digit_4 digit_5 digit_6 digit_7 digit_8 digit_9 dash '
                'play_pause play pause rewind forward mute volume_up volume_down sound picture '
                'brightness_up brightness_down touchpad keyboard numpad colors media red green yellow blue')
            .split(' ');
    expect([for (final a in ButtonActions.fixed) a.id], stored);
    expect(ButtonActions.app('netflix', 'Netflix').id, 'app:netflix');
    expect(ButtonActions.input('HDMI_1', 'PlayStation').id, 'input:HDMI_1');
    expect(ButtonActions.pictureMode('cinema', 'Cinema').id, 'picture_mode:cinema');
    expect(ButtonActions.soundMode('news', 'News').id, 'sound_mode:news');
  });

  test('an unknown id is no action', () {
    expect(_find('from_a_newer_version'), isNull);
    expect(_find(''), isNull);
  });

  test('apps and inputs need a name', () {
    expect(_find('app:gone'), isNull);
    expect(_find('input:HDMI_9'), isNull);
    expect(ButtonActions.find('app:netflix', hasIr: false, appTitle: (_) => 'Netflix')?.name, 'Netflix');
    expect(ButtonActions.find('input:HDMI_1', hasIr: false, inputLabel: (_) => 'PlayStation')?.needs, {Need.input});
  });

  test('a mode button is named with its group', () {
    expect(_find('sound_mode:news')?.name, 'Sound: News');
    expect(
      ButtonActions.find('picture_mode:cinema', hasIr: false, pictureLabel: (_) => 'Cinema')?.label,
      'Picture: Cinema',
    );
    expect(_find('sound_mode:gone'), isNull);
    expect(_find('picture_mode:gone'), isNull);
  });

  test('a number is written out under its button and read out as the digit', () {
    final words = 'Zero One Two Three Four Five Six Seven Eight Nine'.split(' ');
    for (var i = 0; i < 10; i++) {
      final digit = _find('digit_$i')!;
      expect((digit.label, digit.description, digit.spoken), (words[i], '$i', '$i'));
    }
    expect(_find('dash')?.label, 'Dash');
  });

  test('only the four and the arrows have a hold', () {
    expect(
      [for (final a in ButtonActions.fixed) if (a.hold != null) a.id],
      ['power', 'menu', 'back', 'up', 'down', 'left', 'right', 'touchpad'],
    );
    expect(_find('touchpad')?.hold, isA<TouchpadHold>());
    expect((_find('left')?.hold as RepeatHold).key, 'LEFT');
  });

  test('tap and hold send what the buttons of the remote always sent', () {
    String tap(String id) => _calls(_find(id)!.tap);
    String hold(String id) => _calls((_find(id)!.hold as LongPressHold).run);
    expect(
      [for (final id in 'power home mute input back menu media screen_off picture numpad colors sound'.split(' ')) tap(id)],
      [
        'power', 'press HOME', 'toggleMute', 'openInputs', 'press BACK', 'press MENU', 'openMediaKeys', //
        'screenOff', 'openPictureModes', 'openNumpad', 'openColorKeys', 'openSoundModes',
      ],
    );
    expect([tap('keyboard'), tap('play_pause'), tap('touchpad')], ['openKeyboard', 'playPause', '']);
    expect([hold('power'), hold('back'), hold('menu')], ['powerIr', 'press EXIT', 'press HOME']);
    expect([tap('ok'), tap('digit_4'), tap('play'), tap('red')], ['press ENTER', 'press 4', 'playKey PLAY', 'press RED']);
    expect(_calls(ButtonActions.input('HDMI_1', 'x').tap), 'switchInput HDMI_1');
    expect(_calls(ButtonActions.app('netflix', 'Netflix').tap), 'launchApp netflix Netflix');
  });

  test('every icon is an asset', () {
    for (final action in ButtonActions.fixed) {
      final icon = action.icon;
      if (icon is SvgActionIcon) expect(File('assets/icons/${icon.name}.svg').existsSync(), isTrue, reason: icon.name);
    }
  });

  test('without a blaster nothing offered or held mentions IR', () {
    final offered = ButtonActions.offered(hasIr: false);
    expect(offered.length, ButtonActions.fixed.length - 1);
    final mentioned = [
      for (final a in offered) ...[
        a.name,
        a.label,
        a.description,
        if (a.holdOn(hasIr: false) case final LongPressHold hold) hold.name,
      ],
    ];
    expect(mentioned.where((w) => RegExp(r'\bIR\b').hasMatch(w)), isEmpty);
    expect(_find('power_ir', hasIr: false), isNull);
    expect(_find('power_ir')?.label, 'IR Power');
    expect(_find('power')?.holdOn(hasIr: false), isNull);
    expect(_find('power')?.holdOn(hasIr: true), isA<LongPressHold>());
  });
}
