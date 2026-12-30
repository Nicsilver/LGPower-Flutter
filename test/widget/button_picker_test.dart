import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lgpower/core/prefs.dart';
import 'package:lgpower/net/webos_client.dart';
import 'package:lgpower/ui/buttons/button_picker.dart';
import 'package:lgpower/ui/buttons/picker/pick_tile.dart';
import 'package:lgpower/ui/buttons/picker/picker_model.dart';
import 'package:lgpower/ui/buttons/picker/picker_page.dart';
import 'package:lgpower/ui/buttons/picker/picker_tabs.dart';

import 'layout_harness.dart';

final _apps = <TvApp>[
  const TvApp('youtube.leanback.v4', 'YouTube'),
  const TvApp('netflix', 'Netflix'),
  const TvApp('amazon', 'Amazon Prime Video Kids'),
  const TvApp('com.webos.app.browser', 'Web Browser'),
  for (var i = 1; i <= 80; i++) TvApp('ch$i', 'Channel app $i'),
];

/// A screen that opens the page the way the editor does.
class _Caller {
  _Caller(this.client, this.tv);

  final LayoutFakeClient client;
  final String tv;
  late BuildContext context;
  final onRemote = <String>['power', 'mute'];
  final picks = <(String, String?)>[];
  var full = false;
  var closing = 0;
  var closed = 0;
  var undone = 0;

  PickRequest request(PickMode mode, {bool hasIr = false}) => PickRequest(
    mode: mode,
    onRemote: () => [...onRemote, ...picks.map((p) => p.$1)],
    onPick: (id, [name]) {
      if (full) return PickResult.rowFull;
      picks.add((id, name));
      return PickResult.landed;
    },
    onClosing: () => closing++,
    onClosed: () => closed++,
    onUndo: () {
      undone++;
      picks.removeLast();
    },
    client: client,
    tvId: tv,
    hasIr: hasIr,
    onApps: (_) {},
  );

  Future<void> open(WidgetTester tester, [PickMode mode = const PickAdd(), bool hasIr = false]) async {
    ButtonPicker.open(context, request(mode, hasIr: hasIr));
    await _run(tester, 600);
  }
}

Future<void> _run(WidgetTester tester, [int milliseconds = 500]) async {
  for (var t = 0; t < milliseconds; t += 16) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<_Caller> _caller(
  WidgetTester tester, {
  Size size = const Size(402, 874),
  double textScale = 1,
  List<TvApp>? apps,
  Future<void> Function(Prefs prefs)? before,
}) async {
  PickerModel.forgetSilentTv();
  final (prefs, tvs) = await savedTvs(['Living room']);
  await before?.call(prefs);
  final client = LayoutFakeClient(prefs)..apps = apps ?? _apps;
  final caller = _Caller(client, tvs.first.id);
  await pumpApp(
    tester,
    Builder(
      builder: (context) {
        caller.context = context;
        return const Scaffold(body: Center(child: Text('the remote')));
      },
    ),
    size: size,
    textScale: textScale,
    padding: const EdgeInsets.only(top: 40, bottom: 30),
  );
  return caller;
}

Future<void> _end(WidgetTester tester) async {
  ButtonPicker.cool();
  await unmount(tester);
  await tester.pump(const Duration(seconds: 8));
}

/// The tile (or result row) of one button, wherever on the page it is.
Finder _tile(String id) =>
    find.byWidgetPredicate((w) => w is PickTile && w.place.spec.entry.id == id);

/// The same, among the search results.
Finder _hit(String id) => find.descendant(of: find.byKey(const ValueKey('picker-results')), matching: _tile(id));

Finder _tab(String name) => find.descendant(of: find.byType(PickerTabs), matching: find.text(name));

Future<void> _tap(WidgetTester tester, String id) async {
  await tester.ensureVisible(_tile(id).first);
  await tester.pump();
  await tester.tap(_tile(id).first);
  await _run(tester);
}

bool _checked(WidgetTester tester, String id) =>
    tester.getSemantics(_tile(id).first).label.endsWith('on your remote');

int _lit(WidgetTester tester) =>
    tester.widget<PickerTabs>(find.byType(PickerTabs)).chosen.value.index;

double _scrolled(WidgetTester tester) => tester
    .widget<SingleChildScrollView>(find.byKey(const ValueKey('picker-sections')))
    .controller!
    .offset;

Future<void> _type(WidgetTester tester, String value) async {
  await tester.enterText(find.byType(TextField), value);
  await _run(tester, 300);
}

Future<void> _backGesture(WidgetTester tester, String method, [double progress = 0]) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/backgesture',
    const StandardMethodCodec().encodeMethodCall(
      MethodCall(
        method,
        method == 'startBackGesture' || method == 'updateBackGestureProgress'
            ? <String, Object>{
                'touchOffset': <double>[4, 300],
                'progress': progress,
                'swipeEdge': 0,
              }
            : null,
      ),
    ),
    (_) {},
  );
  await tester.pump();
}

