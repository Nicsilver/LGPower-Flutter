import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lgpower/core/layout_store.dart';
import 'package:lgpower/core/prefs.dart';
import 'package:lgpower/core/tv_store.dart';
import 'package:lgpower/ui/layouts/big_dial_body.dart';
import 'package:lgpower/ui/layouts/layout_picture.dart';
import 'package:lgpower/ui/layouts/layout_dial.dart';
import 'package:lgpower/ui/layouts/remote_layout_view.dart';
import 'package:lgpower/ui/layouts/slabs_body.dart';
import 'package:lgpower/ui/main/main_screen.dart';
import 'package:lgpower/ui/main/remote_controller.dart';
import 'package:lgpower/ui/main/widgets/level_pill.dart';
import 'package:lgpower/ui/main/widgets/numpad_page.dart';
import 'package:lgpower/ui/settings/experimental_screen.dart';
import 'package:lgpower/ui/settings/settings_screen.dart';
import 'package:lgpower/ui/settings/tv_layout_screen.dart';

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

// Route and sheet transitions; the spotlight and the svg icons never "settle"
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await _settle(tester);
}

Finder get _layoutOnScreen => find.byType(RemoteLayoutView);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  mockPlatform();

  group('with the feature off', () {
    testWidgets('a saved choice changes nothing on the remote or in the TV sheet', (tester) async {
      final (prefs, _) = await savedTvs(['LG TV'], layouts: {'LG TV': RemoteLayout.slabs}, feature: false);
      await _remote(tester, prefs);
      expect(_layoutOnScreen, findsNothing);
      expect(find.byType(LevelPill), findsNWidgets(2));
      await _tap(tester, find.text('LG TV'));
      expect(find.text('Add another TV…'), findsOneWidget);
      expect(find.textContaining('full remote'), findsNothing);
      expect(find.textContaining('Back to'), findsNothing);
      await unmount(tester);
    });

    testWidgets('Settings shows only the Experimental features row', (tester) async {
      final (prefs, _) = await savedTvs(['LG TV']);
      await _settings(tester, prefs);
      expect(find.text('Experimental features'), findsOneWidget);
      expect(find.text('Try big or unusual changes early'), findsOneWidget);
      expect(find.text('Layout'), findsNothing);
      expect(find.textContaining('Full remote only'), findsNothing);
      expect(find.textContaining('layout'), findsNothing);
      await unmount(tester);
    });
  });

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
    await _settle(tester);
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
    await unmount(tester);
  });

  testWidgets('the pictures talk to no TV', (tester) async {
    final (prefs, tvs) = await savedTvs(['LG TV'], layouts: {'LG TV': RemoteLayout.slabs});
    final client = LayoutFakeClient(prefs);
    await pumpApp(tester, TvLayoutScreen(client: client, tvId: tvs.first.id));
    await _settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.byType(SlabsBody), findsOneWidget);
    expect(find.byType(BigDialBody), findsOneWidget);
    expect(find.byType(LevelPill), findsNWidgets(2));
    expect(client.watchStarts, 0);
    expect(client.pressedKeys, isEmpty);
    expect(client.mediaListeners, isEmpty);
    await unmount(tester);
  });

  testWidgets('the thumb choice is saved, and the pictures shrink to keep it on screen', (tester) async {
    final (prefs, tvs) = await savedTvs(['LG TV'], layouts: {'LG TV': RemoteLayout.oneHand});
    double pictureHeight() => tester.getSize(find.byType(RemotePicture).last).height;

    Future<void> open(Size size) => pumpApp(
      tester,
      TvLayoutScreen(client: LayoutFakeClient(prefs), tvId: tvs.first.id),
      size: size,
    );

    await open(const Size(412, 1000));
    await _settle(tester);
    expect(pictureHeight(), 196);
    await _tap(tester, find.text('Left'));
    expect(LayoutStore.leftHanded(prefs, tvs.first.id), isTrue);
    await unmount(tester);

    await open(const Size(412, 800));
    await _settle(tester);
    expect(pictureHeight(), lessThan(196));
    expect(tester.getRect(find.byType(ThumbSideRow)).bottom, lessThanOrEqualTo(800));
    await unmount(tester);
  });

  testWidgets('Add app shortcuts opens Settings at the shortcuts', (tester) async {
    final (prefs, _) = await savedTvs(['LG TV']);
    await _settings(tester, prefs, showShortcuts: true);
    await _settle(tester);
    expect(tester.getRect(find.text('APP SHORTCUTS')).top, lessThan(80));
    await unmount(tester);
  });

  group('the remote screen', () {
    testWidgets('draws the layout with the dot, the gear and the TV name', (tester) async {
      final (prefs, _) = await savedTvs(['LG TV'], layouts: {'LG TV': RemoteLayout.bigDial});
      final client = await _remote(tester, prefs);
      expect(find.byType(BigDialBody), findsOneWidget);
      expect(find.byType(LevelPill), findsNothing);
      expect(find.text('LG TV'), findsOneWidget);
      expect(find.bySemanticsLabel('App Settings'), findsOneWidget);
      expect(client.watchStarts, 1);
      await unmount(tester);
    });

    testWidgets('"Show full remote" and back, from the TV name', (tester) async {
      final (prefs, _) = await savedTvs(['LG TV'], layouts: {'LG TV': RemoteLayout.slabs});
      await _remote(tester, prefs);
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
      await _settle(tester);
      final before = tester.getRect(find.byType(LayoutDial));
      // iOS counts the home indicator into the keyboard
      tester.view.viewInsets = const FakeViewPadding(bottom: 336);
      tester.view.padding = const FakeViewPadding(top: 47);
      await _settle(tester);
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
      await _settle(tester);
      expect(find.byType(BigDialBody), findsOneWidget);
      LayoutStore.choose(prefs, tvs.first.id, RemoteLayout.full);
      await _tap(tester, find.bySemanticsLabel('App Settings'));
      Navigator.of(tester.element(find.byType(SettingsScreen))).pop();
      await _settle(tester);
      expect(find.byType(NumpadPage), findsNothing);
      expect(find.byType(LevelPill), findsNWidgets(2));
      await unmount(tester);
    });

    testWidgets('the tour gets the full remote, and Skip gives the layout back', (tester) async {
      final (prefs, _) = await savedTvs(['LG TV'], layouts: {'LG TV': RemoteLayout.slabs});
      await prefs.setTourPending(true);
      await _remote(tester, prefs);
      await _settle(tester);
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
      await _settle(tester);
      // Every step of the remote's leg has its control on screen
      while (find.text('Open Settings').evaluate().isEmpty) {
        await _tap(tester, find.text('Next'));
        expect(tester.takeException(), isNull);
      }
      await _tap(tester, find.text('Open Settings'));
      await _settle(tester);
      expect(find.text('Saved TVs'), findsOneWidget);
      await _tap(tester, find.text('Skip'));
      Navigator.of(tester.element(find.byType(SettingsScreen))).pop();
      await _settle(tester);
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
}
