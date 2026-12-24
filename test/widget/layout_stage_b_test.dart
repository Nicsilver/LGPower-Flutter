import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lgpower/core/layout_store.dart';
import 'package:lgpower/core/prefs.dart';
import 'package:lgpower/net/webos_client.dart';
import 'package:lgpower/ui/layouts/channel_rocker.dart';
import 'package:lgpower/ui/layouts/layout_dial.dart';
import 'package:lgpower/ui/layouts/layout_host.dart';
import 'package:lgpower/ui/layouts/layout_picture.dart';
import 'package:lgpower/ui/layouts/layout_slider.dart';
import 'package:lgpower/ui/layouts/remote_layout_view.dart';
import 'package:lgpower/ui/layouts/shortcut_tiles.dart';
import 'package:lgpower/ui/layouts/touch_pad.dart';
import 'package:lgpower/ui/main/main_screen.dart';
import 'package:lgpower/ui/main/remote_controller.dart';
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
  _Rig(this.prefs, this.leftHanded) : client = LayoutFakeClient(prefs);

  final Prefs prefs;
  final bool leftHanded;
  final LayoutFakeClient client;
  late final controller = RemoteController(client: client, prefs: prefs)..currentVolume = 20;
  final opened = <String>[];

  List<String> get keys => client.pressedKeys;

  LayoutHost get host => LayoutHost(
    controller: controller,
    openInputs: () => opened.add('inputs'),
    openKeyboard: () => opened.add('keyboard'),
    openShortcutSettings: () => opened.add('shortcuts'),
    leftHanded: leftHanded,
  );
}

Future<_Rig> _pump(
  WidgetTester tester,
  RemoteLayout layout, {
  Size size = const Size(412, 892),
  int shortcuts = 4,
  bool leftHanded = false,
  double textScale = 1,
  bool iOS = false,
}) async {
  final (prefs, _) = await savedTvs(['TV']);
  final rig = _Rig(prefs, leftHanded);
  rig.controller.shortcuts = _apps(shortcuts);
  addTearDown(rig.controller.dispose);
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
    textScale: textScale,
  );
  return rig;
}

Finder _key(String label) => find.bySemanticsLabel(label);

