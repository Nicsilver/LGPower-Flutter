import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lgpower/core/button_layout.dart';
import 'package:lgpower/core/button_store.dart';
import 'package:lgpower/core/prefs.dart';
import 'package:lgpower/core/tv_store.dart';
import 'package:lgpower/net/webos_client.dart';
import 'package:lgpower/ui/main/main_screen.dart';
import 'package:lgpower/ui/main/remote_controller.dart';
import 'package:lgpower/ui/main/widgets/circle_button.dart';
import 'package:lgpower/ui/main/widgets/touchpad_overlay.dart';
import 'package:lgpower/ui/settings/service_menu_wifi_screen.dart';

import 'layout_harness.dart';

const _phone = Size(390, 844);

Finder _control(String label) => find.byWidgetPredicate((w) => w is Semantics && w.properties.label == label);

/// The remote of one TV with [layout] saved for it.
Future<(LayoutFakeClient, Prefs)> _remote(
  WidgetTester tester,
  ButtonLayout layout, {
  Size size = _phone,
  double textScale = 1,
  List<TvApp> apps = const [],
  Future<void> Function(Prefs prefs, Tv tv)? before,
}) async {
  final (prefs, tvs) = await savedTvs(['LG TV']);
  ButtonStore.save(prefs, tvs.first.id, layout);
  ButtonStore.setEditingOn(prefs, true);
  await before?.call(prefs, tvs.first);
  final client = LayoutFakeClient(prefs)..apps = apps;
  await pumpApp(tester, MainScreen(client: client, prefs: prefs), size: size, textScale: textScale);
  await settle(tester);
  client.emit(const PresenceReported('Active', null));
  await settle(tester);
  return (client, prefs);
}

Future<void> _tap(WidgetTester tester, String label, {int at = 0}) async {
  await tester.ensureVisible(_control(label).at(at));
  await tester.pump();
  await tester.tap(_control(label).at(at));
  await settle(tester);
}

/// Haptic ticks since the call.
List<Object?> _ticks(WidgetTester tester) {
  final ticks = <Object?>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'HapticFeedback.vibrate') ticks.add(call.arguments);
    return null;
  });
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return ticks;
}

double _opacityOf(WidgetTester tester, String label) {
  final faded = find.ancestor(of: _control(label), matching: find.byType(Opacity));
  return faded.evaluate().isEmpty ? 1 : tester.widget<Opacity>(faded.first).opacity;
}

