// Pumps MainScreen against a fake WebOsClient (no real sockets -- pressKey/
// setVolume/setBrightness/watchPower/awaitPresence are all overridden) so
// these run fast and hermetically, unlike protocol_test.dart which drives
// the real fake TV rig.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus_platform_interface/messages.g.dart';

import 'package:lgpower/core/prefs.dart';
import 'package:lgpower/core/tv_store.dart';
import 'package:lgpower/net/picture_modes.dart';
import 'package:lgpower/net/power_watch.dart' show noSettingsMessage;
import 'package:lgpower/net/tv_discovery.dart';
import 'package:lgpower/net/tv_ip_heal.dart';
import 'package:lgpower/net/webos_client.dart';
import 'package:lgpower/theme/theme_manager.dart';
import 'package:lgpower/ui/main/main_screen.dart';
import 'package:lgpower/ui/main/remote_controller.dart';
import 'package:lgpower/ui/main/widgets/circle_button.dart';
import 'package:lgpower/ui/main/widgets/dpad.dart';
import 'package:lgpower/ui/main/widgets/level_pill.dart';
import 'package:lgpower/ui/main/widgets/numpad_page.dart';
import 'package:lgpower/ui/main/widgets/press_scale.dart';
import 'package:lgpower/ui/main/widgets/ripple.dart';
import 'package:lgpower/ui/main/widgets/touchpad_overlay.dart';
import 'package:lgpower/ui/settings/settings_screen.dart';

const _packageInfoChannel = MethodChannel(
  'dev.fluttercommunity.plus/package_info',
);

// MainScreen calls WakelockPlus on every bootstrap/resume regardless of the
// keep_screen_on pref's value (off just means "disable", still a real
// platform call) -- without a mock reply the pigeon channel has no host-side
// handler in a widget test and every call throws.
const _wakelockToggleChannel = BasicMessageChannel<Object?>(
  'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
  WakelockPlusApi.pigeonChannelCodec,
);

/// Overrides every method that would otherwise touch a real socket. Presence
/// is driven manually via [emit] so status-dot tests are deterministic.
class FakeWebOsClient extends WebOsClient {
  FakeWebOsClient(super.prefs);

  Presence _presence = const PresenceUnknown();
  void Function(Presence)? _listener;
  final List<String> pressedKeys = [];

  void emit(Presence p) {
    _presence = p;
    _listener?.call(p);
  }

  int watchStarts = 0;
  int watchStops = 0;
  int resets = 0;
  int get activeWatchers => watchStarts - watchStops;

  @override
  void Function() watchPower(void Function(Presence) listener) {
    _listener = listener;
    watchStarts++;
    return () {
      watchStops++;
      _listener = null;
    };
  }

  /// One per watch started, stopped ones included.
  final mediaListeners = <void Function(Map<String, dynamic>?)>[];
  int mediaStops = 0;
  Result keyResult = const Success();

  void media(String playState) => mediaListeners.last({
    'foregroundAppInfo': [
      {'appId': 'youtube', 'playState': playState},
    ],
  });

  @override
  void Function() watchForegroundMedia(void Function(Map<String, dynamic>?) listener) {
    mediaListeners.add(listener);
    return () => mediaStops++;
  }

  /// One per level watch started, stopped ones included.
  final volumeListeners = <void Function(VolumeState)>[];
  final brightnessListeners = <void Function(int)>[];
  int volumeStops = 0;
  int brightnessStops = 0;

  @override
  void Function() watchVolume(void Function(VolumeState) listener) {
    volumeListeners.add(listener);
    return () => volumeStops++;
  }

  @override
  void Function() watchBrightness(void Function(int) listener) {
    brightnessListeners.add(listener);
    return () => brightnessStops++;
  }

  @override
  void resetConnection() => resets++;

  @override
  Future<Presence> awaitPresence(int timeoutMs) async => _presence;

  @override
  void warmPointer() {}

  @override
  Future<Result> pressKey(String keyCode, {Object? hold}) async {
    pressedKeys.add(keyCode);
    return keyResult;
  }

  final List<int> setVolumeCalls = [];

  @override
  Future<Result> setVolume(int level) async {
    setVolumeCalls.add(level);
    return const Success();
  }

  final List<int> setBrightnessCalls = [];
  Result brightnessReply = const Success();

  @override
  Future<Result> setBrightness(int level) async {
    setBrightnessCalls.add(level);
    return brightnessReply;
  }

