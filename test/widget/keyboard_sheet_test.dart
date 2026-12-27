// The keyboard sheet, driven the way the platforms drive it: whole editing
// states in, key events, and the keyboard's action.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lgpower/core/prefs.dart';
import 'package:lgpower/net/keyboard.dart';
import 'package:lgpower/net/keyboard_logic.dart';
import 'package:lgpower/net/typing_support.dart';
import 'package:lgpower/net/webos_client.dart';
import 'package:lgpower/theme/theme_manager.dart';
import 'package:lgpower/ui/main/remote_controller.dart';
import 'package:lgpower/ui/main/widgets/keyboard_sheet.dart';
import 'package:lgpower/ui/widgets/app_icon.dart';

/// A TV that answers at once and keeps its field the way the real one does.
class _Tv extends WebOsClient {
  _Tv(super.prefs);

  final calls = <String>[];
  String field = '';
  TypeResult answer = const Typed();
  Result openResult = const Success();
  Future<void> Function()? onRefresh;
  void Function(KeyboardFocus, bool)? watcher;
  void focus(KeyboardFocus value, {bool moved = false}) => watcher!(value, moved);
  bool off = false;
  @override
  Future<bool> confirmedOff() async => off;
  int watching = 0;
  int? textLength;

  @override
  Future<TypeResult> typeText(String text) async {
    calls.add('text "$text"');
    if (answer is Typed) field += text;
    return answer;
  }

  @override
  Future<TypeResult> deleteCharacters(int count) async {
    calls.add('delete $count');
    for (var i = 0; i < count; i++) {
      field = field.substring(0, TvBackspace.from(field, field.length));
    }
    return answer;
  }

  @override
  Future<TypeResult> sendEnterKey() async {
    calls.add('enter');
    return answer;
  }

  @override
  Future<Result> openInBrowser(String text) async {
    calls.add('search "$text"');
    return openResult;
  }

  @override
  int? get keyboardTextLength => textLength;

  @override
  Future<void> refreshSoftwareVersion() async => onRefresh?.call();

  @override
  Future<void Function()> watchKeyboard(void Function(KeyboardFocus, bool) listener) async {
    watcher = listener;
    watching++;
    return () => watching--;
  }
}

String? _clipboard;
late VoidCallback _closeSheet;

