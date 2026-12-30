import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lgpower/core/button_layout.dart';
import 'package:lgpower/core/button_store.dart';
import 'package:lgpower/core/layout_store.dart';
import 'package:lgpower/core/prefs.dart';
import 'package:lgpower/core/tv_store.dart';
import 'package:lgpower/net/webos_client.dart';
import 'package:lgpower/ui/buttons/board_controller.dart';
import 'package:lgpower/ui/buttons/board_model.dart';
import 'package:lgpower/ui/buttons/board_motion.dart';
import 'package:lgpower/ui/buttons/board_view.dart';
import 'package:lgpower/ui/buttons/slots.dart';
import 'package:lgpower/ui/main/main_screen.dart';
import 'package:lgpower/ui/main/widgets/circle_button.dart';
import 'package:lgpower/ui/main/widgets/dpad.dart';
import 'package:lgpower/ui/main/widgets/shortcuts_row.dart';
import 'package:lgpower/ui/main/widgets/ripple.dart';
import 'package:lgpower/ui/main/widgets/touchpad_overlay.dart';

import 'layout_harness.dart';

const _frame = Duration(milliseconds: 16);

ButtonLayout _layout({List<List<String>>? top, List<String>? dial, List<List<String>>? bottom}) => ButtonLayout(
  top: top ?? [ButtonLayout.defaultTop],
  dial: dial ?? ButtonLayout.defaultDial,
  bottom: bottom ?? [ButtonLayout.defaultBottom],
);

/// The remote of one TV with [layout] saved for it and editing switched on.
Future<(LayoutFakeClient, Prefs, String)> _remote(
  WidgetTester tester, {
  ButtonLayout? layout,
  Size size = const Size(402, 874),
  double textScale = 1,
  String? fontFamily,
  bool switchOn = true,
  List<TvApp>? shortcuts,
  EdgeInsets padding = EdgeInsets.zero,
  Future<void> Function(Prefs prefs)? before,
}) async {
  final (prefs, tvs) = await savedTvs(['LG TV']);
  ButtonStore.save(prefs, tvs.first.id, layout ?? ButtonLayout.defaults);
  ButtonStore.setEditingOn(prefs, switchOn);
  await before?.call(prefs);
  final client = LayoutFakeClient(prefs);
  if (shortcuts != null) await client.saveShortcuts(shortcuts);
  await pumpApp(tester, MainScreen(client: client, prefs: prefs),
      size: size, textScale: textScale, fontFamily: fontFamily, padding: padding);
  await settle(tester);
  client.emit(const PresenceReported('Active', null));
  await settle(tester);
  return (client, prefs, tvs.first.id);
}

/// Lets the springs and fades run out. The wiggle never does.
Future<void> _run(WidgetTester tester, [int milliseconds = 700]) async {
  for (var t = 0; t < milliseconds; t += 16) {
    await tester.pump(_frame);
  }
}

BoardController _board(WidgetTester tester) => tester.widget<BoardSurface>(find.byType(BoardSurface)).board;

/// A board that waits to be needed is there too, unseen.
bool get _editorIsOpen =>
    find.byType(BoardSurface).evaluate().any((e) => (e.widget as BoardSurface).board.mode != BoardMode.waiting);

Offset _onScreen(WidgetTester tester, Offset content) =>
    tester.renderObject<RenderBox>(find.byType(BoardSurface)).localToGlobal(content);

BoardCell _cell(WidgetTester tester, String id, {int at = 0}) =>
    _board(tester).cells.values.where((c) => c.button.id == id && !c.exiting).elementAt(at);

Offset _at(WidgetTester tester, String id, {int at = 0}) => _onScreen(tester, _cell(tester, id, at: at).center);

Offset _badge(WidgetTester tester, String id) {
  final cell = _cell(tester, id);
  final corner = cell.size.value / 2 - 5;
  return _onScreen(tester, cell.center - Offset(corner, corner));
}

Future<void> _openEditor(WidgetTester tester) async {
  await tester.tap(find.text('LG TV'));
  await settle(tester);
  await tester.tap(find.text('Edit remote'));
  await tester.pump();
  await _run(tester, 1200);
}

/// Taps a tile of the list, which may be further down the page.
Future<void> _pick(WidgetTester tester, String tile) async {
  await tester.ensureVisible(find.text(tile));
  await tester.pump();
  await tester.tap(find.text(tile));
  await tester.pump();
}

Future<void> _done(WidgetTester tester) async {
  await tester.tap(find.text('Done'));
  await _run(tester, 600);
  await settle(tester);
}

/// Drags from [from] to [to] no faster than a hand would, and stays down unless
/// [lift].
Future<TestGesture> _drag(
  WidgetTester tester,
  Offset from,
  Offset to, {
  bool lift = true,
  Duration hold = Duration.zero,
}) async {
  final gesture = await tester.startGesture(from);
  if (hold > Duration.zero) await tester.pump(hold);
  await _moveTo(tester, gesture, from, to, started: hold);
  if (lift) {
    await gesture.up();
    await _run(tester);
  }
  return gesture;
}

Future<void> _moveTo(
  WidgetTester tester,
  TestGesture gesture,
  Offset from,
  Offset to, {
  Duration started = Duration.zero,
}) async {
  final steps = math.max(4, ((to - from).distance / 8).ceil());
  var stamp = started + const Duration(milliseconds: 100);
  for (var i = 1; i <= steps; i++) {
    stamp += _frame;
    await gesture.moveTo(Offset.lerp(from, to, i / steps)!, timeStamp: stamp);
    await tester.pump(_frame);
  }
  // A still finger: the board looks again by its own clock
  await _run(tester, 300);
}

ButtonLayout _saved(Prefs prefs, String tv) => ButtonStore.load(prefs, tv);

/// Every disc the real remote has laid out, hidden or not.
List<Rect> _discs(WidgetTester tester) {
  final faces = find.descendant(
    of: find.byType(CircleButton),
    matching: find.byWidgetPredicate(
      (w) => w is Container && w.decoration is BoxDecoration && (w.decoration! as BoxDecoration).shape == BoxShape.circle,
    ),
  );
  final pads = find.descendant(
    of: find.byType(TouchpadButton),
    matching: find.byType(Container),
  );
  final ok = find.descendant(of: find.byType(Dpad), matching: faces).evaluate().toSet();
  return [
    for (final face in [...faces.evaluate().where((e) => !ok.contains(e)), ...pads.evaluate()])
      () {
        final box = face.renderObject! as RenderBox;
        return box.localToGlobal(Offset.zero) & box.size;
      }(),
  ];
}

Future<ui.Image> _shot(WidgetTester tester) async {
  final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
  final size = tester.view.physicalSize;
  return (await tester.runAsync(() => layer.toImage(Offset.zero & size)))!;
}

/// How many pixels differ by more than rounding.
Future<int> _different(WidgetTester tester, ui.Image a, ui.Image b) async {
  Future<ByteData> bytes(ui.Image image) async => (await tester.runAsync(() => image.toByteData()))!;
  final first = await bytes(a);
  final second = await bytes(b);
  var count = 0;
  for (var i = 0; i < first.lengthInBytes; i += 4) {
    for (var c = 0; c < 3; c++) {
      if ((first.getUint8(i + c) - second.getUint8(i + c)).abs() > 40) {
        count++;
        break;
      }
    }
  }
  return count;
}

List<Object?> _ticks(WidgetTester tester) {
  final ticks = <Object?>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'HapticFeedback.vibrate') ticks.add(call.arguments);
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  return ticks;
}

/// Five on top, six below, an empty dial place and a button moved round the dial.
final _custom = _layout(
  top: [
    ['power', 'guide', 'keyboard', 'play_pause', 'digit_2'],
  ],
  dial: ['picture_mode:cinema', '', 'input', 'back', 'sound_mode:standard', 'menu'],
  bottom: [
    ['screen_off', 'picture', 'numpad', 'colors', 'sound', 'subtitles'],
  ],
);

final _twoRows = _layout(
  top: [
    ['power', 'touchpad'],
    ['guide', 'info', 'live_tv', 'subtitles', 'exit', 'channel_list'],
  ],
  bottom: [
    ['screen_off', 'picture', 'numpad', 'colors', 'sound'],
    ['digit_1', 'digit_2'],
  ],
);

const _sanFrancisco = 'San Francisco lines';

/// Roboto with the line metrics of the iPhone's own font, which may not be
/// shipped: its lines round to other heights.
ByteData _withIphoneLines(Uint8List font) {
  final data = ByteData.sublistView(font);
  for (var i = 0; i < data.getUint16(4); i++) {
    final record = 12 + 16 * i;
    final table = data.getUint32(record + 8);
    switch (String.fromCharCodes(font, record, record + 4)) {
      case 'hhea':
        data
          ..setInt16(table + 4, 1950)
          ..setInt16(table + 6, -494)
          ..setInt16(table + 8, 0);
      case 'OS/2':
        data
          ..setInt16(table + 68, 1950)
          ..setInt16(table + 70, -494)
          ..setInt16(table + 72, 0)
          ..setUint16(table + 74, 1950)
          ..setUint16(table + 76, 494);
    }
  }
  return data;
}

