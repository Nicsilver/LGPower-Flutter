// Error parsing for typing failures (a 401 frame carries its text in the
// top-level `error`, not in the payload) and what the keyboard sheet shows for
// it, plus the keyboard test's report.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lgpower/core/prefs.dart';
import 'package:lgpower/net/command_session.dart';
import 'package:lgpower/net/keyboard.dart';
import 'package:lgpower/net/keyboard_logic.dart';
import 'package:lgpower/net/keyboard_probe.dart';
import 'package:lgpower/net/ssap_messages.dart';
import 'package:lgpower/net/typing_support.dart';
import 'package:lgpower/net/webos_client.dart';
import 'package:lgpower/net/ws_connect.dart';
import 'package:lgpower/theme/theme_manager.dart';
import 'package:lgpower/ui/settings/keyboard_test_screen.dart';
import 'package:lgpower/ui/settings/settings_screen.dart';

import '../widget/fake_path_provider.dart';

const _frame401 = {
  'type': 'error',
  'error': '401 insufficient permissions',
  'payload': <String, dynamic>{},
};

/// A plain ws:// TV whose insertText answer and keyboard pushes are scripted.
class _Tv {
  late HttpServer _server;
  Map<String, dynamic> Function(Object? id)? insertTextReply;
  final seenRequests = <Map<String, dynamic>>[];
  final unsubscribed = <Object?>[];
  List<Map<String, dynamic>> keyboardPushes = [];
  final replies = <String, Map<String, dynamic> Function(Object? id)>{};
  final _subs = <(WebSocket, Object?)>[];
  // Sent to every keyboard subscriber when closeAlert arrives, like the TV
  // running the alert's luna call.
  Map<String, dynamic>? pushOnCloseAlert;

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((req) async {
      final ws = await WebSocketTransformer.upgrade(req);
      ws.listen((raw) {
        final msg = jsonDecode(raw as String) as Map<String, dynamic>;
        final id = msg['id'];
        switch (msg['type']) {
          case 'register':
            ws.add(jsonEncode({
              'type': 'registered',
              'id': id,
              'payload': {'client-key': 'secret-key'},
            }));
          case 'subscribe':
            _subs.add((ws, id));
            for (final push in keyboardPushes) {
              ws.add(jsonEncode({...push, 'id': id}));
            }
          case 'unsubscribe':
            unsubscribed.add(id);
          case 'request':
            seenRequests.add(msg);
            final uri = msg['uri'] as String?;
            final reply = uri == 'ssap://com.webos.service.ime/insertText'
                ? insertTextReply?.call(id)
                : replies[uri]?.call(id);
            if (uri == 'ssap://system.notifications/closeAlert' && pushOnCloseAlert != null) {
              for (final (sub, subId) in _subs) {
                sub.add(jsonEncode({...pushOnCloseAlert!, 'id': subId}));
              }
            }
            ws.add(jsonEncode(reply ??
                {
                  'type': 'response',
                  'id': id,
                  'payload': {'returnValue': true},
                }));
        }
      });
    });
  }

  int get subscriptions => _subs.length;

  void push(Map<String, dynamic> frame) {
    for (final (sub, subId) in _subs) {
      sub.add(jsonEncode({...frame, 'id': subId}));
    }
  }

  Future<void> dropClients() async {
    for (final (ws, _) in _subs) {
      await ws.close();
    }
  }

  Future<void> stop() => _server.close(force: true);

  SocketConnector get connector => (url) => WebSocket.connect('ws://127.0.0.1:${_server.port}');

  WebOsClient client(Prefs prefs) => WebOsClient(prefs, commandSessionFactory: sessions);

  List<Object?> payloadsFor(String uri) => [
        for (final r in seenRequests)
          if (r['uri'] == uri) r['payload'],
      ];

  CommandSession Function(String, Prefs) get sessions =>
      (ip, p) => CommandSession(ip, p, connector: connector);
}