void main() {
  setUpAll(() async {
    // The test font is far wider than a phone's, so fit is judged with Roboto
    final fonts = {
      for (final f in Directory('${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts')
          .listSync()
          .whereType<File>())
        f.uri.pathSegments.last.toLowerCase(): f,
    };
    final loader = FontLoader('Roboto');
    for (final weight in ['regular', 'medium', 'bold']) {
      loader.addFont(Future.value(ByteData.sublistView(fonts['roboto-$weight.ttf']!.readAsBytesSync())));
    }
    await loader.load();
  });

  final crowded = ButtonLayout(
    top: const [
      ['power', 'power', 'sound_mode:aiSoundPlus', 'picture_mode:cinema', 'brightness_down', 'volume_up'],
      ['digit_1', 'digit_2', 'digit_3'],
    ],
    dial: const ['screen_off', '', 'picture_mode:cinema', 'channel_list', 'sound_mode:standard', 'mute'],
    bottom: const [
      ['mute', 'guide', 'info', 'live_tv', 'exit', 'subtitles'],
      ['red', 'service_menu'],
    ],
  );

  for (final (size, scale) in const [(Size(360, 640), 1.0), (Size(360, 640), 1.5), (Size(430, 932), 1.0)]) {
    testWidgets('full rows fit ${size.width.toInt()} at text scale $scale', (tester) async {
      // Overflows fail the test by themselves
      await _remote(tester, crowded, size: size, textScale: scale);
      for (final button in find.byType(CircleButton).evaluate()) {
        final box = button.renderObject! as RenderBox;
        final left = box.localToGlobal(Offset.zero).dx;
        expect(left, greaterThanOrEqualTo(0), reason: '${button.widget}');
        expect(left + box.size.width, lessThanOrEqualTo(size.width), reason: '${button.widget}');
      }
      final six = tester.getSize(find.byWidgetPredicate((w) => w is CircleButton && w.semanticLabel == 'Guide'));
      expect(six.height, greaterThan(0));
      await unmount(tester);
    });
  }

  testWidgets('a name in the dial does not push the other places aside', (tester) async {
    await _remote(tester, ButtonLayout.defaults);
    final places = {for (final l in ['Mute', 'Input Source']) l: tester.getCenter(_control(l))};
    await unmount(tester);
    final changed = ButtonLayout.defaults.replace(const ButtonPos.dial(0), 'picture_mode:cinema', 'Cinema');
    await _remote(tester, changed);
    for (final MapEntry(:key, :value) in places.entries) {
      expect(tester.getCenter(_control(key)), value);
    }
    await unmount(tester);
  });

  testWidgets('a stored id is never invisible', (tester) async {
    final (client, _) = await _remote(
      tester,
      ButtonLayout(
        top: const [
          ['power', 'teleport', 'app:netflix', 'app:gone', 'app:nameless', 'power_ir'],
        ],
        dial: ButtonLayout.defaults.dial,
        bottom: const [
          ['input:HDMI_4', 'input:com.webos.app.livetv'],
        ],
        names: const {'app:netflix': 'Netflix app', 'app:gone': 'Old app', 'input:HDMI_4': 'PlayStation'},
      ),
      apps: const [TvApp('netflix', 'Netflix')],
    );
    expect(client.appListAsks, 1);
    // Without a blaster the IR button is as unknown as one from a newer version
    expect(_control('Unknown button'), findsNWidgets(3));
    expect(find.textContaining('IR'), findsNothing);
    // The TV's own title, then the saved one for an app it no longer has
    expect(find.text('Netflix'), findsWidgets);
    expect(find.text('Old app'), findsOneWidget);
    expect(_opacityOf(tester, 'Netflix'), 1);
    expect(_opacityOf(tester, 'Old app'), lessThan(1));
    expect(find.text('PlayStation'), findsOneWidget);
    await _tap(tester, 'Netflix', at: 1);
    expect(client.launched, ['netflix']);
    await _tap(tester, 'TV');
    expect(client.launched.last, 'com.webos.app.livetv');
    await _tap(tester, 'PlayStation');
    expect(client.inputCalls, ['input HDMI_4']);
    await unmount(tester);
  });

  testWidgets('a button keeps its name while a finger is down', (tester) async {
    final layout = ButtonLayout.defaults.replace(const ButtonPos.bottom(0), 'app:netflix', 'Netflix');
    final (client, prefs) = await _remote(tester, layout);
    final finger = await tester.startGesture(tester.getCenter(_control('OK')));
    client.apps = const [TvApp('netflix', 'Netflix HD')];
    // Another connect asks for the list again
    client.emit(const PresenceUnreachable());
    client.emit(const PresenceReported('Active', null));
    await settle(tester);
    expect(find.text('Netflix HD'), findsNothing);
    await finger.up();
    await settle(tester);
    expect(find.text('Netflix HD'), findsOneWidget);
    expect(prefs.getString('button_layout_${TvStore.activeId(prefs)}'), contains('Netflix'));
    await unmount(tester);
  });

  testWidgets('buttons that show a state show it wherever they are, and tick once', (tester) async {
    final (client, _) = await _remote(
      tester,
      ButtonLayout(
        top: const [
          ['power', 'mute', 'volume_up', 'input:HDMI_1'],
        ],
        dial: ButtonLayout.defaults.dial,
        bottom: const [
          ['sound_mode:movie', 'picture_mode:cinema', 'left', 'service_menu', 'channel_up'],
        ],
        names: const {'input:HDMI_1': 'Console'},
      ),
    );
    Color face(int at) {
      final button = find.ancestor(of: _control('Mute').at(at), matching: find.byType(CircleButton));
      return tester.widget<CircleButton>(button).color;
    }

    final resting = face(0);
    client.volumeListeners.last(const VolumeState(4, true));
    await settle(tester);
    expect(face(0), isNot(resting));
    expect(face(1), face(0));

    final ticks = _ticks(tester);
    for (final label in ['Console', 'Sound: Movie', 'Picture: Cinema', 'Volume up', 'Channel up']) {
      ticks.clear();
      await _tap(tester, label);
      expect(ticks, hasLength(1), reason: label);
    }
    expect(client.inputCalls, ['input HDMI_1']);
    expect(client.modeCalls, ['sound movie', 'picture cinema']);
    expect(client.pressedKeys, ['VOLUMEUP', 'CHANNELUP']);

    client.pressedKeys.clear();
    final held = await tester.startGesture(tester.getCenter(_control('Left').last));
    await tester.pump(const Duration(milliseconds: 700));
    await held.up();
    await settle(tester);
    expect(client.pressedKeys.length, greaterThan(2));
    expect(client.pressedKeys.toSet(), {'LEFT'});

    await _tap(tester, 'Service menu');
    expect(find.byType(ServiceMenuWifiScreen), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a drag from the touchpad button or an arrow leaves the page where it is', (tester) async {
    await _remote(tester, ButtonLayout.defaults, size: const Size(360, 640));
    final page = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    expect(page.maxScrollExtent, greaterThan(0));
    for (final control in [find.byType(TouchpadButton), _control('Down')]) {
      await tester.drag(control, const Offset(0, -80));
      await settle(tester);
      expect(page.pixels, 0, reason: '$control');
    }
    await tester.drag(_control('Home'), const Offset(0, -80));
    await settle(tester);
    expect(page.pixels, greaterThan(0));
    await unmount(tester);
  });

  testWidgets('the tour rings what is there, in the order it sits', (tester) async {
    // Numpad at the top, Power at the bottom, no Keyboard and no Media
    final layout = ButtonLayout(
      top: const [
        ['numpad', 'touchpad', 'colors'],
      ],
      dial: const ['home', 'mute', 'input', 'back', '', 'menu'],
      bottom: const [
        ['screen_off', 'power'],
      ],
    );
    await _remote(
      tester,
      layout,
      size: const Size(600, 915),
      before: (prefs, _) => prefs.setTourPending(true),
    );
    await settle(tester);
    // Told apart by their text: a title can also be a button's name
    const bodies = {
      'Your TVs': 'The current TV.',
      'Settings': 'behind the gear',
      'App shortcuts': 'These launch apps',
      'Power': 'from standby',
      'Touchpad': 'straight from this button',
      'Keyboard': 'Type on the phone',
      'Volume': 'anywhere on the pill',
      'Media keys': 'slide in at the bottom',
      'Numpad': 'Channel numbers',
    };
    final steps = <String>[];
    while (true) {
      for (final MapEntry(:key, :value) in bodies.entries) {
        if (find.textContaining(value).evaluate().isNotEmpty) steps.add(key);
      }
      if (find.text('Open Settings').evaluate().isNotEmpty) break;
      await tester.tap(find.text('Next'));
      await settle(tester);
    }
    expect(steps, ['Your TVs', 'Settings', 'App shortcuts', 'Numpad', 'Touchpad', 'Volume', 'Power']);
    expect(find.textContaining('Next opens Settings.'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a TV switched in Settings takes its own buttons and none of the old state', (tester) async {
    final (prefs, tvs) = await savedTvs(['Den', 'Kitchen']);
    ButtonStore.save(prefs, tvs.last.id, ButtonLayout.defaults.replace(const ButtonPos.bottom(0), 'guide'));
    final client = LayoutFakeClient(prefs);
    final controller = RemoteController(client: client, prefs: prefs);
    addTearDown(controller.dispose);
    // An edited remote waits for the switch
    await controller.onResume();
    TvStore.switchTo(prefs, tvs.last.id);
    await controller.onResume();
    expect(controller.buttons, ButtonLayout.defaults);
    ButtonStore.setEditingOn(prefs, true);
    TvStore.switchTo(prefs, tvs.first.id);
    await controller.onResume();
    final buttons = controller.buttons;
    client.emit(const PresenceReported('Screen Off', null));
    controller.setVolumeState(9, true);
    await controller.onResume();
    expect(controller.buttons, same(buttons));
    expect((controller.currentMuted, controller.currentScreenOff), (true, true));

    TvStore.switchTo(prefs, tvs.last.id);
    await controller.onResume();
    expect(controller.buttons.bottom.first.first, 'guide');
    expect((controller.currentVolume, controller.currentMuted, controller.currentScreenOff), (null, false, false));
    expect(controller.status, TvStatus.checking);

    // What the editor saves through
    controller.changeButtons(controller.buttons.replace(const ButtonPos.bottom(0), 'info'));
    expect(controller.buttons.bottom.first.first, 'info');
    expect(ButtonStore.load(prefs, tvs.last.id), controller.buttons);
    expect(ButtonStore.load(prefs, tvs.first.id), ButtonLayout.defaults);
    controller.onPause();
  });
}