Future<void> _press(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pump(const Duration(milliseconds: 200));
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  mockPlatform();

  for (final layout in _added) {
    for (final (name, size, scale) in [
      ('390 x 844', const Size(390, 800), 1.0),
      ('412 x 915', const Size(412, 892), 1.0),
      ('large font', const Size(390, 800), 1.3),
      ('tablet', const Size(820, 1180), 1.0),
    ]) {
      testWidgets('${layout.label}, $name: fits without scrolling', (tester) async {
        await _pump(tester, layout, size: size, textScale: scale, shortcuts: 8);
        expect(tester.takeException(), isNull);
        expect(find.byType(SingleChildScrollView), findsNothing);
      });
    }

    testWidgets('${layout.label}: a short screen scrolls instead of overflowing', (tester) async {
      await _pump(tester, layout, size: const Size(412, 360), shortcuts: 8);
      expect(tester.takeException(), isNull);
      expect(find.byType(SingleChildScrollView), findsOneWidget);
    });
  }

  group('Streaming', () {
    for (var count = 0; count <= 8; count++) {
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
    Offset middle(WidgetTester tester) => tester.getCenter(find.byType(TouchPad));

    double grown(WidgetTester tester, Finder of) =>
        tester.widget<AnimatedScale>(find.ancestor(of: of, matching: find.byType(AnimatedScale)).first).scale;
    Finder arrowOf(String name) => find.byWidgetPredicate((w) => w is AppIcon && w.name == name);

    testWidgets('a swipe lights its own arrow until the finger is gone', (tester) async {
      await _pump(tester, RemoteLayout.touch);
      final hint = tester.getTopLeft(find.text('Tap anywhere'));
      final finger = await tester.startGesture(middle(tester));
      await finger.moveBy(const Offset(60, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(grown(tester, arrowOf('ic_arrow_right')), greaterThan(1));
      expect(grown(tester, arrowOf('ic_arrow_left')), 1);
      expect(tester.getTopLeft(find.text('Tap anywhere')), hint);
      await finger.up();
      await tester.pump(const Duration(seconds: 1));
      expect(grown(tester, arrowOf('ic_arrow_right')), 1);
    });

    testWidgets('with Reduce Motion the highlight does not move', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(reduceMotion: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await _pump(tester, RemoteLayout.touch);
      final finger = await tester.startGesture(middle(tester));
      await finger.moveBy(const Offset(60, 0));
      await tester.pump(const Duration(milliseconds: 500));
      for (final scale in tester.widgetList<AnimatedScale>(
        find.descendant(of: find.byType(TouchPad), matching: find.byType(AnimatedScale)),
      )) {
        expect(scale.duration, Duration.zero);
      }
      await finger.up();
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('a tap is OK; Back, Play/Pause and Home', (tester) async {
      final rig = await _pump(tester, RemoteLayout.touch);
      await tester.tapAt(middle(tester));
      await tester.pump(const Duration(milliseconds: 100));
      expect(rig.keys, ['ENTER']);
      await tester.pump(const Duration(seconds: 1));
      await _press(tester, _key('Back'));
      await _press(tester, _key('Home'));
      await _press(tester, _key('Play/Pause'));
      expect(rig.keys.take(3), ['ENTER', 'BACK', 'HOME']);
      expect(rig.keys, hasLength(4));
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('a resting finger sends nothing when lifted', (tester) async {
      final rig = await _pump(tester, RemoteLayout.touch);
      final finger = await tester.startGesture(middle(tester));
      await tester.pump(const Duration(milliseconds: 500));
      await finger.moveBy(const Offset(8, 5));
      await finger.up();
      await tester.pump(const Duration(seconds: 1));
      expect(rig.keys, isEmpty);
    });

    testWidgets('a resting finger can still swipe', (tester) async {
      final rig = await _pump(tester, RemoteLayout.touch);
      final finger = await tester.startGesture(middle(tester));
      await tester.pump(const Duration(milliseconds: 900));
      await finger.moveBy(const Offset(0, -40), timeStamp: const Duration(milliseconds: 900));
      await finger.up(timeStamp: const Duration(milliseconds: 950));
      await tester.pump(const Duration(seconds: 1));
      expect(rig.keys, ['UP']);
    });

    for (final (key, by) in [
      ('UP', const Offset(0, -60)),
      ('DOWN', const Offset(0, 60)),
      ('LEFT', const Offset(-60, 0)),
      ('RIGHT', const Offset(60, 0)),
    ]) {
      testWidgets('a swipe is one $key', (tester) async {
        final rig = await _pump(tester, RemoteLayout.touch);
        final finger = await tester.startGesture(middle(tester));
        await finger.moveBy(by);
        // Turning back on the same touch changes nothing
        await finger.moveBy(by * -2);
        await finger.up();
        await tester.pump(const Duration(seconds: 1));
        expect(rig.keys, [key]);
      });
    }

    testWidgets('swipe and hold repeats until the finger lifts', (tester) async {
      final rig = await _pump(tester, RemoteLayout.touch);
      final finger = await tester.startGesture(middle(tester));
      await finger.moveBy(const Offset(60, 0));
      await tester.pump(const Duration(milliseconds: 390));
      expect(rig.keys, ['RIGHT']);
      await tester.pump(const Duration(milliseconds: 260));
      expect(rig.keys, ['RIGHT', 'RIGHT', 'RIGHT']);
      await finger.up();
      await tester.pump(const Duration(seconds: 1));
      expect(rig.keys, hasLength(3));
    });

    testWidgets('only the finger that landed on an empty pad is read', (tester) async {
      final rig = await _pump(tester, RemoteLayout.touch);
      final at = middle(tester);
      final first = await tester.startGesture(at, pointer: 1);
      final second = await tester.startGesture(at + const Offset(40, 40), pointer: 2);
      await second.moveBy(const Offset(0, 90));
      await first.up();
      await tester.pump(const Duration(milliseconds: 50));
      expect(rig.keys, ['ENTER']);
      // The second still lies there, so a third is not read either
      final third = await tester.startGesture(at, pointer: 3);
      await third.up();
      await second.up();
      await tester.pump(const Duration(seconds: 1));
      expect(rig.keys, ['ENTER']);
      await tester.tapAt(at);
      await tester.pump(const Duration(seconds: 1));
      expect(rig.keys, ['ENTER', 'ENTER']);
    });

    testWidgets('a cancelled touch sends nothing and lets go of a held arrow', (tester) async {
      final rig = await _pump(tester, RemoteLayout.touch);
      final still = await tester.startGesture(middle(tester), pointer: 1);
      await still.cancel();
      await tester.pump(const Duration(seconds: 1));
      expect(rig.keys, isEmpty);
      final swiped = await tester.startGesture(middle(tester), pointer: 2);
      await swiped.moveBy(const Offset(0, 60));
      await swiped.cancel();
      await tester.pump(const Duration(seconds: 1));
      expect(rig.keys, ['DOWN']);
    });

    testWidgets('a pad taken away mid-swipe lets go of the arrow', (tester) async {
      final rig = await _pump(tester, RemoteLayout.touch);
      final finger = await tester.startGesture(middle(tester));
      await finger.moveBy(const Offset(60, 0));
      await tester.pumpWidget(const SizedBox.shrink());
      await finger.moveBy(const Offset(0, 60));
      await finger.up();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(rig.keys, ['RIGHT']);
    });

    testWidgets('a vertical swipe stays on the pad when the page can scroll', (tester) async {
      final rig = await _pump(tester, RemoteLayout.touch, size: const Size(412, 360));
      final before = tester.getTopLeft(find.byType(TouchPad));
      final finger = await tester.startGesture(before + const Offset(100, 150));
      for (var i = 0; i < 6; i++) {
        await finger.moveBy(const Offset(0, -15));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await finger.up();
      await tester.pump(const Duration(seconds: 1));
      expect(rig.keys, ['UP']);
      expect(tester.getTopLeft(find.byType(TouchPad)), before);
    });

    testWidgets('on iOS the pad keeps a swipe from the edge that would go back', (tester) async {
      final (prefs, _) = await savedTvs(['TV']);
      final rig = _Rig(prefs, false);
      addTearDown(rig.controller.dispose);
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
            child: Scaffold(body: TouchPad(host: rig.host)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final finger = await tester.startGesture(const Offset(3, 400));
      for (var i = 0; i < 10; i++) {
        await finger.moveBy(const Offset(30, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await finger.up();
      await tester.pumpAndSettle();
      expect(rig.keys, ['RIGHT']);
      expect(find.byType(TouchPad), findsOneWidget);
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
      await _settle(tester);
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
      await _settle(tester);
      expect(client.activeAppWatches, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(client.activeAppWatches, 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _settle(tester);
      expect(client.activeAppWatches, 1);

      // Settings covers the remote
      await tap(tester, _key('App Settings'));
      await _settle(tester);
      expect(client.activeAppWatches, 0);
      Navigator.of(tester.element(find.byType(Scaffold).last)).pop();
      await _settle(tester);
      await _settle(tester);
      expect(client.activeAppWatches, 1);

      // Another TV, another layout
      await tap(tester, find.text('Living room'));
      await tap(tester, find.text('Bedroom'));
      expect(find.byType(TouchPad), findsOneWidget);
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

    testWidgets('other layouts and the pictures never ask', (tester) async {
      for (final layout in [RemoteLayout.streaming, RemoteLayout.liveTv, RemoteLayout.touch]) {
        final (prefs, _) = await savedTvs(['LG TV'], layouts: {'LG TV': layout});
        final client = await remote(tester, prefs);
        await _settle(tester);
        expect(client.appListeners, isEmpty, reason: layout.label);
        await unmount(tester);
      }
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
      await _settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.byType(RemotePicture), findsNWidgets(7));
      for (final layout in RemoteLayout.values) {
        expect(find.text(layout.label), findsWidgets);
      }
      expect(tester.getRect(find.byType(ThumbSideRow)).bottom, lessThanOrEqualTo(844 - 34));
      expect(client.appListeners, isEmpty);
      expect(client.mediaListeners, isEmpty);
      expect(client.pressedKeys, isEmpty);
      await unmount(tester);
    });

    testWidgets('only One hand asks for the thumb', (tester) async {
      final (prefs, tvs) = await savedTvs(['LG TV'], layouts: {'LG TV': RemoteLayout.touch});
      await pumpApp(tester, TvLayoutScreen(client: LayoutFakeClient(prefs), tvId: tvs.first.id));
      await _settle(tester);
      expect(find.byType(ThumbSideRow), findsNothing);
      await unmount(tester);
    });
  });
}
