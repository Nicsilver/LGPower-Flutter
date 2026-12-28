import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lgpower/core/layout_store.dart';
import 'package:lgpower/core/prefs.dart';
import 'package:lgpower/core/tv_store.dart';
import 'package:lgpower/net/webos_client.dart';
import 'package:lgpower/ui/layouts/big_dial_body.dart';
import 'package:lgpower/ui/layouts/layout_dial.dart';
import 'package:lgpower/ui/layouts/layout_picture.dart';
import 'package:lgpower/ui/layouts/remote_layout_view.dart';
import 'package:lgpower/ui/layouts/slabs_body.dart';
import 'package:lgpower/ui/main/main_screen.dart';
import 'package:lgpower/ui/main/remote_controller.dart';
import 'package:lgpower/ui/main/widgets/dpad.dart';
import 'package:lgpower/ui/main/widgets/level_pill.dart';
import 'package:lgpower/ui/main/widgets/numpad_page.dart';
import 'package:lgpower/ui/settings/experimental_screen.dart';
import 'package:lgpower/ui/settings/settings_screen.dart';
import 'package:lgpower/ui/settings/tv_layout_screen.dart';
import 'package:lgpower/ui/widgets/back_gesture_exclusion.dart';

import 'layout_harness.dart';

Future<LayoutFakeClient> _remote(WidgetTester tester, Prefs prefs, {Size size = const Size(412, 915)}) async {
  final client = LayoutFakeClient(prefs);
  await pumpApp(tester, MainScreen(client: client, prefs: prefs), size: size);
  await tester.pump(const Duration(milliseconds: 100));
  return client;
}

Future<LayoutFakeClient> _settings(WidgetTester tester, Prefs prefs, {bool showShortcuts = false}) async {
  final client = LayoutFakeClient(prefs);
  await pumpApp(
    tester,
    SettingsScreen(client: client, showShortcuts: showShortcuts, listApps: () async => (const <Never>[], null)),
  );
  return client;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await settle(tester);
}

Finder get _layoutOnScreen => find.byType(RemoteLayoutView);

const _names = ['Living room', 'Bedroom with a long name'];

Future<void> _tapFirst(WidgetTester tester, Finder finder) => _tap(tester, finder.first);

Finder _control(String label) =>
    find.byWidgetPredicate((w) => w is Semantics && w.properties.label == label);

Future<LayoutFakeClient> _remoteOn(
  WidgetTester tester,
  Prefs prefs, {
  Size size = const Size(412, 915),
  EdgeInsets padding = EdgeInsets.zero,
  double textScale = 1,
}) async {
  final client = LayoutFakeClient(prefs);
  await pumpApp(
    tester,
    MainScreen(client: client, prefs: prefs),
    size: size,
    padding: padding,
    textScale: textScale,
  );
  client.emit(const PresenceReported('Active', null));
  await settle(tester);
  return client;
}

/// Every text and labelled control with its place, in paint order.
List<String> _drawn(WidgetTester tester) => [
  for (final e in find.byWidgetPredicate((w) => w is Text || w is Semantics && w.properties.label != null).evaluate())
    '${switch (e.widget) {
      final Text t => t.data,
      final Semantics s => s.properties.label,
      _ => null,
    }} ${_rect(e)}',
];