  @override
  Future<VolumeState?> getVolume() async => null;

  @override
  Future<int?> getBrightness() async => null;

  final picturePickers = <Completer<(String?, List<PictureMode>)>>[];

  @override
  Future<(String?, List<PictureMode>)> getPicturePickerState() {
    picturePickers.add(Completer());
    return picturePickers.last.future;
  }

  Result screenOffReply = const Success();
  int screenOffCalls = 0;

  @override
  Future<Result> turnOffScreen() async {
    screenOffCalls++;
    return screenOffReply;
  }

  // Refreshed on every connect for the after-wake picker's cache; a real
  // call would open a socket to the fake address.
  @override
  Future<(List<InputSource>, String?)> getInputs() async => inputs;
  (List<InputSource>, String?) inputs = (const [], null);

  /// What the Input picker sent.
  final inputCalls = <String>[];

  @override
  Future<Result> launchApp(String id) async {
    inputCalls.add('launch $id');
    return const Success();
  }

  @override
  Future<Result> switchInput(String id) async {
    inputCalls.add('input $id');
    return const Success();
  }
}

Future<Prefs> _freshPrefs() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await Prefs.load();
  await prefs.setTvIp(
    'fake-tv',
  ); // non-empty -- keeps startWatching() off the autoDiscover path
  await prefs.setLastSeenVersion(1 << 30); // suppress the what's-new dialog
  return prefs;
}

