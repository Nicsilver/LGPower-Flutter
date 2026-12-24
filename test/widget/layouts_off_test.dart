// With Settings > Experimental features > Remote layouts off the app is the one
// without layouts: nothing drawn, saved, asked of the TV or of the phone.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lgpower/core/layout_store.dart';
import 'package:lgpower/core/prefs.dart';
import 'package:lgpower/net/webos_client.dart';
import 'package:lgpower/ui/layouts/remote_layout_view.dart';
import 'package:lgpower/ui/main/main_screen.dart';
import 'package:lgpower/ui/main/widgets/dpad.dart';
import 'package:lgpower/ui/main/widgets/level_pill.dart';
import 'package:lgpower/ui/main/widgets/numpad_page.dart';
import 'package:lgpower/ui/settings/settings_screen.dart';
import 'package:lgpower/ui/widgets/back_gesture_exclusion.dart';

import 'layout_harness.dart';

const _names = ['Living room', 'Bedroom with a long name'];

// Route and sheet transitions; the svg icons never "settle"
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Finder _control(String label) =>
    find.byWidgetPredicate((w) => w is Semantics && w.properties.label == label);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder.first);
  await tester.pump();
  await tester.tap(finder.first);
  await _settle(tester);
}

Future<LayoutFakeClient> _remote(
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
  await _settle(tester);
  return client;
}

/// Every text and labelled control with its place, in paint order.
List<String> _drawn(WidgetTester tester) => [
  for (final e in find.byWidgetPredicate((w) => w is Text || w is Semantics && w.properties.label != null).evaluate())
    '${switch (e.widget) {
      final Text t => t.data,
      final Semantics s => s.properties.label,
      _ => null,
    }} ${tester.getRect(find.byElementPredicate((x) => x == e))}',
];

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

  group('on an iPhone', () {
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

    for (final (size, padding) in const [
      (Size(375, 667), EdgeInsets.only(top: 20)),
      (Size(390, 844), EdgeInsets.only(top: 47, bottom: 34)),
      (Size(430, 932), EdgeInsets.only(top: 59, bottom: 34)),
    ]) {
      for (final textScale in [1.0, 1.3]) {
        testWidgets(
          '${size.width.toInt()} x ${size.height.toInt()} at text size $textScale nothing overflows',
          (tester) async {
            // The saved choice must stay out of sight too
            final (prefs, tvs) = await savedTvs(
              _names,
              layouts: {_names.first: RemoteLayout.touch},
              feature: false,
            );
            // Overflows fail the test by themselves
            final client = await _remote(tester, prefs, size: size, padding: padding, textScale: textScale);
            void inside(Finder finder) {
              for (final e in finder.evaluate()) {
                final r = tester.getRect(find.byElementPredicate((x) => x == e));
                expect(r.left >= 0 && r.right <= size.width, isTrue, reason: '${e.widget} at $r');
              }
            }

            _expectNoLayouts();
            inside(find.byType(Text));
            for (final row in ['Media keys', 'Color Buttons']) {
              await _tap(tester, _control(row));
              inside(find.byType(Text));
              await tester.tapAt(Offset(4, size.height / 2));
              await _settle(tester);
            }
            await _tap(tester, find.text('123'));
            expect(find.byType(NumpadPage), findsOneWidget);
            inside(find.byType(Text));
            await unmount(tester);

            await pumpApp(
              tester,
              SettingsScreen(client: client, listApps: () async => (const <Never>[], null)),
              size: size,
              padding: padding,
              textScale: textScale,
            );
            await _settle(tester);
            _expectNoLayouts();
            inside(find.byType(Text));
            await _tap(tester, find.text('Experimental features'));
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
    }
  });

  testWidgets('using the app writes no layout setting and asks for nothing extra', (tester) async {
    final (prefs, _) = await savedTvs(_names);
    final sp = await SharedPreferences.getInstance();
    await sp.remove('remote_layouts');
    final client = await _remote(tester, prefs);
    await _tap(tester, _control('Media keys'));
    await _tap(tester, _control('Media keys'));
    await _tap(tester, find.text(_names.first));
    _expectNoLayouts();
    await _tap(tester, find.text(_names.last));
    await _tap(tester, _control('App Settings'));
    _expectNoLayouts();
    Navigator.of(tester.element(find.byType(SettingsScreen))).pop();
    await _settle(tester);
    await _tap(tester, _control('OK'));
    _expectNoLayouts();
    expect(client.pressedKeys, ['ENTER']);
    expect(client.appListeners, isEmpty);
    expect(client.appListAsks, 0);
    expect(gestureCalls, isEmpty);
    expect(_layoutKeys(sp), isEmpty);
    await unmount(tester);
  });

  for (final layout in RemoteLayout.values.skip(1)) {
    testWidgets('on, ${layout.label} for both TVs, off again: the remote is as before', (tester) async {
      final (prefs, tvs) = await savedTvs(_names);
      var client = await _remote(tester, prefs);
      final before = _drawn(tester);
      final watches = client.mediaListeners.length - client.mediaStops;

      Future<void> fromSettings(void Function() change) async {
        await _tap(tester, _control('App Settings'));
        change();
        Navigator.of(tester.element(find.byType(SettingsScreen))).pop();
        await _settle(tester);
        client.emit(const PresenceReported('Active', null));
        await _settle(tester);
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
      client = await _remote(tester, prefs);
      expect(_drawn(tester), before);
      expect(find.byType(Dpad), findsOneWidget);
      expect(client.appListeners, isEmpty);
      expect(gestureCalls, isEmpty);
      await unmount(tester);
    });
  }
}
