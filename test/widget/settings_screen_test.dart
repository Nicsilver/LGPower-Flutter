// Covers spec §2's prefs-facing behaviour: switches write immediately, the
// saved-TV rows, the TV detail screen's save-on-leave, and the shortcuts
// grid's 8-item cap. Network-backed rows (Load Apps from TV, the wake-action
// picker) are exercised through injectable fakes here and against the real
// fake TV in manual verification -- WebOsClient itself is not mocked.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lgpower/core/prefs.dart';
import 'package:lgpower/core/right_pill.dart';
import 'package:lgpower/core/tip_service.dart';
import 'package:lgpower/core/tv_store.dart';
import 'package:lgpower/net/webos_client.dart';
import 'package:lgpower/theme/theme_manager.dart';
import 'package:lgpower/ui/settings/service_menu_wifi_screen.dart';
import 'package:lgpower/ui/settings/service_remote_screen.dart';
import 'package:lgpower/ui/settings/settings_screen.dart';
import 'package:lgpower/ui/settings/tv_detail_screen.dart';
import 'package:lgpower/ui/widgets/app_switch.dart';
import 'package:lgpower/ui/widgets/buttons.dart';

import 'fake_tip_store.dart';
import 'fake_path_provider.dart';

Future<(Prefs, WebOsClient, AppThemeController)> _harness() async {
  final controller = await AppThemeController.load();
  final prefs = await Prefs.load();
  return (prefs, WebOsClient(prefs), controller);
}

Widget _app(
  WebOsClient client,
  AppThemeController controller, {
  Future<(List<TvApp>, String?)> Function()? listApps,
}) {
  return AppTheme(
    controller: controller,
    child: MaterialApp(
      home: SettingsScreen(client: client, listApps: listApps),
    ),
  );
}

const _packageInfoChannel = MethodChannel('dev.fluttercommunity.plus/package_info');

Future<TipService> _pumpSettings(
  WidgetTester tester, {
  bool tipsOffered = true,
  FakeTipStore? store,
  Map<String, Object> prefValues = const {},
}) async {
  SharedPreferences.setMockInitialValues(prefValues);
  final prefs = await Prefs.load();
  final controller = await AppThemeController.load();
  final fake = store ?? FakeTipStore();
  final service = TipService(prefs: prefs, store: fake);
  addTearDown(service.dispose);
  await service.start();

  tester.view.physicalSize = const Size(412, 915);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    AppTheme(
      controller: controller,
      child: MaterialApp(
        builder: (context, child) => TipScope(service: tipsOffered ? service : null, child: child!),
        home: SettingsScreen(client: WebOsClient(prefs)),
      ),
    ),
  );
  await tester.pump();
  await tester.drag(find.byType(Scrollable).first, const Offset(0, -3000));
  await tester.pump();
  return service;
}

