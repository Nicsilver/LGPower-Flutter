import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus_platform_interface/messages.g.dart';

import 'package:lgpower/core/layout_store.dart';
import 'package:lgpower/core/prefs.dart';
import 'package:lgpower/core/tv_store.dart';
import 'package:lgpower/net/webos_client.dart';
import 'package:lgpower/theme/theme_manager.dart';

import 'main_screen_test.dart' show FakeWebOsClient;

/// The main screen's fake, plus what a layout's controls reach that would
/// otherwise open a socket.
class LayoutFakeClient extends FakeWebOsClient {
  LayoutFakeClient(super.prefs);

  int powerOffs = 0;
  final launched = <String>[];

  /// One per app watch started, stopped ones included.
  final appListeners = <void Function(Map<String, dynamic>?)>[];
  int appStops = 0;
  int get activeAppWatches => appListeners.length - appStops;

  /// What the TV's own app list answers.
  List<TvApp> apps = const [];
  int appListAsks = 0;

  void front(String appId) => appListeners.last({'appId': appId});

  @override
  void Function() watchForegroundApp(void Function(Map<String, dynamic>?) listener) {
    appListeners.add(listener);
    return () => appStops++;
  }

  @override
  Future<(List<TvApp>, String?)> listApps() async {
    appListAsks++;
    return (apps, null);
  }

  @override
  Future<Result> launchApp(String appId) async {
    launched.add(appId);
    return const Success();
  }

  @override
  Future<Result> turnOff() async {
    powerOffs++;
    return const Success();
  }
}

void mockPlatform() {
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/package_info'), (
    call,
  ) async {
    return <String, dynamic>{
      'appName': 'lgpower',
      'packageName': 'com.nic.lgpower.flutter',
      'version': '1.0.0',
      'buildNumber': '1',
      'buildSignature': '',
    };
  });
  messenger.setMockDecodedMessageHandler<Object?>(
    const BasicMessageChannel<Object?>(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      WakelockPlusApi.pigeonChannelCodec,
    ),
    (message) async => <Object?>[null],
  );
}

/// One saved TV per name, the first active; [layouts] by name turns the feature
/// on.
Future<(Prefs, List<Tv>)> savedTvs(
  List<String> names, {
  Map<String, RemoteLayout> layouts = const {},
  bool? feature,
}) async {
  LayoutStore.fullForNow = null;
  SharedPreferences.setMockInitialValues({});
  final prefs = await Prefs.load();
  final tvs = <Tv>[];
  for (final name in names) {
    await prefs.setTvIp('fake-$name');
    await prefs.setClientKey('k');
    tvs.add(TvStore.addFromLive(prefs, name));
  }
  TvStore.switchTo(prefs, tvs.first.id);
  await prefs.setLastSeenVersion(1 << 30);
  LayoutStore.setFeatureOn(prefs, feature ?? layouts.isNotEmpty);
  for (final tv in tvs) {
    final layout = layouts[tv.name];
    if (layout != null) LayoutStore.choose(prefs, tv.id, layout);
  }
  return (prefs, tvs);
}

Future<void> pumpApp(
  WidgetTester tester,
  Widget home, {
  Size size = const Size(412, 915),
  EdgeInsets padding = EdgeInsets.zero,
  double textScale = 1,
}) async {
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.view.padding = FakeViewPadding(top: padding.top, bottom: padding.bottom);
  tester.view.viewPadding = FakeViewPadding(top: padding.top, bottom: padding.bottom);
  addTearDown(tester.view.reset);
  // Theme loading and the SVG icons need the real event loop
  await tester.runAsync(() async {
    final theme = AppThemeController(await ThemeManager.loadTheme('dark'));
    await tester.pumpWidget(AppTheme(controller: theme, child: MaterialApp(home: home)));
  });
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

/// Takes the screen down so the timers it left are cancelled.
Future<void> unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 2));
}
