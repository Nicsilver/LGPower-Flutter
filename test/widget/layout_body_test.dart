import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lgpower/core/layout_store.dart';
import 'package:lgpower/core/prefs.dart';
import 'package:lgpower/net/webos_client.dart';
import 'package:lgpower/ui/layouts/big_dial_body.dart';
import 'package:lgpower/ui/layouts/channel_rocker.dart';
import 'package:lgpower/ui/layouts/layout_dial.dart';
import 'package:lgpower/ui/layouts/layout_host.dart';
import 'package:lgpower/ui/layouts/layout_math.dart';
import 'package:lgpower/ui/layouts/layout_parts.dart';
import 'package:lgpower/ui/layouts/layout_picture.dart';
import 'package:lgpower/ui/layouts/layout_slider.dart';
import 'package:lgpower/ui/layouts/remote_layout_view.dart';
import 'package:lgpower/ui/layouts/shortcut_tiles.dart';
import 'package:lgpower/ui/layouts/slabs_body.dart';
import 'package:lgpower/ui/main/main_screen.dart';
import 'package:lgpower/ui/main/remote_controller.dart';
import 'package:lgpower/ui/main/widgets/touchpad_overlay.dart';
import 'package:lgpower/ui/settings/tv_layout_screen.dart';
import 'package:lgpower/ui/widgets/app_icon.dart';

import 'layout_harness.dart';

const _added = [
  RemoteLayout.streaming,
  RemoteLayout.oneHand,
  RemoteLayout.liveTv,
  RemoteLayout.touch,
];

List<TvApp> _apps(int count) => [for (var i = 0; i < count; i++) TvApp('app$i', 'App $i')];

class _Rig {
  _Rig(this.prefs, {this.leftHanded = false}) : client = LayoutFakeClient(prefs);

  final Prefs prefs;
  final bool leftHanded;
  final LayoutFakeClient client;
  late final controller = RemoteController(client: client, prefs: prefs)
    ..currentVolume = 20
    ..volumeSwipe = prefs.volumeSwipe;
  final opened = <String>[];
  int irShots = 0;

  List<String> get keys => client.pressedKeys;
  late final touchpad = TouchpadController(client: client, vsync: const TestVSync(), rootKey: GlobalKey());

  LayoutHost get host => LayoutHost(
    controller: controller,
    openInputs: () => opened.add('inputs'),
    openKeyboard: () => opened.add('keyboard'),
    openShortcutSettings: () => opened.add('shortcuts'),
    onPowerIr: () => irShots++,
    touchpad: touchpad,
    leftHanded: leftHanded,
  );
}

Future<_Rig> _pump(
  WidgetTester tester,
  RemoteLayout layout, {
  Size size = const Size(412, 892),
  EdgeInsets padding = EdgeInsets.zero,
  bool swipe = true,
  int shortcuts = 4,
  bool leftHanded = false,
  double textScale = 1,
  bool iOS = false,
}) async {
  final (prefs, _) = await savedTvs(['TV']);
  await prefs.setVolumeSwipe(swipe);
  final rig = _Rig(prefs, leftHanded: leftHanded);
  rig.controller.shortcuts = _apps(shortcuts);
  addTearDown(rig.controller.dispose);
  addTearDown(rig.touchpad.dispose);
  await pumpApp(
    tester,
    Theme(
      data: ThemeData(platform: iOS ? TargetPlatform.iOS : TargetPlatform.android),
      child: Scaffold(
        body: ListenableBuilder(
          listenable: rig.controller,
          builder: (context, _) => RemoteLayoutView(layout: layout, host: rig.host, title: const Text('TV')),
        ),
      ),
    ),
    size: size,
    padding: padding,
    textScale: textScale,
  );
  return rig;
}

Finder _key(String label) => find.bySemanticsLabel(label);

Future<void> _press(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pump(const Duration(milliseconds: 200));
}

