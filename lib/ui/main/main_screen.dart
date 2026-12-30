import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../core/action_finder.dart';
import '../../core/button_store.dart';
import '../../core/haptics.dart';
import '../../core/input_choices.dart';
import '../../core/layout_store.dart';
import '../../core/prefs.dart';
import '../../core/remote_actions.dart';
import '../../core/right_pill.dart';
import '../../core/tv_store.dart';
import '../../core/volume_buttons.dart';
import '../../core/wifi_radio.dart';
import '../../net/ir.dart';
import '../../net/tv_ip_heal.dart';
import '../../net/webos_client.dart';
import '../../theme/theme_config.dart';
import '../../theme/theme_manager.dart';
import '../layouts/layout_host.dart';
import '../layouts/remote_layout_view.dart';
import '../settings/service_menu_wifi_screen.dart';
import '../settings/settings_screen.dart';
import '../setup/setup_screen.dart';
import '../widgets/app_icon.dart';
import '../widgets/app_toast.dart';
import '../widgets/picker_sheet.dart';
import '../widgets/spotlight_tour.dart';
import '../widgets/warning_sheet.dart';
import 'dims.dart';
import 'remote_buttons.dart';
import 'remote_controller.dart';
import 'widgets/circle_button.dart';
import 'widgets/dpad.dart';
import 'widgets/fill_viewport_page.dart';
import 'widgets/keyboard_sheet.dart';
import 'widgets/level_pill.dart';
import 'widgets/numpad_page.dart';
import 'widgets/remote_corner.dart';
import 'widgets/shortcuts_row.dart';
import 'widgets/touchpad_overlay.dart';
import 'whats_new.dart';

/// Which row is sliding in over the bottom row right now: colours or media
/// keys.
enum _SlideRow { none, colors, media }

/// The main remote screen (port spec `port-spec-main-ui.md`): scaffold, main
/// column, header overlay, numpad page swap and colour/media-row swap.
/// Everything else (connection/volume/brightness state, the wake sequence,
/// the pointer gesture machine) lives in [RemoteController] /
/// [TouchpadController].
///
/// [client]/[prefs]/[heal] are optional so tests can inject fakes directly;
/// production call sites construct this with no arguments (after Setup, and
/// from `lib/main.dart`'s initial route), so a missing pair is resolved by
/// loading them the same way `main()` does before the first frame that needs
/// them.
class MainScreen extends StatefulWidget {
  const MainScreen({super.key, this.client, this.prefs, this.heal}) : pictureOf = null;

  /// The full remote as [tvId] has it, for a picture: it talks to no TV and
  /// hooks nothing.
  const MainScreen.picture({super.key, required WebOsClient this.client, required String tvId})
    : pictureOf = tvId,
      prefs = null,
      heal = null;

  final String? pictureOf;
  final WebOsClient? client;
  final Prefs? prefs;
  final TvIpHeal? heal;

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  final GlobalKey _rootKey = GlobalKey();
  final GlobalKey _slideRowKey = GlobalKey();

  // Tour targets, ordered top to bottom so the ring only ever travels one way
  final GlobalKey _titleKey = GlobalKey();
  final GlobalKey _gearKey = GlobalKey();
  final GlobalKey _shortcutsKey = GlobalKey();
  final GlobalKey _powerKey = GlobalKey();
  final GlobalKey _statusDotKey = GlobalKey();
  final GlobalKey _touchpadKey = GlobalKey();
  final GlobalKey _dpadKey = GlobalKey();
  final GlobalKey _dpadRingKey = GlobalKey();
  final GlobalKey _keyboardKey = GlobalKey();
  final GlobalKey _volumePillKey = GlobalKey();
  final GlobalKey _mediaKey = GlobalKey();
  final GlobalKey _numpadKey = GlobalKey();

  // Each button's own, by its session key, so it keeps its state when it moves
  final _cellKeys = <int, GlobalKey>{};

  // What each button was last drawn as, held while a finger is down
  final _drawn = <String, ResolvedAction>{};
  String? _drawnTv;
  int _fingers = 0;
  bool _heldBack = false;

  RemoteController? _controllerOrNull;
  TouchpadController? _touchpadOrNull;
  RemoteController get _controller => _controllerOrNull!;
  TouchpadController get _touchpad => _touchpadOrNull!;
  bool get _ready => _controllerOrNull != null;

  StreamSubscription<ToastMessage>? _toastSub;
  StreamSubscription<bool>? _wakeHintSub;
  bool _wakeHintShowing = false;
  bool _numpadOpen = false;
  bool _dpadSwapped = false;
  bool _dpadJustDismissed = false;
  _SlideRow _slideRow = _SlideRow.none;
  bool _slideRowJustDismissed = false;
  bool _hardwareKeysHooked = false;
  bool _wasPaused = false;
  bool _returnPending = false;
  bool _tourRunning = false;
  // The tour points at the full remote's controls, so it gets that one whatever
  // the TV uses, until it and the Settings leg after it are done
  bool _tourHoldsFull = false;
  // Resolved once at bootstrap; without a blaster nothing in the UI mentions IR
  bool _hasIrEmitter = false;

