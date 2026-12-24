import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lgpower/core/layout_store.dart';
import 'package:lgpower/core/prefs.dart';
import 'package:lgpower/net/webos_client.dart';
import 'package:lgpower/ui/layouts/big_dial_body.dart';
import 'package:lgpower/ui/layouts/layout_dial.dart';
import 'package:lgpower/ui/layouts/layout_host.dart';
import 'package:lgpower/ui/layouts/layout_slider.dart';
import 'package:lgpower/ui/layouts/remote_layout_view.dart';
import 'package:lgpower/ui/layouts/slabs_body.dart';
import 'package:lgpower/ui/main/remote_controller.dart';

import 'layout_harness.dart';

class _Rig {
  _Rig(this.prefs) : client = LayoutFakeClient(prefs);

  final Prefs prefs;
  final LayoutFakeClient client;
  late final controller = RemoteController(client: client, prefs: prefs)
    ..currentVolume = 20
    ..volumeSwipe = prefs.volumeSwipe;
  int irShots = 0;

  List<String> get keys => client.pressedKeys;

  LayoutHost get host => LayoutHost(
    controller: controller,
    openInputs: () {},
    openKeyboard: () {},
    openShortcutSettings: () {},
    onPowerIr: () => irShots++,
  );
}

Future<_Rig> _pump(
  WidgetTester tester,
  RemoteLayout layout, {
  Size size = const Size(412, 892),
  EdgeInsets padding = EdgeInsets.zero,
  bool swipe = true,
}) async {
  final (prefs, _) = await savedTvs(['TV']);
  await prefs.setVolumeSwipe(swipe);
  final rig = _Rig(prefs);
  addTearDown(rig.controller.dispose);
  await pumpApp(
    tester,
    Scaffold(
      body: ListenableBuilder(
        listenable: rig.controller,
        builder: (context, _) => RemoteLayoutView(layout: layout, host: rig.host, title: const Text('TV')),
      ),
    ),
    size: size,
    padding: padding,
  );
  return rig;
}