// A dial arrow sits between OK and the edge
Offset _onRing(WidgetTester tester, Offset direction) {
  final dial = tester.getRect(find.byType(LayoutDial));
  return dial.center + direction * (dial.width * 0.38);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  mockPlatform();

  for (final layout in [RemoteLayout.bigDial, RemoteLayout.slabs]) {
    group(layout.label, () {
      testWidgets('OK, the four arrows, Back and Play/Pause', (tester) async {
        final rig = await _pump(tester, layout);
        await tester.tap(find.text('OK'));
        for (final arrow in ['Up', 'Down', 'Left', 'Right']) {
          final Offset at;
          if (layout == RemoteLayout.bigDial) {
            at = _onRing(tester, switch (arrow) {
              'Up' => const Offset(0, -1),
              'Down' => const Offset(0, 1),
              'Left' => const Offset(-1, 0),
              _ => const Offset(1, 0),
            });
          } else {
            at = tester.getCenter(find.bySemanticsLabel(arrow));
          }
          await tester.tapAt(at);
          await tester.pump(const Duration(milliseconds: 200));
        }
        await tester.tap(find.text('Back'));
        await tester.tap(find.text('Play/Pause'));
        await tester.pump();
        expect(rig.keys.take(6), ['ENTER', 'UP', 'DOWN', 'LEFT', 'RIGHT', 'BACK']);
        expect(rig.keys, hasLength(7));
      });

      testWidgets('a held arrow repeats until the finger lifts', (tester) async {
        final rig = await _pump(tester, layout);
        final at = layout == RemoteLayout.bigDial
            ? _onRing(tester, const Offset(0, -1))
            : tester.getCenter(find.bySemanticsLabel('Up'));
        final finger = await tester.startGesture(at, pointer: 1);
        await tester.pump(const Duration(milliseconds: 390));
        expect(rig.keys, ['UP']);
        await tester.pump(const Duration(milliseconds: 260));
        expect(rig.keys, ['UP', 'UP', 'UP']);
        // Another finger on the same key changes nothing, and does not keep it going
        final other = await tester.startGesture(at + const Offset(10, 0), pointer: 2);
        await finger.up();
        await tester.pump(const Duration(seconds: 1));
        expect(rig.keys, hasLength(3));
        await other.up();
        await tester.pump();
      });

      testWidgets('fits without scrolling, in a column', (tester) async {
        await _pump(tester, layout, padding: const EdgeInsets.only(bottom: 34));
        for (final size in const [Size(360, 760), Size(390, 800), Size(412, 1000), Size(820, 1180)]) {
          tester.view.physicalSize = size;
          await tester.pump();
          expect(tester.takeException(), isNull, reason: '$size');
          expect(find.byType(SingleChildScrollView), findsNothing, reason: '$size');
          final body = tester.getRect(
            find.byType(layout == RemoteLayout.bigDial ? BigDialBody : SlabsBody),
          );
          expect(body.width, size.width > 480 ? 480 : size.width);
          expect(body.center.dx, size.width / 2);
          // Clear of the home indicator
          expect(tester.getRect(find.text('Play/Pause')).bottom, lessThan(size.height - 34 - 10));
        }
      });

      testWidgets('short: the body scrolls and the header stays', (tester) async {
        final rig = await _pump(tester, layout, size: const Size(412, 420));
        expect(tester.takeException(), isNull);
        final title = tester.getRect(find.text('TV'));
        final power = tester.getRect(find.bySemanticsLabel('Power'));
        final at = layout == RemoteLayout.bigDial
            ? _onRing(tester, const Offset(0, -1))
            : tester.getCenter(find.bySemanticsLabel('Up'));
        // A finger that scrolls lets go of the arrow it landed on
        final finger = await tester.startGesture(at);
        for (var i = 0; i < 10; i++) {
          await finger.moveBy(const Offset(0, -20));
          await tester.pump(const Duration(milliseconds: 100));
        }
        await finger.up();
        await tester.pump();
        expect(rig.keys, ['UP']);
        expect(tester.getRect(find.text('TV')), title);
        expect(tester.getRect(find.bySemanticsLabel('Power')), power);
        expect(tester.getRect(find.text('Play/Pause')).bottom, lessThanOrEqualTo(420));
      });
    });
  }

  testWidgets('holding Back is Exit, holding Power is IR, tapping it turns the TV off', (tester) async {
    final rig = await _pump(tester, RemoteLayout.slabs);
    await tester.longPress(find.text('Back'));
    await tester.longPress(find.bySemanticsLabel('Power'));
    await tester.pump();
    expect(rig.keys, ['EXIT']);
    expect(rig.irShots, 1);
    expect(rig.client.powerOffs, 0);
    rig.client.emit(const PresenceReported('Active', null));
    await tester.tap(find.bySemanticsLabel('Power'));
    await tester.pump();
    expect(rig.client.powerOffs, 1);
  });

  testWidgets('the slider steps at its ends and slides in between', (tester) async {
    final rig = await _pump(tester, RemoteLayout.slabs);
    final slider = tester.getRect(find.byType(LayoutSlider));
    await tester.tapAt(Offset(slider.right - 30, slider.center.dy));
    await tester.pump();
    expect(rig.controller.currentVolume, 21);
    await tester.tapAt(Offset(slider.left + 30, slider.center.dy));
    await tester.pump();
    expect(rig.keys, ['VOLUMEUP', 'VOLUMEDOWN']);

    final finger = await tester.startGesture(slider.center);
    await finger.moveTo(Offset(slider.left + slider.width * 0.75, slider.center.dy));
    await tester.pump(const Duration(milliseconds: 100));
    // Lifted over the thumb: one readout, in the bubble
    expect(find.text('75'), findsOneWidget);
    expect(tester.getRect(find.text('75')).bottom, lessThan(slider.top));
    // A report from the TV does not move the level under the finger
    rig.controller.setVolumeState(30, false);
    await tester.pump();
    expect(find.text('75'), findsOneWidget);
    await finger.up();
    await tester.pump(const Duration(seconds: 1));
    expect(rig.client.setVolumeCalls.last, 75);
    expect(rig.controller.currentVolume, 75);
  });

  testWidgets('with swiping off a drag does nothing', (tester) async {
    final rig = await _pump(tester, RemoteLayout.slabs, swipe: false);
    final slider = tester.getRect(find.byType(LayoutSlider));
    await tester.drag(find.byType(LayoutSlider), Offset(slider.width * 0.3, 0));
    await tester.pump(const Duration(milliseconds: 300));
    expect(rig.keys, isEmpty);
    expect(rig.client.setVolumeCalls, isEmpty);
  });

  testWidgets('muted: the number unmutes, the ends still step', (tester) async {
    final rig = await _pump(tester, RemoteLayout.slabs);
    rig.controller.setVolumeState(20, true);
    await tester.pump();
    expect(find.bySemanticsLabel('Volume 20, muted. Tap to unmute'), findsOneWidget);
    await tester.tapAt(tester.getCenter(find.text('20')));
    await tester.pump(const Duration(seconds: 2));
    expect(rig.keys, ['MUTE']);
    expect(rig.controller.currentMuted, isFalse);
  });

  for (final (name, layout, control) in [
    ('the dial', RemoteLayout.bigDial, 'Up'),
    ('a slab', RemoteLayout.slabs, 'Up'),
  ]) {
    testWidgets('$name taken away mid-press lets go and ignores the finger', (tester) async {
      final rig = await _pump(tester, layout);
      final finger = await tester.startGesture(tester.getCenter(find.bySemanticsLabel(control)));
      await tester.pumpWidget(const SizedBox.shrink());
      await finger.moveBy(const Offset(0, 60));
      await finger.up();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(rig.keys, ['UP']);
    });
  }

  testWidgets('a slider taken away mid-drag stops sending', (tester) async {
    final rig = await _pump(tester, RemoteLayout.bigDial);
    final finger = await tester.startGesture(tester.getCenter(find.byType(LayoutSlider)));
    await finger.moveBy(const Offset(40, 0));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(const SizedBox.shrink());
    final level = rig.controller.currentVolume;
    await finger.moveBy(const Offset(60, 0));
    await finger.up();
    // A send timer left running would fail the test as still pending
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    expect(rig.controller.currentVolume, level);
  });

  testWidgets('a standing slider fills upwards and steps at its ends', (tester) async {
    final (prefs, _) = await savedTvs(['TV']);
    final rig = _Rig(prefs);
    addTearDown(rig.controller.dispose);
    await pumpApp(
      tester,
      Scaffold(
        body: Center(
          child: SizedBox(
            width: 66,
            height: 300,
            child: ListenableBuilder(
              listenable: rig.controller,
              builder: (context, _) =>
                  LayoutSlider(host: rig.host, vertical: true, radius: 33, iconSize: 28),
            ),
          ),
        ),
      ),
    );
    final slider = tester.getRect(find.byType(LayoutSlider));
    await tester.tapAt(Offset(slider.center.dx, slider.top + 30));
    await tester.pump();
    expect(rig.controller.currentVolume, 21);
    final finger = await tester.startGesture(slider.center);
    await finger.moveTo(Offset(slider.center.dx, slider.top + slider.height * 0.1));
    await tester.pump();
    expect(find.text('90'), findsOneWidget);
    // Standing, the number stays put: no bubble off the control
    expect(slider.contains(tester.getCenter(find.text('90'))), isTrue);
    await finger.up();
    await tester.pump(const Duration(seconds: 1));
    expect(rig.client.setVolumeCalls.last, 90);
  });

  for (final layout in _added) {
    testWidgets('${layout.label} fits without scrolling, and scrolls on a short screen', (tester) async {
      await _pump(tester, layout, shortcuts: 8, textScale: 1.3);
      for (final size in const [Size(412, 892), Size(390, 800), Size(820, 1180)]) {
        tester.view.physicalSize = size;
        await tester.pump();
        expect(tester.takeException(), isNull, reason: '$size');
        expect(find.byType(SingleChildScrollView), findsNothing, reason: '$size');
      }
      tester.view.physicalSize = const Size(412, 360);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byType(SingleChildScrollView), findsOneWidget);
    });
  }

  group('Streaming', () {
    // None, one row, and two rows even and uneven
    for (final count in [0, 3, 7, 8]) {
      testWidgets('$count shortcuts', (tester) async {
        final rig = await _pump(tester, RemoteLayout.streaming, shortcuts: count);
        expect(tester.takeException(), isNull);
        for (var i = 0; i < count; i++) {
          expect(_key('App $i'), findsOneWidget);
        }
        expect(_key('Add app shortcuts'), count == 0 ? findsOneWidget : findsNothing);
        // No corner key reaches into the circle
        final dial = tester.getRect(find.byType(LayoutDial));
        final radius = dial.shortestSide / 2;
        for (final label in ['Home', 'Mute', 'Back', 'Keyboard']) {
          final key = tester.getRect(_key(label));
          expect((key.center - dial.center).distance - key.width / 2, greaterThanOrEqualTo(radius), reason: label);
        }
        if (count == 0) {
          await _press(tester, _key('Add app shortcuts'));
          expect(rig.opened, ['shortcuts']);
        }
      });
    }

    testWidgets('every control sends its own command', (tester) async {
      final rig = await _pump(tester, RemoteLayout.streaming, shortcuts: 5);
      rig.client.emit(const PresenceReported('Active', null));
      await _press(tester, _key('App 4'));
      expect(rig.client.launched, ['app4']);
      for (final label in ['Home', 'Back', 'Rewind', 'Play/Pause', 'Forward']) {
        await _press(tester, _key(label));
      }
      await tester.longPress(_key('Back'));
      await tester.pump();
      await _press(tester, find.text('OK'));
      expect(rig.keys.take(3), ['HOME', 'BACK', 'REWIND']);
      expect(rig.keys.skip(4).take(3), ['FASTFORWARD', 'EXIT', 'ENTER']);
      expect(rig.keys[3], anyOf('PLAY', 'PAUSE'));
      await _press(tester, _key('Mute'));
      expect(rig.keys.last, 'MUTE');
      expect(rig.controller.currentMuted, isTrue);
      await _press(tester, _key('Keyboard'));
      expect(rig.opened, ['keyboard']);
      await tester.pump(const Duration(seconds: 2));
    });
  });

  group('One hand', () {
    testWidgets('takes the first four shortcuts and has its own power button', (tester) async {
      final rig = await _pump(tester, RemoteLayout.oneHand, shortcuts: 7);
      expect(find.byType(ShortcutTiles), findsOneWidget);
      expect(_key('App 3'), findsOneWidget);
      expect(_key('App 4'), findsNothing);
      expect(_key('Power'), findsOneWidget);
      expect(tester.getRect(_key('Power')).top, greaterThan(tester.getRect(find.text('TV')).bottom));
      rig.client.emit(const PresenceReported('Active', null));
      await _press(tester, _key('Power'));
      expect(rig.client.powerOffs, 1);
    });

    testWidgets('none saved: one tile that leads to Settings', (tester) async {
      final rig = await _pump(tester, RemoteLayout.oneHand, shortcuts: 0);
      await _press(tester, _key('Add app shortcuts'));
      expect(rig.opened, ['shortcuts']);
    });

    testWidgets('every control sends its own command', (tester) async {
      final rig = await _pump(tester, RemoteLayout.oneHand);
      for (final label in ['Home', 'Mute', 'Back', 'Play/Pause']) {
        await _press(tester, _key(label));
      }
      await _press(tester, find.text('OK'));
      await _press(tester, _key('Input'));
      expect(rig.keys.take(3), ['HOME', 'MUTE', 'BACK']);
      expect(rig.keys.last, 'ENTER');
      expect(rig.opened, ['inputs']);
      await tester.pump(const Duration(seconds: 2));
    });

    for (final left in [false, true]) {
      testWidgets('thumb ${left ? 'left' : 'right'}', (tester) async {
        await _pump(tester, RemoteLayout.oneHand, leftHanded: left);
        final dial = tester.getCenter(find.byType(LayoutDial)).dx;
        final volume = tester.getCenter(find.byType(LayoutSlider)).dx;
        final back = tester.getCenter(find.text('Back')).dx;
        final play = tester.getCenter(find.text('Play/Pause')).dx;
        expect(volume < dial, left);
        expect(play < back, left);
      });
    }
  });

  group('Live TV', () {
    testWidgets('rockers, number pad, Guide, Info, Back and Mute', (tester) async {
      final rig = await _pump(tester, RemoteLayout.liveTv);
      final rocker = tester.getRect(find.byType(ChannelRocker));
      await _press(tester, find.byType(ChannelRocker));
      await tester.tapAt(Offset(rocker.center.dx, rocker.top + 20));
      await tester.tapAt(Offset(rocker.center.dx, rocker.bottom - 20));
      await tester.pump();
      rig.keys.removeAt(0);
      expect(rig.keys, ['CHANNELUP', 'CHANNELDOWN']);
      rig.keys.clear();
      for (final label in ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0', 'Guide', 'Info', 'Back', 'Mute']) {
        await _press(tester, _key(label).first);
      }
      expect(rig.keys, ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0', 'GUIDE', 'INFO', 'BACK', 'MUTE']);
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('a finger that travels on the rocker changes nothing', (tester) async {
      final rig = await _pump(tester, RemoteLayout.liveTv);
      await tester.drag(find.byType(ChannelRocker), const Offset(0, 60));
      await tester.pump();
      expect(rig.keys, isEmpty);
    });

    testWidgets('typed digits survive the body starting to scroll, and still clear', (tester) async {
      await _pump(tester, RemoteLayout.liveTv);
      await _press(tester, _key('4'));
      tester.view.physicalSize = const Size(412, 420);
      await tester.pump();
      expect(find.byType(SingleChildScrollView), findsOneWidget);
      expect(find.text('4'), findsNWidgets(2));
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('TV').hitTestable(), findsOneWidget);
      expect(find.text('4'), findsOneWidget);
    });

    testWidgets('typed digits take the TV name\'s place for two seconds', (tester) async {
      await _pump(tester, RemoteLayout.liveTv);
      await _press(tester, _key('4'));
      await _press(tester, _key('2'));
      expect(find.text('42'), findsOneWidget);
      expect(find.text('TV').hitTestable(), findsNothing);
      // In the middle of the header, where the name was
      final typed = tester.renderObject<RenderParagraph>(find.text('42'));
      final glyphs = typed.getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: 2));
      final left = typed.localToGlobal(Offset(glyphs.first.left, 0)).dx;
      final right = typed.localToGlobal(Offset(glyphs.last.right, 0)).dx;
      expect((left + right) / 2, moreOrLessEquals(206, epsilon: 3));
      await tester.pump(const Duration(milliseconds: 1700));
      expect(find.text('42'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('42'), findsNothing);
      expect(find.text('TV').hitTestable(), findsOneWidget);
      await _press(tester, _key('7'));
      expect(find.text('7'), findsNWidgets(2));
      await tester.pump(const Duration(seconds: 2));
    });
  });

  group('Touch', () {
    final pad = find.byType(TouchpadPad);
    List<String> moves(_Rig rig) => rig.client.frames.where((f) => f.startsWith('move:')).toList();

    Future<void> drag(WidgetTester tester, TestGesture finger, List<Offset> steps) async {
      for (var i = 0; i < steps.length; i++) {
        await finger.moveBy(steps[i], timeStamp: Duration(milliseconds: 20 * (i + 1)));
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    testWidgets('the pad is a tile in line with the slider and the keys under it', (tester) async {
      await _pump(tester, RemoteLayout.touch);
      final surface = tester.getRect(pad);
      final volume = tester.getRect(find.byType(LayoutSlider));
      expect((surface.left, surface.right), (16, 396));
      expect(tester.widget<TouchpadPad>(pad).radius, tileRadius);
      expect(tester.widget<LayoutSlider>(find.byType(LayoutSlider)).vertical, isFalse);
      expect((volume.left, volume.right), (16, 396));
      final sizes = touchSizes((tester.getRect(_key('Home')).bottom - surface.top).round());
      expect(volume.height, sizes.slider);
      expect(volume.top, surface.bottom + 14);
      expect(tester.getRect(_key('Home')).top, volume.bottom + 14);
      expect(find.descendant(of: pad, matching: find.byType(Text)), findsNothing);
      expect(tester.widget<AppIcon>(find.descendant(of: pad, matching: find.byType(AppIcon))).name, 'ic_touchpad');
      // A tablet keeps it in the column
      tester.view.physicalSize = const Size(820, 1180);
      await tester.pump();
      expect((tester.getRect(pad).left, tester.getRect(pad).right), (186, 634));
    });

    testWidgets('the finger moves the cursor every way without lifting, and presses no key', (tester) async {
      final rig = await _pump(tester, RemoteLayout.touch);
      final finger = await tester.startGesture(tester.getCenter(pad));
      await drag(tester, finger, const [
        Offset(30, 0),
        Offset(20, 0),
        Offset(0, 20),
        Offset(-20, -20),
        Offset(15, 15),
      ]);
      await finger.up();
      await tester.pump(const Duration(seconds: 1));
      expect(moves(rig), ['move:30,0', 'move:20,0', 'move:0,20', 'move:-20,-20', 'move:15,15']);
      expect(rig.client.frames, isNot(contains('click')));
      expect(rig.keys, isEmpty);
    });

    testWidgets('a tap clicks; Back, Play/Pause and Home', (tester) async {
      final rig = await _pump(tester, RemoteLayout.touch);
      await tester.tap(pad);
      await tester.pump(const Duration(milliseconds: 100));
      expect(rig.client.frames, ['click']);
      await _press(tester, _key('Back'));
      await _press(tester, _key('Home'));
      await _press(tester, _key('Play/Pause'));
      expect(rig.keys.take(2), ['BACK', 'HOME']);
      expect(rig.keys, hasLength(3));
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('two fingers scroll, and neither lifting clicks', (tester) async {
      final rig = await _pump(tester, RemoteLayout.touch);
      final at = tester.getCenter(pad);
      final first = await tester.startGesture(at, pointer: 1);
      final second = await tester.startGesture(at + const Offset(40, 0), pointer: 2);
      for (var i = 1; i <= 3; i++) {
        await first.moveBy(const Offset(0, 36), timeStamp: Duration(milliseconds: 20 * i));
        await second.moveBy(const Offset(0, 36), timeStamp: Duration(milliseconds: 20 * i));
      }
      await first.up();
      await second.up();
      await tester.pump(const Duration(seconds: 1));
      expect(rig.client.frames, isNotEmpty);
      expect(rig.client.frames.where((f) => !f.startsWith('scroll:')), isEmpty);
    });

    testWidgets('the volume slider and the pad each keep their own finger', (tester) async {
      final rig = await _pump(tester, RemoteLayout.touch);
      final volume = tester.getRect(find.byType(LayoutSlider));
      final level = await tester.startGesture(volume.centerLeft + const Offset(100, 0), pointer: 1);
      final finger = await tester.startGesture(tester.getCenter(pad), pointer: 2);
      await level.moveBy(const Offset(120, 0));
      await drag(tester, finger, const [Offset(0, 30), Offset(0, 30)]);
      await level.up();
      await finger.up();
      await tester.pump(const Duration(seconds: 1));
      expect(moves(rig), ['move:0,30', 'move:0,30']);
      expect(rig.client.setVolumeCalls, isNotEmpty);
      expect(rig.client.frames.where((f) => !f.startsWith('move:')), isEmpty);
    });

    testWidgets('a volume drag the system takes away sends no level of its own', (tester) async {
      final rig = await _pump(tester, RemoteLayout.touch);
      final volume = tester.getRect(find.byType(LayoutSlider));
      final finger = await tester.startGesture(volume.centerLeft + const Offset(100, 0));
      await finger.moveBy(const Offset(120, 0));
      await finger.cancel();
      await tester.pump(const Duration(seconds: 1));
      expect(rig.client.setVolumeCalls, isEmpty);
    });

    testWidgets('a touch the system takes away does not click', (tester) async {
      final rig = await _pump(tester, RemoteLayout.touch);
      final finger = await tester.startGesture(tester.getCenter(pad));
      await finger.cancel();
      await tester.pump(const Duration(seconds: 1));
      expect(rig.client.frames, isEmpty);
      await tester.tap(pad);
      await tester.pump(const Duration(seconds: 1));
      expect(rig.client.frames, ['click']);
    });

    testWidgets('the Back gesture is held off low on the pad, and given back under another screen', (tester) async {
      const channel = MethodChannel('com.nic.lgpower/gestures');
      final sent = <List<Object?>>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        sent.add(call.arguments as List<Object?>);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
      await _pump(tester, RemoteLayout.touch);
      final surface = tester.getRect(pad);
      final [left as int, top as int, right as int, bottom as int] = sent.last;
      expect((left, right, bottom - top), (16, 396, 200));
      expect(top, greaterThanOrEqualTo(surface.center.dy.floor()));
      expect(bottom, lessThanOrEqualTo(surface.bottom.ceil()));
      Navigator.of(tester.element(pad)).push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
      await tester.pumpAndSettle();
      expect(sent.last, isEmpty);
    });

    testWidgets('a picture of the layout holds nothing off', (tester) async {
      var calls = 0;
      const channel = MethodChannel('com.nic.lgpower/gestures');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async {
        calls++;
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
      final (prefs, tvs) = await savedTvs(['TV']);
      await pumpApp(
        tester,
        Scaffold(
          body: RemotePicture(client: LayoutFakeClient(prefs), tvId: tvs.first.id, layout: RemoteLayout.touch),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(pad, findsOneWidget);
      expect(calls, 0);
      await unmount(tester);
    });

    testWidgets('a vertical drag stays on the pad when the page can scroll', (tester) async {
      final rig = await _pump(tester, RemoteLayout.touch, size: const Size(412, 360));
      final before = tester.getTopLeft(pad);
      final finger = await tester.startGesture(before + const Offset(100, 150));
      await drag(tester, finger, List.filled(6, const Offset(0, -15)));
      await finger.up();
      await tester.pump(const Duration(seconds: 1));
      expect(moves(rig), isNotEmpty);
      expect(tester.getTopLeft(pad), before);
    });

    testWidgets('on iOS the pad keeps a drag from the edge that would go back', (tester) async {
      final (prefs, _) = await savedTvs(['TV']);
      final rig = _Rig(prefs);
      addTearDown(rig.controller.dispose);
      addTearDown(rig.touchpad.dispose);
      final navigator = GlobalKey<NavigatorState>();
      await pumpApp(
        tester,
        Theme(
          data: ThemeData(platform: TargetPlatform.iOS),
          child: Navigator(
            key: navigator,
            onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => const SizedBox.expand()),
          ),
        ),
      );
      navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => Theme(
            data: ThemeData(platform: TargetPlatform.iOS),
            // The pad at the very edge, where the back swipe starts
            child: Scaffold(body: TouchpadPad(controller: rig.touchpad)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final finger = await tester.startGesture(const Offset(3, 400));
      await drag(tester, finger, List.filled(10, const Offset(30, 0)));
      await finger.up();
      await tester.pumpAndSettle();
      expect(moves(rig), hasLength(10));
      expect(pad, findsOneWidget);
    });

    testWidgets('the remote screen hands the layout its touchpad', (tester) async {
      final (prefs, _) = await savedTvs(['TV'], layouts: {'TV': RemoteLayout.touch});
      final client = LayoutFakeClient(prefs);
      await pumpApp(tester, MainScreen(client: client, prefs: prefs));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(pad);
      await tester.pump(const Duration(seconds: 1));
      expect(client.frames, ['click']);
      await unmount(tester);
    });
  });

  group('the app in front', () {
    Future<LayoutFakeClient> remote(WidgetTester tester, Prefs prefs) async {
      final client = LayoutFakeClient(prefs);
      await pumpApp(tester, MainScreen(client: client, prefs: prefs));
      await tester.pump(const Duration(milliseconds: 100));
      return client;
    }

    Future<void> tap(WidgetTester tester, Finder finder) async {
      await tester.tap(finder);
      await settle(tester);
    }

    testWidgets('is shown by name, never by id', (tester) async {
      final (prefs, _) = await savedTvs(['LG TV'], layouts: {'LG TV': RemoteLayout.oneHand});
      final client = await remote(tester, prefs);
      client.apps = const [TvApp('io.strem.tv', 'Stremio')];
      client.emit(const PresenceReported('Active', null));
      await tester.pump();
      client.front('youtube.leanback.v4');
      client.media('playing');
      await tester.pump();
      expect(find.text('YouTube'), findsNWidgets(2));
      client.mediaListeners.last({
        'foregroundAppInfo': [
          {'appId': 'youtube.leanback.v4', 'playState': 'paused'},
        ],
      });
      await tester.pump();
      expect(find.text('Paused'), findsOneWidget);
      client.front('io.strem.tv');
      await tester.pump();
      await tester.pump();
      expect(find.text('Stremio'), findsOneWidget);
      expect(client.appListAsks, 1);
      client.front('com.example.secret');
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('com.'), findsNothing);
      client.front('com.webos.app.home');
      await tester.pump();
      expect(find.text('Home screen'), findsOneWidget);
      client.emit(const PresenceReported('Active Standby', null));
      await tester.pump();
      expect(find.text('TV is off'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('keeps the shortcut\'s name once the TV\'s app list arrives', (tester) async {
      final (prefs, _) = await savedTvs(['LG TV'], layouts: {'LG TV': RemoteLayout.oneHand});
      final client = await remote(tester, prefs);
      client.apps = const [TvApp('youtube.leanback.v4', 'YouTube AdFree'), TvApp('io.strem.tv', 'Stremio')];
      client.emit(const PresenceReported('Active', null));
      await tester.pump();
      // An app nothing else names makes the remote ask for the list
      client.front('io.strem.tv');
      await tester.pump();
      await tester.pump();
      expect(find.text('Stremio'), findsOneWidget);
      client.front('youtube.leanback.v4');
      await tester.pump();
      expect(find.text('YouTube AdFree'), findsNothing);
      expect(find.text('YouTube'), findsNWidgets(2));
      await unmount(tester);
    });

    testWidgets('is asked for only while One hand is on screen', (tester) async {
      final (prefs, _) = await savedTvs(
        ['Living room', 'Bedroom'],
        layouts: {'Living room': RemoteLayout.oneHand, 'Bedroom': RemoteLayout.touch},
      );
      final client = await remote(tester, prefs);
      await settle(tester);
      expect(client.activeAppWatches, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(client.activeAppWatches, 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(client.activeAppWatches, 1);

      // Settings covers the remote
      await tap(tester, _key('App Settings'));
      await settle(tester);
      expect(client.activeAppWatches, 0);
      Navigator.of(tester.element(find.byType(Scaffold).last)).pop();
      await settle(tester);
      await settle(tester);
      expect(client.activeAppWatches, 1);

      // Another TV, another layout
      await tap(tester, find.text('Living room'));
      await tap(tester, find.text('Bedroom'));
      expect(find.byType(TouchpadPad), findsOneWidget);
      expect(client.activeAppWatches, 0);
      await tap(tester, find.text('Bedroom'));
      await tap(tester, find.text('Living room'));
      expect(client.activeAppWatches, 1);

      // The full remote
      await tap(tester, find.text('Living room'));
      await tap(tester, find.text('Show full remote'));
      expect(client.activeAppWatches, 0);
      await unmount(tester);
    });

    testWidgets('a second One hand TV gets a watch of its own', (tester) async {
      final (prefs, _) = await savedTvs(
        ['Living room', 'Bedroom'],
        layouts: {'Living room': RemoteLayout.oneHand, 'Bedroom': RemoteLayout.oneHand},
      );
      final client = await remote(tester, prefs);
      client.emit(const PresenceReported('Active', null));
      await tester.pump();
      client.front('netflix');
      await tester.pump();
      expect(find.text('Netflix'), findsNWidgets(2));
      final before = client.appListeners.length;
      await tap(tester, find.text('Living room'));
      await tap(tester, find.text('Bedroom'));
      expect(client.appListeners.length, greaterThan(before));
      expect(client.activeAppWatches, 1);
      // Nothing of the first TV's is left on the second's line
      expect(find.text('Netflix'), findsOneWidget);
      // and an answer from the first TV's watch is dropped
      client.appListeners[before - 1]({'appId': 'youtube.leanback.v4'});
      await tester.pump();
      expect(find.text('YouTube'), findsOneWidget);
      await unmount(tester);
    });
  });

  group('the Layout page', () {
    // The test font is far wider and taller than a phone's, and this is about
    // what fits
    setUpAll(() async {
      // Flutter unpacks these in lower case on some systems and as Roboto-Regular.ttf on others.
      final fonts = {
        for (final f in Directory(
          '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts',
        ).listSync().whereType<File>())
          f.uri.pathSegments.last.toLowerCase(): f,
      };
      final loader = FontLoader('Roboto');
      for (final weight in ['regular', 'medium', 'bold']) {
        final bytes = fonts['roboto-$weight.ttf']!.readAsBytesSync();
        loader.addFont(Future.value(ByteData.sublistView(bytes)));
      }
      await loader.load();
    });

    testWidgets('lists all seven and fits 390 x 844 with the Thumb row', (tester) async {
      final (prefs, tvs) = await savedTvs(['LG TV'], layouts: {'LG TV': RemoteLayout.oneHand});
      final client = LayoutFakeClient(prefs);
      await pumpApp(
        tester,
        TvLayoutScreen(client: client, tvId: tvs.first.id),
        size: const Size(390, 844),
        padding: const EdgeInsets.only(top: 47, bottom: 34),
      );
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.byType(RemotePicture), findsNWidgets(7));
      for (final layout in RemoteLayout.values) {
        expect(find.text(layout.label), findsWidgets);
      }
      expect(tester.getRect(find.byType(ThumbSideRow)).bottom, lessThanOrEqualTo(844 - 34));
      // Shrunk to keep the row on screen
      expect(tester.getSize(find.byType(RemotePicture).last).height, lessThan(196));
      // The pictures talk to no TV
      expect(client.watchStarts, 0);
      expect(client.appListeners, isEmpty);
      expect(client.mediaListeners, isEmpty);
      expect(client.pressedKeys, isEmpty);
      await unmount(tester);
    });
  });
}