void main() {
  setUpAll(() async {
    mockPlatform();
    // The test font is far wider than a phone's, so fit is judged with Roboto
    final fonts = {
      for (final f in Directory('${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts')
          .listSync()
          .whereType<File>())
        f.uri.pathSegments.last.toLowerCase(): f,
    };
    for (final family in ['Roboto', 'CupertinoSystemText', 'CupertinoSystemDisplay']) {
      final loader = FontLoader(family);
      for (final weight in ['regular', 'medium', 'bold']) {
        loader.addFont(Future.value(ByteData.sublistView(fonts['roboto-$weight.ttf']!.readAsBytesSync())));
      }
      await loader.load();
    }
  });

  testWidgets('search finds buttons and apps, says when there is nothing, and Back clears it first', (tester) async {
    final caller = await _caller(tester);
    await caller.open(tester);
    expect(find.text('Add a button'), findsOneWidget);
    // Opening never brings up the keyboard
    expect(tester.testTextInput.isVisible, isFalse);

    await _type(tester, 'net');
    expect(_hit('app:netflix'), findsOneWidget);
    expect(_hit('app:com.webos.app.browser'), findsOneWidget);
    expect(tester.getTopLeft(_hit('app:netflix')).dy, lessThan(tester.getTopLeft(_hit('app:com.webos.app.browser')).dy));
    expect(find.textContaining('Apps, internet', findRichText: true), findsOneWidget);
    expect(find.byType(PickerTabs).hitTestable(), findsNothing);

    await _type(tester, 'two');
    expect(find.textContaining('Numbers, two', findRichText: true), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'hulu');
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Nothing called hulu'), findsNothing);
    await _run(tester, 200);
    expect(find.text('Nothing called hulu'), findsOneWidget);
    await tester.tap(find.text('Show everything'));
    await _run(tester, 300);
    expect(find.byType(PickerTabs).hitTestable(), findsOneWidget);
    expect(_tile('digit_1'), findsOneWidget);

    await _type(tester, 'guide');
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 32));
    expect(_hit('guide'), findsOneWidget, reason: 'the results fade out, they are not cut');
    await _run(tester, 300);
    expect(_hit('guide'), findsNothing);
    expect(find.text('Guide'), findsOneWidget);

    await _type(tester, 'guide');
    await tester.binding.handlePopRoute();
    await _run(tester, 300);
    expect(find.text('Add a button'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
    await tester.binding.handlePopRoute();
    await _run(tester);
    expect(find.text('the remote'), findsOneWidget);
    expect((caller.closing, caller.closed), (1, 1));
    await _end(tester);
  });

  testWidgets('the tabs follow the page, a tab jumps to its section, and each says it is a tab', (tester) async {
    final caller = await _caller(tester);
    await caller.open(tester);
    expect(_lit(tester), 0);

    await tester.drag(find.byKey(const ValueKey('picker-sections')), const Offset(0, -500));
    await _run(tester, 600);
    expect(_lit(tester), greaterThan(0));

    await tester.ensureVisible(_tab('Sound'));
    await _run(tester, 300);
    await tester.tap(_tab('Sound'));
    await _run(tester, 370);
    final there = _scrolled(tester);
    expect(_lit(tester), 4);
    // The heading is at the top of the page, under the tabs
    expect(
      tester.getTopLeft(find.text('Switch straight to a sound mode')).dy -
          tester.getBottomLeft(find.byType(PickerTabs)).dy,
      lessThan(220),
    );
    await _run(tester, 300);
    expect(_scrolled(tester), there, reason: 'arrived within 350 ms');
    final line = tester.state<PickerTabsState>(find.byType(PickerTabs)).line;
    expect(line.$2 - line.$1, lessThan(60), reason: 'under one word');

    // To the very end, where the last tab is lit though its heading never
    // reaches the top
    await tester.drag(find.byKey(const ValueKey('picker-sections')), const Offset(0, -6000));
    await _run(tester, 1500);
    expect(_lit(tester), 9);

    final semantics = tester.ensureSemantics();
    final tab = tester.getSemantics(find.bySemanticsLabel(RegExp(r'^TV\nTab 10 of 10')));
    expect(tab.role, SemanticsRole.tab);
    expect(tab.flagsCollection.isSelected.toBoolOrNull(), isTrue);
    semantics.dispose();
    await _end(tester);
  });

  testWidgets('a pick lands with a message and Undo takes it back; a full row says so', (tester) async {
    final caller = await _caller(tester);
    await caller.open(tester);
    expect(_checked(tester, 'mute'), isTrue);
    expect(_checked(tester, 'guide'), isFalse);
    // The person's shortcuts are on the remote too
    expect(_checked(tester, 'app:youtube.leanback.v4'), isTrue);

    await _tap(tester, 'guide');
    expect(caller.picks.single, ('guide', null));
    expect(_checked(tester, 'guide'), isTrue);
    expect(find.text('Guide is on your remote'), findsOneWidget);

    // The same button twice, and an app by its name
    await _tap(tester, 'guide');
    await _tap(tester, 'app:netflix');
    expect(caller.picks.last, ('app:netflix', 'Netflix'));
    expect(find.text('Netflix is on your remote'), findsOneWidget);
    expect(find.text('Guide is on your remote'), findsNothing);

    await tester.tap(find.text('Undo'));
    await _run(tester);
    expect(caller.undone, 1);
    expect(caller.picks.length, 2);
    expect(find.text('Removed'), findsOneWidget);
    expect(find.text('Undo'), findsNothing);
    expect(_checked(tester, 'guide'), isTrue);

    caller.full = true;
    await _tap(tester, 'info');
    expect(find.text('This row is full. Six is the most.'), findsOneWidget);
    expect(_checked(tester, 'info'), isFalse);
    expect(caller.picks.length, 2);
    expect(find.text('Add a button'), findsOneWidget);

    await tester.drag(find.text('This row is full. Six is the most.'), const Offset(0, 40));
    await _run(tester, 300);
    expect(find.text('This row is full. Six is the most.'), findsNothing);
    await _tap(tester, 'info');
    await _run(tester, 6200);
    expect(find.text('This row is full. Six is the most.'), findsNothing);
    await _end(tester);
  });

  testWidgets('a swap closes after one pick', (tester) async {
    final caller = await _caller(tester);
    await caller.open(tester, const PickSwap('mute'));
    expect(find.text('Swap Mute'), findsOneWidget);
    await tester.tap(_tile('digit_5'));
    await tester.pump(const Duration(milliseconds: 60));
    // Seen first, and a second tap does nothing
    expect(caller.closing, 0);
    await tester.tap(_tile('digit_6'));
    await _run(tester, 700);
    expect(caller.picks, [('digit_5', null)]);
    expect((caller.closing, caller.closed), (1, 1));
    expect(find.text('the remote'), findsOneWidget);
    await _end(tester);
  });

  testWidgets('a TV that does not answer: the card, what is known, and Try again', (tester) async {
    final caller = await _caller(tester, apps: const []);
    await caller.open(tester);
    expect(find.text('Living room is not connected'), findsOneWidget);
    expect(find.text('These are on your remote already.'), findsOneWidget);
    expect(_tile('app:netflix'), findsOneWidget);
    expect(_tile('app:ch1'), findsNothing);

    caller.client.apps = _apps;
    await tester.tap(find.text('Try again'));
    await _run(tester);
    await settle(tester);
    expect(find.text('Living room is not connected'), findsNothing);
    expect(_tile('app:ch80'), findsOneWidget);
    await _end(tester);
  });

  testWidgets('built ahead, the first opening is the same page; opened again while leaving it turns round', (
    tester,
  ) async {
    final caller = await _caller(tester);
    ButtonPicker.prewarm(
      caller.context,
      client: caller.client,
      tvId: caller.tv,
      hasIr: false,
      onRemote: () => caller.onRemote,
      onApps: (_) {},
    );
    await tester.pump();
    final first = find.byType(PickTile, skipOffstage: false).evaluate().length;
    await _run(tester, 600);
    final built = find.byType(PickTile, skipOffstage: false).evaluate().length;
    // A piece each frame, and everything in the end
    expect(first, lessThan(30));
    expect(built, greaterThan(140));
    expect(find.text('Add a button'), findsNothing);
    final ahead = tester.state<PickerPageState>(find.byType(PickerPage, skipOffstage: false));

    ButtonPicker.open(caller.context, caller.request(const PickAdd()));
    await tester.pump();
    // A route's first frame is laid out without being shown
    expect(tester.state<PickerPageState>(find.byType(PickerPage, skipOffstage: false)), same(ahead));
    await _run(tester);
    double top() => tester.getTopLeft(find.text('Add a button')).dy;
    final home = top();

    await tester.tap(find.byTooltip('Close'));
    await _run(tester, 96);
    final down = top() - home;
    // Most of the way gone about 95 ms after it starts to leave, which is when
    // the editor moves its row
    expect(down, closeTo(874 * 0.6, 874 * 0.1));
    expect((caller.closing, caller.closed), (1, 0));
    ButtonPicker.open(caller.context, caller.request(const PickSwap('power')));
    expect(caller.closed, 1, reason: 'the old one is told at once');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.getTopLeft(find.text('Swap Power')).dy - home, greaterThan(down * 0.8));
    await _run(tester, 800);
    expect(tester.getTopLeft(find.text('Swap Power')).dy, home);
    expect((caller.closing, caller.closed), (1, 1));
    await tester.tap(find.byTooltip('Close'));
    await _run(tester, 1500);
    expect((caller.closing, caller.closed), (2, 2));
    // And built ahead again for the next time
    expect(find.byType(PickerPage, skipOffstage: false), findsOneWidget);
    await _end(tester);
  });

  testWidgets('with reduced motion the page fades where it is', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(reduceMotion: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final caller = await _caller(tester);
    ButtonPicker.open(caller.context, caller.request(const PickAdd()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    final at = tester.getTopLeft(find.text('Add a button'));
    await _run(tester, 400);
    expect(tester.getTopLeft(find.text('Add a button')), at);
    await _tap(tester, 'guide');
    expect(find.text('Guide is on your remote'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await _run(tester, 400);
    expect(caller.closed, 1);
    await _end(tester);
  });

  testWidgets('Android Back previews and can be let go of', (tester) async {
    final caller = await _caller(tester);
    await caller.open(tester);
    final home = tester.getTopLeft(find.byType(PickerPage));

    await _backGesture(tester, 'startBackGesture');
    await _backGesture(tester, 'updateBackGestureProgress', 0.6);
    expect(tester.getTopLeft(find.byType(PickerPage)).dy, greaterThan(home.dy + 30));
    expect(find.text('the remote'), findsOneWidget, reason: 'shows around the page');
    await _backGesture(tester, 'cancelBackGesture');
    await _run(tester, 600);
    expect(tester.getTopLeft(find.byType(PickerPage)), home);
    expect(find.text('the remote'), findsNothing);

    await _backGesture(tester, 'startBackGesture');
    await _backGesture(tester, 'updateBackGestureProgress', 0.6);
    await _backGesture(tester, 'commitBackGesture');
    await _run(tester, 700);
    expect((caller.closing, caller.closed), (1, 1));
    await _end(tester);
  });

  testWidgets('an app the TV lists while it is being searched for shows up', (tester) async {
    final caller = await _caller(tester, apps: const []);
    await caller.open(tester);
    await _type(tester, 'hulu');
    expect(find.text('Nothing called hulu'), findsOneWidget);
    caller.client.apps = const [TvApp('hulu', 'Hulu')];
    await tester.runAsync(() => tester.widget<PickerPage>(find.byType(PickerPage)).model.refresh());
    await _run(tester, 300);
    expect(_hit('app:hulu'), findsOneWidget);
    expect(find.text('Nothing called hulu'), findsNothing);
    await _end(tester);
  });

  testWidgets('building ahead leaves a page that is still leaving alone', (tester) async {
    final caller = await _caller(tester);
    await caller.open(tester);
    await tester.tap(find.byTooltip('Close'));
    await _run(tester, 64);
    ButtonPicker.prewarm(
      caller.context,
      client: caller.client,
      tvId: caller.tv,
      hasIr: false,
      onRemote: () => caller.onRemote,
      onApps: (_) {},
    );
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.byType(PickerPage), findsOneWidget);
    await _run(tester, 1500);
    expect(caller.closed, 1);
    await _end(tester);
  });

  testWidgets('an iPhone swipes it away from the edge, and nothing there mentions IR', (tester) async {
    final caller = await _caller(tester);
    await caller.open(tester);
    final home = tester.getTopLeft(find.byType(PickerPage));
    expect(find.textContaining('IR', skipOffstage: false), findsNothing);

    // A touch at the edge while it opens does not hurry it
    await tester.tap(find.byTooltip('Close'));
    await _run(tester, 700);
    ButtonPicker.open(caller.context, caller.request(const PickAdd()));
    await _run(tester, 80);
    final moving = tester.getTopLeft(find.byType(PickerPage)).dy;
    await tester.tapAt(const Offset(4, 860));
    await tester.pump();
    expect(tester.getTopLeft(find.byType(PickerPage)).dy, inExclusiveRange(moving * 0.5, moving + 1));
    await _run(tester, 700);
    caller.closing = caller.closed = 0;

    // Too short a swipe springs back
    await tester.timedDragFrom(const Offset(4, 500), const Offset(30, 0), const Duration(milliseconds: 600));
    await _run(tester, 600);
    expect(tester.getTopLeft(find.byType(PickerPage)), home);
    await tester.dragFrom(const Offset(4, 500), const Offset(200, 0));
    await _run(tester, 700);
    expect((caller.closing, caller.closed), (1, 1));
    await _end(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('no size or text size cuts a word off or overflows', (tester) async {
    for (final (size, scale) in [
      (const Size(360, 640), 1.0),
      (const Size(360, 640), 2.0),
      (const Size(390, 844), 1.5),
      (const Size(430, 932), 2.0),
    ]) {
      final caller = await _caller(tester, size: size, textScale: scale);
      await caller.open(tester, const PickAdd(), true);
      // The whole page is laid out, so an overflow anywhere fails here
      expect(_tile('service_menu'), findsOneWidget);
      await _tap(tester, 'digit_1');
      for (final name in ['TV', 'Numbers']) {
        await tester.ensureVisible(_tab(name));
        await _run(tester, 300);
        await tester.tap(_tab(name));
        await _run(tester, 600);
      }
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await _type(tester, 'o');
      // The page ends above the keyboard
      expect(tester.getBottomLeft(find.byKey(const ValueKey('picker-results'))).dy, size.height - 300);
      await _type(tester, 'hulu');
      expect(find.text('Nothing called hulu'), findsOneWidget);
      tester.view.resetViewInsets();
      await _end(tester);
    }
  });
}