  @override
  void initState() {
    super.initState();
    if (widget.pictureOf != null) {
      _setUpPicture(widget.pictureOf!);
      return;
    }
    WidgetsBinding.instance.addObserver(this);
    WifiRadio.holdLowLatency();
    unawaited(_bootstrap());
  }

  void _setUpPicture(String tvId) {
    final client = widget.client!;
    final prefs = client.prefs;
    final tv = TvStore.list(prefs).where((t) => t.id == tvId).firstOrNull;
    _controllerOrNull = RemoteController(client: client, prefs: prefs)
      ..status = TvStatus.connected
      ..tvName = tv?.name ?? ''
      ..shortcuts = client.loadShortcuts(tvId)
      ..buttons = ButtonStore.load(prefs, tvId)
      ..rightPill = RightPill.get(prefs)
      ..padInsteadOfDpad = prefs.padInsteadOfDpad
      ..currentVolume = 18
      ..currentBrightness = 70;
    _touchpadOrNull = TouchpadController(client: client, vsync: this, rootKey: _rootKey);
    _hasIrEmitter = Ir.hasEmitterKnown;
  }

  Future<void> _bootstrap() async {
    // Guarantee at least one microtask of delay before the first setState
    // below, even when client/prefs are both supplied (as tests do) and
    // Prefs.load() is never actually awaited -- calling setState from the
    // same synchronous stack as initState would hit "setState called during
    // build".
    await Future<void>.value();
    final prefs = widget.prefs ?? await Prefs.load();
    final client = widget.client ?? WebOsClient(prefs);
    final hasIrEmitter = await Ir.hasEmitter();
    if (!mounted) return;
    final controller = RemoteController(client: client, prefs: prefs, heal: widget.heal);
    final touchpad = TouchpadController(
      client: client,
      vsync: this,
      rootKey: _rootKey,
    );
    _toastSub = controller.toasts.listen((m) {
      if (mounted) showToast(context, m.text, long: m.long);
    });
    _wakeHintSub = controller.wakeHints.listen((show) {
      if (!mounted) return;
      if (show) {
        unawaited(_showWakeHint());
      } else if (_wakeHintShowing) {
        Navigator.of(context).pop();
      }
    });
    setState(() {
      _tourHoldsFull = prefs.tourPending;
      _controllerOrNull = controller;
      _hasIrEmitter = hasIrEmitter;
      _touchpadOrNull = touchpad;
    });
    unawaited(controller.onResume());
    unawaited(_syncWakelock());
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      VolumeButtons.start(
        onUp: () => unawaited(controller.hardwareVolumeUp()),
        onDown: () => unawaited(controller.hardwareVolumeDown()),
      );
      _hardwareKeysHooked = true;
    }
    // Fire-and-forget, same as onCreate's non-blocking dialog on Android --
    // the rest of setup (already done above) doesn't wait on it. A pending
    // tour takes precedence: two overlays on top of each other on first
    // launch is one too many.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (prefs.tourPending) {
        unawaited(_maybeStartTour());
      } else {
        unawaited(maybeShowWhatsNew(context, prefs));
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      WifiRadio.holdLowLatency();
    } else if (state == AppLifecycleState.paused) {
      WifiRadio.releaseLowLatency();
    }
    if (!_ready) return;
    if (state == AppLifecycleState.resumed) {
      // inactive -> resumed (iOS Control Center, a system dialog) never went
      // through onPause; resetting then would tear down a healthy connection.
      if (!_wasPaused) return;
      _wasPaused = false;
      if (_returnPending) {
        _returnPending = false;
        unawaited(_afterReturn());
        return;
      }
      unawaited(_controller.onResume());
      unawaited(_syncWakelock());
    } else if (state == AppLifecycleState.paused) {
      _wasPaused = true;
      _controller.onPause();
      // Unconditional -- a backgrounded remote has no screen to keep on, and
      // the wakelock would otherwise outlive the app going to the background.
      unawaited(WakelockPlus.disable());
    }
  }

  // Keep-screen-on only matters while this screen is actually the one on
  // top (spec 05): enabled at bootstrap/resume when the pref is on, disabled
  // wherever it's read as off.
  Future<void> _syncWakelock() async {
    if (!_ready) return;
    if (_controller.prefs.keepScreenOn) {
      await WakelockPlus.enable();
    } else {
      await WakelockPlus.disable();
    }
  }


  @override
  void dispose() {
    // A picture took no holds; giving them back would take the remote's away
    if (widget.pictureOf != null) {
      _controllerOrNull?.dispose();
      _touchpadOrNull?.dispose();
      super.dispose();
      return;
    }
    WidgetsBinding.instance.removeObserver(this);
    // The sheet is a route of its own, and the navigator is locked while a screen is disposed
    final closeKeyboard = _closeKeyboard;
    if (closeKeyboard != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => closeKeyboard());
    }
    WifiRadio.releaseLowLatency();
    if (_hardwareKeysHooked) VolumeButtons.stop();
    _toastSub?.cancel();
    _wakeHintSub?.cancel();
    _controllerOrNull?.dispose();
    _touchpadOrNull?.dispose();
    unawaited(WakelockPlus.disable());
    super.dispose();
  }

  // ---------------------------------------------------------------------
  // Tour
  // ---------------------------------------------------------------------

  /// The steps whose controls are on the remote: the header first, then the
  /// buttons in the order they sit, as they can be anywhere.
  List<TourStep> get _tourSteps {
    final header = [
      TourStep(
        [_titleKey],
        'Your TVs',
        'The current TV. Tap it to switch to another saved TV or to add one.',
      ),
      TourStep(
        [_gearKey],
        'Settings',
        'Shortcuts, themes and the rest live behind the gear. The tour continues in there.',
      ),
      TourStep(
        [_shortcutsKey],
        'App shortcuts',
        'These launch apps on the TV. You pick them in Settings, up to eight.',
      ),
    ];
    final buttons = [
      TourStep(
        [_powerKey, _statusDotKey],
        'Power',
        _hasIrEmitter
            ? "Turns the TV on from standby over the network, or with the phone's IR blaster. "
                  'The dot in the corner shows whether the TV is on.'
            : 'Turns the TV on from standby over the network. '
                  'The dot in the corner shows whether the TV is on.',
      ),
      if (_controller.padInsteadOfDpad)
        TourStep(
          [_dpadKey],
          'D-pad',
          'The touchpad stands in for the d-pad here. Tap this to swap the arrows and OK in; '
              'tap anywhere else to swap back.',
        )
      else
        TourStep(
          [_touchpadKey],
          'Touchpad',
          'Tap and drag straight from this button to move the pointer. Hold it for a moment to lock the '
              'touchpad open; Back closes it.',
        ),
      TourStep(
        [_keyboardKey],
        'Keyboard',
        'Type on the phone and send, or pick Direct to type straight on the TV. Works in the TV\'s '
            'search and browser; YouTube and Netflix only accept their own on-screen keyboard.',
      ),
      TourStep(
        [_volumePillKey],
        'Volume',
        "Tap the ends to step, or drag anywhere on the pill to slide. The phone's volume keys work here too.",
      ),
      TourStep(
        [_mediaKey],
        'Media keys',
        'Rewind, play, pause and forward slide in at the bottom.${_colorsTourNote()}',
      ),
      TourStep(
        [_numpadKey],
        'Numpad and more keys',
        'Channel numbers, Guide, Info, subtitles and an OK key.',
      ),
    ];
    final onRemote = buttons.where((step) => _boxOf(step.targets.first) != null).toList()
      ..sort((a, b) {
        final first = _centreOf(a.targets.first), second = _centreOf(b.targets.first);
        // Buttons of one row read left to right
        return (first.dy - second.dy).abs() > 20 ? first.dy.compareTo(second.dy) : first.dx.compareTo(second.dx);
      });
    final steps = [...header.where((step) => _boxOf(step.targets.first) != null), ...onRemote];
    final last = steps.removeLast();
    return [...steps, TourStep(last.targets, last.title, '${last.body} Next opens Settings.')];
  }

  String _colorsTourNote() {
    if (!_controller.buttons.ids.contains('colors')) return '';
    final besideNumpad = _controller.buttons.bottom.any((row) => row.join(' ').contains('numpad colors'));
    return ' Colors${besideNumpad ? ' next to the numpad' : ''} does the same for the colour keys.';
  }

  RenderBox? _boxOf(GlobalKey key) {
    final box = key.currentContext?.findRenderObject();
    return box is RenderBox && box.attached && box.hasSize && box.size.width > 0 ? box : null;
  }

  Offset _centreOf(GlobalKey key) {
    final box = _boxOf(key)!;
    return box.localToGlobal(box.size.center(Offset.zero));
  }

  /// Runs the remote's leg of the tour when setup or Settings asked for it;
  /// finishing it hands over to the Settings leg.
  Future<void> _maybeStartTour() async {
    if (!_ready || _tourRunning || !_controller.prefs.tourPending) return;
    _tourRunning = true;
    setState(() => _tourHoldsFull = true);
    await _controller.prefs.setTourPending(false);
    // Let the enter transition settle so the highlight lands on laid-out
    // widgets
    await Future<void>.delayed(const Duration(milliseconds: 450));
    if (!mounted) {
      _tourRunning = false;
      return;
    }
    if (_numpadOpen || _dpadSwapped || _slideRow != _SlideRow.none) {
      setState(() {
        _numpadOpen = false;
        _dpadSwapped = false;
        _slideRow = _SlideRow.none;
      });
      // The steps are picked by what is on screen
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    }
    final completed = await showSpotlightTour(
      context,
      _tourSteps,
      lastLabel: 'Open Settings',
    );
    _tourRunning = false;
    if (!mounted) return;
    if (completed) {
      await _controller.prefs.setTourSettingsPending(true);
      // Settings covers this screen, so the layout comes back behind it
      await _openSettings();
    }
    // "Show the tour" may have started another one from that visit
    if (mounted && !_tourRunning) setState(() => _tourHoldsFull = false);
  }

  // ---------------------------------------------------------------------
  // Settings / slide rows / pickers
  // ---------------------------------------------------------------------

  Future<void> _openSettings({bool showShortcuts = false}) async {
    _controller.suspendHeal();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(client: _controller.client, showShortcuts: showShortcuts),
      ),
    );
    await _afterReturn();
  }

  /// Everything a screen pushed over the remote may have changed: the active
  /// TV, its shortcuts, the right pill, the theme, keep-screen-on, a queued
  /// tour, or (after the last TV was removed) the connection itself.
  Future<void> _afterReturn() async {
    if (!mounted) return;
    // Add TV closes itself once the app list arrives, which can be after the
    // phone was locked; the watcher and the search must not start then
    if (_wasPaused) {
      _returnPending = true;
      return;
    }
    _controller.releaseHeal();
    if (_controller.prefs.tourPending) setState(() => _tourHoldsFull = true);
    if (_controller.client.tvIp.isEmpty) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => SetupScreen(client: _controller.client),
        ),
      );
      return;
    }
    await _controller.onResume();
    if (!mounted) return;
    // Numpad, colour and media rows and the swapped pad all belong to the full
    // remote, and must not be there when it comes back
    if (_layout != RemoteLayout.full) {
      setState(() {
        _numpadOpen = false;
        _dpadSwapped = false;
        _slideRow = _SlideRow.none;
      });
    }
    // Settings is one tap away, and the swap only exists while the touchpad
    // replaces the d-pad
    if (_dpadSwapped && !_controller.padInsteadOfDpad) setState(() => _dpadSwapped = false);
    await _syncWakelock();
    if (!mounted) return;
    await _maybeStartTour();
  }

  void _showNumpad() => setState(() => _numpadOpen = true);

  void _openSlideRow(_SlideRow row) {
    Haptics.light();
    if (!_slideRowJustDismissed) {
      setState(() => _slideRow = row);
    }
  }

  bool _hitsKey(GlobalKey key, Offset position) {
    final box = key.currentContext?.findRenderObject();
    return box is RenderBox && box.attached && (box.localToGlobal(Offset.zero) & box.size).contains(position);
  }

  // A button must not change its name or size under a finger
  void _onRootPointerGone(PointerEvent event) {
    if (_fingers > 0) _fingers--;
    if (_fingers > 0 || !_heldBack) return;
    _heldBack = false;
    if (mounted) setState(() {});
  }

  // Same rule as the colour/media row: the ring stays until a tap lands outside it
  void _onRootPointerDown(PointerDownEvent event) {
    _fingers++;
    _dpadJustDismissed = false;
    if (_dpadSwapped && !_hitsKey(_dpadRingKey, event.position)) {
      setState(() {
        _dpadSwapped = false;
        _dpadJustDismissed = true;
      });
    }
    _slideRowJustDismissed = false;
    if (_slideRow == _SlideRow.none) return;
    final box = _slideRowKey.currentContext?.findRenderObject();
    var inside = false;
    if (box is RenderBox && box.attached) {
      final rect = box.localToGlobal(Offset.zero) & box.size;
      inside = rect.contains(event.position);
    }
    if (!inside) {
      setState(() {
        _slideRow = _SlideRow.none;
        _slideRowJustDismissed = true;
      });
    }
  }

  // ---------------------------------------------------------------------
  // Layouts
  // ---------------------------------------------------------------------

  RemoteLayout get _layout =>
      _tourHoldsFull || widget.pictureOf != null ? RemoteLayout.full : LayoutStore.shown(_controller.prefs);

  LayoutHost _layoutHost() => LayoutHost(
    controller: _controller,
    openInputs: () => unawaited(_openInputPicker()),
    openKeyboard: _openKeyboard,
    openShortcutSettings: () => unawaited(_openSettings(showShortcuts: true)),
    onPowerIr: _hasIrEmitter ? _onPowerLongPress : null,
    touchpad: _touchpad,
    leftHanded: LayoutStore.leftHanded(_controller.prefs, TvStore.activeId(_controller.prefs)),
  );

  VoidCallback? _closeKeyboard;

  void _openKeyboard() {
    Haptics.light();
    _closeKeyboard = showKeyboardSheet(context, _controller);
  }

  Future<void> _openInputPicker() async {
    Haptics.light();
    final (inputs, error) = await _controller.client.getInputs();
    if (!mounted) return;
    // The list it cached is what input buttons are named by
    setState(() {});
    if (error != null || inputs.isEmpty) {
      showToast(context, error ?? 'No inputs found');
      return;
    }
    await showPickerSheet(
      context,
      title: 'Input Source',
      rows: [for (final i in inputChoices(inputs)) (i.id, i.label, false)],
      onSelect: (id) => unawaited(
        _controller.sendCommand(
          () => id == liveTvApp ? _controller.client.launchApp(id) : _controller.client.switchInput(id),
        ),
      ),
    );
  }

  bool _picturePickerPending = false;

  Future<void> _openPicturePicker() async {
    Haptics.light();
    // The first opening can wait on the TV, and a second tap meanwhile must
    // not stack another sheet.
    if (_picturePickerPending) return;
    _picturePickerPending = true;
    final tv = TvStore.activeId(_controller.prefs);
    final (current, modes) =
        await _controller.client.getPicturePickerState().whenComplete(() => _picturePickerPending = false);
    if (!mounted || TvStore.activeId(_controller.prefs) != tv) return;
    // Settings may have been opened during the wait.
    if (ModalRoute.of(context)?.isCurrent == false) return;
    await showPickerSheet(
      context,
      title: 'Picture Mode',
      rows: [
        for (final mode in modes)
          (mode.$1, mode.$2, mode.$1 == current),
      ],
      onSelect: (id) => unawaited(_controller.setPictureMode(id)),
    );
  }

  Future<void> _openSoundPicker() async {
    Haptics.light();
    final current = await _controller.client.getSoundMode();
    if (!mounted) return;
    await showPickerSheet(
      context,
      title: 'Sound Mode',
      rows: [
        for (final mode in WebOsClient.soundModes)
          (mode.$1, mode.$2, mode.$1 == current),
      ],
      onSelect: (id) => unawaited(
        _controller.sendCommand(() => _controller.client.setSoundMode(id)),
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Saved TVs (title picker)
  // ---------------------------------------------------------------------

  static const _addTvId = '__add';
  static const _viewId = '__view';

  Future<void> _openTvPicker() async {
    Haptics.light();
    final prefs = _controller.prefs;
    final tvs = TvStore.list(prefs);
    final activeId = TvStore.activeId(prefs);
    final layout = LayoutStore.active(prefs);
    await showPickerSheet(
      context,
      title: 'TVs',
      footer: layout == RemoteLayout.full
          ? null
          : (_viewId, LayoutStore.fullForNow == activeId ? 'Back to ${layout.label}' : 'Show full remote'),
      rows: [
        for (final tv in tvs) (tv.id, tv.name, tv.id == activeId),
        (_addTvId, 'Add another TV…', false),
      ],
      onLongPress: (id) {
        if (id != _addTvId) unawaited(_showTvActions(id));
      },
      onSelect: (id) {
        if (id == _addTvId) {
          unawaited(_addTv());
        } else if (id == _viewId) {
          if (!mounted) return;
          setState(() => LayoutStore.fullForNow = LayoutStore.fullForNow == activeId ? null : activeId);
        } else if (id != activeId) {
          unawaited(_controller.switchTv(id));
        }
      },
    );
  }

  Future<void> _addTv() async {
    _controller.suspendHeal();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SetupScreen(client: _controller.client, addMode: true, backLabel: 'Remote'),
      ),
    );
    await _afterReturn();
  }

  Future<void> _showTvActions(String id) async {
    final tv = TvStore.list(
      _controller.prefs,
    ).where((t) => t.id == id).firstOrNull;
    if (tv == null || !mounted) return;
    await showPickerSheet(
      context,
      title: tv.name,
      rows: const [('rename', 'Rename', false), ('remove', 'Remove', false)],
      onSelect: (action) {
        switch (action) {
          case 'rename':
            unawaited(_showRenameDialog(tv));
          case 'remove':
            unawaited(
              showWarningSheet(
                context,
                chip: 'REMOVE TV',
                title: 'Remove ${tv.name}?',
                body:
                    'The pairing with this TV is forgotten. You can add it again from the TV picker, '
                    'which asks the TV to pair once more.',
                button: 'Remove',
                onAccept: () {
                  TvStore.remove(_controller.prefs, id);
                  unawaited(_afterReturn());
                },
              ),
            );
        }
      },
    );
  }

  Future<void> _showRenameDialog(Tv tv) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(initial: tv.name),
    );
    if (name == null || !mounted) return;
    _controller.renameTv(tv.id, name);
  }

  // ---------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    if (!_ready) {
      // Bootstrapping client/prefs (only when constructed with neither) --
      // brief enough (SharedPreferences is already warm by the time Setup or
      // main.dart gets here) that a themed blank frame reads better than a
      // spinner.
      return Scaffold(
        backgroundColor: theme.windowBg,
        body: const SizedBox.shrink(),
      );
    }
    return ListenableBuilder(
      listenable: _touchpad,
      builder: (context, _) {
        // Spec §12 onBackPressed: locked touchpad takes priority over the
        // numpad page, otherwise fall through to the default (app exit).
        final interceptBack = _touchpad.isLocked || _numpadOpen;
        return PopScope(
          canPop: !interceptBack,
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) return;
            if (_touchpad.isLocked) {
              _touchpad.exitTapped();
            } else if (_numpadOpen) {
              setState(() => _numpadOpen = false);
            }
          },
          child: ListenableBuilder(
            listenable: _controller,
            builder: (context, body) => Scaffold(
              backgroundColor: theme.windowBg,
              // A layout fills the height it gets, so the phone's keyboard would
              // rearrange it behind the sheet that is being typed in
              resizeToAvoidBottomInset: _layout == RemoteLayout.full,
              body: body,
            ),
            child: SafeArea(
              bottom: false,
              child: Listener(
                onPointerDown: _onRootPointerDown,
                onPointerUp: _onRootPointerGone,
                onPointerCancel: _onRootPointerGone,
                behavior: HitTestBehavior.translucent,
                child: Stack(
                  key: _rootKey,
                  children: [
                    ListenableBuilder(
                      listenable: _controller,
                      builder: (context, _) {
                        final dims = MainDims.of(context);
                        final layout = _layout;
                        return Stack(
                          children: [
                            Positioned.fill(
                              child: layout != RemoteLayout.full
                                  ? RemoteLayoutView(
                                      // Another TV starts its layout afresh
                                      key: ValueKey((layout, TvStore.activeId(_controller.prefs))),
                                      layout: layout,
                                      host: _layoutHost(),
                                      title: _title(theme),
                                    )
                                  : _numpadOpen
                                  ? NumpadPage(
                                      controller: _controller,
                                      onClose: () =>
                                          setState(() => _numpadOpen = false),
                                    )
                                  : _buildMainColumn(theme, dims),
                            ),
                            _header(theme),
                          ],
                        );
                      },
                    ),
                    TouchpadOverlayLayer(controller: _touchpad),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _header(ThemeConfig theme) {
    return Positioned(
      top: 12,
      right: 8,
      child: RemoteCorner(
        status: _controller.status,
        onSettings: () => unawaited(_openSettings()),
        dotKey: _statusDotKey,
        gearKey: _gearKey,
      ),
    );
  }

  Widget _buildMainColumn(ThemeConfig theme, MainDims dims) {
    final buttons = _remoteButtons(theme, dims);
    Widget padded(Widget child) =>
        Padding(padding: EdgeInsets.symmetric(horizontal: dims.mainPadH), child: child);
    return FillViewportPage(
      // The side margins are each row's own, since a crowded one uses narrower
      padding: const EdgeInsets.fromLTRB(0, 16, 0, 48),
      children: [
        padded(_title(theme)),
        const Spacer(),
        padded(ShortcutsRow(key: _shortcutsKey, controller: _controller)),
        const Spacer(),
        buttons.topRows(),
        const Spacer(),
        padded(
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Transform.translate(offset: const Offset(0, 8), child: buttons.dialAbove()),
              _pillsAndDpadRow(theme, dims),
              Transform.translate(offset: const Offset(0, -8), child: buttons.dialBelow()),
            ],
          ),
        ),
        const Spacer(),
        buttons.bottomRows(slideRow: _slideRowContent(theme), slideRowKey: _slideRowKey),
      ],
    );
  }

  RemoteButtons _remoteButtons(ThemeConfig theme, MainDims dims) {
    final tv = widget.pictureOf ?? TvStore.activeId(_controller.prefs);
    if (tv != _drawnTv) {
      _drawnTv = tv;
      _drawn.clear();
    }
    final finder = ActionFinder(
      client: _controller.client,
      tvId: tv,
      layout: _controller.buttons,
      hasIr: _hasIrEmitter,
      installed: _controller.installedApps,
    );
    return RemoteButtons(
      context: context,
      theme: theme,
      dims: dims,
      controller: _controller,
      touchpad: _touchpad,
      layout: _controller.buttons,
      resolve: (id) {
        final fresh = finder.resolve(id);
        final before = _drawn[id];
        if (_fingers > 0 &&
            before != null &&
            (before.action.name != fresh.action.name || before.missing != fresh.missing)) {
          _heldBack = true;
          return before;
        }
        return _drawn[id] = fresh;
      },
      actions: _ScreenActions(this),
      hasIr: _hasIrEmitter,
      mediaOpen: _slideRow == _SlideRow.media,
      onDpad: () {
        if (!_dpadJustDismissed) setState(() => _dpadSwapped = true);
      },
      cellKeys: _cellKeys,
      tourKeys: {
        'power': _powerKey,
        'touchpad': _touchpadKey,
        'keyboard': _keyboardKey,
        'media': _mediaKey,
        'numpad': _numpadKey,
      },
      dpadTourKey: _dpadKey,
    );
  }

  /// The title is the active TV's name and opens the saved-TV picker. The
  /// pressed state hugs the text as a rounded pill.
  Widget _title(ThemeConfig theme) {
    return Center(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: _titleKey,
          borderRadius: BorderRadius.circular(12),
          splashColor: theme.primaryText.withAlpha(0x22),
          highlightColor: theme.primaryText.withAlpha(0x22),
          onTap: () => unawaited(_openTvPicker()),
          child: Semantics(
            button: true,
            label: 'TVs',
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 240),
                      child: Text(
                        _controller.tvName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: theme.primaryText,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  AppIcon(
                    'ic_chevron_down',
                    size: 18,
                    color: theme.secondaryText,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _onPowerLongPress() {
    Haptics.heavy();
    unawaited(Ir.transmit(38000, Ir.necPattern(Ir.lgPowerCode)));
  }

  /// Requested by the controller once a wake has gone unanswered for a while;
  /// popped again from the same stream if the TV answers after all.
  Future<void> _showWakeHint() async {
    if (_wakeHintShowing) return;
    _wakeHintShowing = true;
    final body = "The TV hasn't answered yet. If it is still dark, check these two settings on the TV:"
        '\n\n• Turn on via Wi-Fi (TV On With Mobile): Settings › General › Devices › External Devices. '
        'On 2025 and newer sets it is Support › IP control settings › Wake on LAN.'
        '\n\n• Quick Start+ (Always Ready on 2022 and newer sets): Settings › General. '
        "Without it the TV's network goes to sleep a few minutes after switching off, so waking only works right after."
        '${_hasIrEmitter ? '\n\nThis phone has an infrared blaster: hold Power to turn the TV on with that instead.' : ''}';
    try {
      await showWarningSheet(
        context,
        chip: 'NO ANSWER FROM TV',
        title: 'Is the TV not turning on?',
        body: body,
        button: 'Got it',
      );
    } finally {
      _wakeHintShowing = false;
    }
  }

  Widget _pillsAndDpadRow(ThemeConfig theme, MainDims dims) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        LevelPill(
          pillKey: _volumePillKey,
          width: dims.pillWidth,
          height: dims.dpadSize,
          label: _controller.currentVolume?.toString() ?? '',
          level: _controller.currentVolume,
          fillColor: _controller.currentMuted
              ? const Color(0x66888888)
              : const Color(0x664FC3F7),
          topIcon: 'ic_volume_up',
          bottomIcon: 'ic_volume_down',
          topSemanticLabel: 'Volume Up',
          bottomSemanticLabel: 'Volume Down',
          onTapUp: _controller.volumeTapUp,
          onTapDown: _controller.volumeTapDown,
          swipeEnabled: _controller.volumeSwipe,
          onDragMove: _controller.volumeDragMove,
          onDragEnd: _controller.volumeDragEnd,
          onDragDropped: _controller.volumeDragDropped,
        ),
        SizedBox(width: dims.pillGap),
        _controller.padInsteadOfDpad && !_dpadSwapped
            ? TouchpadPad(controller: _touchpad, size: dims.dpadSize)
            : Dpad(key: _dpadRingKey, controller: _controller, size: dims.dpadSize, okSize: dims.okSize),
        SizedBox(width: dims.pillGap),
        _controller.rightPill == RightPill.channel
            ? LevelPill(
                width: dims.pillWidth,
                height: dims.dpadSize,
                label: '',
                level: null,
                fillColor: null,
                topIcon: 'ic_channel_up',
                bottomIcon: 'ic_channel_down',
                topSemanticLabel: 'Channel Up',
                bottomSemanticLabel: 'Channel Down',
                channelMode: true,
                onTapUp: () => unawaited(_controller.channelUp()),
                onTapDown: () => unawaited(_controller.channelDown()),
              )
            : LevelPill(
                width: dims.pillWidth,
                height: dims.dpadSize,
                label: _controller.currentBrightness?.toString() ?? '',
                level: _controller.currentBrightness,
                fillColor: const Color(0x44FFB74D),
                topIcon: 'ic_brightness_up',
                bottomIcon: 'ic_brightness_down',
                topSemanticLabel: 'Brightness Up',
                bottomSemanticLabel: 'Brightness Down',
                onTapUp: _controller.brightnessTapUp,
                onTapDown: _controller.brightnessTapDown,
                swipeEnabled: _controller.brightnessSwipe,
                onDragMove: _controller.brightnessDragMove,
                onDragEnd: _controller.brightnessDragEnd,
                onDragDropped: _controller.brightnessDragDropped,
              ),
      ],
    );
  }

  /// The colour or media keys while they are in, else null.
  Widget? _slideRowContent(ThemeConfig theme) {
    switch (_slideRow) {
      case _SlideRow.colors:
        return Row(
          children: [
            Expanded(child: _colorCell(theme, const Color(0xFFE53935), 'Red')),
            Expanded(
              child: _colorCell(theme, const Color(0xFF2E7D32), 'Green'),
            ),
            Expanded(
              child: _colorCell(theme, const Color(0xFFF9A825), 'Yellow'),
            ),
            Expanded(child: _colorCell(theme, const Color(0xFF1565C0), 'Blue')),
          ],
        );
      case _SlideRow.media:
        return Row(
          children: [
            Expanded(child: _mediaCell(theme, 'ic_rewind', 'Rewind', 'REWIND')),
            Expanded(child: _mediaCell(theme, 'ic_play', 'Play', 'PLAY')),
            Expanded(child: _mediaCell(theme, 'ic_pause', 'Pause', 'PAUSE')),
            Expanded(
              child: _mediaCell(
                theme,
                'ic_fast_forward',
                'Forward',
                'FASTFORWARD',
                semantic: 'Fast forward',
              ),
            ),
          ],
        );
      case _SlideRow.none:
        return null;
    }
  }

  Widget _colorCell(ThemeConfig theme, Color color, String label) {
    return CircleButton(
      size: 56,
      color: color,
      label: label,
      labelColor: theme.secondaryText,
      labelTopMargin: 5,
      semanticLabel: label,
      onTap: () => unawaited(_controller.pressSimple(label.toUpperCase())),
      child: const SizedBox.shrink(),
    );
  }

  Widget _mediaCell(
    ThemeConfig theme,
    String icon,
    String label,
    String keyCode, {
    String? semantic,
  }) {
    return CircleButton(
      size: 56,
      color: theme.circleBtnBg,
      label: label,
      labelColor: theme.secondaryText,
      labelTopMargin: 5,
      semanticLabel: semantic ?? label,
      onTap: () => unawaited(
        keyCode == 'PLAY' || keyCode == 'PAUSE'
            ? _controller.pressPlayKey(keyCode)
            : _controller.pressSimple(keyCode),
      ),
      child: AppIcon(icon, size: 24, color: theme.circleBtnIconTint),
    );
  }

  Future<void> _openServiceMenu() async {
    Haptics.light();
    _controller.suspendHeal();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ServiceMenuWifiScreen(link: ClientServiceLink(_controller.client)),
      ),
    );
    await _afterReturn();
  }
}

/// What the remote's buttons do on this screen.
class _ScreenActions implements RemoteActions {
  const _ScreenActions(this._screen);

  final _MainScreenState _screen;

  RemoteController get _controller => _screen._controller;

  @override
  void press(String key) => unawaited(_controller.pressSimple(key));

  @override
  void playKey(String key) => unawaited(_controller.pressPlayKey(key));

  @override
  void power() => unawaited(_controller.tapPower());

  @override
  void powerIr() => _screen._onPowerLongPress();

  @override
  void playPause() => unawaited(_controller.tapPlayPause());

  @override
  void toggleMute() => unawaited(_controller.toggleMute());

  @override
  void stepVolume(bool up) {
    Haptics.light();
    up ? _controller.volumeTapUp() : _controller.volumeTapDown();
  }

  @override
  void stepBrightness(bool up) {
    Haptics.light();
    up ? _controller.brightnessTapUp() : _controller.brightnessTapDown();
  }

  @override
  void channel(bool up) => unawaited(up ? _controller.channelUp() : _controller.channelDown());

  @override
  void liveTv() => unawaited(_controller.sendCommand(() => _controller.client.launchApp(liveTvApp)));

  @override
  void launchApp(String appId, String title) => unawaited(_controller.launchShortcut(TvApp(appId, title)));

  // The antenna is an app to webOS, though the Input picker lists it
  @override
  void switchInput(String inputId) => unawaited(
    _controller.sendCommand(
      () => inputId == liveTvApp
          ? _controller.client.launchApp(inputId)
          : _controller.client.switchInput(inputId),
    ),
  );

  @override
  void screenOff() => unawaited(_controller.tapScreenOff());

  @override
  void setSoundMode(String mode) =>
      unawaited(_controller.sendCommand(() => _controller.client.setSoundMode(mode)));

  @override
  void setPictureMode(String mode) => unawaited(_controller.setPictureMode(mode));

  @override
  void openInputs() => unawaited(_screen._openInputPicker());

  @override
  void openKeyboard() => _screen._openKeyboard();

  @override
  void openPictureModes() => unawaited(_screen._openPicturePicker());

  @override
  void openSoundModes() => unawaited(_screen._openSoundPicker());

  @override
  void openColorKeys() => _screen._openSlideRow(_SlideRow.colors);

  @override
  void openMediaKeys() => _screen._openSlideRow(_SlideRow.media);

  @override
  void openNumpad() {
    Haptics.light();
    _screen._showNumpad();
  }

  @override
  void openServiceMenu() => unawaited(_screen._openServiceMenu());
}

/// Owns its controller so it outlives the dialog's closing transition (see
/// the same note on Setup's manual-IP dialog).
class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.initial});

  final String initial;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initial)
        ..selection = TextSelection(
          baseOffset: 0,
          extentOffset: widget.initial.length,
        );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() => Navigator.of(context).pop(_controller.text);

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return AlertDialog(
      backgroundColor: theme.surfaceBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text('Rename TV', style: TextStyle(color: theme.primaryText)),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        style: TextStyle(fontSize: 15, color: theme.primaryText),
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: theme.windowBg,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 10,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: theme.btnGhostBorder),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: theme.btnGhostBorderPressed),
          ),
        ),
        onSubmitted: (_) => _save(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('Cancel', style: TextStyle(color: theme.secondaryText)),
        ),
        TextButton(
          onPressed: _save,
          child: Text('Save', style: TextStyle(color: theme.btnAccentBg)),
        ),
      ],
    );
  }
}