Future<void> _pumpMainScreen(
  WidgetTester tester, {
  required Prefs prefs,
  required FakeWebOsClient client,
  TvIpHeal? heal,
}) async {
  // The default test surface (800x600, landscape-ish) is shorter than the
  // remote's full column, so the bottom row sits outside the viewport and
  // tap() can't hit it. A phone-shaped canvas matches what this screen is
  // actually designed for and lines dims.dart up with the compact variant.
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  // Loading the theme (path_provider's custom-theme probe) alongside the
  // screen's many flutter_svg icons needs the real event loop -- under the
  // fake-async test zone alone this combination hangs pumpWidget forever;
  // runAsync briefly steps outside that zone so both settle normally.
  await tester.runAsync(() async {
    final themeController = AppThemeController(
      await ThemeManager.loadTheme('dark'),
    );
    await tester.pumpWidget(
      // Above the navigator, as in the app, so pushed screens find it too
      AppTheme(
        controller: themeController,
        child: MaterialApp(
          home: MainScreen(client: client, prefs: prefs, heal: heal),
        ),
      ),
    );
  });
  await tester
      .pump(); // let the bootstrap microtask (client/prefs already supplied) settle
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // main_screen.dart's what's-new hook calls PackageInfo.fromPlatform(); mock
  // its channel so that resolves instead of throwing MissingPluginException.
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_packageInfoChannel, (call) async {
        if (call.method == 'getAll') {
          return <String, dynamic>{
            'appName': 'lgpower',
            'packageName': 'com.nic.lgpower.flutter',
            'version': '1.0.0',
            'buildNumber': '1',
            'buildSignature': '',
          };
        }
        return null;
      });

  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockDecodedMessageHandler<Object?>(
        _wakelockToggleChannel,
        (message) async => <Object?>[null],
      );

  testWidgets('remote labels are present', (tester) async {
    final prefs = await _freshPrefs();
    final client = FakeWebOsClient(prefs);
    await _pumpMainScreen(tester, prefs: prefs, client: client);

    // A pre-saved-TVs install (flat tv_ip only) migrates into one TV named
    // "TV", which is what the title now shows.
    for (final label in [
      'TV',
      'Power',
      'Touchpad',
      'Keyboard',
      'Play/Pause',
      'Home',
      'Mute',
      'Input',
      'OK',
      'Back',
      'Media',
      'Menu',
      'Screen Off',
      'Picture',
      '123',
      'Colors',
      'Sound',
    ]) {
      expect(
        find.text(label),
        findsOneWidget,
        reason: 'missing label "$label"',
      );
    }
  });

  group('volume pill maths', () {
    testWidgets('tap top half steps +1', (tester) async {
      final prefs = await _freshPrefs();
      await prefs.setLastVolume(20);
      await prefs.setLastMuted(false);
      final client = FakeWebOsClient(prefs);
      await _pumpMainScreen(tester, prefs: prefs, client: client);

      expect(find.text('20'), findsOneWidget);

      final pillListener = find.descendant(
        of: find.byType(LevelPill).first,
        matching: find.byType(Listener),
      );
      final rect = tester.getRect(pillListener);
      final topHalfPoint = Offset(rect.center.dx, rect.top + rect.height * 0.1);

      await tester.tapAt(topHalfPoint);
      await tester.pump();

      expect(find.text('21'), findsOneWidget);
      expect(client.pressedKeys, contains('VOLUMEUP'));
    });

    testWidgets('drag to the very top sets level 100', (tester) async {
      final prefs = await _freshPrefs();
      await prefs.setLastVolume(20);
      await prefs.setLastMuted(false);
      final client = FakeWebOsClient(prefs);
      await _pumpMainScreen(tester, prefs: prefs, client: client);

      final pillListener = find.descendant(
        of: find.byType(LevelPill).first,
        matching: find.byType(Listener),
      );
      final rect = tester.getRect(pillListener);

      final gesture = await tester.startGesture(rect.center);
      await gesture.moveTo(Offset(rect.center.dx, rect.top));
      await gesture.up();
      await tester.pump();

      expect(find.text('100'), findsOneWidget);
    });
  });

  group('volume swipe setting', () {
    Future<(FakeWebOsClient, Rect)> pumpWithSwipe(
      WidgetTester tester, {
      required bool swipe,
    }) async {
      final prefs = await _freshPrefs();
      await prefs.setLastVolume(20);
      await prefs.setLastMuted(false);
      await prefs.setVolumeSwipe(swipe);
      final client = FakeWebOsClient(prefs);
      await _pumpMainScreen(tester, prefs: prefs, client: client);
      final rect = tester.getRect(
        find.descendant(
          of: find.byType(LevelPill).first,
          matching: find.byType(Listener),
        ),
      );
      return (client, rect);
    }

    testWidgets('off: a vertical drag changes nothing and sends nothing', (
      tester,
    ) async {
      final (client, rect) = await pumpWithSwipe(tester, swipe: false);

      final gesture = await tester.startGesture(rect.center);
      await gesture.moveTo(Offset(rect.center.dx, rect.top));
      await gesture.up();
      // Past the 50ms send tick, in case a drag loop was started.
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('20'), findsOneWidget);
      expect(client.setVolumeCalls, isEmpty);
      expect(client.pressedKeys, isEmpty);
    });

    testWidgets('off: a short swipe starting in the top half is not a tap', (
      tester,
    ) async {
      final (client, rect) = await pumpWithSwipe(tester, swipe: false);

      final gesture = await tester.startGesture(
        Offset(rect.center.dx, rect.top + rect.height * 0.3),
      );
      await gesture.moveTo(Offset(rect.center.dx, rect.top + rect.height * 0.1));
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('20'), findsOneWidget);
      expect(client.pressedKeys, isEmpty);
    });

    testWidgets('off: plain taps on both halves still step the volume', (
      tester,
    ) async {
      final (client, rect) = await pumpWithSwipe(tester, swipe: false);

      await tester.tapAt(Offset(rect.center.dx, rect.top + rect.height * 0.1));
      await tester.pump();
      expect(find.text('21'), findsOneWidget);
      await tester.tapAt(Offset(rect.center.dx, rect.bottom - rect.height * 0.1));
      await tester.pump();

      expect(find.text('20'), findsOneWidget);
      expect(client.pressedKeys, ['VOLUMEUP', 'VOLUMEDOWN']);
    });

    testWidgets('on: the same drag sets the level and sends it', (tester) async {
      final (client, rect) = await pumpWithSwipe(tester, swipe: true);

      final gesture = await tester.startGesture(rect.center);
      await gesture.moveTo(Offset(rect.center.dx, rect.top));
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('100'), findsOneWidget);
      expect(client.setVolumeCalls, contains(100));
    });
  });

  group('brightness swipe setting', () {
    Future<(FakeWebOsClient, Rect)> pumpWithSwipe(
      WidgetTester tester, {
      required bool swipe,
    }) async {
      final prefs = await _freshPrefs();
      await prefs.setBrightnessSwipe(swipe);
      final client = FakeWebOsClient(prefs);
      await _pumpMainScreen(tester, prefs: prefs, client: client);
      final rect = tester.getRect(
        find.descendant(
          of: find.byType(LevelPill).last,
          matching: find.byType(Listener),
        ),
      );
      return (client, rect);
    }

    testWidgets('off: a drag sends nothing and a short swipe is not a tap', (
      tester,
    ) async {
      final (client, rect) = await pumpWithSwipe(tester, swipe: false);

      var gesture = await tester.startGesture(rect.center);
      await gesture.moveTo(Offset(rect.center.dx, rect.top));
      await gesture.up();
      gesture = await tester.startGesture(
        Offset(rect.center.dx, rect.top + rect.height * 0.3),
      );
      await gesture.moveTo(Offset(rect.center.dx, rect.top + rect.height * 0.1));
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 200));

      expect(client.setBrightnessCalls, isEmpty);
    });

    testWidgets('on: the same drag sends the level', (tester) async {
      final (client, rect) = await pumpWithSwipe(tester, swipe: true);

      final gesture = await tester.startGesture(rect.center);
      await gesture.moveTo(Offset(rect.center.dx, rect.top));
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 200));

      expect(client.setBrightnessCalls, contains(100));
    });

    testWidgets('a drag the system takes away sends no level of its own', (tester) async {
      final (client, rect) = await pumpWithSwipe(tester, swipe: true);

      final gesture = await tester.startGesture(rect.center);
      await gesture.moveTo(Offset(rect.center.dx, rect.top));
      await gesture.cancel();
      await tester.pump(const Duration(seconds: 1));

      expect(client.setBrightnessCalls, isEmpty);
    });

    testWidgets('off: plain taps on the halves still step the brightness', (
      tester,
    ) async {
      final (client, rect) = await pumpWithSwipe(tester, swipe: false);

      await tester.tapAt(Offset(rect.center.dx, rect.top + rect.height * 0.1));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tapAt(Offset(rect.center.dx, rect.bottom - rect.height * 0.1));
      await tester.pump(const Duration(milliseconds: 200));

      expect(client.setBrightnessCalls.length, 2);
    });
  });

  testWidgets('numpad echoes digits into the readout', (tester) async {
    final prefs = await _freshPrefs();
    final client = FakeWebOsClient(prefs);
    await _pumpMainScreen(tester, prefs: prefs, client: client);

    await tester.tap(find.text('123'));
    await tester.pump();
    expect(find.byType(NumpadPage), findsOneWidget);

    await tester.tap(find.text('1'));
    await tester.pump();
    await tester.tap(find.text('2'));
    await tester.pump();

    // Only the readout ever shows a 2-character run; the dialer keys
    // themselves are single digits, so this is unambiguous.
    expect(find.text('12'), findsOneWidget);
    expect(client.pressedKeys, containsAllInOrder(['1', '2']));
  });

  group('d-pad button', () {
    testWidgets('replaces Touchpad only while the touchpad stands in for the d-pad', (
      tester,
    ) async {
      final prefs = await _freshPrefs();
      final client = FakeWebOsClient(prefs);
      await _pumpMainScreen(tester, prefs: prefs, client: client);
      expect(find.text('Touchpad'), findsOneWidget);
      expect(find.text('D-pad'), findsNothing);
    });

    testWidgets('swaps the ring in; its keys send and do not swap back', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final prefs = await _freshPrefs();
      await prefs.setPadInsteadOfDpad(true);
      final client = FakeWebOsClient(prefs);
      await _pumpMainScreen(tester, prefs: prefs, client: client);
      expect(find.byType(Dpad), findsNothing);
      expect(find.byType(TouchpadPad), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('D-pad').first);
      await tester.pump();
      expect(find.byType(Dpad), findsOneWidget);
      expect(find.byType(TouchpadPad), findsNothing);

      // The sector highlight is the arrows' press indicator; a ripple would double it
      for (final label in ['Up', 'Down', 'Left', 'Right']) {
        expect(
          find.ancestor(of: find.bySemanticsLabel(label), matching: find.byType(PointerRipple)),
          findsNothing,
          reason: label,
        );
      }
      expect(
        find.ancestor(of: find.text('OK'), matching: find.byType(PointerRipple)),
        findsOneWidget,
      );

      await tester.tap(find.bySemanticsLabel('Up'));
      await tester.pump();
      await tester.tap(find.text('OK'));
      await tester.pump();
      expect(client.pressedKeys, containsAllInOrder(['UP', 'ENTER']));
      expect(find.byType(Dpad), findsOneWidget);
      handle.dispose();
    });

    testWidgets('an outside tap, another button or the D-pad button swaps back', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final prefs = await _freshPrefs();
      await prefs.setPadInsteadOfDpad(true);
      final client = FakeWebOsClient(prefs);
      await _pumpMainScreen(tester, prefs: prefs, client: client);

      Future<void> swapIn() async {
        await tester.tap(find.bySemanticsLabel('D-pad').first);
        await tester.pump();
        expect(find.byType(Dpad), findsOneWidget);
      }

      await swapIn();
      await tester.tapAt(const Offset(2, 300));
      await tester.pump();
      expect(find.byType(TouchpadPad), findsOneWidget);
      expect(find.byType(Dpad), findsNothing);

      await swapIn();
      await tester.tap(find.bySemanticsLabel('D-pad').first);
      await tester.pump();
      expect(find.byType(TouchpadPad), findsOneWidget);
      expect(find.byType(Dpad), findsNothing);

      await swapIn();
      await tester.tap(find.bySemanticsLabel('Volume Up'));
      await tester.pump();
      expect(find.byType(TouchpadPad), findsOneWidget);
      handle.dispose();
    });
  });

  group('play/pause', () {
    Future<FakeWebOsClient> pumped(WidgetTester tester) async {
      final prefs = await _freshPrefs();
      final client = FakeWebOsClient(prefs);
      await _pumpMainScreen(tester, prefs: prefs, client: client);
      return client;
    }

    Future<void> press(WidgetTester tester, String label) async {
      await tester.tap(find.bySemanticsLabel(label).first);
      await tester.pump();
    }

    testWidgets('sends the opposite of what the TV reports, else takes turns', (tester) async {
      final handle = tester.ensureSemantics();
      final client = await pumped(tester);
      await press(tester, 'Play/Pause');
      await press(tester, 'Play/Pause');
      client.media('playing');
      await press(tester, 'Play/Pause');
      client.media('paused');
      await press(tester, 'Play/Pause');
      expect(client.pressedKeys, ['PAUSE', 'PLAY', 'PAUSE', 'PLAY']);
      handle.dispose();
    });

    testWidgets('a press that failed leaves the state as it was', (tester) async {
      final handle = tester.ensureSemantics();
      final client = await pumped(tester);
      client.media('paused');
      client.keyResult = const CmdError('Timeout');
      await press(tester, 'Play/Pause');
      client.keyResult = const Success();
      await press(tester, 'Play/Pause');
      expect(client.pressedKeys, ['PLAY', 'PLAY']);
      await tester.pump(const Duration(seconds: 5));
      handle.dispose();
    });

    testWidgets('the media row\'s Play counts as the last key sent', (tester) async {
      final handle = tester.ensureSemantics();
      final client = await pumped(tester);
      client.media('paused');
      await press(tester, 'Media keys');
      await press(tester, 'Play');
      await tester.tapAt(const Offset(5, 300));
      await tester.pump();
      await press(tester, 'Play/Pause');
      expect(client.pressedKeys, ['PLAY', 'PAUSE']);
      handle.dispose();
    });

    testWidgets('the Media button lights up only while its row is open', (tester) async {
      final handle = tester.ensureSemantics();
      await pumped(tester);
      final theme = AppTheme.of(tester.element(find.byType(MainScreen)));
      Color fill() => tester
          .widget<CircleButton>(find.widgetWithText(CircleButton, 'Media'))
          .color;
      expect(fill(), theme.circleBtnBg);
      await press(tester, 'Media keys');
      expect(fill(), theme.primaryText);
      await tester.tapAt(const Offset(5, 300));
      await tester.pump();
      expect(fill(), theme.circleBtnBg);
      handle.dispose();
    });

    testWidgets('a stopped watch is not listened to', (tester) async {
      final handle = tester.ensureSemantics();
      final client = await pumped(tester);
      final old = client.mediaListeners.single;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(client.mediaStops, 1);
      expect(client.mediaListeners.length, 2);
      old({
        'foregroundAppInfo': [
          {'appId': 'youtube', 'playState': 'paused'},
        ],
      });
      await press(tester, 'Play/Pause');
      expect(client.pressedKeys, ['PAUSE']);
      handle.dispose();
    });
  });

  test('a disposed controller starts no watch', () async {
    final prefs = await _freshPrefs();
    final client = FakeWebOsClient(prefs);
    final controller = RemoteController(client: client, prefs: prefs);
    controller.dispose();
    controller.startWatching();
    expect(client.mediaListeners, isEmpty);
  });

  testWidgets('colour row opens on tap and closes on an outside tap', (
    tester,
  ) async {
    // Disposed explicitly at the end of the test body, not via addTearDown --
    // the global tearDown queue runs after this binding's own end-of-test
    // "handle still active" check, so addTearDown(handle.dispose) is too late.
    final handle = tester.ensureSemantics();
    final prefs = await _freshPrefs();
    final client = FakeWebOsClient(prefs);
    await _pumpMainScreen(tester, prefs: prefs, client: client);

    // The Colors button's caption ("Colors") is a sibling below the circle,
    // not inside its tap target (matches the Android source: the label
    // TextView is never part of the ImageButton) -- find the button itself
    // by its semantic label instead of by the caption text.
    expect(find.text('Red'), findsNothing);
    await tester.tap(find.bySemanticsLabel('Color Buttons'));
    await tester.pump();
    expect(find.text('Red'), findsOneWidget);
    expect(find.text('Colors'), findsNothing);

    // Tap something well outside the bottom row -- the Power caption, which
    // is not itself a tap target -- to dismiss.
    await tester.tap(find.text('Power'));
    await tester.pump();
    expect(find.text('Red'), findsNothing);
    expect(find.text('Colors'), findsOneWidget);
    handle.dispose();
  });

  group('lifecycle', () {
    testWidgets('inactive then resumed keeps the connection and the one watcher', (
      tester,
    ) async {
      final prefs = await _freshPrefs();
      final client = FakeWebOsClient(prefs);
      await _pumpMainScreen(tester, prefs: prefs, client: client);
      final resets = client.resets;
      expect(client.activeWatchers, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();

      expect(client.resets, resets);
      expect(client.activeWatchers, 1);
    });

    testWidgets('paused then resumed rebuilds the connection with one watcher', (
      tester,
    ) async {
      final prefs = await _freshPrefs();
      final client = FakeWebOsClient(prefs);
      await _pumpMainScreen(tester, prefs: prefs, client: client);
      final resets = client.resets;

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(client.activeWatchers, 0);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();

      expect(client.resets, resets + 1);
      expect(client.activeWatchers, 1);
    });

    void lock(WidgetTester tester) {
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
    }

    void unlock(WidgetTester tester) {
      for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
    }

    Future<(Prefs, FakeWebOsClient)> openSettings(WidgetTester tester) async {
      final prefs = await _freshPrefs();
      TvStore.fillUdn(prefs, TvStore.list(prefs).single.id, 'fake-tv', 'udn-a');
      final client = FakeWebOsClient(prefs)..unreachableNeverOpened = true;
      await _pumpMainScreen(
        tester,
        prefs: prefs,
        client: client,
        heal: TvIpHeal(
          prefs,
          discover: () async => const [FoundTv('moved-tv', 'udn-a')],
          fingerprint: (_) async => null,
        ),
      );
      // The test font is taller than the real one and overflows the shortcut
      // tiles in Settings at 360 wide
      tester.view.physicalSize = const Size(1290, 2400);
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('App Settings'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(SettingsScreen), findsOneWidget);
      return (prefs, client);
    }

    testWidgets('unlocking with Settings on top starts no address search until it is left', (
      tester,
    ) async {
      final (prefs, client) = await openSettings(tester);
      lock(tester);
      unlock(tester);
      await tester.pump();
      client.emit(const PresenceUnreachable());
      await tester.pump();
      expect(prefs.tvIp, 'fake-tv');

      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pump();
      client.emit(const PresenceUnreachable());
      await tester.pump();
      expect(prefs.tvIp, 'moved-tv');
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('a screen that closes while the phone is locked leaves the remote stopped until unlock', (
      tester,
    ) async {
      final (prefs, client) = await openSettings(tester);
      lock(tester);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.idle();
      expect(client.activeWatchers, 0);

      unlock(tester);
      await tester.pump();
      expect(client.activeWatchers, 1);
      client.emit(const PresenceUnreachable());
      await tester.pump();
      expect(prefs.tvIp, 'moved-tv');
      await tester.pump(const Duration(seconds: 1));
    });

    test('starting the watch again stops the previous watcher first', () async {
      final prefs = await _freshPrefs();
      final client = FakeWebOsClient(prefs);
      final controller = RemoteController(client: client, prefs: prefs);

      await controller.onResume();
      await controller.onResume();
      controller.startWatching();
      expect(client.activeWatchers, 1);

      controller.onPause();
      expect(client.activeWatchers, 0);
      controller.dispose();
    });
  });

  testWidgets('a held d-pad arrow repeats until it is let go', (tester) async {
    final prefs = await _freshPrefs();
    final client = FakeWebOsClient(prefs);
    await _pumpMainScreen(tester, prefs: prefs, client: client);

    final finger = await tester.startGesture(tester.getCenter(find.bySemanticsLabel('Up')));
    await tester.pump(const Duration(milliseconds: 390));
    expect(client.pressedKeys, ['UP']);
    await tester.pump(const Duration(milliseconds: 260));
    expect(client.pressedKeys, ['UP', 'UP', 'UP']);
    await finger.up();
    await tester.pump(const Duration(seconds: 1));
    expect(client.pressedKeys, hasLength(3));
  });

  testWidgets('a second press before the first ripple is gone leaves none behind', (tester) async {
    final prefs = await _freshPrefs();
    final client = FakeWebOsClient(prefs);
    await _pumpMainScreen(tester, prefs: prefs, client: client);

    final home = tester.getCenter(find.bySemanticsLabel('Home').first);
    await tester.tapAt(home);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    final finger = await tester.startGesture(home);
    // Frame by frame, so the first ripple is removed while this finger is down
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await finger.up();
    await tester.pumpAndSettle();

    final ink = find.descendant(of: find.bySemanticsLabel('Home').first, matching: find.byType(Material));
    expect(ink, paintsExactlyCountTimes(#drawCircle, 0));
  });

  testWidgets('status dot colour follows Presence', (tester) async {
    final prefs = await _freshPrefs();
    final client = FakeWebOsClient(prefs);
    await _pumpMainScreen(tester, prefs: prefs, client: client);

    Color dotColor() {
      final decorated = tester
          .widgetList<Container>(find.byType(Container))
          .firstWhere(
            (c) =>
                c.constraints ==
                const BoxConstraints.tightFor(width: 6, height: 6),
          );
      return (decorated.decoration! as BoxDecoration).color!;
    }

    // CHECKING is the initial state before any presence has been reported.
    expect(dotColor(), const Color(0xFF888888));

    client.emit(const PresenceReported('Active', null));
    await tester.pump();
    expect(dotColor(), const Color(0xFF4CAF50));

    client.emit(const PresenceUnreachable());
    await tester.pump();
    expect(dotColor(), const Color(0xFFF44336));

    client.emit(const PresenceNeedsPairing());
    await tester.pump();
    expect(dotColor(), const Color(0xFFFF9800));
  });
  group('input picker', () {
    Finder tvRows() => find.descendant(of: find.byType(BottomSheet), matching: find.text('TV'));

    Future<FakeWebOsClient> open(WidgetTester tester, (List<InputSource>, String?) inputs) async {
      final prefs = await _freshPrefs();
      final client = FakeWebOsClient(prefs)..inputs = inputs;
      await _pumpMainScreen(tester, prefs: prefs, client: client);
      await tester.tap(find.bySemanticsLabel('Input Source'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      return client;
    }

    testWidgets('TV opens live TV, an input named TV is still that input', (tester) async {
      const inputs = [InputSource('HDMI_1', 'TV'), InputSource('HDMI_2', 'PlayStation 5')];
      final client = await open(tester, (inputs, null));
      await tester.tap(tvRows().first);
      await tester.pump(const Duration(seconds: 1));
      expect(client.inputCalls, ['launch com.webos.app.livetv']);
      // The sheet is gone only after its closing animation
      await tester.pump(const Duration(seconds: 1));

      await tester.tap(find.bySemanticsLabel('Input Source'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(tvRows().last);
      await tester.pump(const Duration(seconds: 1));
      expect(client.inputCalls.last, 'input HDMI_1');
    });

    testWidgets('a list that fails to load shows its message and no menu', (tester) async {
      await open(tester, (const [], 'Not connected'));
      expect(find.text('Not connected'), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      await tester.pump(const Duration(seconds: 5));
    });
  });

  test('a brightness drag the TV refuses says so once, other failures never', () async {
    final prefs = await _freshPrefs();
    final client = FakeWebOsClient(prefs);
    final controller = RemoteController(client: client, prefs: prefs);
    addTearDown(controller.dispose);
    final toasts = <String>[];
    controller.toasts.listen((m) => toasts.add(m.text));
    Future<void> drag() async {
      for (final level in [40, 50, 60]) {
        controller.brightnessDragMove(level);
        await Future<void>.delayed(const Duration(milliseconds: 70));
      }
      controller.brightnessDragEnd(70);
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    client.brightnessReply = const CmdError('401 insufficient permissions');
    await drag();
    expect(toasts, isEmpty);
    client.brightnessReply = const CmdError(noSettingsMessage);
    await drag();
    expect(client.setBrightnessCalls.length, greaterThan(4));
    expect(toasts, [noSettingsMessage]);
    await drag();
    expect(toasts, hasLength(2));
    controller.brightnessTapUp();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(toasts, hasLength(3));
  });

  testWidgets('a failed Screen Off puts the button out and it takes another tap', (tester) async {
    final prefs = await _freshPrefs();
    final client = FakeWebOsClient(prefs);
    await _pumpMainScreen(tester, prefs: prefs, client: client);

    final button = find.byWidgetPredicate(
      (w) => w is PressScale && w.semanticLabel == 'Screen Off',
    );
    Color? fill() => (tester
            .widget<Container>(find.descendant(of: button, matching: find.byType(Container)).first)
            .decoration! as BoxDecoration)
        .color;
    Future<void> tap() async {
      await tester.tap(button);
      await tester.pump(const Duration(milliseconds: 400));
    }

    final idle = fill();
    for (final failure in const [CmdError("This TV can't turn off only its screen"), NeedsPairing()]) {
      client.screenOffReply = failure;
      await tap();
      expect(fill(), idle);
    }
    expect(client.screenOffCalls, 2);

    client.screenOffReply = const Success();
    await tap();
    expect(fill(), isNot(idle));
    await tap();
    expect(client.screenOffCalls, 3);
    await tester.pump(const Duration(seconds: 5));
  });

  group('picture picker', () {
    const List<PictureMode> modes = [('cinema', 'Cinema'), ('eco', 'Eco')];

    testWidgets('a second tap during the wait opens no second sheet', (tester) async {
      final prefs = await _freshPrefs();
      final client = FakeWebOsClient(prefs);
      await _pumpMainScreen(tester, prefs: prefs, client: client);

      await tester.tap(find.bySemanticsLabel('Picture Mode'));
      await tester.tap(find.bySemanticsLabel('Picture Mode'));
      expect(client.picturePickers, hasLength(1));

      client.picturePickers.single.complete(('cinema', modes));
      await tester.pumpAndSettle();
      expect(find.text('Eco'), findsOneWidget);

      Navigator.of(tester.element(find.text('Eco'))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Picture Mode'));
      expect(client.picturePickers, hasLength(2));
    });

    testWidgets('no sheet after a TV switch during the wait', (tester) async {
      final prefs = await _freshPrefs();
      final first = TvStore.activeId(prefs)!;
      await prefs.setTvIp('other-tv');
      final second = TvStore.addFromLive(prefs, 'Other').id;
      TvStore.switchTo(prefs, first);
      final client = FakeWebOsClient(prefs);
      await _pumpMainScreen(tester, prefs: prefs, client: client);

      await tester.tap(find.bySemanticsLabel('Picture Mode'));
      TvStore.switchTo(prefs, second);
      client.picturePickers.single.complete(('cinema', modes));
      await tester.pumpAndSettle();

      expect(find.text('Eco'), findsNothing);
    });

    testWidgets('no sheet on top of Settings opened during the wait', (tester) async {
      final prefs = await _freshPrefs();
      final client = FakeWebOsClient(prefs);
      await _pumpMainScreen(tester, prefs: prefs, client: client);
      // The test font overflows the shortcut tiles in Settings at 360 wide
      tester.view.physicalSize = const Size(1290, 2400);
      await tester.pump();

      await tester.tap(find.bySemanticsLabel('Picture Mode'));
      await tester.tap(find.bySemanticsLabel('App Settings'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(SettingsScreen), findsOneWidget);
      client.picturePickers.single.complete(('cinema', modes));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Eco'), findsNothing);

      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.bySemanticsLabel('Picture Mode'));
      client.picturePickers.last.complete(('cinema', modes));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Eco'), findsOneWidget);
    });
  });
}