void main() {
  installFakePathProvider();

  group('CONTROLS switches', () {
    testWidgets('a tap on the title, subtitle, empty space or switch flips the switch once and saves it', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({'brightness_swipe': false});
      final (prefs, client, controller) = await _harness();
      await tester.pumpWidget(_app(client, controller));
      await tester.pump();

      bool shown(int i) => tester.widget<AppSwitch>(find.byType(AppSwitch).at(i)).value;
      Future<void> tap(Finder finder) async {
        await tester.tap(finder);
        await tester.pump();
      }

      // Touchpad instead of D-pad, off by default
      expect((shown(1), prefs.padInsteadOfDpad), (false, false));
      await tap(find.text('Touchpad instead of D-pad'));
      expect((shown(1), prefs.padInsteadOfDpad), (true, true));
      await tap(find.text('Replaces the arrows with a pointer pad'));
      expect((shown(1), prefs.padInsteadOfDpad), (false, false));
      await tap(find.byType(AppSwitch).at(1));
      expect((shown(1), prefs.padInsteadOfDpad), (true, true));

      // Swipe to change volume, on by default
      expect((shown(2), prefs.volumeSwipe), (true, true));
      await tap(find.text('Swipe to change volume'));
      expect((shown(2), prefs.volumeSwipe), (false, false));

      // The brightness row is there only with the brightness pill, and keeps its pref
      expect(RightPill.get(prefs), RightPill.brightness);
      expect(find.text('Swipe to change brightness'), findsOneWidget);
      expect(shown(3), isFalse);
      final row = find.ancestor(
        of: find.text('Channel buttons instead of brightness'),
        matching: find.byType(InkWell),
      );
      final rect = tester.getRect(row);
      await tester.tapAt(Offset(rect.left + rect.width * 0.62, rect.center.dy));
      await tester.pump();
      expect(RightPill.get(prefs), RightPill.channel);
      expect(find.text('Swipe to change brightness'), findsNothing);
      expect(prefs.brightnessSwipe, isFalse);

      await tap(find.byType(AppSwitch).first);
      expect(RightPill.get(prefs), RightPill.brightness);
      await tap(find.text('Swipe to change brightness'));
      expect((shown(3), prefs.brightnessSwipe), (true, true));
    });

    test('a pre-1.35 channel switch pref still reads as channel', () async {
      SharedPreferences.setMockInitialValues({'right_pill_channel': true});
      final prefs = await Prefs.load();
      expect(RightPill.get(prefs), RightPill.channel);
    });
  });

  testWidgets('layouts are under Appearance, and editing buttons is experimental, off at first', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final (prefs, client, controller) = await _harness();
    // An address is what makes a saved TV out of a fresh install
    await prefs.setTvIp('10.0.0.1');
    await tester.pumpWidget(_app(client, controller));
    await tester.pump();

    // Without a remote underneath there is nothing to edit from here
    expect(find.text('Edit remote'), findsNothing);
    await tester.ensureVisible(find.text('Experimental features'));
    await tester.pump();
    await tester.tap(find.text('Experimental features'));
    await tester.pumpAndSettle();
    expect(find.text('Edit buttons'), findsOneWidget);
    expect(prefs.getBool('edit_buttons'), isNull);
    await tester.tap(find.text('Edit buttons'));
    await tester.pumpAndSettle();
    expect(prefs.getBool('edit_buttons'), isTrue);
    Navigator.of(tester.element(find.text('Edit buttons'))).pop();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Remote layouts'));
    await tester.pump();
    await tester.tap(find.text('Remote layouts'));
    await tester.pumpAndSettle();
    expect(find.text('${TvStore.activeName(prefs)} layout'), findsOneWidget);
  });

  testWidgets('Keep screen on: cancelling the warning flips the switch back, accepting writes the pref', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final (prefs, client, controller) = await _harness();
    await tester.pumpWidget(_app(client, controller));
    await tester.pump();

    expect(prefs.keepScreenOn, isFalse);
    await tester.ensureVisible(find.text('Keep screen on'));
    await tester.tap(find.byType(AppSwitch).last);
    await tester.pumpAndSettle();

    expect(find.text('Careful with OLED screens'), findsOneWidget);
    expect(
      (tester.widget(find.byType(AppSwitch).last) as AppSwitch).value,
      isTrue,
    );

    // Tapping the barrier (top of the screen, well above the sheet) is a
    // cancel -- the switch flips back and the pref is never written.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    expect(find.text('Careful with OLED screens'), findsNothing);
    expect(
      (tester.widget(find.byType(AppSwitch).last) as AppSwitch).value,
      isFalse,
    );
    expect(prefs.keepScreenOn, isFalse);

    await tester.tap(find.byType(AppSwitch).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(AccentButton));
    await tester.pumpAndSettle();

    expect(find.text('Careful with OLED screens'), findsNothing);
    expect(
      (tester.widget(find.byType(AppSwitch).last) as AppSwitch).value,
      isTrue,
    );
    expect(prefs.keepScreenOn, isTrue);
  });

  group('Saved TVs', () {
    testWidgets(
      'a flat-pref install shows one TV in use, and its detail screen saves edits when left',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'tv_ip': '192.168.1.50',
          'tv_mac': 'AA:BB:CC:DD:EE:FF',
        });
        final (prefs, client, controller) = await _harness();
        await tester.pumpWidget(_app(client, controller));
        await tester.pump();

        expect(find.text('TV'), findsOneWidget);
        expect(find.text('192.168.1.50'), findsOneWidget);
        expect(find.text('In use'), findsOneWidget);
        expect(find.text('Add a TV'), findsOneWidget);
        expect(TvStore.list(prefs).single.mac, 'AA:BB:CC:DD:EE:FF');


        await tester.tap(find.text('TV'));
        await tester.pumpAndSettle();

        expect(find.byType(TvDetailScreen), findsOneWidget);
        expect(find.text('Use this TV'), findsNothing);
        expect(find.text('Remove this TV'), findsOneWidget);

        await tester.enterText(
          find.widgetWithText(TextField, 'TV'),
          'Bedroom',
        );
        await tester.enterText(
          find.widgetWithText(TextField, '192.168.1.50'),
          '192.168.1.60',
        );
        final navigator = tester.state<NavigatorState>(find.byType(Navigator));
        navigator.pop();
        await tester.pumpAndSettle();

        final tv = TvStore.list(prefs).single;
        expect(tv.name, 'Bedroom');
        expect(tv.ip, '192.168.1.60');
        // The active TV's edits follow into the live connection prefs.
        expect(prefs.tvIp, '192.168.1.60');
        expect(find.text('Bedroom'), findsOneWidget);
      },
    );

    for (final (typed, ip, udn) in [
      (null, '192.168.1.70', 'udn-a'),
      ('192.168.1.60', '192.168.1.60', ''),
    ]) {
      testWidgets(
        'leaving the detail screen after the TV was found elsewhere, address ${typed ?? 'untouched'}',
        (tester) async {
          SharedPreferences.setMockInitialValues({'tv_ip': '192.168.1.50'});
          final (prefs, client, controller) = await _harness();
          final id = TvStore.list(prefs).single.id;
          TvStore.fillUdn(prefs, id, '192.168.1.50', 'udn-a');
          await tester.pumpWidget(_app(client, controller));
          await tester.pump();
          await tester.tap(find.text('TV'));
          await tester.pumpAndSettle();

          expect(TvStore.healIp(prefs, id, '192.168.1.50', '192.168.1.70'), isTrue);
          if (typed != null) {
            await tester.enterText(find.widgetWithText(TextField, '192.168.1.50'), typed);
          }
          tester.state<NavigatorState>(find.byType(Navigator)).pop();
          await tester.pumpAndSettle();

          final tv = TvStore.list(prefs).single;
          expect((tv.ip, tv.udn, prefs.tvIp), (ip, udn, ip));
        },
      );
    }

    testWidgets(
      'a second saved TV offers Use this TV, which switches the live prefs',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'tvs': jsonEncode([
            {
              'id': 'a',
              'name': 'Living room',
              'ip': '10.0.0.5',
              'mac': 'AA:AA:AA:AA:AA:AA',
              'key': 'ka',
              'udn': '',
            },
            {
              'id': 'b',
              'name': 'Bedroom',
              'ip': '10.0.0.6',
              'mac': 'BB:BB:BB:BB:BB:BB',
              'key': 'kb',
              'udn': '',
            },
          ]),
          'active_tv': 'a',
          'tv_ip': '10.0.0.5',
          'tv_mac': 'AA:AA:AA:AA:AA:AA',
          'client_key': 'ka',
        });
        final (prefs, client, controller) = await _harness();
        await tester.pumpWidget(_app(client, controller));
        await tester.pump();

        await tester.tap(find.text('Bedroom'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Use this TV'));
        await tester.pumpAndSettle();

        expect(TvStore.activeId(prefs), 'b');
        expect(prefs.tvIp, '10.0.0.6');
        expect(prefs.clientKey, 'kb');
        expect(find.byType(SettingsScreen), findsOneWidget);
      },
    );
  });

  group('App shortcuts', () {
    testWidgets('selecting a 9th app shows the "Max 8 shortcuts" toast', (
      tester,
    ) async {
      final saved = jsonEncode([
        for (var i = 1; i <= 8; i++) {'id': 'app$i', 'title': 'App$i'},
      ]);
      SharedPreferences.setMockInitialValues({'app_shortcuts': saved});
      final (_, client, controller) = await _harness();

      Future<(List<TvApp>, String?)> fakeListApps() async =>
          ([for (var i = 1; i <= 9; i++) TvApp('app$i', 'App$i')], null);

      await tester.pumpWidget(_app(client, controller, listApps: fakeListApps));
      await tester.pump();

      // The default 800x600 test surface is shorter than the full Settings
      // scroll content -- scroll the row into view before tapping it.
      await tester.ensureVisible(find.text('Load Apps from TV'));
      await tester.tap(find.text('Load Apps from TV'));
      await tester.pump();
      await tester.pump();

      expect(find.text('App9'), findsOneWidget);
      await tester.ensureVisible(find.text('App9'));
      await tester.tap(find.text('App9'));
      await tester.pump();

      expect(find.text('Max 8 shortcuts'), findsOneWidget);
      // showToast's auto-dismiss uses a real Timer; let it fire so the test
      // doesn't end with a pending timer (flutter_test's invariant check).
      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('Service menu rows', () {
    Future<WebOsClient> openSettings(WidgetTester tester, {required bool hasIr}) async {
      SharedPreferences.setMockInitialValues({});
      final (_, client, controller) = await _harness();
      await tester.pumpWidget(
        AppTheme(
          controller: controller,
          child: MaterialApp(
            home: SettingsScreen(client: client, hasIrEmitter: () async => hasIr),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return client;
    }

    testWidgets('a phone with a blaster gets both rows, each opening its own page', (tester) async {
      await openSettings(tester, hasIr: true);

      expect(find.text('Service Remote'), findsNothing);
      await tester.ensureVisible(find.text('Service Menu (IR)'));
      expect(find.text('Service Menu (Wi-Fi)'), findsOneWidget);

      await tester.tap(find.text('Service Menu (Wi-Fi)'));
      await tester.pumpAndSettle();
      expect(find.byType(ServiceMenuWifiScreen), findsOneWidget);
      expect(find.byType(ServiceRemoteScreen), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.byType(ServiceMenuWifiScreen), findsNothing);

      await tester.tap(find.text('Service Menu (IR)'));
      await tester.pumpAndSettle();
      expect(find.byType(ServiceRemoteScreen), findsOneWidget);
      expect(find.byType(ServiceMenuWifiScreen), findsNothing);
    });

    testWidgets('a phone without a blaster only gets the Wi-Fi row, and Contact is in About', (tester) async {
      await openSettings(tester, hasIr: false);

      await tester.ensureVisible(find.text('Service Menu (Wi-Fi)'));
      expect(find.text('Service Menu (Wi-Fi)'), findsOneWidget);
      expect(find.text('Service Menu (IR)'), findsNothing);
      expect(find.text('Contact'), findsOneWidget);
      expect(find.text('Send feedback or report a problem'), findsOneWidget);
    });
  });

  group('opened from the remote', () {
    Future<Prefs> openSettings(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final (prefs, client, controller) = await _harness();
      await tester.pumpWidget(
        AppTheme(
          controller: controller,
          child: MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => SettingsScreen(client: client)),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return prefs;
    }

    testWidgets(
      'iPhone gets a "‹ Remote" button that goes back',
      (tester) async {
        await openSettings(tester);
        await tester.tap(find.text('Remote'));
        await tester.pumpAndSettle();
        expect(find.byType(SettingsScreen), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets(
      'Android has no such button; Show the tour queues the remote leg and leaves Settings',
      (tester) async {
        final prefs = await openSettings(tester);
        expect(find.text('Remote'), findsNothing);


        await tester.ensureVisible(find.text('Show the tour'));
        await tester.tap(find.text('Show the tour'));
        await tester.pumpAndSettle();

        expect(prefs.tourPending, isTrue);
        expect(find.byType(SettingsScreen), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  });

  group('tip jar', () {
    setUp(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_packageInfoChannel, (call) async {
        if (call.method == 'getAll') {
          return <String, dynamic>{
            'appName': 'lgpower',
            'packageName': 'com.nic.lgpower.flutter',
            'version': '1.40.3',
            'buildNumber': '49',
            'buildSignature': '',
          };
        }
        return null;
      });
    });

    testWidgets('the header offers a tip, the sheet lists the prices and a tile buys it', (tester) async {
      final store = FakeTipStore();
      final service = await _pumpSettings(tester, store: store);
      expect(find.text('Tiny TV Remote'), findsOneWidget);
      expect(find.text('Version 1.40.3 · free, no ads'), findsOneWidget);
      expect(find.text('Leave a tip'), findsOneWidget);
      expect(find.text('Tip again'), findsNothing);
      // The version lives in the header now, not on the Release notes row.
      expect(find.text('1.40.3'), findsNothing);

      await tester.tap(find.text('Leave a tip'));
      await tester.pumpAndSettle();

      expect(find.text('LEAVE A TIP'), findsOneWidget);
      for (final text in ['Small tip', 'Medium tip', 'Large tip', '\$0.99', '\$2.99', '\$4.99']) {
        expect(find.text(text), findsOneWidget);
      }
      expect(find.text("Doesn't unlock anything. Thanks for thinking of it."), findsOneWidget);

      await tester.tap(find.text('\$2.99'));
      await tester.pump();
      expect(store.bought, ['tip_medium']);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('\$2.99'), findsNothing);

      store.updates.add([fakePurchase('tip_medium', PurchaseStatus.purchased)]);
      await tester.pumpAndSettle();

      expect(find.text('LEAVE A TIP'), findsNothing);
      expect(service.hasTipped, isTrue);
      expect(find.text('Version 1.40.3 · thanks for the tip!'), findsOneWidget);
      expect(find.text('Tip again'), findsOneWidget);
      expect(find.text('Version 1.40.3 · free, no ads'), findsNothing);
      expect(find.text('Leave a tip'), findsNothing);
    });

    testWidgets('a cancelled, failed or deferred tip keeps the sheet open with its tiles', (tester) async {
      final store = FakeTipStore();
      await _pumpSettings(tester, store: store);
      await tester.tap(find.text('Leave a tip'));
      await tester.pumpAndSettle();

      Future<void> tryTip(String price, PurchaseDetails outcome) async {
        await tester.tap(find.text(price));
        await tester.pump();
        expect(store.bought.last, outcome.productID);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        store.updates.add([outcome]);
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.text(price), findsOneWidget);
      }

      await tryTip('\$0.99', fakePurchase('tip_small', PurchaseStatus.canceled));
      expect(find.textContaining('did not go through'), findsNothing);
      expect(find.text('The tip is waiting for approval.'), findsNothing);

      await tryTip('\$4.99', fakePurchase('tip_large', PurchaseStatus.error));
      expect(find.textContaining('did not go through'), findsOneWidget);
      // Let the toast's own timer run out.
      await tester.pump(const Duration(seconds: 4));

      // Ask to Buy
      await tryTip('\$2.99', fakePurchase('tip_medium', PurchaseStatus.pending, pendingComplete: false));
      expect(find.text('The tip is waiting for approval.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('without a tip service (Android, web) the header stays and the button goes', (tester) async {
      await _pumpSettings(tester, tipsOffered: false);
      expect(find.text('Version 1.40.3 · free, no ads'), findsOneWidget);
      expect(find.text('Leave a tip'), findsNothing);
    });

    testWidgets('a store that is unavailable keeps the button and the sheet says so', (tester) async {
      await _pumpSettings(tester, store: FakeTipStore(available: false));
      expect(find.text('Version 1.40.3 · free, no ads'), findsOneWidget);
      expect(find.text('Leave a tip'), findsOneWidget);

      await tester.tap(find.text('Leave a tip'));
      await tester.pumpAndSettle();
      expect(find.text('Tips are unavailable right now'), findsOneWidget);
      expect(find.text('\$0.99'), findsNothing);
    });

    testWidgets('after a tip the header keeps the version, says thanks and the button reads Tip again', (tester) async {
      await _pumpSettings(tester, prefValues: {'has_tipped': true});
      expect(find.text('Version 1.40.3 · thanks for the tip!'), findsOneWidget);
      expect(find.text('Version 1.40.3 · free, no ads'), findsNothing);
      expect(find.text('Tip again'), findsOneWidget);
      expect(find.byType(GhostButton), findsWidgets);
      expect(find.text('Leave a tip'), findsNothing);
    });
  });
}