// A dial arrow sits between OK and the edge
Offset _onRing(WidgetTester tester, Offset direction) {
  final dial = tester.getRect(find.byType(LayoutDial));
  return dial.center + direction * (dial.width * 0.38);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  mockPlatform();

  for (final layout in [RemoteLayout.bigDial, RemoteLayout.slabs]) {
    group(layout.label, () {
      testWidgets('OK, the four arrows, Back and Play/Pause', (tester) async {
        final rig = await _pump(tester, layout);
        await tester.tap(find.text('OK'));
        for (final arrow in ['Up', 'Down', 'Left', 'Right']) {
          final Offset at;
          if (layout == RemoteLayout.bigDial) {
            at = _onRing(tester, switch (arrow) {
              'Up' => const Offset(0, -1),
              'Down' => const Offset(0, 1),
              'Left' => const Offset(-1, 0),
              _ => const Offset(1, 0),
            });
          } else {
            at = tester.getCenter(find.bySemanticsLabel(arrow));
          }
          await tester.tapAt(at);
          await tester.pump(const Duration(milliseconds: 200));
        }
        await tester.tap(find.text('Back'));
        await tester.tap(find.text('Play/Pause'));
        await tester.pump();
        expect(rig.keys.take(6), ['ENTER', 'UP', 'DOWN', 'LEFT', 'RIGHT', 'BACK']);
        expect(rig.keys, hasLength(7));
      });

      testWidgets('a held arrow repeats until the finger lifts', (tester) async {
        final rig = await _pump(tester, layout);
        final at = layout == RemoteLayout.bigDial
            ? _onRing(tester, const Offset(0, -1))
            : tester.getCenter(find.bySemanticsLabel('Up'));
        final finger = await tester.startGesture(at, pointer: 1);
        await tester.pump(const Duration(milliseconds: 390));
        expect(rig.keys, ['UP']);
        await tester.pump(const Duration(milliseconds: 260));
        expect(rig.keys, ['UP', 'UP', 'UP']);
        // Another finger on the same key changes nothing, and does not keep it going
        final other = await tester.startGesture(at + const Offset(10, 0), pointer: 2);
        await finger.up();
        await tester.pump(const Duration(seconds: 1));
        expect(rig.keys, hasLength(3));
        await other.up();
        await tester.pump();
      });

      testWidgets('holding Back is Exit, holding Power is IR', (tester) async {
        final rig = await _pump(tester, layout);
        await tester.longPress(find.text('Back'));
        await tester.longPress(find.bySemanticsLabel('Power'));
        await tester.pump();
        expect(rig.keys, ['EXIT']);
        expect(rig.irShots, 1);
        expect(rig.client.powerOffs, 0);
      });

      testWidgets('the slider steps at its ends and slides in between', (tester) async {
        final rig = await _pump(tester, layout);
        final slider = tester.getRect(find.byType(LayoutSlider));
        await tester.tapAt(Offset(slider.right - 30, slider.center.dy));
        await tester.pump();
        expect(rig.controller.currentVolume, 21);
        await tester.tapAt(Offset(slider.left + 30, slider.center.dy));
        await tester.pump();
        expect(rig.keys, ['VOLUMEUP', 'VOLUMEDOWN']);

        final finger = await tester.startGesture(slider.center);
        await finger.moveTo(Offset(slider.left + slider.width * 0.75, slider.center.dy));
        await tester.pump(const Duration(milliseconds: 100));
        // Lifted over the thumb: one readout, in the bubble
        expect(find.text('75'), findsOneWidget);
        expect(tester.getRect(find.text('75')).bottom, lessThan(slider.top));
        // A report from the TV does not move the level under the finger
        rig.controller.setVolumeState(30, false);
        await tester.pump();
        expect(find.text('75'), findsOneWidget);
        await finger.up();
        await tester.pump(const Duration(seconds: 1));
        expect(rig.client.setVolumeCalls.last, 75);
        expect(rig.controller.currentVolume, 75);
      });

      testWidgets('with swiping off a drag does nothing', (tester) async {
        final rig = await _pump(tester, layout, swipe: false);
        final slider = tester.getRect(find.byType(LayoutSlider));
        await tester.drag(find.byType(LayoutSlider), Offset(slider.width * 0.3, 0));
        await tester.pump(const Duration(milliseconds: 300));
        expect(rig.keys, isEmpty);
        expect(rig.client.setVolumeCalls, isEmpty);
      });

      testWidgets('muted: the number unmutes, the ends still step', (tester) async {
        final rig = await _pump(tester, layout);
        rig.controller.setVolumeState(20, true);
        await tester.pump();
        expect(find.bySemanticsLabel('Volume 20, muted. Tap to unmute'), findsOneWidget);
        await tester.tapAt(tester.getCenter(find.text('20')));
        await tester.pump(const Duration(seconds: 2));
        expect(rig.keys, ['MUTE']);
        expect(rig.controller.currentMuted, isFalse);
      });

      testWidgets('Power turns a TV that is on off', (tester) async {
        final rig = await _pump(tester, layout);
        rig.client.emit(const PresenceReported('Active', null));
        await tester.tap(find.bySemanticsLabel('Power'));
        await tester.pump();
        expect(rig.client.powerOffs, 1);
      });

      for (final (name, size) in [
        ('narrow', const Size(360, 760)),
        ('390', const Size(390, 800)),
        ('tall', const Size(412, 1000)),
        ('tablet', const Size(820, 1180)),
      ]) {
        testWidgets('$name: fits without scrolling, in a column', (tester) async {
          await _pump(tester, layout, size: size, padding: const EdgeInsets.only(bottom: 34));
          expect(tester.takeException(), isNull);
          expect(find.byType(SingleChildScrollView), findsNothing);
          final body = tester.getRect(
            find.byType(layout == RemoteLayout.bigDial ? BigDialBody : SlabsBody),
          );
          expect(body.width, size.width > 480 ? 480 : size.width);
          expect(body.center.dx, size.width / 2);
          // Clear of the home indicator
          expect(tester.getRect(find.text('Play/Pause')).bottom, lessThan(size.height - 34 - 10));
        });
      }

      testWidgets('short: the body scrolls and the header stays', (tester) async {
        final rig = await _pump(tester, layout, size: const Size(412, 420));
        expect(tester.takeException(), isNull);
        final title = tester.getRect(find.text('TV'));
        final power = tester.getRect(find.bySemanticsLabel('Power'));
        final at = layout == RemoteLayout.bigDial
            ? _onRing(tester, const Offset(0, -1))
            : tester.getCenter(find.bySemanticsLabel('Up'));
        // A finger that scrolls lets go of the arrow it landed on
        final finger = await tester.startGesture(at);
        for (var i = 0; i < 10; i++) {
          await finger.moveBy(const Offset(0, -20));
          await tester.pump(const Duration(milliseconds: 100));
        }
        await finger.up();
        await tester.pump();
        expect(rig.keys, ['UP']);
        expect(tester.getRect(find.text('TV')), title);
        expect(tester.getRect(find.bySemanticsLabel('Power')), power);
        expect(tester.getRect(find.text('Play/Pause')).bottom, lessThanOrEqualTo(420));
      });
    });
  }

  for (final (name, layout, control) in [
    ('the dial', RemoteLayout.bigDial, 'Up'),
    ('a slab', RemoteLayout.slabs, 'Up'),
  ]) {
    testWidgets('$name taken away mid-press lets go and ignores the finger', (tester) async {
      final rig = await _pump(tester, layout);
      final finger = await tester.startGesture(tester.getCenter(find.bySemanticsLabel(control)));
      await tester.pumpWidget(const SizedBox.shrink());
      await finger.moveBy(const Offset(0, 60));
      await finger.up();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(rig.keys, ['UP']);
    });
  }

  testWidgets('a slider taken away mid-drag stops sending', (tester) async {
    final rig = await _pump(tester, RemoteLayout.bigDial);
    final finger = await tester.startGesture(tester.getCenter(find.byType(LayoutSlider)));
    await finger.moveBy(const Offset(40, 0));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(const SizedBox.shrink());
    final level = rig.controller.currentVolume;
    await finger.moveBy(const Offset(60, 0));
    await finger.up();
    // A send timer left running would fail the test as still pending
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    expect(rig.controller.currentVolume, level);
  });

  testWidgets('a standing slider fills upwards and steps at its ends', (tester) async {
    final (prefs, _) = await savedTvs(['TV']);
    final rig = _Rig(prefs);
    addTearDown(rig.controller.dispose);
    await pumpApp(
      tester,
      Scaffold(
        body: Center(
          child: SizedBox(
            width: 66,
            height: 300,
            child: ListenableBuilder(
              listenable: rig.controller,
              builder: (context, _) =>
                  LayoutSlider(host: rig.host, vertical: true, radius: 33, iconSize: 28),
            ),
          ),
        ),
      ),
    );
    final slider = tester.getRect(find.byType(LayoutSlider));
    await tester.tapAt(Offset(slider.center.dx, slider.top + 30));
    await tester.pump();
    expect(rig.controller.currentVolume, 21);
    final finger = await tester.startGesture(slider.center);
    await finger.moveTo(Offset(slider.center.dx, slider.top + slider.height * 0.1));
    await tester.pump();
    expect(find.text('90'), findsOneWidget);
    // Standing, the number stays put: no bubble off the control
    expect(slider.contains(tester.getCenter(find.text('90'))), isTrue);
    await finger.up();
    await tester.pump(const Duration(seconds: 1));
    expect(rig.client.setVolumeCalls.last, 90);
  });
}