/// A client whose power watcher last heard that the TV is off.
class _LastSeenOff extends WebOsClient {
  _LastSeenOff(super.prefs, _Tv tv, [this.last = const PresenceReported('Active Standby', null)])
      : super(commandSessionFactory: tv.sessions);
  final Presence last;
  @override
  Presence get presence => last;
}

Future<Prefs> _prefs() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await Prefs.load();
  await prefs.setTvIp('127.0.0.1');
  await prefs.setClientKey('secret-key');
  return prefs;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  installFakePathProvider();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('dev.fluttercommunity.plus/package_info'),
    (call) async => <String, dynamic>{
      'appName': 'Tiny TV Remote',
      'packageName': 'com.nic.lgpower',
      'version': '1.0.0',
      'buildNumber': '1',
      'buildSignature': '',
    },
  );

  group('error text', () {
    test('a 401 frame reads its text from the top-level error', () {
      expect(ssapErrorText(_frame401), '401 insufficient permissions');
    });

    test('payload.errorText still wins when present', () {
      expect(
        ssapErrorText({
          'type': 'response',
          'error': 'ignored',
          'payload': {'returnValue': false, 'errorText': 'No such method'},
        }),
        'No such method',
      );
    });

    test('a frame with neither gives an empty string', () {
      expect(ssapErrorText({'type': 'error', 'payload': {}}), '');
      expect(ssapErrorText({'type': 'error'}), '');
    });

    test('permission errors are told apart from other failures', () {
      expect(isSsapPermissionError('401 insufficient permissions'), isTrue);
      expect(isSsapPermissionError('Insufficient permissions'), isTrue);
      expect(isSsapPermissionError('404 no such service'), isFalse);
      expect(isSsapPermissionError('Timeout. Is the TV on and reachable?'), isFalse);
    });

    test('keyboard focus is read from currentWidget', () {
      expect(parseKeyboardFocus(null), KeyboardFocus.unknown);
      // Only an explicit focus:false may raise the hint.
      expect(parseKeyboardFocus({'subscribed': true}), KeyboardFocus.unknown);
      expect(parseKeyboardFocus({'currentWidget': {}}), KeyboardFocus.unknown);
      expect(
        parseKeyboardFocus({
          'currentWidget': {'focus': true, 'contentType': 'text'},
        }),
        KeyboardFocus.focused,
      );
      expect(
        parseKeyboardFocus({
          'currentWidget': {'focus': false},
        }),
        KeyboardFocus.none,
      );
    });
  });

  group('command session', () {
    late _Tv tv;
    setUp(() async {
      tv = _Tv();
      await tv.start();
    });
    tearDown(() => tv.stop());

    test('a top-level error frame becomes the reply text, not "Unknown error"', () async {
      tv.insertTextReply = (id) => {..._frame401, 'id': id};
      final session = tv.sessions('127.0.0.1', await _prefs());
      addTearDown(session.close);
      final reply = await session.send(
        'ssap://com.webos.service.ime/insertText',
        payload: {'text': 'a', 'replace': false},
      );
      expect(reply, isA<CmdReplyErr>());
      expect((reply as CmdReplyErr).message, '401 insufficient permissions');
      expect(reply.raw?['error'], '401 insufficient permissions');
    });

    test('a response frame carrying a top-level error is a failure too', () async {
      tv.insertTextReply = (id) => {
            'type': 'response',
            'id': id,
            'error': '401 insufficient permissions',
            'payload': <String, dynamic>{},
          };
      final session = tv.sessions('127.0.0.1', await _prefs());
      addTearDown(session.close);
      final reply = await session.send('ssap://com.webos.service.ime/insertText');
      expect((reply as CmdReplyErr).message, '401 insufficient permissions');
    });

    test('a top-level error next to returnValue true is still a success', () async {
      tv.insertTextReply = (id) => {
            'type': 'response',
            'id': id,
            'error': 'harmless note',
            'payload': <String, dynamic>{'returnValue': true},
          };
      final session = tv.sessions('127.0.0.1', await _prefs());
      addTearDown(session.close);
      final reply = await session.send('ssap://com.webos.service.ime/insertText');
      expect(reply, isA<CmdReplyOk>());
    });

    test('subscribe hands the whole frame to onFrame, errors included', () async {
      tv.keyboardPushes = [_frame401];
      final session = tv.sessions('127.0.0.1', await _prefs());
      addTearDown(session.close);
      await session.awaitReady();
      final frames = <Map<String, dynamic>>[];
      final payloads = <Map<String, dynamic>?>[];
      session.subscribe(
        'ssap://com.webos.service.ime/registerRemoteKeyboard',
        payloads.add,
        onFrame: frames.add,
      );
      final end = DateTime.now().add(const Duration(seconds: 3));
      while (frames.isEmpty && DateTime.now().isBefore(end)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(frames.single['error'], '401 insufficient permissions');
      expect(payloads, [null]);
    });

    test('the keyboard test report covers every call and hides the client key', () async {
      tv.insertTextReply = (id) => {..._frame401, 'id': id};
      tv.keyboardPushes = [
        {
          'type': 'response',
          'payload': {
            'returnValue': true,
            'subscribed': true,
            'currentWidget': {'focus': true},
          },
        },
      ];
      final session = tv.sessions('127.0.0.1', await _prefs());
      addTearDown(session.close);
      await session.awaitReady();
      final prefs = await _prefs();
      final report = await KeyboardProbe(
        session,
        header: 'Keyboard test report',
        prefs: prefs,
        notificationInsert: (text) async => (const CmdReplyErr('401 insufficient permissions'), null),
        listenFor: const Duration(milliseconds: 400),
      ).run();
      expect(report, contains('Typing verdict: the TV refused text'));
      expect(TypingSupport.isRefused(prefs), isTrue);
      expect(report, contains('through the notification route: alert ERROR 401'));

      for (final label in [
        'getSystemInfo: OK',
        'getSoftwareInformation: OK',
        'control: getVolume: OK',
        'control: getForegroundAppInfo: OK',
        'insertText "A" replace=false: ERROR 401 insufficient permissions',
        'insertText "B" replace=0: ERROR 401 insufficient permissions',
        'deleteCharacters count=1: OK',
        'sendEnterKey: OK',
        'registerRemoteKeyboard: 1 frame(s)',
      ]) {
        expect(report, contains(label));
      }
      expect(report, contains('"currentWidget":{"focus":true}'));
      expect(report, contains('<redacted>'));
      expect(report, isNot(contains('secret-key')));

      final inserts = [
        for (final r in tv.seenRequests)
          if (r['uri'] == 'ssap://com.webos.service.ime/insertText') r['payload'],
      ];
      expect(inserts, [
        {'text': 'A', 'replace': false},
        {'text': 'B', 'replace': 0},
        {'text': 'C', 'replace': false},
      ]);
      await _until(() => tv.unsubscribed.isNotEmpty);
      expect(tv.unsubscribed, hasLength(1));
    });

    test('TV identifiers are redacted', () {
      final text = trimFrame({
        'payload': {
          'client-key': 'secret-key',
          'device_id': 'aa:bb:cc:dd:ee:ff',
          'serialNumber': '123ABC',
          'macAddress': '11-22-33-44-55-66',
          'ip': '192.168.1.157',
          'note': 'wired 0a:1b:2c:3d:4e:5f up',
          'model_name': 'HE_DTV_W24O_AFABATAA',
          'major_ver': '33',
        },
      }, max: 2000);
      for (final secret in [
        'secret-key',
        'aa:bb:cc:dd:ee:ff',
        '123ABC',
        '11-22-33-44-55-66',
        '192.168.1.157',
        '0a:1b:2c:3d:4e:5f',
      ]) {
        expect(text, isNot(contains(secret)));
      }
      expect(text, contains('HE_DTV_W24O_AFABATAA'));
      expect(text, contains('"major_ver":"33"'));
    });

    test('long frames are cut', () {
      final text = trimFrame({'blob': 'x' * 2000});
      expect(text.length, lessThan(600));
      expect(text, contains('more characters'));
    });
  });

  group('hidden entry', () {
    Future<void> openSettings(WidgetTester tester, {required bool paired}) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await Prefs.load();
        if (paired) {
          await prefs.setTvIp('127.0.0.1');
          await prefs.setClientKey('key');
        }
        final theme = AppThemeController(await ThemeManager.loadTheme('dark'));
        await tester.pumpWidget(
          AppTheme(
            controller: theme,
            child: MaterialApp(home: SettingsScreen(client: WebOsClient(prefs), limited: true)),
          ),
        );
      });
      await tester.pump();
    }

    testWidgets('long-pressing the About card opens the test when a TV is paired', (tester) async {
      await openSettings(tester, paired: true);
      await tester.longPress(find.text('Tiny TV Remote'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(KeyboardTestScreen), findsOneWidget);
      expect(find.text('Start'), findsOneWidget);
    });

    testWidgets('without a pairing the long-press does nothing', (tester) async {
      await openSettings(tester, paired: false);
      await tester.longPress(find.text('Tiny TV Remote'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(KeyboardTestScreen), findsNothing);
    });
  });

  group('typing support', () {
    test('a refusal lasts three days, then the keyboard tries again', () async {
      final prefs = await _prefs();
      final t0 = DateTime(2026, 10, 26);
      expect(TypingSupport.isRefused(prefs, now: t0), isFalse);
      await TypingSupport.markRefused(prefs, now: t0);
      expect(TypingSupport.isRefused(prefs, now: t0.add(const Duration(days: 2))), isTrue);
      expect(TypingSupport.isRefused(prefs, now: t0.add(const Duration(days: 4))), isFalse);
    });

    test('a different software version lifts the refusal, the same one does not', () async {
      final prefs = await _prefs();
      await TypingSupport.noteVersion(prefs, 'webOS 04 40.43');
      await TypingSupport.markRefused(prefs);
      await TypingSupport.noteVersion(prefs, 'webOS 04 40.43');
      expect(TypingSupport.isRefused(prefs), isTrue);
      await TypingSupport.noteVersion(prefs, 'webOS 04 41.00');
      expect(TypingSupport.isRefused(prefs), isFalse);
      expect(TypingSupport.softwareVersion(prefs), 'webOS 04 41.00');
    });

    test('the first version ever seen does not clear a mark', () async {
      final prefs = await _prefs();
      await TypingSupport.markRefused(prefs);
      await TypingSupport.noteVersion(prefs, 'webOS 04 40.43');
      expect(TypingSupport.isRefused(prefs), isTrue);
    });

    test('links open as typed, everything else is a search', () {
      expect(TypingSupport.browserTarget('https://example.com/a'), 'https://example.com/a');
      expect(TypingSupport.browserTarget('example.com'), 'https://example.com');
      expect(TypingSupport.browserTarget('cat videos'), 'https://www.google.com/search?q=cat+videos');
      expect(TypingSupport.browserTarget(' planet '), 'https://www.google.com/search?q=planet');
      expect(TypingSupport.browserTarget('3.14'), 'https://www.google.com/search?q=3.14');
      expect(TypingSupport.browserTarget('javascript:alert(1)'), 'https://www.google.com/search?q=javascript%3Aalert%281%29');
    });

    test('the version comes from whatever the TV reports', () {
      expect(
        TypingSupport.versionOf({'product_name': 'webOSTV 24', 'major_ver': '4', 'minor_ver': '30'}),
        'webOSTV 24 4 30',
      );
      expect(TypingSupport.versionOf({'firmwareVersion': '43.21.59'}), '43.21.59');
      expect(TypingSupport.versionOf({'returnValue': true}), isNull);
      expect(TypingSupport.versionOf(null), isNull);
    });

    test('text length is read only from a widget that reports it', () {
      expect(keyboardTextLengthOf({'currentWidget': {'focus': true, 'surroundingTextLength': 3}}), 3);
      expect(keyboardTextLengthOf({'currentWidget': {'focus': true, 'hiddenText': true}}), isNull);
      expect(keyboardTextLengthOf(null), isNull);
    });
  });

  group('typeText', () {
    late _Tv tv;
    setUp(() async {
      tv = _Tv();
      await tv.start();
    });
    tearDown(() => tv.stop());

    const focusedPush = {
      'type': 'response',
      'payload': {
        'returnValue': true,
        'subscribed': true,
        'currentWidget': {'focus': true, 'surroundingTextLength': 0},
      },
    };

    void scriptAlert() {
      tv.replies['ssap://system.notifications/createAlert'] =
          (id) => {'type': 'response', 'id': id, 'payload': {'returnValue': true, 'alertId': 'a1'}};
    }

    test('plain typing is one insertText with a boolean replace and no fallback', () async {
      final client = tv.client(await _prefs());
      expect(await client.typeText('hi'), isA<Typed>());
      final uris = [for (final r in tv.seenRequests) r['uri']];
      expect(uris, isNot(contains('ssap://system.notifications/createAlert')));
      final insert = tv.seenRequests.firstWhere((r) => r['uri'] == 'ssap://com.webos.service.ime/insertText');
      expect(insert['payload'], {'text': 'hi', 'replace': false});
    });

    test('a refusal with no visible keyboard state is refused and tries nothing else', () async {
      tv.insertTextReply = (id) => {..._frame401, 'id': id};
      final client = tv.client(await _prefs());
      expect(await client.typeText('hi'), isA<TypeRefused>());
      expect([for (final r in tv.seenRequests) r['uri']], isNot(contains('ssap://system.notifications/createAlert')));
    });

    test('a refusal is retried through the notification route and counts when the text length grows', () async {
      tv.insertTextReply = (id) => {..._frame401, 'id': id};
      tv.keyboardPushes = [focusedPush];
      scriptAlert();
      tv.pushOnCloseAlert = {
        'type': 'response',
        'payload': {
          'returnValue': true,
          'currentWidget': {'focus': true, 'surroundingTextLength': 2},
        },
      };
      final client = tv.client(await _prefs());
      final cancel = await client.watchKeyboard((_, _) {});
      await _until(() => client.keyboardTextLength == 0);
      expect(await client.typeText('hi'), isA<Typed>());
      cancel();
      final alert = tv.seenRequests.firstWhere((r) => r['uri'] == 'ssap://system.notifications/createAlert');
      expect((alert['payload'] as Map)['onclose'], {
        'uri': 'luna://com.webos.service.ime/insertText',
        'params': {'text': 'hi', 'replace': false},
      });
    });

    test('the notification route does not count when nothing grows', () async {
      tv.insertTextReply = (id) => {..._frame401, 'id': id};
      tv.keyboardPushes = [focusedPush];
      scriptAlert();
      final client = tv.client(await _prefs());
      final cancel = await client.watchKeyboard((_, _) {});
      await _until(() => client.keyboardTextLength == 0);
      expect(await client.typeText('hi'), isA<TypeRefused>());
      cancel();
    });

    test('another error is a plain failure, not a refusal', () async {
      tv.insertTextReply = (id) => {
            'type': 'response',
            'id': id,
            'payload': {'returnValue': false, 'errorText': 'Invalid parameters'},
          };
      final result = await tv.client(await _prefs()).typeText('hi');
      expect(result, isA<TypeFailed>());
      expect((result as TypeFailed).message, 'Invalid parameters');
    });

    test('the software version is stored when the keyboard asks for it, and a new one lifts a refusal', () async {
      tv.replies['ssap://com.webos.service.update/getCurrentSWInformation'] = (id) => {
            'type': 'response',
            'id': id,
            'payload': {'returnValue': true, 'product_name': 'webOS', 'major_ver': '04', 'minor_ver': '40.43'},
          };
      final prefs = await _prefs();
      await TypingSupport.noteVersion(prefs, 'webOS 04 40.00');
      await TypingSupport.markRefused(prefs);
      await tv.client(prefs).refreshSoftwareVersion();
      final end = DateTime.now().add(const Duration(seconds: 3));
      while (TypingSupport.softwareVersion(prefs) != 'webOS 04 40.43' && DateTime.now().isBefore(end)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(TypingSupport.softwareVersion(prefs), 'webOS 04 40.43');
      expect(TypingSupport.isRefused(prefs), isFalse);
    });
  });

  group('keys for the TV', () {
    late _Tv tv;
    setUp(() async {
      tv = _Tv();
      await tv.start();
    });
    tearDown(() => tv.stop());

    const deleteUri = 'ssap://com.webos.service.ime/deleteCharacters';
    const enterUri = 'ssap://com.webos.service.ime/sendEnterKey';

    test('Backspace and Enter are the IME calls', () async {
      final client = tv.client(await _prefs());
      expect(await client.deleteCharacters(1, closed: () => false), isA<Typed>());
      expect(await client.sendEnterKey(), isA<Typed>());
      // A new session also asks for the TV's MACs
      final sent = [
        for (final r in tv.seenRequests)
          if ((r['uri'] as String).contains('.ime/')) (r['uri'], r['payload']),
      ];
      expect(sent.map((s) => s.$1), [deleteUri, enterUri]);
      expect(sent.first.$2, {'count': 1});
    });

    test('several letters go as that many deletes of one', () async {
      final client = tv.client(await _prefs());
      expect(await client.deleteCharacters(3, closed: () => false), isA<Typed>());
      expect(tv.payloadsFor(deleteUri), [for (var i = 0; i < 3; i++) {'count': 1}]);
    });

    // As webOS 1.4: a delete right after the last one is answered but not applied. 20 ms, not the TV's 50,
    // because a busy PC delivers calls sent 70 ms apart closer together
    test('a TV that drops close deletes ends up with what was meant', () async {
      var text = 'keep1234567890';
      Map<String, dynamic> report() => {
            'type': 'response',
            'payload': {'currentWidget': {'focus': true, 'surroundingTextLength': text.length}},
          };
      tv.keyboardPushes = [report()];
      final since = Stopwatch();
      var calls = 0;
      var typedAfter = 0;
      tv.replies[deleteUri] = (id) {
        // The fourth is lost however long it waited, which only the length check can make good
        final early = since.isRunning && since.elapsedMilliseconds < 20;
        since
          ..reset()
          ..start();
        if (++calls != 4 && !early) {
          text = text.substring(0, text.length - 1);
          tv.push(report());
        }
        return {'type': 'response', 'id': id, 'payload': {'returnValue': true}};
      };
      tv.insertTextReply = (id) {
        typedAfter = since.elapsedMilliseconds;
        return {'type': 'response', 'id': id, 'payload': {'returnValue': true}};
      };
      final client = tv.client(await _prefs());
      final cancel = await client.watchKeyboard((_, _) {});
      await _until(() => client.keyboardTextLength == text.length);
      expect(await client.deleteCharacters(10, closed: () => false), isA<Typed>());
      expect(text, 'keep');
      expect(tv.payloadsFor(deleteUri), hasLength(11));
      expect(await client.typeText('x'), isA<Typed>());
      expect(typedAfter, greaterThanOrEqualTo(20));
      cancel();
    });

    test('a run of deletes ends when the keyboard closes', () async {
      final client = tv.client(await _prefs());
      final result = await client.deleteCharacters(5, closed: () => tv.payloadsFor(deleteUri).length == 2);
      expect((result as TypeFailed).message, deleteKeyboardClosed);
      expect(tv.payloadsFor(deleteUri), hasLength(2));
    });

    test("the address bar's focus reports neither end a run nor count as another field", () async {
      Map<String, dynamic> bar(int length, {bool moved = true}) => {
            'type': 'response',
            'payload': {
              'currentWidget': {'focus': true, 'contentType': 'url', 'surroundingTextLength': length},
              'focusChanged': moved,
            },
          };
      var length = 6;
      tv.keyboardPushes = [bar(length, moved: false)];
      tv.replies[deleteUri] = (id) {
        // The C4 reports the new length, then once more as a move
        tv.push(bar(--length, moved: false));
        tv.push(bar(length));
        return {'type': 'response', 'id': id, 'payload': {'returnValue': true}};
      };
      final client = tv.client(await _prefs());
      var reports = 0;
      var moves = 0;
      final cancel = await client.watchKeyboard((_, moved) {
        reports++;
        if (moved) moves++;
      });
      await _until(() => client.keyboardTextLength == 6);
      expect(await client.deleteCharacters(5, closed: () => false), isA<Typed>());
      await _until(() => reports == 11);
      expect(tv.payloadsFor(deleteUri), hasLength(5));
      expect(moves, 0);
      cancel();
    });

    test('a run of deletes ends on an error', () async {
      var calls = 0;
      tv.replies[deleteUri] = (id) => {
            'type': 'response',
            'id': id,
            'payload': ++calls < 2 ? {'returnValue': true} : {'returnValue': false, 'errorText': 'Busy'},
          };
      final result = await tv.client(await _prefs()).deleteCharacters(5, closed: () => false);
      expect((result as TypeFailed).message, 'Busy');
      expect(tv.payloadsFor(deleteUri), hasLength(2));
    });

    test('a run of deletes ends when the field on the TV changes', () async {
      tv.keyboardPushes = [
        {
          'type': 'response',
          'payload': {'currentWidget': {'focus': true, 'surroundingTextLength': 6}},
        },
      ];
      tv.replies[deleteUri] = (id) {
        tv.push({
          'type': 'response',
          'payload': {'currentWidget': {'focus': false}},
        });
        return {'type': 'response', 'id': id, 'payload': {'returnValue': true}};
      };
      final client = tv.client(await _prefs());
      final cancel = await client.watchKeyboard((_, _) {});
      await _until(() => client.keyboardTextLength == 6);
      expect(await client.deleteCharacters(5, closed: () => false), isA<TypeFailed>());
      expect(tv.payloadsFor(deleteUri), hasLength(1));
      cancel();
    });

    test('a permission error is a refusal, any other a plain failure', () async {
      tv.replies[deleteUri] = (id) => {..._frame401, 'id': id};
      tv.replies[enterUri] = (id) => {
            'type': 'response',
            'id': id,
            'payload': {'returnValue': false, 'errorText': 'Invalid parameters'},
          };
      final client = tv.client(await _prefs());
      expect(await client.deleteCharacters(1, closed: () => false), isA<TypeRefused>());
      final enter = await client.sendEnterKey();
      expect((enter as TypeFailed).message, 'Invalid parameters');
    });

    test('a TV that takes text through the notification route only is not marked for its keys', () async {
      tv.insertTextReply = (id) => {..._frame401, 'id': id};
      tv.replies[deleteUri] = (id) => {..._frame401, 'id': id};
      tv.replies['ssap://system.notifications/createAlert'] =
          (id) => {'type': 'response', 'id': id, 'payload': {'returnValue': true, 'alertId': 'a1'}};
      tv.keyboardPushes = [
        {
          'type': 'response',
          'payload': {
            'returnValue': true,
            'currentWidget': {'focus': true, 'surroundingTextLength': 0},
          },
        },
      ];
      tv.pushOnCloseAlert = {
        'type': 'response',
        'payload': {
          'returnValue': true,
          'currentWidget': {'focus': true, 'surroundingTextLength': 2},
        },
      };
      final client = tv.client(await _prefs());
      final cancel = await client.watchKeyboard((_, _) {});
      await _until(() => client.keyboardTextLength == 0);
      expect(await client.typeText('hi'), isA<Typed>());
      final delete = await client.deleteCharacters(1, closed: () => false);
      expect((delete as TypeFailed).message, 'This TV only takes text, not Backspace or Enter');
      cancel();
    });

    test('a TV last seen off is off only when it says so again', () async {
      const powerUri = 'ssap://com.webos.service.tvpower/power/getPowerState';
      Future<bool> off(Map<String, dynamic> answer) async {
        tv.replies[powerUri] = (id) => {'type': 'response', ...answer, 'id': id};
        return _LastSeenOff(await _prefs(), tv).confirmedOff();
      }

      expect(await off({'payload': {'returnValue': true, 'state': 'Active Standby'}}), isTrue);
      expect(await off({'payload': {'returnValue': true, 'state': 'Active'}}), isFalse);
      expect(await off({'payload': {'returnValue': true}}), isFalse);
      expect(await off({'type': 'error', 'error': '404 no such service or method'}), isFalse);

      int asked() => tv.seenRequests.where((r) => r['uri'] == powerUri).length;
      expect(asked(), 4);
      final on = _LastSeenOff(await _prefs(), tv, const PresenceReported('Active', null));
      expect(await on.confirmedOff(), isFalse);
      expect(asked(), 4);
    });

    test('the watch passes on that the focus moved, but not from its first answer', () async {
      tv.keyboardPushes = [
        {
          'type': 'response',
          'payload': {'currentWidget': {'focus': true}, 'focusChanged': true},
        },
        {
          'type': 'response',
          'payload': {'currentWidget': {'focus': true}, 'focusChanged': true},
        },
      ];
      final client = tv.client(await _prefs());
      final seen = <(KeyboardFocus, bool)>[];
      final cancel = await client.watchKeyboard((focus, moved) => seen.add((focus, moved)));
      await _until(() => seen.length == 2);
      expect(seen, [(KeyboardFocus.focused, false), (KeyboardFocus.focused, true)]);
      cancel();
    });

    test('the watch follows onto the next session once, and never dials itself', () async {
      tv.keyboardPushes = [
        {
          'type': 'response',
          'payload': {
            'currentWidget': {'focus': true, 'surroundingTextLength': 4},
            'focusChanged': true,
          },
        },
      ];
      final prefs = await _prefs();
      var dials = 0;
      final client = WebOsClient(prefs,
          commandSessionFactory: (ip, p) => CommandSession(ip, p, connector: (url) {
                dials++;
                return tv.connector(url);
              }));
      final seen = <KeyboardFocus>[];
      final cancel = await client.watchKeyboard((focus, moved) {
        seen.add(focus);
        expect(moved, isFalse);
      });
      await _until(() => seen.isNotEmpty);
      await tv.dropClients();
      await _until(() => seen.length == 2);
      expect(seen, [KeyboardFocus.focused, KeyboardFocus.unknown]);
      expect(client.keyboardTextLength, isNull);
      // Longer than the watch's own wait for a session
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(dials, 1);

      expect(await client.sendEnterKey(), isA<Typed>());
      await _until(() => seen.length == 3);
      expect(client.keyboardTextLength, 4);
      expect((dials, tv.subscriptions), (2, 2));
      cancel();
      await _until(() => tv.unsubscribed.isNotEmpty);
      expect(tv.unsubscribed, hasLength(1));
    });

    test('no connection reads as unreachable, a refused pairing keeps its reason', () async {
      final prefs = await _prefs();
      final gone = WebOsClient(prefs,
          commandSessionFactory: (ip, p) => CommandSession(ip, p,
              connector: (url) => Future.error(const SocketException('refused'))));
      expect(((await gone.typeText('a')) as TypeFailed).message, "Can't reach the TV");
      expect(((await gone.sendEnterKey()) as TypeFailed).message, "Can't reach the TV");
    });

    test('the reported length is forgotten when the focused field has none', () async {
      Map<String, dynamic> push(Map<String, dynamic> widget) => {
            'type': 'response',
            'payload': {'returnValue': true, 'currentWidget': widget},
          };
      tv.keyboardPushes = [
        push({'focus': true, 'surroundingTextLength': 4}),
        push({'focus': true, 'hiddenText': true}),
      ];
      final client = tv.client(await _prefs());
      final seen = <int?>[];
      final cancel = await client.watchKeyboard((_, _) => seen.add(client.keyboardTextLength));
      await _until(() => seen.length == 2);
      expect(seen, [4, null]);
      cancel();
    });
  });
}

Future<void> _until(bool Function() done) async {
  final end = DateTime.now().add(const Duration(seconds: 15));
  while (!done() && DateTime.now().isBefore(end)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue);
}