// Not tester.getRect: finding one element walks the whole tree
Rect _rect(Element e) {
  final box = e.renderObject! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

void _expectNoLayouts() {
  expect(find.byType(RemoteLayoutView), findsNothing);
  expect(find.byType(BackGestureExclusion), findsNothing);
  expect(find.textContaining(RegExp('layout|full remote', caseSensitive: false)), findsNothing);
  for (final layout in RemoteLayout.values) {
    expect(find.text(layout.label), findsNothing);
  }
}

Set<String> _layoutKeys(SharedPreferences sp) => sp.getKeys().where((k) => k.contains('layout')).toSet();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  mockPlatform();

  testWidgets('the Experimental page switches the rows on and says what going off did', (tester) async {
    final (prefs, tvs) = await savedTvs(['LG TV']);
    await pumpApp(tester, ExperimentalScreen(client: LayoutFakeClient(prefs)));
    expect(find.text('Six other remotes, set for each TV'), findsOneWidget);
    expect(find.text('Layout for LG TV'), findsNothing);

    await _tap(tester, find.text('Remote layouts'));
    expect(LayoutStore.featureOn(prefs), isTrue);
    await _tap(tester, find.text('Layout for LG TV'));
    expect(find.text('LG TV layout'), findsOneWidget);
    await _tap(tester, find.text('Slabs'));
    expect(LayoutStore.chosen(prefs, tvs.first.id), RemoteLayout.slabs);
    Navigator.of(tester.element(find.text('LG TV layout'))).pop();
    await settle(tester);
    expect(find.text('Slabs'), findsOneWidget);

    await _tap(tester, find.text('Remote layouts'));
    expect(find.text('Layout for LG TV'), findsNothing);
    expect(
      find.text('LG TV is back on the full remote. Turn this on again to get Slabs back.'),
      findsOneWidget,
    );
  });

  testWidgets('Settings has a Layout row per TV and says what is for the full remote only', (tester) async {
    final (prefs, tvs) = await savedTvs(['Living room', 'Bedroom'], layouts: {'Bedroom': RemoteLayout.bigDial});
    await _settings(tester, prefs);
    expect(find.text('Layout'), findsNWidgets(2));
    expect(find.bySemanticsLabel('Layout for Bedroom, Big dial'), findsOneWidget);
    expect(find.text('Full remote only'), findsOneWidget);
    expect(find.text('Full remote only. Replaces the arrows with a pointer pad'), findsOneWidget);
    expect(find.text('Full remote only. Turn off to stop accidental brightness jumps'), findsOneWidget);

    await _tap(tester, find.bySemanticsLabel('Layout for Living room, Full remote'));
    expect(find.text('Living room layout'), findsOneWidget);
    expect(find.byType(RemotePicture), findsNWidgets(RemoteLayout.values.length));
    expect(find.text('Thumb'), findsNothing);
    await _tap(tester, find.text('Big dial'));
    expect(LayoutStore.chosen(prefs, tvs.first.id), RemoteLayout.bigDial);
    expect(find.text('Thumb'), findsNothing);
    await unmount(tester);
  });

  testWidgets('the thumb choice is saved', (tester) async {
    final (prefs, tvs) = await savedTvs(['LG TV'], layouts: {'LG TV': RemoteLayout.oneHand});
    await pumpApp(
      tester,
      TvLayoutScreen(client: LayoutFakeClient(prefs), tvId: tvs.first.id),
      size: const Size(412, 1000),
    );
    await settle(tester);
    expect(tester.getSize(find.byType(RemotePicture).last).height, 196);
    await _tap(tester, find.text('Left'));
    expect(LayoutStore.leftHanded(prefs, tvs.first.id), isTrue);
    await unmount(tester);
  });

  testWidgets('Add app shortcuts opens Settings at the shortcuts', (tester) async {
    final (prefs, _) = await savedTvs(['LG TV']);
    await _settings(tester, prefs, showShortcuts: true);
    await settle(tester);
    expect(tester.getRect(find.text('APP SHORTCUTS')).top, lessThan(80));
    await unmount(tester);
  });

  group('the remote screen', () {
    testWidgets('"Show full remote" and back, from the TV name', (tester) async {
      final (prefs, _) = await savedTvs(['LG TV'], layouts: {'LG TV': RemoteLayout.slabs});
      final client = await _remote(tester, prefs);
      expect(find.byType(SlabsBody), findsOneWidget);
      expect(find.byType(LevelPill), findsNothing);
      expect(find.bySemanticsLabel('App Settings'), findsOneWidget);
      expect(client.watchStarts, 1);
      await _tap(tester, find.text('LG TV'));
      await _tap(tester, find.text('Show full remote'));
      expect(_layoutOnScreen, findsNothing);
      expect(find.byType(LevelPill), findsNWidgets(2));
      await _tap(tester, find.text('LG TV'));
      await _tap(tester, find.text('Back to Slabs'));
      expect(find.byType(SlabsBody), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('the phone keyboard does not resize the layout behind it', (tester) async {
      final (prefs, _) = await savedTvs(['LG TV'], layouts: {'LG TV': RemoteLayout.streaming});
      await pumpApp(
        tester,
        MainScreen(client: LayoutFakeClient(prefs), prefs: prefs),
        size: const Size(390, 844),
        padding: const EdgeInsets.only(top: 47, bottom: 34),
      );
      await settle(tester);
      final before = tester.getRect(find.byType(LayoutDial));
      // iOS counts the home indicator into the keyboard
      tester.view.viewInsets = const FakeViewPadding(bottom: 336);
      tester.view.padding = const FakeViewPadding(top: 47);
      await settle(tester);
      expect(tester.getRect(find.byType(LayoutDial)), before);
      await unmount(tester);
    });

    testWidgets('switching TV switches the layout', (tester) async {
      final (prefs, _) = await savedTvs(
        ['Living room', 'Bedroom'],
        layouts: {'Living room': RemoteLayout.slabs},
      );
      await _remote(tester, prefs);
      expect(find.byType(SlabsBody), findsOneWidget);
      await _tap(tester, find.text('Living room'));
      await _tap(tester, find.text('Bedroom'));
      expect(_layoutOnScreen, findsNothing);
      // The full remote has no footer to offer
      await _tap(tester, find.text('Bedroom'));
      expect(find.text('Show full remote'), findsNothing);
      await _tap(tester, find.text('Living room'));
      expect(find.byType(SlabsBody), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a layout picked from the numpad page replaces the numpad', (tester) async {
      final (prefs, tvs) = await savedTvs(['LG TV'], feature: true);
      await _remote(tester, prefs);
      await _tap(tester, find.text('123'));
      expect(find.byType(NumpadPage), findsOneWidget);
      await _tap(tester, find.bySemanticsLabel('App Settings'));
      LayoutStore.choose(prefs, tvs.first.id, RemoteLayout.bigDial);
      Navigator.of(tester.element(find.byType(SettingsScreen))).pop();
      await settle(tester);
      expect(find.byType(BigDialBody), findsOneWidget);
      LayoutStore.choose(prefs, tvs.first.id, RemoteLayout.full);
      await _tap(tester, find.bySemanticsLabel('App Settings'));
      Navigator.of(tester.element(find.byType(SettingsScreen))).pop();
      await settle(tester);
      expect(find.byType(NumpadPage), findsNothing);
      expect(find.byType(LevelPill), findsNWidgets(2));
      await unmount(tester);
    });

    testWidgets('the tour gets the full remote, and Skip gives the layout back', (tester) async {
      final (prefs, _) = await savedTvs(['LG TV'], layouts: {'LG TV': RemoteLayout.slabs});
      await prefs.setTourPending(true);
      await _remote(tester, prefs);
      await settle(tester);
      expect(find.text('Your TVs'), findsOneWidget);
      expect(_layoutOnScreen, findsNothing);
      await _tap(tester, find.text('Skip'));
      expect(find.byType(SlabsBody), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('after both legs of the tour the layout is back', (tester) async {
      final (prefs, _) = await savedTvs(['LG TV'], layouts: {'LG TV': RemoteLayout.slabs});
      await prefs.setTourPending(true);
      // Wider than a phone: the test font's buttons squeeze the card's dots
      await _remote(tester, prefs, size: const Size(600, 915));
      await settle(tester);
      // Every step of the remote's leg has its control on screen
      while (find.text('Open Settings').evaluate().isEmpty) {
        await _tap(tester, find.text('Next'));
        expect(tester.takeException(), isNull);
      }
      await _tap(tester, find.text('Open Settings'));
      await settle(tester);
      expect(find.text('Saved TVs'), findsOneWidget);
      await _tap(tester, find.text('Skip'));
      Navigator.of(tester.element(find.byType(SettingsScreen))).pop();
      await settle(tester);
      expect(find.byType(SlabsBody), findsOneWidget);
      await unmount(tester);
    });
  });

  test('a search that ends after the remote was left starts nothing', () async {
    final (prefs, _) = await savedTvs(['LG TV']);
    await prefs.setTvIp('');
    final found = Completer<List<String>>();
    final client = LayoutFakeClient(prefs);
    final controller = RemoteController(client: client, prefs: prefs, discover: () => found.future);
    addTearDown(controller.dispose);
    TvStore.list(prefs);
    controller.startWatching();
    controller.onPause();
    found.complete(['10.0.0.9']);
    await pumpEventQueue();
    expect(prefs.tvIp, isEmpty);
    expect(client.watchStarts, 0);
  });

  // Off, the app is the one without layouts: nothing drawn, saved, asked of the
  // TV or of the phone
  group('with the feature off', () {
    // Last in the file: the fonts stay loaded for every test after them
    setUpAll(() async {
      final fonts = {
        for (final f in Directory(
          '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts',
        ).listSync().whereType<File>())
          f.uri.pathSegments.last.toLowerCase(): f,
      };
      // Under the iOS names: the test font is so wide that nothing would fit
      for (final family in ['Roboto', 'CupertinoSystemText', 'CupertinoSystemDisplay']) {
        final loader = FontLoader(family);
        for (final weight in ['regular', 'medium', 'bold']) {
          loader.addFont(Future.value(ByteData.sublistView(fonts['roboto-$weight.ttf']!.readAsBytesSync())));
        }
        await loader.load();
      }
    });

    late List<MethodCall> gestureCalls;
    setUp(() {
      gestureCalls = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.nic.lgpower/gestures'),
        (call) async {
          gestureCalls.add(call);
          return null;
        },
      );
    });

    testWidgets('using the app writes no layout setting and asks for nothing extra', (tester) async {
      final (prefs, _) = await savedTvs(_names);
      final sp = await SharedPreferences.getInstance();
      await sp.remove('remote_layouts');
      final client = await _remoteOn(tester, prefs);
      await _tapFirst(tester, _control('Media keys'));
      await _tapFirst(tester, _control('Media keys'));
      await _tapFirst(tester, find.text(_names.first));
      _expectNoLayouts();
      await _tapFirst(tester, find.text(_names.last));
      await _tapFirst(tester, _control('App Settings'));
      _expectNoLayouts();
      Navigator.of(tester.element(find.byType(SettingsScreen))).pop();
      await settle(tester);
      await _tapFirst(tester, _control('OK'));
      _expectNoLayouts();
      expect(client.pressedKeys, ['ENTER']);
      expect(client.appListeners, isEmpty);
      expect(client.appListAsks, 0);
      expect(gestureCalls, isEmpty);
      expect(_layoutKeys(sp), isEmpty);
      await unmount(tester);
    });

    // The two that ask something of the TV or the phone while on screen
    for (final layout in [RemoteLayout.oneHand, RemoteLayout.touch]) {
      testWidgets('on, ${layout.label} for both TVs, off again: the remote is as before', (tester) async {
        final (prefs, tvs) = await savedTvs(_names);
        var client = await _remoteOn(tester, prefs);
        final before = _drawn(tester);
        final watches = client.mediaListeners.length - client.mediaStops;

        Future<void> fromSettings(void Function() change) async {
          await _tapFirst(tester, _control('App Settings'));
          change();
          Navigator.of(tester.element(find.byType(SettingsScreen))).pop();
          await settle(tester);
          client.emit(const PresenceReported('Active', null));
          await settle(tester);
        }

        await fromSettings(() {
          LayoutStore.setFeatureOn(prefs, true);
          for (final tv in tvs) {
            LayoutStore.choose(prefs, tv.id, layout);
          }
        });
        expect(find.byType(RemoteLayoutView), findsOneWidget);
        expect(find.byType(LevelPill), findsNothing);

        await fromSettings(() => LayoutStore.setFeatureOn(prefs, false));
        expect(_drawn(tester), before);
        _expectNoLayouts();
        expect(client.activeAppWatches, 0);
        expect(client.mediaListeners.length - client.mediaStops, watches);
        expect(client.activeWatchers, 1);
        if (gestureCalls.isNotEmpty) expect(gestureCalls.last.arguments, isEmpty);
        await unmount(tester);

        // A restart: nothing but what was saved is left
        gestureCalls.clear();
        client = await _remoteOn(tester, prefs);
        expect(_drawn(tester), before);
        expect(find.byType(Dpad), findsOneWidget);
        expect(client.appListeners, isEmpty);
        expect(gestureCalls, isEmpty);
        await unmount(tester);
      });
    }

    group('on an iPhone', () {
      for (final (size, padding) in const [
        (Size(375, 667), EdgeInsets.only(top: 20)),
        (Size(390, 844), EdgeInsets.only(top: 47, bottom: 34)),
      ]) {
        testWidgets(
          '${size.width.toInt()} x ${size.height.toInt()} with large text nothing overflows, a saved layout stays out of sight',
          (tester) async {
            // The saved choice must stay out of sight too
            final (prefs, tvs) = await savedTvs(
              _names,
              layouts: {_names.first: RemoteLayout.touch},
              feature: false,
            );
            // Overflows fail the test by themselves
            final client = await _remoteOn(tester, prefs, size: size, padding: padding, textScale: 1.3);
            void inside(Finder finder) {
              for (final e in finder.evaluate()) {
                final r = _rect(e);
                expect(r.left >= 0 && r.right <= size.width, isTrue, reason: '${e.widget} at $r');
              }
            }

            _expectNoLayouts();
            expect(find.byType(LevelPill), findsNWidgets(2));
            inside(find.byType(Text));
            await _tapFirst(tester, find.text(_names.first));
            expect(find.text('Add another TV…'), findsOneWidget);
            _expectNoLayouts();
            await tester.tapAt(Offset(4, padding.top + 4));
            await settle(tester);
            for (final row in ['Media keys', 'Color Buttons']) {
              await _tapFirst(tester, _control(row));
              inside(find.byType(Text));
              await tester.tapAt(Offset(4, size.height / 2));
              await settle(tester);
            }
            await _tapFirst(tester, find.text('123'));
            expect(find.byType(NumpadPage), findsOneWidget);
            inside(find.byType(Text));
            await unmount(tester);

            await pumpApp(
              tester,
              SettingsScreen(client: client, listApps: () async => (const <Never>[], null)),
              size: size,
              padding: padding,
              textScale: 1.3,
            );
            await settle(tester);
            _expectNoLayouts();
            inside(find.byType(Text));
            await _tapFirst(tester, find.text('Experimental features'));
            expect(find.text('Six other remotes, set for each TV'), findsOneWidget);
            inside(find.byType(Text));
            expect(gestureCalls, isEmpty);
            expect(client.appListeners, isEmpty);
            expect(LayoutStore.chosen(prefs, tvs.first.id), RemoteLayout.touch);
            await unmount(tester);
          },
          variant: TargetPlatformVariant.only(TargetPlatform.iOS),
        );
      }
    });
  });
}
