// Covers spec §2's prefs-facing behaviour: switches write immediately, the
// saved-TV rows, the TV detail screen's save-on-leave, and the shortcuts
// grid's 8-item cap. Network-backed rows (Load Apps from TV, the wake-action
// picker) are exercised through injectable fakes here and against the real
// fake TV in manual verification -- WebOsClient itself is not mocked.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lgpower/core/prefs.dart';
import 'package:lgpower/core/right_pill.dart';
import 'package:lgpower/core/tv_store.dart';
import 'package:lgpower/net/webos_client.dart';
import 'package:lgpower/theme/theme_manager.dart';
import 'package:lgpower/ui/settings/service_menu_wifi_screen.dart';
import 'package:lgpower/ui/settings/service_remote_screen.dart';
import 'package:lgpower/ui/settings/settings_screen.dart';
import 'package:lgpower/ui/settings/tv_detail_screen.dart';
import 'package:lgpower/ui/widgets/app_switch.dart';
import 'package:lgpower/ui/widgets/buttons.dart';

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

void main() {
  installFakePathProvider();

  group('CONTROLS switches', () {
    testWidgets('tapping a row title or empty space flips the switch once', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final (prefs, client, controller) = await _harness();
      await tester.pumpWidget(_app(client, controller));
      await tester.pump();

      bool padValue() =>
          (tester.widget(find.byType(AppSwitch).at(1)) as AppSwitch).value;

      expect(padValue(), isFalse);
      await tester.tap(find.text('Touchpad instead of D-pad'));
      await tester.pump();
      expect(padValue(), isTrue);
      expect(prefs.padInsteadOfDpad, isTrue);

      await tester.tap(find.text('Replaces the arrows with a pointer pad'));
      await tester.pump();
      expect(padValue(), isFalse);

      await tester.tap(find.byType(AppSwitch).at(1));
      await tester.pump();
      expect(padValue(), isTrue);

      final row = find.ancestor(
        of: find.text('Channel buttons instead of brightness'),
        matching: find.byType(InkWell),
      );
      final rect = tester.getRect(row);
      await tester.tapAt(Offset(rect.left + rect.width * 0.62, rect.center.dy));
      await tester.pump();
      expect(RightPill.get(prefs), RightPill.channel);
    });

    testWidgets(
      'the channel-buttons switch writes the right_pill pref immediately',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final (prefs, client, controller) = await _harness();
        await tester.pumpWidget(_app(client, controller));
        await tester.pump();

        expect(RightPill.get(prefs), RightPill.brightness);
        await tester.tap(find.byType(AppSwitch).first);
        await tester.pump();

        expect(RightPill.get(prefs), RightPill.channel);
      },
    );

    testWidgets('the touchpad-instead-of-D-pad switch is off by default and writes its pref',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final (prefs, client, controller) = await _harness();
      await tester.pumpWidget(_app(client, controller));
      await tester.pump();

      expect(find.text('Touchpad instead of D-pad'), findsOneWidget);
      expect(prefs.padInsteadOfDpad, isFalse);
      await tester.tap(find.byType(AppSwitch).at(1));
      await tester.pump();

      expect(prefs.padInsteadOfDpad, isTrue);
    });

    testWidgets('the swipe-to-change-volume switch is on by default and writes its pref',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final (prefs, client, controller) = await _harness();
      await tester.pumpWidget(_app(client, controller));
      await tester.pump();

      expect(find.text('Swipe to change volume'), findsOneWidget);
      expect(find.text('Turn off to stop accidental volume jumps'), findsOneWidget);
      expect(prefs.volumeSwipe, isTrue);
      await tester.tap(find.text('Swipe to change volume'));
      await tester.pump();

      expect(prefs.volumeSwipe, isFalse);
      expect(
        (tester.widget(find.byType(AppSwitch).at(2)) as AppSwitch).value,
        isFalse,
      );
    });

    testWidgets(
        'the swipe-to-change-brightness row shows only with the brightness pill and keeps its pref',
        (tester) async {
      SharedPreferences.setMockInitialValues({'brightness_swipe': false});
      final (prefs, client, controller) = await _harness();
      await tester.pumpWidget(_app(client, controller));
      await tester.pump();

      expect(find.text('Swipe to change brightness'), findsOneWidget);
      expect(
        find.text('Turn off to stop accidental brightness jumps'),
        findsOneWidget,
      );
      expect(
        (tester.widget(find.byType(AppSwitch).at(3)) as AppSwitch).value,
        isFalse,
      );

      await tester.tap(find.text('Channel buttons instead of brightness'));
      await tester.pump();
      expect(find.text('Swipe to change brightness'), findsNothing);
      expect(prefs.brightnessSwipe, isFalse);

      await tester.tap(find.text('Channel buttons instead of brightness'));
      await tester.pump();
      expect(find.text('Swipe to change brightness'), findsOneWidget);
      await tester.tap(find.text('Swipe to change brightness'));
      await tester.pump();
      expect(prefs.brightnessSwipe, isTrue);
    });

    testWidgets('a pre-1.35 channel switch pref still reads as channel', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({'right_pill_channel': true});
      final prefs = await Prefs.load();
      expect(RightPill.get(prefs), RightPill.channel);
    });
  });

  testWidgets('Advanced leads to Experimental features, with the switch off', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final (prefs, client, controller) = await _harness();
    await tester.pumpWidget(_app(client, controller));
    await tester.pump();

    await tester.ensureVisible(find.text('Experimental features'));
    await tester.pump();
    await tester.tap(find.text('Experimental features'));
    await tester.pumpAndSettle();
    expect(find.text('Remote layouts'), findsOneWidget);
    expect(tester.widget<AppSwitch>(find.byType(AppSwitch).last).value, isFalse);
    expect(prefs.getBool('remote_layouts'), isNull);
  });

  group('Keep screen on', () {
    testWidgets('cancelling the warning sheet flips the switch back off', (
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
    });

    testWidgets('accepting the warning sheet writes the pref', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final (prefs, client, controller) = await _harness();
      await tester.pumpWidget(_app(client, controller));
      await tester.pump();

      await tester.ensureVisible(find.text('Keep screen on'));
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
  });

  group('Saved TVs', () {
    testWidgets('a flat-pref install shows one migrated TV marked In use', (
      tester,
    ) async {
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
    });

    testWidgets(
      'the detail screen saves edits when left and hides Use this TV for the active one',
      (tester) async {
        SharedPreferences.setMockInitialValues({'tv_ip': '192.168.1.50'});
        final (prefs, client, controller) = await _harness();
        await tester.pumpWidget(_app(client, controller));
        await tester.pump();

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

    testWidgets('a phone without a blaster only gets the Wi-Fi row', (tester) async {
      await openSettings(tester, hasIr: false);

      await tester.ensureVisible(find.text('Service Menu (Wi-Fi)'));
      expect(find.text('Service Menu (Wi-Fi)'), findsOneWidget);
      expect(find.text('Service Menu (IR)'), findsNothing);
    });
  });

  group('About', () {
    testWidgets('Show the tour queues the remote leg and leaves Settings', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final (prefs, client, controller) = await _harness();
      await tester.pumpWidget(
        AppTheme(
          controller: controller,
          child: MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => SettingsScreen(client: client),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Show the tour'));
      await tester.tap(find.text('Show the tour'));
      await tester.pumpAndSettle();

      expect(prefs.tourPending, isTrue);
      expect(find.byType(SettingsScreen), findsNothing);
    });
  });

  group('back button', () {
    Future<void> openSettings(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final (_, client, controller) = await _harness();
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
      'Android relies on its system back instead',
      (tester) async {
        await openSettings(tester);
        expect(find.text('Remote'), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  });

  group('Contact row', () {
    for (final limited in [false, true]) {
      testWidgets('shows in About${limited ? ' (limited mode)' : ''}', (tester) async {
        SharedPreferences.setMockInitialValues({});
        final (_, client, controller) = await _harness();
        await tester.pumpWidget(
          AppTheme(
            controller: controller,
            child: MaterialApp(
              home: SettingsScreen(client: client, limited: limited),
            ),
          ),
        );
        await tester.pump();
        final subtitle = find.text('Send feedback or report a problem');
        await tester.scrollUntilVisible(subtitle, 200, scrollable: find.byType(Scrollable).first);
        expect(subtitle, findsOneWidget);
        expect(find.text('Contact'), findsOneWidget);
      });
    }
  });
}
