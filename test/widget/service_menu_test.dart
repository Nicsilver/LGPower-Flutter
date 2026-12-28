// Covers the two Service Menu pages: Wi-Fi (the factory app, every digit and
// nav key riding the pointer socket, the failure toasts, nothing IR-only on
// offer) and IR (spec §4's tile grid, the POWER-ONLY / IN-STOP confirm sheets'
// accept-only send). The real TV and the platform channel are never touched.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lgpower/net/ir.dart';
import 'package:lgpower/net/webos_client.dart';
import 'package:lgpower/theme/theme_manager.dart';
import 'package:lgpower/ui/settings/service_menu_wifi_screen.dart';
import 'package:lgpower/ui/settings/service_remote_screen.dart';

import 'fake_path_provider.dart';

class _FakeLink implements ServiceLink {
  Result launchResult = const Success();
  final List<ServiceMenu> launched = [];
  final List<String> keys = [];
  int closed = 0;

  @override
  Future<Result> launch(ServiceMenu menu) async {
    launched.add(menu);
    // In flight long enough for a second tap to land on the busy guard
    await Future<void>.delayed(const Duration(milliseconds: 50));
    return launchResult;
  }

  @override
  Future<Result> close() async {
    closed++;
    return const Success();
  }

  @override
  Future<Result> pressKey(String key) async {
    keys.add(key);
    return const Success();
  }
}

class _FakeIr {
  _FakeIr({required this.hasEmitter});

  bool hasEmitter;
  final List<(int, List<int>)> sent = [];

  Future<bool> hasEmitterFn() async => hasEmitter;

  Future<void> transmitFn(int carrierHz, List<int> pattern) async {
    sent.add((carrierHz, pattern));
  }
}

// Spec §4.2's exact tile order, left-to-right within a row, top-to-bottom
// across rows (spacers excluded -- they carry no text to find).
const _tileOrder = [
  'IN-START', 'EZ-ADJUST',
  'POWER-ONLY', 'IN-STOP',
  '1', '2', '3',
  '4', '5', '6',
  '7', '8', '9',
  '0',
  'BACK', '▲', 'EXIT',
  '◀\u{FE0E}', 'OK', '▶\u{FE0E}',
  'PWR', '▼',
];