/// The editor opens with every disc and name where the remote on screen has it.
Future<void> _expectNothingMoves(WidgetTester tester, String reason) async {
  final discs = _discs(tester);
  final texts = [
    for (final e in find.byType(Text).evaluate())
      ((e.widget as Text).data, (e.renderObject! as RenderBox).localToGlobal(Offset.zero)),
  ];
  await _openEditor(tester);
  final board = _board(tester).real;
  final origin = _onScreen(tester, Offset.zero);
  final spots = board.spots.where((s) => s.button.id.isNotEmpty).toList();
  // The editor may have scrolled nothing: it opens where the remote was
  expect(discs.length, spots.length, reason: reason);
  for (final spot in spots) {
    final center = spot.center + origin;
    final disc = discs.reduce(
      (a, b) => (a.center - center).distance <= (b.center - center).distance ? a : b,
    );
    expect((disc.center - center).distance, lessThanOrEqualTo(0.5), reason: '$reason: ${spot.button.id} ${spot.pos}');
    expect(disc.width, closeTo(spot.disc, 0.5), reason: '$reason: ${spot.button.id} width');
    expect(disc.height, closeTo(spot.disc, 0.5), reason: '$reason: ${spot.button.id} height');
    final name = spot.name;
    if (name == null || name.text.trim().isEmpty) continue;
    final corner = Offset(center.dx - spot.nameBox.width / 2, spot.nameTop + origin.dy);
    expect(
      texts.any((t) => t.$1 == name.text && (t.$2 - corner).distance <= 0.5),
      isTrue,
      reason: '$reason: the name of ${spot.button.id} at $corner, have '
          '${texts.where((t) => t.$1 == name.text).map((t) => t.$2).toList()}',
    );
  }
}

Finder _control(String label) => find.byWidgetPredicate((w) => w is Semantics && w.properties.label == label);

/// Everything the remote could have sent the TV.
List<Object> _sent(LayoutFakeClient client) => [
  ...client.pressedKeys,
  ...client.launched,
  ...client.inputCalls,
  ...client.modeCalls,
  ...client.setVolumeCalls,
  ...client.frames,
  if (client.screenOffCalls > 0) 'screen off',
  if (client.powerOffs > 0) 'power off',
];

/// Holds the button called [label] on the remote until the editor is there.
Future<(TestGesture, Offset)> _hold(WidgetTester tester, String label) async {
  final at = tester.getCenter(_control(label));
  final gesture = await tester.startGesture(at);
  await tester.pump(const Duration(milliseconds: 499));
  expect(_editorIsOpen, isFalse, reason: 'not before the long press');
  await tester.pump(const Duration(milliseconds: 2));
  return (gesture, at);
}

/// Carries a held button on, as [_moveTo] does.
Future<void> _carry(WidgetTester tester, TestGesture gesture, Offset from, Offset to) =>
    _moveTo(tester, gesture, from, to, started: const Duration(milliseconds: 500));

Future<void> _lift(WidgetTester tester, TestGesture gesture) async {
  await gesture.up();
  await _run(tester);
}

/// The disc a button has on screen, as the board draws it.
Rect _drawn(WidgetTester tester, String id) {
  final cell = _cell(tester, id);
  final size = cell.size.value * cell.press.value * cell.lift.value * cell.pop.value;
  return Rect.fromCircle(center: _at(tester, id), radius: size / 2);
}