Future<_Tv> _open(
  WidgetTester tester, {
  String? mode,
  bool refused = false,
  String theme = 'dark',
  Size size = const Size(390, 844),
  double keyboard = 0,
  double textScale = 1,
  Future<void> Function(Prefs)? before,
  void Function(_Tv)? setUp,
}) async {
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard * 2);
  tester.view.padding = const FakeViewPadding(top: 40);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  _clipboard = null;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform,
      (call) async {
    if (call.method == 'Clipboard.setData') {
      _clipboard = (call.arguments as Map)['text'] as String?;
    }
    if (call.method == 'Clipboard.getData') return {'text': _clipboard};
    if (call.method == 'Clipboard.hasStrings') return {'value': _clipboard != null};
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, null));

  late _Tv tv;
  await tester.runAsync(() async {
    SharedPreferences.setMockInitialValues({
      'tv_ip': '127.0.0.1',
      'keyboard_mode': ?mode,
    });
    final prefs = await Prefs.load();
    if (refused) await TypingSupport.markRefused(prefs);
    await before?.call(prefs);
    tv = _Tv(prefs);
    setUp?.call(tv);
    final controller = AppThemeController(await ThemeManager.loadTheme(theme));
    await tester.pumpWidget(AppTheme(
      controller: controller,
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => _closeSheet =
                  showKeyboardSheet(context, RemoteController(client: tv, prefs: prefs)),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
  });
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return tv;
}

/// The field, sentinel included.
TextEditingValue _value(WidgetTester tester) =>
    tester.widget<EditableText>(find.byType(EditableText)).controller.value;
String _raw(WidgetTester tester) => _value(tester).text;
int _caret(WidgetTester tester) => _value(tester).selection.baseOffset;

/// What the framework last told the platform, for where it has to correct it.
Map<String, dynamic> _told(WidgetTester tester) => tester.testTextInput.editingState!;

/// One editing update from the platform, the whole field as it now stands.
Future<void> _platform(WidgetTester tester, String raw, {int? caret, TextRange? composing}) async {
  tester.testTextInput.updateEditingValue(TextEditingValue(
    text: raw,
    selection: TextSelection.collapsed(offset: caret ?? raw.length),
    composing: composing ?? TextRange.empty,
  ));
  await tester.pump();
}

/// Types [more] at the end.
Future<void> _type(WidgetTester tester, String more) => _platform(tester, _raw(tester) + more);

/// The soft keyboard's Backspace as iOS and Android apply it: the character
/// before the caret goes, and nothing is reported when there is none.
Future<void> _backspace(WidgetTester tester) async {
  final text = _raw(tester);
  final at = _caret(tester);
  if (at == 0) return;
  await _platform(tester, text.substring(0, at - 1) + text.substring(at), caret: at - 1);
}

Finder _key(String name) => find.byKey(Key(name));

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.tap(_key(key));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

Map<String, dynamic> get _config => TestWidgetsFlutterBinding.instance.testTextInput.setClientArgs!;

RenderEditable _editable(WidgetTester tester) =>
    tester.state<EditableTextState>(find.byType(EditableText)).renderEditable;

String _icon(WidgetTester tester, String key) => tester
    .widget<AppIcon>(find.descendant(of: _key(key), matching: find.byType(AppIcon)))
    .name;

void main() {
  group('Type and send', () {
    testWidgets('is the first mode; the empty field has the keys and the hint', (tester) async {
      await _open(tester);
      expect(find.text('Type and send'), findsOneWidget);
      expect(find.text('Direct'), findsOneWidget);
      expect(find.text('Type here…'), findsOneWidget);
      expect(_key('keyboard_backspace'), findsOneWidget);
      expect(_key('keyboard_enter'), findsOneWidget);
      expect(_key('keyboard_send'), findsNothing);
      expect(_key('keyboard_tv'), findsNothing);
      expect(_config['inputAction'], 'TextInputAction.send');
      expect(_config['autocorrect'], isTrue);
    });

    testWidgets('writes on the phone, sends once and keeps the sheet', (tester) async {
      final tv = await _open(tester);
      await _type(tester, 'stranger things');
      expect(find.text('Type here…'), findsNothing);
      expect(tv.calls, isEmpty);
      expect(_key('keyboard_backspace'), findsNothing);
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pump();
      expect(tv.calls, ['text "stranger things"']);
      expect(find.byType(KeyboardSheet), findsOneWidget);
      expect(_raw(tester), ' ');
      expect(find.text('Type here…'), findsOneWidget);
    });

    testWidgets('Send is the button too, and a second tap right after presses nothing', (tester) async {
      final tv = await _open(tester);
      await _type(tester, 'abc');
      await _tap(tester, 'keyboard_send');
      await _tap(tester, 'keyboard_enter');
      expect(tv.calls, ['text "abc"']);
      await tester.pump(const Duration(milliseconds: 300));
      await _tap(tester, 'keyboard_enter');
      expect(tv.calls, ['text "abc"', 'enter']);
    });

    testWidgets('Backspace on the empty field waits out the first half second', (tester) async {
      final tv = await _open(tester);
      await _type(tester, 'a');
      await _backspace(tester);
      expect(_raw(tester), ' ');
      await tester.pump(const Duration(milliseconds: 100));
      await _backspace(tester);
      expect(tv.calls, isEmpty);
      await tester.pump(const Duration(milliseconds: 600));
      tester.testTextInput.editingState!['text'] = '';
      await _backspace(tester);
      expect(tv.calls, ['delete 1']);
      expect(_raw(tester), ' ');
      expect(_caret(tester), 1);
      expect(_told(tester)['text'], ' ');
      expect(_told(tester)['selectionBase'], 1);
    });
  });

  group('Direct', () {
    testWidgets('is remembered, types each change and turns the keyboard plain', (tester) async {
      final tv = await _open(tester);
      tester.testTextInput.log.clear();
      await _tap(tester, 'keyboard_mode_direct');
      await tester.pump(const Duration(milliseconds: 100));
      expect(tv.prefs.getString('keyboard_mode'), 'direct');
      // A new connection, with the keyboard never sent away
      final methods = [for (final c in tester.testTextInput.log) c.method];
      expect(methods, contains('TextInput.setClient'));
      expect(methods, isNot(contains('TextInput.hide')));
      expect(tester.testTextInput.isVisible, isTrue);
      expect(_config['inputType']['name'], 'TextInputType.multiline');
      expect(_config['inputAction'], 'TextInputAction.newline');
      expect(_config['autocorrect'], isFalse);
      expect(_config['smartQuotesType'], '0');
      expect(_config['smartDashesType'], '0');
      expect(find.text('Letters go to the TV'), findsOneWidget);
      expect(_key('keyboard_tv'), findsOneWidget);

      for (final raw in [' h', ' he', ' hel', ' teh', ' the ']) {
        await _platform(tester, raw);
      }
      expect(tv.field, 'the ');
      expect(_key('keyboard_enter'), findsOneWidget);
      expect(_key('keyboard_send'), findsNothing);
    });

    testWidgets('iOS asks for no suggestions', (tester) async {
      await _open(tester, mode: 'direct');
      expect(_config['enableSuggestions'], isFalse);
      expect(_config['autocorrect'], isFalse);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('double space to full stop goes through as a delete and an insert', (tester) async {
      final tv = await _open(tester, mode: 'direct');
      await _type(tester, 'hello');
      await _type(tester, ' ');
      await _backspace(tester);
      await _type(tester, '. ');
      expect(tv.field, 'hello. ');
    });

    testWidgets('swiped words and revised dictation end up as written', (tester) async {
      final tv = await _open(tester, mode: 'direct');
      await _platform(tester, ' stranger ');
      await _platform(tester, ' stranger things ');
      await _platform(tester, ' Stranger Things.');
      expect(tv.field, 'Stranger Things.');
    });

    testWidgets('a composed syllable waits for its commit, which changes no text', (tester) async {
      final tv = await _open(tester, mode: 'direct');
      await _platform(tester, ' 하', composing: const TextRange(start: 1, end: 2));
      expect(tv.calls, isEmpty);
      await _platform(tester, ' 하');
      expect(tv.field, '하');
    });

    testWidgets('a held Backspace stops where the echo empties', (tester) async {
      final tv = await _open(tester, mode: 'direct');
      await _type(tester, 'ab');
      for (var i = 0; i < 20; i++) {
        await _backspace(tester);
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(tv.calls, ['text "ab"', 'delete 1', 'delete 1']);
      await tester.pump(const Duration(milliseconds: 200));
      await _backspace(tester);
      expect(tv.calls.last, 'delete 1');
      expect(tv.calls.length, 4);
    });

    testWidgets('on iOS a held Backspace needs a longer pause to go on', (tester) async {
      final tv = await _open(tester, mode: 'direct');
      await _type(tester, 'a');
      await _backspace(tester);
      for (final ms in [600, 100, 500]) {
        await tester.pump(Duration(milliseconds: ms));
        await _backspace(tester);
      }
      expect(tv.calls, ['text "a"', 'delete 1']);
      await tester.pump(const Duration(milliseconds: 800));
      await _backspace(tester);
      expect(tv.calls.length, 3);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('a DEL key on the empty field deletes once, on the TV only', (tester) async {
      final tv = await _open(tester, mode: 'direct');
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pump();
      expect(tv.calls, ['delete 1']);
      expect(_raw(tester), ' ');
    });

    testWidgets('a held DEL key goes by its own event times', (tester) async {
      final tv = await _open(tester, mode: 'direct');
      await _type(tester, 'a');
      await _backspace(tester);
      var stamp = const Duration(seconds: 90);
      // Android's engine reports milliseconds as microseconds
      Duration next(int ms) => stamp += Duration(
          microseconds: defaultTargetPlatform == TargetPlatform.android ? ms : ms * 1000);
      Future<void> del(int ms) async {
        // Handed to the field itself: the test binding holds raw key data back
        final node = FocusManager.instance.primaryFocus!;
        node.onKeyEvent!(
            node,
            KeyDownEvent(
              physicalKey: PhysicalKeyboardKey.backspace,
              logicalKey: LogicalKeyboardKey.backspace,
              timeStamp: next(ms),
            ));
        await tester.pump();
      }

      await del(50);
      // The phone stutters: the next repeat arrives late but was pressed 50 ms later
      await tester.pump(const Duration(milliseconds: 900));
      await del(50);
      await del(50);
      expect(tv.calls, ['text "a"', 'delete 1']);
      await tester.pump(const Duration(seconds: 1));
      await del(1000);
      expect(tv.calls.length, 3);
    });

    testWidgets('Enter by key, and a newline from the keyboard', (tester) async {
      final tv = await _open(tester, mode: 'direct');
      await _type(tester, 'ab');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(tv.calls, ['text "ab"', 'enter']);
      expect(_raw(tester), ' ');
      await _type(tester, '\n');
      expect(tv.calls.last, 'enter');
      expect(tv.calls.length, 3);
      expect(_raw(tester), ' ');
    });

    testWidgets('a line break committed with the composing word is Enter', (tester) async {
      final tv = await _open(tester, mode: 'direct');
      await _platform(tester, ' ok', composing: const TextRange(start: 1, end: 3));
      await _platform(tester, ' ok\n');
      expect(tv.calls, ['text "ok"', 'enter']);
    });

    testWidgets('a pasted line break is a space, never Enter', (tester) async {
      final tv = await _open(tester, mode: 'direct');
      await _type(tester, 'one\ntwo\n');
      expect(tv.calls, ['text "one two "']);
      expect(_raw(tester), ' one two ');
    });

    testWidgets('no field on the TV: the hint, then the echo is dropped', (tester) async {
      final tv = await _open(tester, mode: 'direct');
      tv.focus(KeyboardFocus.focused);
      await _type(tester, 'abc');
      tv.focus(KeyboardFocus.none);
      await tester.pump();
      expect(find.text(keyboardNoFocusHint), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 750));
      expect(_raw(tester), ' ');
      expect(find.text('Waiting for a text field'), findsOneWidget);
      tv.focus(KeyboardFocus.focused);
      await tester.pump();
      expect(find.text(keyboardNoFocusHint), findsNothing);
    });

    testWidgets('a jump to another field clears the echo', (tester) async {
      final tv = await _open(tester, mode: 'direct');
      tv.focus(KeyboardFocus.focused);
      await _type(tester, 'abc');
      tv.focus(KeyboardFocus.focused, moved: true);
      await tester.pump();
      expect(_raw(tester), ' ');
      expect(tv.calls, ['text "abc"']);
    });

    testWidgets('an emoji goes in the presses the TV needs', (tester) async {
      final tv = await _open(tester, mode: 'direct');
      await _type(tester, 'a👨‍👩‍👧');
      await _platform(tester, ' a');
      expect(tv.calls.last, 'delete 1');
      expect(tv.field, 'a');
    });

    testWidgets('switching back keeps the draft', (tester) async {
      final tv = await _open(tester);
      await _type(tester, 'draft');
      await _tap(tester, 'keyboard_mode_direct');
      expect(_raw(tester), ' ');
      await _type(tester, 'x');
      await _tap(tester, 'keyboard_mode_send');
      expect(_raw(tester), ' draft');
      expect(tv.calls, ['text "x"']);
    });
  });

  group('the Backspace button', () {
    testWidgets('a tap is one Backspace; a hold repeats while the TV reports no length', (tester) async {
      final tv = await _open(tester);
      await _tap(tester, 'keyboard_backspace');
      expect(tv.calls, ['delete 1']);
      tv.calls.clear();
      final hold = await tester.startGesture(tester.getCenter(_key('keyboard_backspace')));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      await hold.up();
      final held = tv.calls.length;
      expect(held, greaterThanOrEqualTo(3));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tv.calls.length, held);
    });

    testWidgets('a hold clears what the TV reports', (tester) async {
      final tv = await _open(tester);
      tv.textLength = 7;
      await tester.longPress(_key('keyboard_backspace'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tv.calls, ['delete 7']);
    });
  });

  group('the unseen first character', () {
    testWidgets('takes no room, so the caret starts where the hint does', (tester) async {
      await _open(tester);
      final editable = _editable(tester);
      final before = editable.getLocalRectForCaret(const TextPosition(offset: 0)).left;
      final after = editable.getLocalRectForCaret(const TextPosition(offset: 1)).left;
      expect(after, moreOrLessEquals(before, epsilon: 0.5));
    });

    testWidgets('is not read out, and the empty field reads the hint', (tester) async {
      final semantics = tester.ensureSemantics();
      await _open(tester);
      expect(tester.getSemantics(find.byType(EditableText)).value, 'Type here…');
      await _type(tester, 'ab');
      expect(tester.getSemantics(find.byType(EditableText)).value, 'ab');
      semantics.dispose();
    });

    testWidgets('cannot be selected, cut, copied or passed by the caret', (tester) async {
      await _open(tester);
      await _type(tester, 'abc');
      // What iOS's own Select All reports
      tester.testTextInput.updateEditingValue(const TextEditingValue(
          text: ' abc', selection: TextSelection(baseOffset: 0, extentOffset: 4)));
      await tester.pump();
      expect(_told(tester)['selectionBase'], 1);
      expect(_told(tester)['selectionExtent'], 4);
      final field = tester.state<EditableTextState>(find.byType(EditableText));
      field.cutSelection(SelectionChangedCause.toolbar);
      await tester.pump();
      expect(_clipboard, 'abc');
      expect(_raw(tester), ' ');
      field.selectAll(SelectionChangedCause.toolbar);
      await tester.pump();
      expect(_caret(tester), 1);
      expect(_value(tester).selection.extentOffset, 1);
      // The caret dragged in front of it, with nothing else changing
      await _platform(tester, ' ', caret: 0);
      expect(_caret(tester), 1);
      expect(_told(tester)['selectionBase'], 1);
      await field.pasteText(SelectionChangedCause.toolbar);
      await tester.pump();
      expect(_raw(tester), ' abc');
    });

    testWidgets('comes back when an autocorrection takes it, and is never sent', (tester) async {
      final tv = await _open(tester);
      await _type(tester, 'teh');
      await _platform(tester, 'the');
      expect(_raw(tester), ' the');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pump();
      expect(tv.calls, ['text "the"']);
    });

    testWidgets('deleted in front of typed text is nothing for the TV', (tester) async {
      final tv = await _open(tester);
      await _type(tester, ' lead');
      // A leading space of the user's own, with the caret between it and the unseen one
      await _platform(tester, '  lead', caret: 1);
      await _backspace(tester);
      expect(_raw(tester), '  lead');
      expect(_caret(tester), 1);
      await tester.pump(const Duration(seconds: 1));
      expect(tv.calls, isEmpty);
    });
  });

  group('refusal', () {
    testWidgets('marks the TV, keeps the text and turns Send into a web search', (tester) async {
      final tv = await _open(tester);
      tv.answer = const TypeRefused();
      await _type(tester, 'hello');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      expect(find.text(keyboardSearchOnlyLine), findsOneWidget);
      expect(find.text('Type and send'), findsNothing);
      expect(_raw(tester), ' hello');
      expect(TypingSupport.isRefused(tv.prefs), isTrue);
      expect(_icon(tester, 'keyboard_send'), 'ic_search');
      expect(_config['inputAction'], 'TextInputAction.search');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(tv.calls, ['text "hello"', 'search "hello"']);
      expect(find.byType(KeyboardSheet), findsNothing);
    });

    testWidgets('a marked TV opens without modes or TV keys and never types', (tester) async {
      final tv = await _open(tester, mode: 'direct', refused: true);
      expect(find.text('Direct'), findsNothing);
      expect(find.text('Search the web on the TV…'), findsOneWidget);
      expect(_key('keyboard_backspace'), findsNothing);
      expect(_key('keyboard_enter'), findsNothing);
      await _backspace(tester);
      tv.openResult = const CmdError('401 insufficient permissions');
      await _type(tester, 'cats');
      await _tap(tester, 'keyboard_send');
      expect(tv.calls, ['search "cats"']);
      expect(find.text(keyboardLinkLine), findsOneWidget);
    });

    testWidgets('a new software version brings typing back', (tester) async {
      final tv = await _open(tester, refused: true, setUp: (tv) {
        tv.onRefresh = () => TypingSupport.clear(tv.prefs);
      });
      await tester.pumpAndSettle();
      expect(find.text(keyboardSearchOnlyLine), findsNothing);
      expect(find.text('Type and send'), findsOneWidget);
      expect(_config['inputAction'], 'TextInputAction.send');
      expect(tv.calls, isEmpty);
    });
  });

  group('the TV is off or gone', () {
    testWidgets('nothing is typed and the draft stays', (tester) async {
      final tv = await _open(tester);
      tv.off = true;
      await _type(tester, 'draft');
      await _tap(tester, 'keyboard_send');
      expect(tv.calls, isEmpty);
      expect(find.text('The TV is off'), findsOneWidget);
      expect(_raw(tester), ' draft');
    });

    testWidgets('a connection error reads plainly', (tester) async {
      final tv = await _open(tester, refused: true);
      tv.openResult = const CmdError('SocketException: refused', unreachable: true);
      await _type(tester, 'cats');
      await _tap(tester, 'keyboard_send');
      expect(find.text("Can't reach the TV"), findsOneWidget);
    });
  });

  group('lifetime', () {
    testWidgets('closing drops the keyboard subscription', (tester) async {
      final tv = await _open(tester);
      expect(tv.watching, 1);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.byType(KeyboardSheet), findsNothing);
      expect(tv.watching, 0);
    });

    testWidgets('the screen can close it, also with a timer running', (tester) async {
      final tv = await _open(tester, mode: 'direct');
      tv.focus(KeyboardFocus.none);
      _closeSheet();
      await tester.pumpAndSettle();
      expect(find.byType(KeyboardSheet), findsNothing);
      _closeSheet();
    });

    testWidgets('nothing reaches a TV picked while the sheet was open', (tester) async {
      final tv = await _open(tester, mode: 'direct', before: (p) => p.setString('active_tv', 'a'));
      await tv.prefs.setString('active_tv', 'b');
      await _type(tester, 'x');
      expect(tv.calls, isEmpty);
      expect(find.text('Typing stopped, you switched TV'), findsOneWidget);
    });
  });

  group('layout', () {
    for (final mode in ['send', 'direct']) {
      for (final scale in [1.0, 1.35, 2.0, 3.1]) {
        testWidgets('fits a small iPhone above its keyboard, $mode at ${scale}x', (tester) async {
          final tv = await _open(tester,
              mode: mode,
              theme: 'light',
              size: const Size(375, 667),
              keyboard: 300,
              textScale: scale);
          tv.focus(KeyboardFocus.none);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.text('Type and send'), findsOneWidget);
          expect(find.text('Direct'), findsOneWidget);
          expect(_key('keyboard_backspace'), findsOneWidget);
          expect(tester.getRect(_key('keyboard_enter')).bottom, lessThanOrEqualTo(367));
          final hint = mode == 'send' ? 'Type here…' : 'Waiting for a text field';
          // Shrunk to the room there is, not cut off
          expect(tester.getRect(find.text(hint)).right,
              lessThanOrEqualTo(tester.getRect(_key('keyboard_backspace')).left + 0.5));
        });
      }
    }

    testWidgets('long text stays on one line', (tester) async {
      await _open(tester, size: const Size(375, 667), keyboard: 300);
      final line = _editable(tester).preferredLineHeight;
      await _type(tester, 'a long search text that does not fit ' * 3);
      final editable = _editable(tester);
      final first = editable.getLocalRectForCaret(const TextPosition(offset: 1));
      final last = editable.getLocalRectForCaret(TextPosition(offset: _raw(tester).length));
      expect(last.top, moreOrLessEquals(first.top, epsilon: line / 2));
      expect(last.left, greaterThan(375));
      expect(tester.takeException(), isNull);
    });

    testWidgets('the light theme paints the card and the picked mode from the theme', (tester) async {
      await _open(tester, theme: 'light');
      final theme = await tester.runAsync(() => ThemeManager.loadTheme('light'));
      expect(tester.widget<Material>(_key('keyboard_card')).color, theme!.circleBtnBg);
      expect(tester.widget<Material>(_key('keyboard_mode_send')).color, theme.btnAccentBg);
      expect(tester.widget<Material>(_key('keyboard_mode_direct')).color, Colors.transparent);
    });
  });
}