Future<void> _open(WidgetTester tester, Widget screen, {bool accept = true}) async {
  // The default test surface is shorter than a real phone, so the longest
  // warnings overflow the bottom sheet's half-screen height cap.
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  // Without a mock, loading the theme id waits on the real plugin channel forever.
  SharedPreferences.setMockInitialValues({});
  final controller = await AppThemeController.load();
  await tester.pumpWidget(
    AppTheme(
      controller: controller,
      child: MaterialApp(
        home: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen)),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  if (!accept) return;
  await tester.tap(find.text('I understand the risks'));
  await tester.pumpAndSettle();
}

// Lets the toast's own timer run out so the test doesn't end with it pending
Future<void> _expireToast(WidgetTester tester) => tester.pump(const Duration(seconds: 4));

Widget _wifi(_FakeLink link, {bool hasIr = false}) =>
    ServiceMenuWifiScreen(link: link, hasEmitter: () async => hasIr);

Widget _ir(_FakeIr ir) => ServiceRemoteScreen(hasEmitter: ir.hasEmitterFn, transmit: ir.transmitFn);

Future<void> _expectCancelCloses(WidgetTester tester) async {
  await tester.tapAt(const Offset(10, 10));
  await tester.pumpAndSettle();
  expect(find.text('open'), findsOneWidget);
  expect(find.text('SERVICE MODE'), findsNothing);
}

void _expectNothingIrOnly() {
  for (final gone in ['POWER-ONLY', 'IN-STOP', 'PWR', 'FACTORY ENTRY']) {
    expect(find.text(gone), findsNothing, reason: '"$gone" is IR-only');
  }
}

void main() {
  installFakePathProvider();

  group('Wi-Fi page', () {
    testWidgets('every digit and nav key goes over the pointer socket', (tester) async {
      final link = _FakeLink();
      await _open(tester, _wifi(link));
      _expectNothingIrOnly();

      const keys = {
        '1': '1', '2': '2', '3': '3', '4': '4', '5': '5', '6': '6', '7': '7', '8': '8', '9': '9', '0': '0',
        '▲': 'UP', '▼': 'DOWN', '◀\u{FE0E}': 'LEFT', '▶\u{FE0E}': 'RIGHT', 'OK': 'ENTER', 'BACK': 'BACK', 'EXIT': 'EXIT',
      };
      for (final label in keys.keys) {
        await tester.tap(find.text(label));
        await tester.pump();
      }
      expect(link.keys, keys.values.toList());
      await tester.pumpAndSettle();
    });

    testWidgets('IN-START and EZ-ADJUST launch once per double tap, CLOSE MENU closes', (tester) async {
      final link = _FakeLink();
      await _open(tester, _wifi(link));

      await tester.tap(find.text('IN-START'));
      await tester.tap(find.text('IN-START'));
      await tester.tap(find.text('CLOSE MENU'));
      await tester.pumpAndSettle();

      expect(link.launched, [ServiceMenu.inStart]);
      expect(link.closed, 0);

      await tester.tap(find.text('EZ-ADJUST'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('CLOSE MENU'));
      await tester.pumpAndSettle();
      expect(link.launched, [ServiceMenu.inStart, ServiceMenu.ezAdjust]);
      expect(link.closed, 1);
    });

    testWidgets('an error from the TV shows the refusal, no reply shows unreachable, no key shows pairing',
        (tester) async {
      final link = _FakeLink()..launchResult = const CmdError('404 application not found');
      await _open(tester, _wifi(link));

      await tester.tap(find.text('IN-START'));
      await tester.pumpAndSettle();
      expect(find.text("Your TV didn't open the service menu over Wi-Fi."), findsOneWidget);
      await _expireToast(tester);

      link.launchResult = const CmdError('Timeout. Is the TV on and reachable?');
      await tester.tap(find.text('EZ-ADJUST'));
      await tester.pumpAndSettle();
      expect(find.text("Can't reach the TV. Check it is on and on this Wi-Fi."), findsOneWidget);
      await _expireToast(tester);

      link.launchResult = const NeedsPairing();
      await tester.tap(find.text('IN-START'));
      await tester.pumpAndSettle();
      expect(find.text('Accept pairing on your TV, then try again.'), findsOneWidget);
      await _expireToast(tester);
    });

    testWidgets('an IR phone gets the same page, and the refusal points at the IR one', (tester) async {
      final link = _FakeLink()..launchResult = const CmdError('404 application not found');
      await _open(tester, _wifi(link, hasIr: true));
      _expectNothingIrOnly();

      await tester.tap(find.text('IN-START'));
      await tester.pumpAndSettle();
      expect(find.text("Your TV didn't open the service menu over Wi-Fi. Try Service Menu (IR)."), findsOneWidget);
      await _expireToast(tester);
    });

    testWidgets('cancelling the warning closes the page', (tester) async {
      await _open(tester, _wifi(_FakeLink()), accept: false);
      expect(find.text('FACTORY CONTROLS'), findsOneWidget);
      await _expectCancelCloses(tester);
    });
  });

  group('IR page', () {
    testWidgets('has the 22 tiles in order, each sending its own NEC command', (tester) async {
      final fakeIr = _FakeIr(hasEmitter: true);
      await _open(tester, _ir(fakeIr));

      expect(_tileOrder.length, 22);
      for (final label in _tileOrder) {
        expect(find.text(label), findsOneWidget, reason: 'missing tile "$label"');
      }
      expect(find.text('CLOSE MENU'), findsNothing);

      // Same row -> identical y, increasing x; next row -> strictly greater y.
      Offset? prev;
      for (final label in _tileOrder) {
        final pos = tester.getTopLeft(find.text(label));
        if (prev != null) {
          final sameRow = (pos.dy - prev.dy).abs() < 0.5;
          if (sameRow) {
            expect(pos.dx, greaterThan(prev.dx), reason: '"$label" is not right of its row neighbour');
          } else {
            expect(pos.dy, greaterThan(prev.dy), reason: '"$label" is not below the previous row');
          }
        }
        prev = pos;
      }

      const commands = {
        'IN-START': 0xFB, 'EZ-ADJUST': 0xFF,
        '1': 0x11, '2': 0x12, '3': 0x13, '4': 0x14, '5': 0x15, '6': 0x16, '7': 0x17, '8': 0x18, '9': 0x19, '0': 0x10,
        'BACK': 0x28, '▲': 0x40, 'EXIT': 0x5B, '◀\u{FE0E}': 0x07, 'OK': 0x44, '▶\u{FE0E}': 0x06, 'PWR': 0x08, '▼': 0x41,
      };
      for (final e in commands.entries) {
        await tester.tap(find.text(e.key));
        await tester.pump();
      }
      expect(fakeIr.sent.map((s) => s.$2).toList(), [
        for (final cmd in commands.values) Ir.necPattern(Ir.lgCode(cmd)),
      ]);
      expect(fakeIr.sent.every((s) => s.$1 == 38000), isTrue);
      await tester.pumpAndSettle();
    });

    testWidgets('POWER-ONLY and IN-STOP open a confirm sheet and only send on accept', (tester) async {
      final fakeIr = _FakeIr(hasEmitter: true);
      await _open(tester, _ir(fakeIr));

      for (final (title, cmd) in [('POWER-ONLY', 0xFE), ('IN-STOP', 0xFA)]) {
        fakeIr.sent.clear();
        await tester.tap(find.text(title));
        await tester.pumpAndSettle();
        expect(find.text('CONFIRM'), findsOneWidget);
        expect(find.text('Send $title'), findsOneWidget);
        expect(fakeIr.sent, isEmpty);

        // Cancelling (tap the dimmed barrier) must not send anything.
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(fakeIr.sent, isEmpty);
        expect(find.text(title), findsOneWidget); // back on the main grid

        await tester.tap(find.text(title));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Send $title'));
        await tester.pumpAndSettle();

        expect(fakeIr.sent, hasLength(1));
        expect(fakeIr.sent.single.$1, 38000);
        expect(fakeIr.sent.single.$2, Ir.necPattern(Ir.lgCode(cmd)));
      }
    });

    testWidgets('no emitter: the page says so and cancelling closes it', (tester) async {
      await _open(tester, _ir(_FakeIr(hasEmitter: false)), accept: false);
      expect(find.text('NO IR BLASTER'), findsOneWidget);
      await _expectCancelCloses(tester);
    });
  });
}