void main() {
  setUpAll(() async {
    // The test font is far wider than a phone's, so fit is judged with Roboto
    final fonts = {
      for (final f in Directory('${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts')
          .listSync()
          .whereType<File>())
        f.uri.pathSegments.last.toLowerCase(): f,
    };
    final loader = FontLoader('Roboto');
    for (final weight in ['regular', 'medium', 'bold']) {
      loader.addFont(Future.value(ByteData.sublistView(fonts['roboto-$weight.ttf']!.readAsBytesSync())));
    }
    await loader.load();
    final sanFrancisco = FontLoader(_sanFrancisco);
    for (final weight in ['regular', 'bold']) {
      sanFrancisco.addFont(Future.value(_withIphoneLines(fonts['roboto-$weight.ttf']!.readAsBytesSync())));
    }
    await sanFrancisco.load();
  });

  setUp(mockPlatform);
  tearDown(() => LayoutStore.fullForNow = null);

  group('slots() against the real remote', () {
    final eight = [for (var i = 0; i < 8; i++) TvApp('app$i', 'App $i')];
    for (final (size, scale, shortcuts) in [
      (const Size(360, 640), 1.0, null),
      (const Size(360, 640), 1.5, null),
      (const Size(390, 844), 1.0, const <TvApp>[]),
      (const Size(402, 874), 1.0, null),
      (const Size(412, 915), 1.3, eight),
      (const Size(430, 932), 1.0, null),
    ]) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()} at text scale $scale', (tester) async {
        for (final layout in [ButtonLayout.defaults, _custom, _twoRows]) {
          await _remote(tester, layout: layout, size: size, textScale: scale, shortcuts: shortcuts);
          await _expectNothingMoves(tester, '$layout');
          await unmount(tester);
          LayoutStore.fullForNow = null;
        }
      });
    }

    for (final font in ['Roboto', _sanFrancisco]) {
      for (final scale in [1.0, 1.1, 1.15, 1.3, 1.5, 1.85]) {
        testWidgets('$font at text scale $scale', (tester) async {
          for (final (name, layout) in [('default', ButtonLayout.defaults), ('custom', _custom), ('two rows', _twoRows)]) {
            final (client, _, _) = await _remote(tester, layout: layout, textScale: scale, fontFamily: font);
            // The level over the pill is an empty line until the TV has told it
            if (layout == _custom) {
              client.volumeListeners.last(const VolumeState(25, false));
              await settle(tester);
              expect(find.text('25'), findsOneWidget);
            }
            await _expectNothingMoves(tester, name);
            await unmount(tester);
          }
        });
      }
    }

    test('no name is ever cut off', () {
      Size measure(String text, double sp, double maxWidth, int? maxLines) => Size(text.length * sp / 2, sp * 1.3);
      const names = [(text: 'Keyboard', short: 'Keys'), (text: 'Subtitles', short: 'Subs'), null];
      expect(fitNames(names, 60, measure).map((n) => (n.text, n.sp)), [('Keyboard', 11.0), ('Subtitles', 11.0), (' ', 11.0)]);
      expect(fitNames(names, 46, measure).map((n) => (n.text, n.sp)), [('Keyboard', 10.0), ('Subtitles', 10.0), (' ', 10.0)]);
      expect(fitNames(names, 36, measure).map((n) => n.text), ['Keyboard', 'Subs', ' ']);
      expect(fitNames(names, 17, measure).map((n) => n.text), [' ', ' ', ' ']);
    });
  });

  for (final (name, layout) in [
    ('the default', ButtonLayout.defaults),
    ('six in a row', _custom),
    ('two rows', _twoRows),
    ('two rows above only', _layout(top: _twoRows.top)),
  ]) {
    testWidgets('$name: nothing jumps on the way in or out', (tester) async {
      await _remote(tester, layout: layout);
      final plain = await _shot(tester);
      await tester.tap(find.text('LG TV'));
      await settle(tester);
      await tester.tap(find.text('Edit remote'));
      // The sheet closes, and the editor follows 80 ms after it starts to
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump(const Duration(milliseconds: 80));
      expect(_editorIsOpen, isTrue);
      final entry = _board(tester);
      final before = [for (final c in entry.cells.values) (c.button.key, c.center, c.size.value)];
      // Every button where it was, the whole way in
      for (var i = 0; i < 40; i++) {
        await tester.pump(_frame);
        for (final (key, center, size) in before) {
          final cell = entry.cells[key]!;
          expect((cell.center - center).distance, lessThanOrEqualTo(1), reason: '${cell.button.id} frame $i');
          expect(cell.size.value, closeTo(size, 1));
        }
      }
      await _run(tester, 600);
      final discs = _discs(tester);
      await tester.tap(find.text('Done'));
      // The last frames of the editor and the first of the remote
      for (var i = 0; i < 40 && _editorIsOpen; i++) {
        await tester.pump(_frame);
      }
      await settle(tester);
      expect(_editorIsOpen, isFalse);
      expect(_discs(tester), discs);
      expect(await _different(tester, plain, await _shot(tester)), lessThan(50));
      await unmount(tester);
    });
  }

  testWidgets('the first frame of the editor is the remote, to the pixel', (tester) async {
    await _remote(tester, layout: _custom);
    final plain = await _shot(tester);
    // From Settings, so nothing lies over the remote when the board appears
    await tester.tap(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'App Settings'));
    await settle(tester);
    await tester.ensureVisible(find.text('Edit remote'));
    await tester.tap(find.text('Edit remote'));
    for (var i = 0; i < 200 && !_editorIsOpen; i++) {
      await tester.pump(_frame);
    }
    final first = await _shot(tester);
    final png = Platform.environment['SHOTS'];
    if (png != null) {
      for (final (name, image) in [('a', plain), ('b', first)]) {
        final bytes = (await tester.runAsync(() => image.toByteData(format: ui.ImageByteFormat.png)))!;
        File('$png/$name.png').writeAsBytesSync(bytes.buffer.asUint8List());
      }
    }
    expect(await _different(tester, plain, first), lessThan(150));
    await _run(tester, 800);
    await _done(tester);
    await unmount(tester);
  });

  testWidgets('a drag puts a button between two others and Done keeps it', (tester) async {
    final (_, prefs, tv) = await _remote(tester);
    final ticks = _ticks(tester);
    await _openEditor(tester);
    final numpad = _at(tester, 'numpad');
    final keyboard = _at(tester, 'keyboard');
    final picture = _at(tester, 'picture');
    final gesture = await _drag(tester, keyboard, Offset((picture.dx + numpad.dx) / 2 + 8, picture.dy + 12), lift: false);
    final board = _board(tester);
    expect(board.dragged!.button.id, 'keyboard');
    // The finger holds it 12 above where it was taken
    expect((_at(tester, 'keyboard') - Offset((picture.dx + numpad.dx) / 2 + 8, picture.dy)).distance, lessThan(2));
    expect(board.target, isA<DropInRow>());
    // The row made room for a sixth and re-centred
    expect((_at(tester, 'picture') - picture).dx, lessThan(-4));
    await gesture.up();
    await _run(tester);
    expect(board.dragged, isNull);
    expect(board.layout.bottom.single, ['screen_off', 'picture', 'keyboard', 'numpad', 'colors', 'sound']);
    expect(board.layout.top.single, ['power', 'touchpad', 'play_pause']);
    expect(_saved(prefs, tv).bottom.single[2], 'keyboard', reason: 'saved on the drop');
    expect(find.byType(BoardSurface), findsOneWidget);
    expect(ticks, containsAll(<Object?>['HapticFeedbackType.mediumImpact', 'HapticFeedbackType.selectionClick']));
    expect(ticks.last, 'HapticFeedbackType.lightImpact');
    await _done(tester);
    expect(_editorIsOpen, isFalse);
    expect(_saved(prefs, tv).bottom.single[2], 'keyboard');
    expect(find.text('Keyboard'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a full row and a filled dial place trade, a dial button leaves its place', (tester) async {
    await _remote(tester, layout: _custom);
    await _openEditor(tester);
    final board = _board(tester);

    final guide = _at(tester, 'guide');
    var gesture = await _drag(tester, guide, _at(tester, 'sound') + const Offset(0, 12), lift: false);
    expect(board.target, isA<DropTrade>());
    await _run(tester, 100);
    expect(_cell(tester, 'sound').trade.value, closeTo(1, 0.01));
    expect((_at(tester, 'sound') - _onScreen(tester, board.places.of(_cell(tester, 'sound').button.key)!.center)).distance, lessThan(1), reason: 'the partner waits for the drop');
    await gesture.up();
    await _run(tester);
    expect(board.layout.bottom.single[4], 'guide');
    expect(board.layout.top.single[1], 'sound');

    // Round the dial: onto another one trades
    final menu = _at(tester, 'menu');
    gesture = await _drag(tester, menu, _at(tester, 'input') + const Offset(0, 12));
    expect(board.layout.dial[2], 'menu');
    expect(board.layout.dial[5], 'input');

    // And out into a row leaves the place empty
    final back = _at(tester, 'back');
    await _drag(tester, back, _at(tester, 'keyboard') + const Offset(-24, 12));
    expect(board.layout.dial[3], '');
    expect(board.layout.top.single, contains('back'));
    expect(board.marks.keys, contains('dial:3'));
    await _done(tester);
    await unmount(tester);
  });

  testWidgets('dropped on nothing, by a second finger or a switch of app: nothing changes', (tester) async {
    final (_, prefs, tv) = await _remote(tester);
    await _openEditor(tester);
    final board = _board(tester);
    final ticks = _ticks(tester);
    final keyboard = _at(tester, 'keyboard');

    var gesture = await _drag(tester, keyboard, const Offset(200, 40), lift: false);
    expect(board.target, const DropHome());
    ticks.clear();
    await gesture.up();
    await _run(tester);
    expect(board.layout.sameIds(ButtonLayout.defaults), isTrue);
    expect(ticks, isEmpty);
    expect(find.textContaining('removed'), findsNothing);

    // A second finger on a minus, and on Done
    gesture = await _drag(tester, keyboard, keyboard + const Offset(60, 200), lift: false);
    final second = await tester.startGesture(_badge(tester, 'mute'), pointer: 7);
    await second.up();
    await tester.tapAt(tester.getCenter(find.text('Done')), pointer: 8);
    await _run(tester, 200);
    expect(board.editing, isTrue);
    expect(board.dragged, isNotNull);
    expect(board.layout.ids, contains('mute'));

    // The home gesture, then back again
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _run(tester);
    await gesture.cancel();
    await _run(tester, 200);
    expect(board.editing, isTrue);
    expect(board.dragged, isNull);
    expect(board.layout.sameIds(ButtonLayout.defaults), isTrue);
    expect((_at(tester, 'keyboard') - keyboard).distance, lessThan(1));
    expect(_saved(prefs, tv), ButtonLayout.defaults);
    await _done(tester);
    await unmount(tester);
  });

  testWidgets('a finger resting or shaking on a line changes its mind once at most', (tester) async {
    await _remote(tester);
    await _openEditor(tester);
    final board = _board(tester);
    final screenOff = _at(tester, 'screen_off');
    final picture = _at(tester, 'picture');
    final numpad = _at(tester, 'numpad');
    // Halfway between two places of the row it is in
    final line = Offset.lerp(picture, numpad, 0.5)! + const Offset(0, 12);
    final gesture = await _drag(tester, screenOff, line, lift: false);
    final seen = <DropTarget?>{board.target};
    var changes = 0;
    var last = board.target;
    void look() {
      if (board.target != last) changes++;
      last = board.target;
      seen.add(last);
    }

    for (var i = 0; i < 190; i++) {
      await tester.pump(_frame);
      look();
    }
    expect(changes, 0);
    var stamp = const Duration(seconds: 10);
    for (var i = 0; i < 20; i++) {
      stamp += const Duration(milliseconds: 50);
      await gesture.moveTo(line + Offset(i.isEven ? 5 : -5, 0), timeStamp: stamp);
      await tester.pump(const Duration(milliseconds: 50));
      look();
    }
    expect(changes, lessThanOrEqualTo(1));
    await gesture.up();
    await _run(tester);
    await _done(tester);
    await unmount(tester);
  });

  testWidgets('a fast swipe across the remote opens no gap on the way', (tester) async {
    await _remote(tester);
    await _openEditor(tester);
    final board = _board(tester);
    final from = _at(tester, 'screen_off');
    final to = _at(tester, 'keyboard') + const Offset(0, 12);
    final gesture = await tester.startGesture(from);
    final seen = <DropTarget?>[];
    for (var i = 1; i <= 8; i++) {
      await gesture.moveTo(Offset.lerp(from, to, i / 8)!, timeStamp: _frame * i);
      await tester.pump(_frame);
      seen.add(board.target);
    }
    expect(seen.whereType<DropInRow>().where((t) => t.pos.zone == Zone.bottom), isEmpty);
    expect(seen.whereType<DropTrade>(), isEmpty);
    expect(seen.take(6).whereType<DropInRow>(), isEmpty);
    await gesture.up();
    await _run(tester);
    // Let go, it is decided at once
    expect(board.layout.top.single, contains('screen_off'));
    await _done(tester);
    await unmount(tester);
  });

  testWidgets('a thrown drop carries on, can be caught, and both of a long trade arrive together', (tester) async {
    await _remote(tester, layout: _custom);
    await _openEditor(tester);
    final board = _board(tester);

    // Still moving as it is let go
    final keyboard = _cell(tester, 'keyboard');
    final from = _at(tester, 'keyboard');
    var gesture = await tester.startGesture(from);
    for (var i = 1; i <= 12; i++) {
      await gesture.moveTo(from + Offset(0, i * 12), timeStamp: _frame * i);
      await tester.pump(_frame);
    }
    final released = keyboard.center;
    await gesture.up();
    await tester.pump(_frame);
    await tester.pump(_frame);
    expect(keyboard.center.dy, greaterThan(released.dy), reason: 'it goes on before it turns for home');

    // Caught on the way, it does not jump
    final flying = _onScreen(tester, keyboard.center);
    gesture = await tester.startGesture(flying);
    await gesture.moveTo(flying + const Offset(0, 9));
    expect((_onScreen(tester, keyboard.center) - flying).distance, lessThan(1));
    expect(board.dragged, keyboard);
    await gesture.up();
    await _run(tester);

    // Onto the full bottom row from the top one, which sends the partner far
    // further than 250
    final sound = _cell(tester, 'sound');
    final guide = _cell(tester, 'guide');
    final trade = await _drag(tester, _at(tester, 'guide'), _at(tester, 'sound') + const Offset(16, 24), lift: false);
    await trade.up();
    double left(BoardCell cell) => (cell.center - Offset(cell.x.target, cell.y.target)).distance;
    final way = {for (final cell in [sound, guide]) cell: left(cell)};
    expect(way[sound], greaterThan(250));
    final arrived = <BoardCell, int>{};
    for (var i = 0; i < 60; i++) {
      await tester.pump(_frame);
      // Each counts as there with a tenth of its own way left
      for (final cell in [sound, guide]) {
        if (left(cell) <= way[cell]! / 10) arrived.putIfAbsent(cell, () => i);
      }
    }
    expect(board.layout.bottom.single[4], 'guide');
    expect((arrived[sound]! - arrived[guide]!).abs() * 16, lessThanOrEqualTo(50));
    await _done(tester);
    await unmount(tester);
  });

  testWidgets('a back swipe held halfway and let go leaves everything where it was', (tester) async {
    Future<void> swipe(String method, [double progress = 0]) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemChannels.backGesture.name,
        SystemChannels.backGesture.codec.encodeMethodCall(
          MethodCall(
            method,
            method == 'cancelBackGesture'
                ? null
                : {'touchOffset': <double>[0, 300], 'progress': progress, 'swipeEdge': 0},
          ),
        ),
        (_) {},
      );
      await _run(tester, 100);
    }

    await _remote(tester);
    await _openEditor(tester);
    final board = _board(tester);
    final places = [for (final c in board.cells.values) c.center];
    final veil = board.veilLevel.value;
    await swipe('startBackGesture');
    await swipe('updateBackGestureProgress', 0.6);
    expect(board.veilLevel.value, lessThan(veil));
    expect(board.cells.values.every((c) => c.angle.abs() < 0.02), isTrue);
    expect([for (final c in board.cells.values) c.center], places);
    await swipe('cancelBackGesture');
    await _run(tester, 500);
    expect(board.veilLevel.value, closeTo(veil, 0.01));
    expect(board.editing, isTrue);
    await swipe('startBackGesture');
    await swipe('commitBackGesture');
    await _run(tester, 700);
    await settle(tester);
    expect(_editorIsOpen, isFalse);
    await unmount(tester);
  });

  testWidgets('minus, Undo, and a second tap on the same spot takes only what was aimed at', (tester) async {
    final (_, prefs, tv) = await _remote(tester);
    await _openEditor(tester);
    final board = _board(tester);
    expect(_cell(tester, 'power').badge.target, 0);
    final spot = _badge(tester, 'screen_off');
    for (var i = 0; i < 5; i++) {
      await tester.tapAt(spot);
      await tester.pump(const Duration(milliseconds: 40));
    }
    await _run(tester);
    expect(board.layout.bottom.single, ['picture', 'numpad', 'colors', 'sound']);
    expect(find.text('Screen Off removed'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await _run(tester);
    expect(board.layout.sameIds(ButtonLayout.defaults), isTrue);

    // Round the dial nothing closes up
    final input = _at(tester, 'input');
    await tester.tapAt(_badge(tester, 'mute'));
    await _run(tester);
    expect(board.layout.dial[1], '');
    expect(_at(tester, 'input'), input);
    await _done(tester);
    expect(_saved(prefs, tv).dial[1], '');
    await unmount(tester);
  });

  testWidgets('a number has its name under it, and is read out once', (tester) async {
    final semantics = tester.ensureSemantics();
    await _remote(
      tester,
      layout: _layout(
        top: [
          ['power', 'touchpad', 'digit_2', 'play_pause'],
        ],
        dial: ['digit_7', 'mute', 'input', 'back', 'media', 'menu'],
      ),
    );
    for (final word in ['Two', 'Seven']) {
      expect(find.text(word), findsOneWidget);
      expect(find.bySemanticsLabel(word), findsNothing);
    }
    expect(find.bySemanticsLabel('2'), findsOneWidget);
    final under = tester.getCenter(find.text('Two'));
    expect(under.dy, moreOrLessEquals(tester.getCenter(find.text('Power')).dy, epsilon: 0.6));

    await _openEditor(tester);
    expect(tester.getCenter(find.text('Two').last), offsetMoreOrLessEquals(under, epsilon: 0.6));
    await tester.tapAt(_badge(tester, 'digit_2'));
    await _run(tester);
    expect(find.text('Two removed'), findsOneWidget);
    await _done(tester);
    semantics.dispose();
    await unmount(tester);
  });

  testWidgets('the app shortcuts give way to one plain row in the middle of their space', (tester) async {
    for (final count in [1, 4]) {
      await _remote(tester, shortcuts: [for (var i = 0; i < count; i++) TvApp('app$i', 'App $i')]);
      final discs = _discs(tester);
      final row = find.byType(ShortcutsRow);
      final space = tester.getRect(row);
      double shown() =>
          tester.widget<FadeTransition>(find.ancestor(of: row, matching: find.byType(FadeTransition)).first).opacity.value;
      expect(shown(), 1);
      await _openEditor(tester);
      final panel = find.ancestor(of: find.text('App shortcuts'), matching: find.byType(Material)).first;
      expect(tester.getSize(panel).height, 52);
      expect(tester.getCenter(panel).dy, closeTo(space.center.dy, 0.5), reason: '$count in ${space.height}');
      expect(shown(), 0);
      expect(_discs(tester), discs, reason: 'no button moves');
      await _done(tester);
      expect(shown(), 1);
      await unmount(tester);
    }
  });

  testWidgets('extra rows are closed before the editor hands the remote back', (tester) async {
    for (final size in [const Size(402, 874), const Size(360, 640)]) {
      await _remote(tester, size: size);
      final discs = _discs(tester);
      await _openEditor(tester);
      await tester.ensureVisible(find.text('More rows'));
      await tester.tap(find.text('More rows'));
      await _run(tester, 900);
      final board = _board(tester);
      expect(board.marks.keys, containsAll(['row:top1', 'row:bottom1']));
      await tester.tap(find.text('Done'));
      var last = <String, Offset>{};
      for (var i = 0; i < 80 && _editorIsOpen; i++) {
        last = {for (final c in board.cells.values) c.button.id: _onScreen(tester, c.center)};
        await tester.pump(_frame);
      }
      expect(_editorIsOpen, isFalse);
      // The frame before the swap already had every button where the remote has it
      for (final disc in _discs(tester)) {
        final nearest = last.values.map((c) => (c - disc.center).distance).reduce(math.min);
        expect(nearest, lessThan(1), reason: '$size $disc');
      }
      expect(_discs(tester).length, discs.length);
      await unmount(tester);
    }
  });

  testWidgets('Cancel puts back three changes, Reset goes to default, More rows adds and drops rows', (tester) async {
    final (_, prefs, tv) = await _remote(tester, layout: _custom);
    await _openEditor(tester);
    var board = _board(tester);
    final places = {for (final c in board.cells.values) c.button.key: c.center};
    await tester.tapAt(_badge(tester, 'guide'));
    await _run(tester);
    await tester.tapAt(_badge(tester, 'numpad'));
    await _run(tester);
    await _drag(tester, _at(tester, 'keyboard'), _at(tester, 'menu') + const Offset(0, 12));
    expect(board.changed, isTrue);
    await tester.tap(find.text('Cancel'));
    for (var i = 0; i < 25; i++) {
      await tester.pump(_frame);
      // Nobody doubled, nobody missing
      expect(board.cells.values.where((c) => !c.exiting).length, places.length);
    }
    for (final MapEntry(:key, :value) in places.entries) {
      expect((board.cells[key]!.x.target - value.dx).abs(), lessThan(0.5));
      expect((board.cells[key]!.y.target - value.dy).abs(), lessThan(0.5));
    }
    await _run(tester, 600);
    expect(_editorIsOpen, isFalse);
    expect(_saved(prefs, tv).sameIds(_custom), isTrue);

    await _openEditor(tester);
    board = _board(tester);
    await tester.tap(find.text('More rows'));
    await _run(tester);
    expect(board.moreRows, isTrue);
    expect(board.marks.keys, containsAll(['row:top1', 'row:bottom1']));
    expect(find.text(moreRowsWarning), findsOneWidget);
    // A button into the new row
    await _drag(tester, _at(tester, 'keyboard'), _onScreen(tester, board.marks['row:bottom1']!.center) + const Offset(0, 12));
    expect(board.layout.bottom.length, 2);
    expect(board.layout.bottom.last, ['keyboard']);
    await tester.tap(find.text('More rows'));
    await _run(tester);
    expect(board.layout.bottom.last, ['keyboard'], reason: 'a row with buttons stays');
    expect(board.marks.keys, isNot(contains('row:top1')));
    await tester.tap(find.text('Reset to default'));
    await _run(tester, 1000);
    expect(board.layout.sameIds(ButtonLayout.defaults), isTrue);
    expect(find.text('The normal remote is back'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await _run(tester, 1000);
    expect(board.layout.bottom.last, ['keyboard']);
    await _done(tester);
    await unmount(tester);
  });

  testWidgets('tapping swaps, a plus adds, and Back keeps it with a way back', (tester) async {
    final (_, prefs, tv) = await _remote(tester);
    await _openEditor(tester);
    final board = _board(tester);
    final where = _at(tester, 'touchpad');
    await tester.tapAt(where);
    await settle(tester);
    expect(find.text('Swap Touchpad'), findsOneWidget);
    await _pick(tester, 'Power');
    await _run(tester, 1200);
    expect(board.layout.top.single, ['power', 'power', 'keyboard', 'play_pause']);
    expect((_at(tester, 'power', at: 1) - where).distance, lessThan(1));

    await tester.tapAt(_onScreen(tester, board.marks['plus:top0']!.center));
    await settle(tester);
    expect(find.text('Add a button'), findsOneWidget);
    await _pick(tester, 'Home');
    await _pick(tester, 'Back');
    await _pick(tester, 'Menu');
    expect(find.text('This row is full. Six is the most.'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    await _run(tester, 1500);
    expect(board.layout.top.single, ['power', 'power', 'keyboard', 'play_pause', 'home', 'back']);
    expect(board.marks.containsKey('plus:top0'), isFalse, reason: 'a full row has no plus');

    await tester.binding.handlePopRoute();
    await _run(tester, 700);
    await settle(tester);
    expect(_editorIsOpen, isFalse);
    expect(_saved(prefs, tv).top.single.length, 6);
    expect(find.text('Remote changed'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await _run(tester, 1000);
    await settle(tester);
    expect(_saved(prefs, tv), ButtonLayout.defaults);
    await unmount(tester);
  });

  testWidgets('a swap low on a small remote is played in view, with its name', (tester) async {
    final (_, prefs, tv) = await _remote(tester, size: const Size(360, 640));
    await _openEditor(tester);
    await tester.tapAt(_at(tester, 'picture'));
    await _run(tester, 1200);
    await _pick(tester, 'Guide');
    BoardCell? cell;
    for (var t = 0; t < 400 && cell == null; t += 16) {
      await tester.pump(_frame);
      if (_editorIsOpen) cell = _board(tester).cells.values.where((c) => c.button.id == 'guide').firstOrNull;
    }
    final page = find.text('Swap Picture', skipOffstage: false);
    while (cell!.swap.value == 0) {
      expect(cell.name!.text, 'Picture');
      await tester.pump(_frame);
    }
    final low = _onScreen(tester, cell.center).dy + cell.size.value / 2;
    expect(low, lessThan(640));
    expect(page.evaluate().isEmpty || tester.getTopLeft(page).dy > low, isTrue);
    await _run(tester, 100);
    expect(cell.name!.text, 'Guide');
    await _run(tester, 900);
    expect(_saved(prefs, tv).bottom.single, contains('guide'));
    await _done(tester);
    await unmount(tester);
  });

  group('holding a button', () {
    testWidgets('picks it up where it is, and letting go leaves the editor with nothing changed or sent', (
      tester,
    ) async {
      final (client, prefs, tv) = await _remote(tester);
      final ticks = _ticks(tester);
      // A tap is sent the moment the finger lifts
      await tester.tap(_control('Screen Off'));
      expect(client.screenOffCalls, 1);
      await _run(tester, 300);
      client.screenOffCalls = 0;
      ticks.clear();

      final disc = find.descendant(of: _control('Screen Off'), matching: find.byType(PointerRipple));
      final scale = find.descendant(of: _control('Screen Off'), matching: find.byType(ScaleTransition));
      final gesture = await tester.startGesture(tester.getCenter(_control('Screen Off')));
      var was = 1.0;
      for (var t = 0; t < 496; t += 16) {
        await tester.pump(_frame);
        was = tester.widget<ScaleTransition>(scale).scale.value;
      }
      expect(_editorIsOpen, isFalse);
      final before = tester.getRect(disc);
      await tester.pump(_frame);
      // The first frame: one button, where it was and as large as it was
      final board = _board(tester);
      expect(board.editing, isTrue);
      expect(board.dragged, _cell(tester, 'screen_off'));
      expect(find.byType(BoardLift), findsOneWidget);
      expect((_at(tester, 'screen_off') - tester.getCenter(_control('Screen Off'))).distance, lessThan(0.5));
      expect(_drawn(tester, 'screen_off').width, closeTo(before.width, 4));
      expect(_drawn(tester, 'screen_off').width / 56, closeTo(was, 0.08));
      expect(_cell(tester, 'screen_off').glow.value, greaterThan(0.5), reason: 'the ripple goes over');
      expect(tester.widget<Visibility>(find.ancestor(of: disc, matching: find.byType(Visibility)).first).visible, isFalse);
      expect(ticks, ['HapticFeedbackType.heavyImpact']);

      var width = _drawn(tester, 'screen_off').width;
      for (var i = 0; i < 6; i++) {
        await tester.pump(_frame);
        final now = _drawn(tester, 'screen_off').width;
        expect(now, greaterThanOrEqualTo(width - 0.5), reason: 'the press flows into the lift');
        width = now;
      }
      await _run(tester, 900);
      expect(width, greaterThan(56));
      final held = _cell(tester, 'screen_off');
      expect(held.lift.value, closeTo(BoardMotion.lift, 0.01));
      expect(board.wiggle.value, 0, reason: 'nothing else wiggles while it is held');
      expect(held.badge.value, 0);
      expect(_cell(tester, 'home').badge.value, closeTo(1, 0.01));
      expect(board.marks.keys, contains('plus:top0'));

      await _lift(tester, gesture);
      await _run(tester, 600);
      expect(board.editing, isTrue);
      expect(board.dragged, isNull);
      expect(held.lift.value, 1);
      expect(board.changed, isFalse);
      expect(_saved(prefs, tv), ButtonLayout.defaults);
      expect(_sent(client), isEmpty);
      expect(find.textContaining('Swap '), findsNothing);
      expect(ticks, ['HapticFeedbackType.heavyImpact']);
      expect(board.wiggle.value, 1);
      await _done(tester);
      expect(_editorIsOpen, isFalse);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.text('Remote changed'), findsNothing);
      await unmount(tester);
    });

    testWidgets('is built ahead while the finger rests there, unseen, and gone again without a hold', (tester) async {
      final semantics = tester.ensureSemantics();
      final (client, _, _) = await _remote(tester);
      final at = tester.getCenter(_control('Home'));
      final read = find.bySemanticsLabel('Home').evaluate().length;
      final tap = await tester.startGesture(at);
      await tester.pump(const Duration(milliseconds: 99));
      expect(find.byType(BoardSurface), findsNothing);
      await tester.pump(const Duration(milliseconds: 2));
      expect(_board(tester).mode, BoardMode.waiting);
      expect(find.bySemanticsLabel('Home'), findsNWidgets(read));
      expect(find.text('Done').hitTestable(), findsNothing);
      await tap.up();
      await _run(tester);
      expect(find.byType(BoardSurface), findsNothing);
      expect(_sent(client), hasLength(1));

      final gesture = await tester.startGesture(at);
      await tester.pump(const Duration(milliseconds: 101));
      final board = _board(tester);
      await tester.pump(const Duration(milliseconds: 398));
      expect(_editorIsOpen, isFalse);
      await tester.pump(const Duration(milliseconds: 2));
      expect(_board(tester), same(board));
      expect(_editorIsOpen, isTrue);
      expect(board.dragged?.button.id, 'home');
      await _lift(tester, gesture);
      await _done(tester);
      semantics.dispose();
      await unmount(tester);
    });

    testWidgets('drags Keyboard to between Picture and Numpad in one gesture', (tester) async {
      final (client, prefs, tv) = await _remote(tester);
      final picture = tester.getCenter(_control('Picture Mode'));
      final numpad = tester.getCenter(_control('Numpad'));
      final (gesture, from) = await _hold(tester, 'Keyboard');
      final board = _board(tester);
      final to = Offset((picture.dx + numpad.dx) / 2, picture.dy + BoardMotion.rise);
      // Under the finger all the way, on to the next frame after the hold
      await _carry(tester, gesture, from, to);
      expect((_at(tester, 'keyboard') - (to - const Offset(0, BoardMotion.rise))).distance, lessThan(1));
      expect(board.target, isA<DropInRow>());
      expect(_at(tester, 'picture').dx, lessThan(_at(tester, 'keyboard').dx));
      expect(_at(tester, 'numpad').dx - _at(tester, 'picture').dx, greaterThan(numpad.dx - picture.dx));
      await _lift(tester, gesture);
      await _run(tester, 600);
      expect(board.editing, isTrue);
      expect(_saved(prefs, tv).bottom.single, ['screen_off', 'picture', 'keyboard', 'numpad', 'colors', 'sound']);
      expect(_saved(prefs, tv).top.single, ['power', 'touchpad', 'play_pause']);
      expect(_sent(client), isEmpty);
      await unmount(tester);
    });

    testWidgets('in a full row trades, and round the dial leaves its place', (tester) async {
      final (client, prefs, tv) = await _remote(tester, layout: _custom);
      var (gesture, from) = await _hold(tester, 'Numpad');
      expect(_board(tester).dragged!.button.id, 'numpad');
      final sound = _at(tester, 'sound') + const Offset(0, 12);
      await _carry(tester, gesture, from, sound);
      expect(_board(tester).target, isA<DropInRow>());
      await _lift(tester, gesture);
      // The row it came from is not full while it is in the air, so the others slide
      expect(_saved(prefs, tv).bottom.single, ['screen_off', 'picture', 'colors', 'sound', 'numpad', 'subtitles']);
      await _done(tester);

      (gesture, from) = await _hold(tester, 'Input Source');
      expect(_board(tester).dragged!.button.id, 'input');
      await _carry(tester, gesture, from, _at(tester, 'guide') + const Offset(30, 12));
      await _lift(tester, gesture);
      expect(_saved(prefs, tv).dial[2], '');
      expect(_saved(prefs, tv).top.single, contains('input'));
      expect(_sent(client), isEmpty);
      await unmount(tester);
    });

    testWidgets('is put back by a second finger, the app being left or a cancelled touch', (tester) async {
      final (client, prefs, tv) = await _remote(tester);
      final picture = tester.getCenter(_control('Picture Mode'));
      for (final way in ['finger', 'app', 'cancel']) {
        final (gesture, from) = await _hold(tester, 'Keyboard');
        final board = _board(tester);
        final home = _cell(tester, 'keyboard');
        await _carry(tester, gesture, from, picture);
        expect(board.target, isNot(isA<DropHome>()), reason: way);
        if (way == 'finger') {
          final other = await tester.startGesture(_at(tester, 'sound'), pointer: 9);
          await _run(tester, 200);
          await other.up();
        } else if (way == 'app') {
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          await tester.pump(_frame);
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        } else {
          await gesture.cancel();
        }
        await _run(tester);
        expect(board.dragged, isNull, reason: way);
        expect(board.editing, isTrue, reason: way);
        expect(board.changed, isFalse, reason: way);
        expect(home.x.value, home.x.target, reason: way);
        expect(home.lift.value, 1, reason: way);
        // The finger that held it no longer has a say
        if (way != 'cancel') {
          await gesture.moveTo(from);
          await gesture.moveTo(picture);
          await _run(tester, 200);
          expect(board.dragged, isNull, reason: way);
          await gesture.up();
        }
        await _run(tester, 600);
        expect(find.textContaining('Swap '), findsNothing, reason: way);
        await _done(tester);
        expect(_saved(prefs, tv), ButtonLayout.defaults, reason: way);
      }
      expect(_sent(client), isEmpty);
      await unmount(tester);
    });

    testWidgets('with a finger already down on another button picks nothing up, and sends nothing', (tester) async {
      final (client, _, _) = await _remote(tester);
      final first = await tester.startGesture(tester.getCenter(_control('Keyboard')));
      await tester.pump(const Duration(milliseconds: 100));
      final second = await tester.startGesture(tester.getCenter(_control('Screen Off')), pointer: 9);
      await tester.pump(const Duration(milliseconds: 401));
      expect(_board(tester).editing, isTrue);
      expect(_board(tester).dragged, isNull);
      await second.up();
      await first.up();
      await _run(tester, 900);
      expect(_sent(client), isEmpty);
      await _done(tester);
      await unmount(tester);
    });

    testWidgets('moved before the long press, it is as it always was', (tester) async {
      final (client, _, _) = await _remote(tester);
      final gesture = await tester.startGesture(tester.getCenter(_control('Screen Off')));
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.moveBy(const Offset(0, 60));
      await _run(tester, 600);
      await gesture.up();
      await _run(tester, 300);
      expect(_editorIsOpen, isFalse);
      expect(_sent(client), isEmpty);
      // Let go just before it takes: one command
      final late = await tester.startGesture(tester.getCenter(_control('Screen Off')));
      await tester.pump(const Duration(milliseconds: 450));
      await late.up();
      await _run(tester, 300);
      expect(_editorIsOpen, isFalse);
      expect(client.screenOffCalls, 1);
      await unmount(tester);
    });

    testWidgets('Back keeps its own hold, and so do Menu and Touchpad wherever they sit', (tester) async {
      final (client, _, _) = await _remote(
        tester,
        layout: _layout(
          top: [
            ['power', 'menu', 'keyboard', 'play_pause', 'back'],
          ],
          dial: ['home', 'mute', 'input', 'guide', 'media', 'touchpad'],
        ),
      );
      for (final label in ['Back', 'Settings']) {
        await tester.longPress(_control(label));
        await _run(tester, 300);
        expect(_editorIsOpen, isFalse, reason: label);
      }
      expect(client.pressedKeys, ['EXIT', 'HOME']);
      final pad = find.byType(TouchpadButton);
      final held = await tester.startGesture(tester.getCenter(pad));
      await _run(tester, 900);
      expect(_editorIsOpen, isFalse);
      await held.up();
      await unmount(tester);
    });

    testWidgets('holds Power where it has no hold of its own: it moves, and never goes', (tester) async {
      final (client, prefs, tv) = await _remote(tester);
      final (gesture, from) = await _hold(tester, 'Power');
      final board = _board(tester);
      expect(board.dragged!.button.id, 'power');
      await _carry(tester, gesture, from, const Offset(200, 60));
      await _lift(tester, gesture);
      expect(board.layout, ButtonLayout.defaults);
      expect(board.canRemove(_cell(tester, 'power')), isFalse);
      expect(_cell(tester, 'power').badge.value, 0);
      await _drag(tester, _at(tester, 'power'), _at(tester, 'touchpad') + const Offset(30, 12));
      expect(_saved(prefs, tv).top.single[1], 'power');
      expect(_sent(client), isEmpty);
      await unmount(tester);
    });

    testWidgets('Back right after an unwanted hold leaves without a message', (tester) async {
      await _remote(tester);
      final (gesture, _) = await _hold(tester, 'Keyboard');
      await _lift(tester, gesture);
      await tester.binding.handlePopRoute();
      await _run(tester, 700);
      await settle(tester);
      expect(_editorIsOpen, isFalse);
      expect(find.text('Remote changed'), findsNothing);
      expect(find.text('Undo'), findsNothing);
      await unmount(tester);
    });

    testWidgets('on a small phone the page stays where it was scrolled to', (tester) async {
      await _remote(tester, size: const Size(360, 640), textScale: 1.5);
      final scroll = tester.widget<SingleChildScrollView>(find.byType(SingleChildScrollView).first).controller!;
      expect(scroll.position.maxScrollExtent, greaterThan(20));
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pump();
      final was = scroll.offset;
      final (gesture, from) = await _hold(tester, 'Screen Off');
      for (var i = 0; i < 60; i++) {
        await tester.pump(_frame);
        expect(scroll.offset, was, reason: 'frame $i');
      }
      expect((_at(tester, 'screen_off') - (from - const Offset(0, BoardMotion.rise))).distance, lessThan(1));
      await _lift(tester, gesture);
      expect(scroll.offset, was);
      await _done(tester);
      await unmount(tester);
    });

    testWidgets('a screen reader opens the editor on that button', (tester) async {
      final semantics = tester.ensureSemantics();
      final focused = <int>[];
      tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(SystemChannels.accessibility, (
        message,
      ) async {
        final data = message! as Map<Object?, Object?>;
        if (data['type'] == 'focus') focused.add(data['nodeId']! as int);
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
          SystemChannels.accessibility,
          null,
        ),
      );
      final (client, _, _) = await _remote(tester);
      final node = tester.getSemantics(_control('Keyboard'));
      expect(node.hintOverrides?.onLongPressHint, 'Edit remote');
      final actions = [
        for (final id in node.getSemanticsData().customSemanticsActionIds ?? <int>[])
          CustomSemanticsAction.getAction(id)!.label,
      ];
      expect(actions, contains('Edit remote'));
      node.owner!.performAction(node.id, ui.SemanticsAction.longPress);
      await tester.pump();
      await _run(tester, 900);
      expect(_board(tester).editing, isTrue);
      expect(_board(tester).dragged, isNull);
      expect(focused, hasLength(1));
      SemanticsNode? target;
      bool visit(SemanticsNode n) {
        if (n.id == focused.single) target = n;
        n.visitChildren(visit);
        return true;
      }

      visit(tester.renderObject(find.byType(BoardSurface)).owner!.semanticsOwner!.rootSemanticsNode!);
      expect(target!.label, startsWith('Keyboard, top row'));
      expect(_sent(client), isEmpty);
      await _done(tester);
      await unmount(tester);
      semantics.dispose();
    });
  });

  testWidgets('switched off there is no way in and the default is shown', (tester) async {
    final (client, _, _) = await _remote(tester, layout: _custom, switchOn: false);
    expect(find.text('Guide'), findsNothing);
    expect(find.text('Touchpad'), findsOneWidget);
    // A hold is only a slow tap
    await tester.longPress(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Screen Off'));
    await _run(tester, 300);
    expect(_editorIsOpen, isFalse);
    expect(client.screenOffCalls, 1);
    await tester.tap(find.text('LG TV'));
    await settle(tester);
    expect(find.text('Edit remote'), findsNothing);
    await unmount(tester);
  });

  testWidgets('locked, a hold sends what it does with the switch off', (tester) async {
    Future<List<Object>> held({required bool switchOn, bool locked = false}) async {
      final (client, prefs, _) = await _remote(
        tester,
        layout: ButtonLayout.defaults,
        switchOn: switchOn,
        before: (prefs) async => ButtonStore.setLocked(prefs, locked),
      );
      for (final label in ['Mute', 'Screen Off', 'Back', 'Power']) {
        await tester.longPress(_control(label));
        await _run(tester, 300);
        expect(_editorIsOpen, isFalse, reason: label);
      }
      final sent = _sent(client);
      await unmount(tester);
      return sent;
    }

    final off = await held(switchOn: false);
    expect(off, isNotEmpty);
    expect(await held(switchOn: true, locked: true), off);
  });

  testWidgets('Lock buttons in Settings closes the ways in from the remote, at once', (tester) async {
    final semantics = tester.ensureSemantics();
    await _remote(tester, layout: _custom);
    Future<void> settings() async {
      await tester.tap(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'App Settings'));
      await settle(tester);
    }

    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await settle(tester);
    }

    for (final locked in [true, false]) {
      await settings();
      await tester.ensureVisible(find.text('Lock buttons'));
      await tester.pump();
      await tester.tap(find.text('Lock buttons'));
      await settle(tester);
      expect(find.text("Holding a button won't open the editor"), findsOneWidget);
      double height(String row) =>
          tester.getSize(find.ancestor(of: find.text(row), matching: find.byType(InkWell)).first).height;
      expect(height('Lock buttons'), height('Edit remote'));
      // The row right above it stays, locked or not
      expect(
        tester.getTopLeft(find.text('Lock buttons')).dy,
        greaterThan(tester.getTopLeft(find.text('Edit remote')).dy),
      );
      await tester.ensureVisible(find.text('Remote layouts'));
      await tester.tap(find.text('Remote layouts'));
      await settle(tester);
      expect(find.byTooltip('Edit remote'), locked ? findsNothing : findsOneWidget);
      await back();
      await back();

      final node = tester.getSemantics(_control('Screen Off'));
      expect(node.hintOverrides?.onLongPressHint, locked ? null : 'Edit remote');
      expect([
        for (final id in node.getSemanticsData().customSemanticsActionIds ?? <int>[])
          CustomSemanticsAction.getAction(id)!.label,
      ], locked ? isNot(contains('Edit remote')) : contains('Edit remote'));
      await tester.tap(find.text('LG TV'));
      await settle(tester);
      expect(find.text('Edit remote'), locked ? findsNothing : findsOneWidget);
      await back();
      final gesture = await tester.startGesture(tester.getCenter(_control('Screen Off')));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      // Nothing is built ahead of a hold that cannot come
      expect(find.byType(BoardSurface), locked ? findsNothing : findsOneWidget);
      await _run(tester, 500);
      expect(_editorIsOpen, !locked);
      await gesture.up();
      await _run(tester);
      if (!locked) await _done(tester);
    }
    await unmount(tester);
    semantics.dispose();
  });

  testWidgets('locked, the row in Settings still opens the editor', (tester) async {
    await _remote(tester, before: (prefs) async => ButtonStore.setLocked(prefs, true));
    await tester.tap(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'App Settings'));
    await settle(tester);
    await tester.ensureVisible(find.text('Edit remote'));
    await tester.tap(find.text('Edit remote'));
    await tester.pump();
    await _run(tester, 1500);
    expect(_board(tester).editing, isTrue);
    await _done(tester);
    await unmount(tester);
  });

  testWidgets('from Settings and the layout chooser the plain remote comes to rest first', (tester) async {
    await _remote(tester, before: (prefs) async {
      LayoutStore.choose(prefs, TvStore.activeId(prefs)!, RemoteLayout.values[1]);
    });
    for (final chooser in [false, true]) {
      LayoutStore.fullForNow = null;
      await tester.tap(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'App Settings'));
      await settle(tester);
      if (chooser) {
        await tester.ensureVisible(find.text('Remote layouts'));
        await tester.tap(find.text('Remote layouts'));
        await settle(tester);
        await tester.tap(find.byTooltip('Edit remote'));
      } else {
        await tester.ensureVisible(find.text('Edit remote'));
        await tester.tap(find.text('Edit remote'));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(_editorIsOpen, isFalse, reason: 'the screen is still on its way out');
      await _run(tester, 1500);
      expect(_board(tester).editing, isTrue);
      expect(LayoutStore.fullForNow, isNotNull);
      await _done(tester);
    }
    await unmount(tester);
  });

  testWidgets('a pad with no Touchpad button left keeps a way back to the arrows', (tester) async {
    await _remote(
      tester,
      layout: ButtonLayout.defaults.remove(const ButtonPos.top(1)),
      before: (prefs) async => prefs.setPadInsteadOfDpad(true),
    );
    expect(find.byType(TouchpadPad), findsOneWidget);
    await tester.tap(find.text('Arrows'));
    await settle(tester);
    expect(find.byType(TouchpadPad), findsNothing);
    expect(find.text('OK'), findsOneWidget);
    // And a tap elsewhere brings the pad back
    await tester.tapAt(const Offset(4, 300));
    await settle(tester);
    expect(find.byType(TouchpadPad), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('with reduced motion nothing travels or wiggles, and everything still works', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(reduceMotion: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final (_, prefs, tv) = await _remote(tester);
    await _openEditor(tester);
    final board = _board(tester);
    expect(board.cells.values.every((c) => c.angle == 0 && c.bob == 0), isTrue);
    await tester.tapAt(_badge(tester, 'picture'));
    await tester.pump(_frame);
    await tester.pump(_frame);
    for (final cell in board.cells.values.where((c) => !c.exiting)) {
      expect((cell.center - board.places.of(cell.button.key)!.center).distance, lessThan(0.5));
      expect(cell.pop.value, 1);
    }
    await _run(tester);
    await _drag(tester, _at(tester, 'keyboard'), _at(tester, 'numpad') + const Offset(0, 12));
    expect(board.layout.bottom.single, contains('keyboard'));
    await _done(tester);
    expect(_saved(prefs, tv).ids, isNot(contains('picture')));
    // A still screen draws nothing
    expect(tester.binding.hasScheduledFrame, isFalse);
    await unmount(tester);
  });

  testWidgets('the wiggle moves neighbours apart, stops in the hand and after half a minute', (tester) async {
    await _remote(tester);
    await _openEditor(tester);
    final board = _board(tester);
    final row = [for (final id in ButtonLayout.defaultBottom) _cell(tester, id)];
    var before = [for (final c in board.cells.values) c.angle];
    var together = 0;
    for (var i = 0; i < 60; i++) {
      await tester.pump(_frame);
      for (var j = 1; j < row.length; j++) {
        if ((row[j].angle - row[j - 1].angle).abs() < 0.001) together++;
      }
      final now = [for (final c in board.cells.values) c.angle];
      for (var k = 0; k < now.length; k++) {
        expect((now[k] - before[k]).abs(), lessThan(0.5 * math.pi / 180 * 2));
      }
      before = now;
    }
    expect(together, lessThan(8));
    final gesture = await _drag(tester, _at(tester, 'keyboard'), _at(tester, 'keyboard') + const Offset(30, 40), lift: false);
    expect(board.cells.values.every((c) => c.angle == 0), isTrue);
    await gesture.up();
    await _run(tester, 900);
    expect(board.cells.values.any((c) => c.angle != 0), isTrue);
    await tester.pump(const Duration(seconds: 31));
    await _run(tester, 400);
    expect(board.cells.values.every((c) => c.angle == 0), isTrue);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await _done(tester);
    await unmount(tester);
  });

  testWidgets('on a small phone with large text the editor scrolls, and a drag scrolls it at the edge', (tester) async {
    await _remote(tester, layout: _twoRows, size: const Size(360, 640), textScale: 1.5);
    await _openEditor(tester);
    final board = _board(tester);
    final scroll = tester.widget<SingleChildScrollView>(find.byType(SingleChildScrollView).first).controller!;
    expect(scroll.position.maxScrollExtent, greaterThan(0));
    expect(scroll.offset, 0);

    // A quick swipe up starting on a button scrolls the page
    await tester.fling(find.byType(BoardSurface), const Offset(0, -200), 800, warnIfMissed: false);
    await _run(tester);
    expect(board.dragged, isNull);
    scroll.jumpTo(0);
    await _run(tester, 100);

    // Held still a moment it is picked up, and the edge scrolls
    final from = _at(tester, 'guide');
    final gesture = await tester.startGesture(from);
    await tester.pump(const Duration(milliseconds: 170));
    expect(board.dragged?.button.id, 'guide');
    await _moveTo(tester, gesture, from, const Offset(180, 625), started: const Duration(milliseconds: 170));
    await _run(tester, 1500);
    expect(scroll.offset, greaterThan(40));
    expect((_onScreen(tester, board.dragged!.center) - const Offset(180, 613)).distance, lessThan(3));
    await gesture.up();
    await _run(tester);
    await _done(tester);
    await unmount(tester);
  });

  testWidgets('an edge the finger is not heading for leaves the page alone', (tester) async {
    await _remote(tester, layout: _twoRows, size: const Size(360, 640), textScale: 1.5);
    final scroll = tester.widget<SingleChildScrollView>(find.byType(SingleChildScrollView).first).controller!;
    scroll.jumpTo(scroll.offset + tester.getCenter(_control('Screen Off')).dy - 605);
    await tester.pump();
    expect(tester.getCenter(_control('Screen Off')).dy, closeTo(605, 1));
    final was = scroll.offset;
    expect(scroll.position.maxScrollExtent - was, greaterThan(20));
    final (gesture, from) = await _hold(tester, 'Screen Off');
    await _run(tester, 1500);
    expect(scroll.offset, was, reason: 'the finger has not moved');
    final up = from - const Offset(0, 14);
    await _carry(tester, gesture, from, up);
    await _run(tester, 1500);
    expect(scroll.offset, was, reason: 'the finger went away from the edge');
    await _carry(tester, gesture, up, from + const Offset(0, 28));
    await _run(tester, 1500);
    expect(scroll.offset, greaterThan(was));
    await _lift(tester, gesture);
    await _done(tester);
    await unmount(tester);
  });

  testWidgets('a screen reader can move and remove', (tester) async {
    final handle = tester.ensureSemantics();
    await _remote(tester);
    await _openEditor(tester);
    final board = _board(tester);
    final node = tester.getSemantics(find.bySemanticsLabel(RegExp('^Keyboard, top row, 3 of 4')));
    final names = [
      for (final id in node.getSemanticsData().customSemanticsActionIds!) CustomSemanticsAction.getAction(id)!.label,
    ];
    expect(names, containsAll(['Move left', 'Move right', 'Move to bottom row', 'Remove']));
    void act(SemanticsNode node, String label) => tester.binding.performSemanticsAction(
      SemanticsActionEvent(
        type: SemanticsAction.customAction,
        viewId: tester.view.viewId,
        nodeId: node.id,
        arguments: CustomSemanticsAction.getIdentifier(CustomSemanticsAction(label: label)),
      ),
    );
    act(node, 'Move left');
    await _run(tester);
    expect(board.layout.top.single, ['power', 'keyboard', 'touchpad', 'play_pause']);
    act(tester.getSemantics(find.bySemanticsLabel(RegExp('^Keyboard, top row, 2 of 4'))), 'Remove');
    await _run(tester);
    expect(board.layout.ids, isNot(contains('keyboard')));
    final power = tester.getSemantics(find.bySemanticsLabel(RegExp('^Power, top row')));
    expect(
      [for (final id in power.getSemanticsData().customSemanticsActionIds!) CustomSemanticsAction.getAction(id)!.label],
      isNot(contains('Remove')),
    );
    await _done(tester);
    handle.dispose();
    await unmount(tester);
  });

  test('a delayed target does not bend or end the motion before it', () {
    final slide = Anim(0)..spring(100, BoardMotion.settle, 0);
    slide.step(0.3);
    slide.spring(300, BoardMotion.settle, 0.3, delay: 0.2);
    expect(slide.target, 300);
    for (var t = 0.3; t < 0.5; t += 0.008) {
      slide.step(t);
      expect(slide.value, lessThanOrEqualTo(100));
    }
    slide.step(1.5);
    expect(slide.value, 300);

    final name = Anim.alpha(1)..fade(0, 0);
    name.fade(1, 0, delay: 0.2);
    name.step(0.15);
    expect(name.value, 0);
    name.step(0.5);
    expect(name.value, 1);
  });

  testWidgets('a row that opens and the one left behind move as one, and nothing overlaps', (tester) async {
    await _remote(tester, layout: _layout(top: [
      ['power', 'guide', 'keyboard', 'play_pause', 'digit_2'],
    ]));
    await _openEditor(tester);
    final board = _board(tester);
    final opening = [for (final id in ['power', 'guide', 'keyboard', 'play_pause', 'digit_2']) _cell(tester, id)];
    final closing = [for (final id in ['screen_off', 'picture', 'colors', 'sound']) _cell(tester, id)];
    final before = {for (final c in [...opening, ...closing]) c: (c.x.value, c.size.value)};
    double share(BoardCell c) => (c.x.value - before[c]!.$1) / (c.x.target - before[c]!.$1);

    final from = _at(tester, 'numpad');
    final to = Offset.lerp(_at(tester, 'guide'), _at(tester, 'keyboard'), 0.5)! + const Offset(0, 12);
    final gesture = await tester.startGesture(from);
    var stamp = const Duration(milliseconds: 100);
    for (var i = 1; i <= 60; i++) {
      stamp += _frame;
      await gesture.moveTo(Offset.lerp(from, to, i / 60)!, timeStamp: stamp);
      await tester.pump(_frame);
    }
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 8));
      for (final row in [opening, closing]) {
        for (var j = 1; j < row.length; j++) {
          final gap = row[j].x.value - row[j - 1].x.value - (row[j].size.value + row[j - 1].size.value) / 2;
          expect(gap, greaterThan(4), reason: '${row[j].button.id} frame $i');
        }
      }
      final shares = [for (final c in [...opening, ...closing]) share(c)];
      if (shares.first >= 0.98) continue;
      for (final s in shares) {
        expect(s, closeTo(shares.first, 0.05));
        expect(s, lessThanOrEqualTo(1));
      }
      final power = opening.first;
      final size = (power.size.value - before[power]!.$2) / (power.size.target - before[power]!.$2);
      expect(size, closeTo(shares.first, 0.05), reason: 'size and place together');
    }
    expect(board.target, const DropInRow(ButtonPos.top(2)));
    expect(share(opening.first), closeTo(1, 0.02));
    await gesture.up();
    await _run(tester);
    await _done(tester);
    await unmount(tester);
  });

  testWidgets('a drag on its way past the dial lights up none of its buttons', (tester) async {
    await _remote(tester);
    await _openEditor(tester);
    final board = _board(tester);
    final from = _at(tester, 'keyboard');
    final to = _at(tester, 'numpad') + const Offset(0, 12);
    final gesture = await tester.startGesture(from);
    final seen = <DropTarget?>{};
    var angle = _cell(tester, 'keyboard').angle;
    var stamp = const Duration(milliseconds: 100);
    // Some 600 a second, under the speed at which nothing is a target
    for (var i = 1; i <= 100; i++) {
      stamp += const Duration(milliseconds: 8);
      await gesture.moveTo(Offset.lerp(from, to, i / 100)!, timeStamp: stamp);
      await tester.pump(const Duration(milliseconds: 8));
      seen.add(board.target);
      // It comes upright in the hand rather than snapping
      final now = _cell(tester, 'keyboard').angle;
      expect((now - angle).abs(), lessThan(0.5 * math.pi / 180));
      angle = now;
    }
    await _run(tester, 300);
    expect(seen.whereType<DropTrade>(), isEmpty);
    expect(board.target, isA<DropInRow>());
    await gesture.up();
    await _run(tester);
    await _done(tester);
    await unmount(tester);
  });

  testWidgets('a slow tap still counts where the editor scrolls, and More rows stays under the finger', (tester) async {
    await _remote(tester, size: const Size(360, 640));
    await _openEditor(tester);
    final board = _board(tester);
    var gesture = await tester.startGesture(_badge(tester, 'mute'));
    await _run(tester, 400);
    await gesture.up(timeStamp: const Duration(milliseconds: 400));
    await _run(tester);
    expect(board.layout.dial[1], '');
    gesture = await tester.startGesture(_at(tester, 'home'));
    await _run(tester, 400);
    await gesture.up(timeStamp: const Duration(milliseconds: 400));
    await _run(tester, 500);
    expect(find.text('Swap Home'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await _run(tester, 7000);

    final scroll = tester.widget<SingleChildScrollView>(find.byType(SingleChildScrollView).first).controller!;
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await _run(tester, 100);
    for (final on in [true, false]) {
      await tester.tap(find.text('More rows'));
      var y = tester.getCenter(find.text('More rows')).dy;
      for (var i = 0; i < 60; i++) {
        await tester.pump(_frame);
        final now = tester.getCenter(find.text('More rows')).dy;
        expect((now - y).abs(), lessThan(8), reason: '$on frame $i');
        expect(now, inInclusiveRange(560, 640));
        y = now;
      }
      expect(board.moreRows, on);
    }
    await _done(tester);
    await unmount(tester);
  });

  testWidgets('a second Power can go again, the last one cannot', (tester) async {
    await _remote(tester);
    await _openEditor(tester);
    final board = _board(tester);
    await tester.tapAt(_at(tester, 'keyboard'));
    await settle(tester);
    await _pick(tester, 'Power');
    await _run(tester, 1200);
    expect(_cell(tester, 'power').badge.value, 1);
    await tester.tapAt(_badge(tester, 'power'));
    await _run(tester);
    expect(board.layout.top.single, ['touchpad', 'power', 'play_pause']);
    expect(_cell(tester, 'power').badge.value, 0);
    expect(board.remove(_cell(tester, 'power').button.key), isFalse);
    await tester.tapAt(_at(tester, 'power'));
    await settle(tester);
    expect(find.text('Swap Power'), findsNothing);
    expect(find.text('Power stays. Drag it to move it.'), findsOneWidget);
    await _done(tester);
    await unmount(tester);
  });

  testWidgets('the wiggle draws every other frame of a fast screen, and none of the remote is read out under it', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _remote(tester);
    expect(find.semantics.byLabel(RegExp('^Volume Up')), findsOne);
    await _openEditor(tester);
    expect(find.semantics.byLabel(RegExp('^Volume Up')), findsNothing);
    var drawn = 0;
    _board(tester).frame.addListener(() => drawn++);
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(microseconds: 8333));
    }
    expect(drawn, inInclusiveRange(50, 65));
    await _done(tester);
    handle.dispose();
    await unmount(tester);
  });

  testWidgets('a screen that changes size takes the editor along', (tester) async {
    await _remote(tester, layout: _custom);
    await _openEditor(tester);
    tester.view.physicalSize = const Size(600, 800);
    await tester.pump();
    await _run(tester, 100);
    final board = _board(tester);
    final places = {for (final c in board.cells.values) c.button.key: _onScreen(tester, c.center)};
    await _done(tester);
    final discs = _discs(tester);
    for (final at in places.values) {
      expect(discs.any((d) => (d.center - at).distance < 1), isTrue, reason: '$at');
    }
    await unmount(tester);
  });

  testWidgets('a TV switched to while the editor leaves keeps its own buttons', (tester) async {
    final (prefs, tvs) = await savedTvs(['LG TV', 'Bedroom']);
    ButtonStore.setEditingOn(prefs, true);
    await pumpApp(tester, MainScreen(client: LayoutFakeClient(prefs), prefs: prefs), size: const Size(402, 874));
    await settle(tester);
    await _openEditor(tester);
    await tester.tapAt(_badge(tester, 'picture'));
    await _run(tester, 100);
    await tester.tap(find.text('Done'));
    await tester.pump(_frame);
    TvStore.switchTo(prefs, tvs.last.id);
    await _run(tester, 800);
    expect(_editorIsOpen, isFalse);
    expect(_saved(prefs, tvs.last.id).sameIds(ButtonLayout.defaults), isTrue);
    expect(_saved(prefs, tvs.first.id).ids, isNot(contains('picture')));
    await unmount(tester);
  });
}
