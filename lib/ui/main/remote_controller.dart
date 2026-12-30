import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../core/button_actions.dart';
import '../../core/button_layout.dart';
import '../../core/button_store.dart';
import '../../core/haptics.dart';
import '../../core/now_playing.dart';
import '../../core/play_toggle.dart';
import '../../core/prefs.dart';
import '../../core/right_pill.dart';
import '../../core/tv_store.dart';
import '../../net/power_watch.dart' show noSettingsMessage;
import '../../net/tv_discovery.dart';
import '../../net/tv_ip_heal.dart';
import '../../net/webos_client.dart';
import 'level_sync.dart';
import 'level_writes.dart';

/// Connection/power status shown by the header dot (spec §4).
enum TvStatus { checking, connected, searching, pairing, disconnected }

/// One toast the screen should show -- mirrors `sendCommand`'s two failure
/// cases (spec §12): `NeedsPairing` is always the long-form pairing prompt,
/// `error` carries the client's own message.
class ToastMessage {
  const ToastMessage(this.text, {this.long = false});
  final String text;
  final bool long;
}

/// Owns every piece of state the remote screen reacts to but doesn't itself
/// arrange on screen: connection status, presence watching, the 5s level
/// poll, volume/brightness state (+ `last_*` prefs), the 50ms drag send
/// loops, refresh debounces, the power/shortcut wake sequence and the
/// `sendCommand` toast wrapper. Layout, the numpad/colour-row page swap and
/// pickers stay in `main_screen.dart`.
class RemoteController extends ChangeNotifier {
  RemoteController({
    required this.client,
    required this.prefs,
    TvIpHeal? heal,
    this.discover = discoverTvs,
    Duration Function()? clock,
  }) : _heal = heal ?? TvIpHeal(prefs),
       _clock = clock ?? _stopwatch();

  static Duration Function() _stopwatch() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  final Duration Function() _clock;
  late final _volumeSync = LevelSync(_clock);
  late final _brightnessSync = LevelSync(_clock);
  void Function()? _stopLevelWatch;
  int _levelWatchGen = 0;
  Timer? _volumeEchoTimer;
  Timer? _brightnessEchoTimer;
  final _modeChangeTimers = <Timer>[];
  late final _volumeWrites = LevelWrites(() => TvStore.activeId(prefs));
  late final _brightnessWrites = LevelWrites(() => TvStore.activeId(prefs));
  int _modePick = 0;

  /// Injectable for tests; the real search opens sockets.
  final Future<List<String>> Function() discover;

  final WebOsClient client;
  final Prefs prefs;
  final TvIpHeal _heal;
  bool _healSuspended = false;

  TvStatus status = TvStatus.checking;
  bool get tvConnected => status == TvStatus.connected;

  bool currentScreenOff = false;
  int? currentVolume;
  bool currentMuted = false;
  int? currentBrightness;
  RightPill rightPill = RightPill.brightness;
  bool padInsteadOfDpad = false;
  bool volumeSwipe = true;
  bool brightnessSwipe = true;
  List<TvApp> shortcuts = const [];

  /// The active TV's name, shown as the remote's title.
  String tvName = 'TV Remote';

  /// The full remote's buttons for the active TV.
  ButtonLayout buttons = ButtonLayout.defaults;

  // The TV the state on screen belongs to
  String? _resumedTv;

  // By TV id, from the TV's own app list
  final _installed = <String?, Map<String, String>>{};

  int _wakeGen = 0;
  bool _discovering = false;
  bool _paused = false;
  bool _watching = false;
  void Function()? _stopWatching;

  PlayToggle _playToggle = PlayToggle();
  String? _playToggleIp;
  void Function()? _stopMediaWatch;
  int _mediaWatchGen = 0;

  // Only a layout that names the app in front asks the TV which it is
  int _nowPlayingUsers = 0;
  void Function()? _stopAppWatch;
  int _appWatchGen = 0;
  Map<String, dynamic>? _appReport;
  Map<String, dynamic>? _mediaReport;
  final _appTitles = <String, String>{};
  final _appTitlesAsked = <String>{};

  /// Set for a picture of a layout, which has no TV to ask.
  NowLine? pictureNow;

  bool _levelsPollActive = false;
  Timer? _levelsPollTimer;
  Timer? _volumeRefreshTimer;
  Timer? _brightnessRefreshTimer;

  Timer? _volumeSendTimer;
  int _volumeDragLevel = -1;
  int _volumeSentLevel = -1;
  int _volumeDragTurn = 0;
  bool _volumeSending = false;
  int _volumeKeys = 0;
  // With a receiver on ARC the drag is replayed as volume key presses, one
  // step per level, and the loop keeps going after release until it has
  // caught up.
  bool _volumeStepping = false;
  bool _volumeDragging = false;

  Timer? _brightnessSendTimer;
  int _brightnessDragLevel = -1;
  int _brightnessSentLevel = -1;
  int _brightnessDragTurn = 0;
  bool _brightnessSending = false;
  // A drag sends dozens of levels, so a TV that takes none says so once
  bool _brightnessRefusalTold = false;

  final _toastController = StreamController<ToastMessage>.broadcast();
  Stream<ToastMessage> get toasts => _toastController.stream;

  /// `true` = show the "Is the TV not turning on?" hint, `false` = the TV
  /// answered after all, take it down again.
  final _wakeHintController = StreamController<bool>.broadcast();
  Stream<bool> get wakeHints => _wakeHintController.stream;

  static const wakeRetries = 25;
  static const wakeHintFirstS = 10;
  static const wakeHintStepS = 5;
  static const wakeHintMaxS = 60;

  bool _disposed = false;

  // Lit by a tap the TV has not confirmed; a report meanwhile outranks the
  // call's own outcome
  bool _screenOffTentative = false;

  // Several state changes land via unawaited network callbacks (refresh
  // timers, drag-loop ticks) that can still be in flight when the screen is
  // torn down; notifying a disposed ChangeNotifier throws, so every call
  // site routes through this guard instead of calling notifyListeners()
  // directly.
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  // ---------------------------------------------------------------------
  // Lifecycle (spec §12)
  // ---------------------------------------------------------------------

  /// onResume: rebuild the shared session, re-read the right-pill pref,
  /// rebuild shortcuts, restore cached levels, start watching.
  Future<void> onResume() async {
    _paused = false;
    try {
      unawaited(client.resumeConnection());
    } catch (e) {
      // The gate is already ended; watching must still start below
      debugPrint('resumeConnection failed: $e');
    }
    TvStore.syncFromLive(prefs);
    // Settings can change the TV behind the remote's back
    final tv = TvStore.activeId(prefs);
    if (_resumedTv != null && tv != _resumedTv) _forgetTv();
    _resumedTv = tv;
    tvName = TvStore.activeName(prefs);
    _loadButtons();
    rightPill = RightPill.get(prefs);
    padInsteadOfDpad = prefs.padInsteadOfDpad;
    volumeSwipe = prefs.volumeSwipe;
    brightnessSwipe = prefs.brightnessSwipe;
    shortcuts = client.loadShortcuts();
    if (prefs.lastVolume >= 0) {
      setVolumeState(prefs.lastVolume, prefs.lastMuted);
    }
    if (prefs.lastBrightness >= 0) {
      setBrightnessBar(prefs.lastBrightness);
    }
    _notify();
    if (!_healSuspended) _heal.begin();
    startWatching();
    if (tvConnected) unawaited(_readInstalledApps());
  }

  /// onPause: stop the presence watch and the level poll. The drag send
  /// loops are left alone -- they stop themselves on drag end, same as the
  /// Kotlin source.
  void onPause() {
    _paused = true;
    _heal.end();
    _watching = false;
    _stopWatching?.call();
    _stopWatching = null;
    _stopPlayStateWatch();
    _endLevelWatch();
    _stopLevelsPoll();
  }

  /// Stops the address search without stopping the watcher, for screens
  /// pushed over the remote that rewrite the saved TVs. Outlasts [onResume],
  /// which also runs when the phone is unlocked with such a screen on top.
  void suspendHeal() {
    _healSuspended = true;
    _heal.end();
  }

  /// Lets the next [onResume] start the address search again.
  void releaseHeal() => _healSuspended = false;

  /// Loads another saved TV: its live prefs replace the current ones and
  /// every cached level is dropped, since they belonged to the old set.
  Future<void> switchTv(String id) async {
    onPause();
    TvStore.switchTo(prefs, id);
    _forgetTv();
    await onResume();
  }

  void _forgetTv() {
    currentVolume = null;
    currentMuted = false;
    currentBrightness = null;
    currentScreenOff = false;
    _screenOffTentative = false;
    status = TvStatus.checking;
    // Answers still on their way are the old TV's
    _volumeSync.outdate();
    _brightnessSync.outdate();
  }

  // ---------------------------------------------------------------------
  // The full remote's buttons
  // ---------------------------------------------------------------------

  // The same object while nothing changed, so each button keeps its key. With
  // the switch off an edited remote waits and the default is shown
  void _loadButtons() {
    final saved = ButtonStore.shown(prefs, TvStore.activeId(prefs));
    if (saved != buttons) buttons = saved;
  }

  /// Saves [layout] for the active TV and draws it.
  void changeButtons(ButtonLayout layout) {
    final tv = TvStore.activeId(prefs);
    if (tv != null) ButtonStore.save(prefs, tv, layout);
    buttons = layout;
    _notify();
    if (tvConnected) unawaited(_readInstalledApps());
  }

  /// The active TV's apps by id, once it has been asked.
  Map<String, String>? get installedApps => _installed[TvStore.activeId(prefs)];

  /// For whoever fetches the TV's app list.
  void setInstalledApps(String? tvId, Iterable<TvApp> apps) {
    final read = {for (final app in apps) app.id: app.title};
    if (mapEquals(read, _installed[tvId])) return;
    _installed[tvId] = read;
    _notify();
  }

  // Only a remote with app buttons is worth the question
  Future<void> _readInstalledApps() async {
    final onRemote = {
      for (final id in buttons.ids)
        if (id.startsWith(ButtonActions.appPrefix)) id.substring(ButtonActions.appPrefix.length),
    };
    if (onRemote.isEmpty) return;
    final tv = TvStore.activeId(prefs);
    final ip = client.tvIp;
    final (apps, error) = await client.listApps();
    if (_disposed || error != null || ip != client.tvIp || tv != TvStore.activeId(prefs)) return;
    setInstalledApps(tv, apps);
    unawaited(client.cacheMissingIcons(
      apps.where((app) => onRemote.contains(app.id)),
      onCached: (_) => _notify(),
    ));
  }

  // Input buttons are named by the list this caches
  Future<void> _readInputs() async {
    final (_, error) = await client.getInputs();
    if (error == null) _notify();
  }

  void renameTv(String id, String name) {
    TvStore.rename(prefs, id, name);
    tvName = TvStore.activeName(prefs);
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    onPause();
    _volumeRefreshTimer?.cancel();
    _brightnessRefreshTimer?.cancel();
    _volumeSendTimer?.cancel();
    _brightnessSendTimer?.cancel();
    _toastController.close();
    _wakeHintController.close();
    super.dispose();
  }

  // ---------------------------------------------------------------------
  // Status / presence (spec §4)
  // ---------------------------------------------------------------------

  void startWatching() {
    // Auto-discovery can finish after the screen is gone, and nothing would
    // stop a watch started then
    if (_disposed) return;
    // Without this a second call (resume, returning from a pushed screen, the
    // auto-discovery finishing) leaves the previous watch loop running and
    // reconnecting beside the new one.
    _stopWatching?.call();
    _stopWatching = null;
    _stopPlayStateWatch();
    if (client.tvIp.isEmpty) {
      status = TvStatus.searching;
      _notify();
      unawaited(_autoDiscover());
      return;
    }
    _watching = true;
    // Starts the pointer's TLS handshake alongside the command session's
    // instead of after the "TV is on" report; it registers once the command
    // session has.
    client.warmPointer();
    _startPlayStateWatch();
    _startLevelWatch();
    _stopWatching = client.watchPower((p) {
      _applyPresence(p);
      _heal.onPresence(p, neverOpened: client.unreachableNeverOpened, onMoved: () {
        // The watcher is asleep on its retry pause with the old address; a
        // new one connects at once
        if (_watching && !_disposed) startWatching();
      });
    });
  }

  void _startPlayStateWatch() {
    // Another TV's state and last key say nothing about this one
    if (_playToggleIp != client.tvIp) {
      _playToggle = PlayToggle();
      _playToggleIp = client.tvIp;
      _appTitles.clear();
      _appTitlesAsked.clear();
    }
    final watch = ++_mediaWatchGen;
    _stopMediaWatch = client.watchForegroundMedia((payload) {
      // An answer that outlives its watch may be another TV's
      if (watch != _mediaWatchGen) return;
      _playToggle.report(payload);
      _mediaReport = payload;
      _nowPlayingChanged();
    });
    if (_nowPlayingUsers > 0) _startAppWatch();
  }

  void _stopPlayStateWatch() {
    _stopMediaWatch?.call();
    _stopMediaWatch = null;
    _mediaWatchGen++;
    // Whatever it last said can be out of date by the time the screen is back
    _playToggle.report(null);
    _mediaReport = null;
    _stopForegroundAppWatch();
  }

  // ---------------------------------------------------------------------
  // What is on (One hand's top line)
  // ---------------------------------------------------------------------

  /// Asks the TV for the app in front until [releaseNowPlaying], while the
  /// remote is resumed.
  void retainNowPlaying() {
    if (++_nowPlayingUsers == 1 && _stopMediaWatch != null) _startAppWatch();
  }

  void releaseNowPlaying() {
    if (--_nowPlayingUsers == 0) _stopForegroundAppWatch();
  }

  void _startAppWatch() {
    _stopForegroundAppWatch();
    final watch = _appWatchGen;
    _stopAppWatch = client.watchForegroundApp((payload) {
      if (watch != _appWatchGen) return;
      _appReport = payload;
      _nowPlayingChanged();
    });
  }

  void _stopForegroundAppWatch() {
    _stopAppWatch?.call();
    _stopAppWatch = null;
    _appWatchGen++;
    _appReport = null;
  }

  // The user's own names win, so a name already on screen does not change once
  // the TV's app list arrives
  Map<String, String> get _knownApps => {
    ..._appTitles,
    for (final app in shortcuts) app.id: app.title,
  };

  void _nowPlayingChanged() {
    if (_nowPlayingUsers == 0) return;
    final app = frontApp(_appReport, _mediaReport);
    if (app != null && tvConnected && appName(app, _knownApps, client.cachedInputs()) == null) {
      unawaited(_fetchAppTitles(app));
    }
    _notify();
  }

  // The TV's own app list, asked for once per app that nothing else can name
  Future<void> _fetchAppTitles(String missing) async {
    if (!_appTitlesAsked.add(missing)) return;
    final ip = client.tvIp;
    final (apps, error) = await client.listApps();
    if (ip != client.tvIp) return;
    if (error != null) {
      _appTitlesAsked.remove(missing);
      return;
    }
    for (final app in apps) {
      _appTitles[app.id] = app.title;
    }
    setInstalledApps(TvStore.activeId(prefs), apps);
    _notify();
  }

  NowLine get nowPlaying {
    final picture = pictureNow;
    if (picture != null) return picture;
    final on = switch (status) {
      TvStatus.connected => true,
      TvStatus.disconnected || TvStatus.searching => false,
      TvStatus.checking || TvStatus.pairing => null,
    };
    final app = frontApp(_appReport, _mediaReport);
    final name = app == null ? null : appName(app, _knownApps, client.cachedInputs());
    return nowLine(on, app, name, _mediaReport);
  }

  Future<void> _autoDiscover() async {
    if (_discovering) return;
    _discovering = true;
    try {
      final found = await discover();
      // Left meanwhile, or given an address some other way: the next resume
      // starts whatever is needed
      if (_paused || client.tvIp.isNotEmpty) return;
      if (found.isNotEmpty) {
        await client.saveTvIp(found.first);
        startWatching();
      } else {
        status = TvStatus.disconnected;
        _notify();
      }
    } finally {
      _discovering = false;
    }
  }

  // What the TV's own remote does, or a picture mode it picks by itself, reaches
  // the sliders this way
  void _startLevelWatch() {
    _endLevelWatch();
    final watch = ++_levelWatchGen;
    final volume = client.watchVolume((v) {
      if (watch != _levelWatchGen) return;
      final wait = _volumeSync.pushWait();
      if (wait == null) return;
      _volumeEchoTimer?.cancel();
      if (wait == Duration.zero) {
        setVolumeState(v.volume, v.muted);
      } else {
        _volumeEchoTimer = Timer(wait, () => unawaited(_readVolume()));
      }
    });
    final brightness = rightPill == RightPill.channel
        ? null
        : client.watchBrightness((level) {
            if (watch != _levelWatchGen) return;
            final wait = _brightnessSync.pushWait();
            if (wait == null) return;
            _brightnessEchoTimer?.cancel();
            if (wait == Duration.zero) {
              setBrightnessBar(level);
            } else {
              _brightnessEchoTimer = Timer(wait, () => unawaited(_readBrightness()));
            }
          });
    _stopLevelWatch = () {
      volume();
      brightness?.call();
    };
  }

  void _endLevelWatch() {
    _stopLevelWatch?.call();
    _stopLevelWatch = null;
    _levelWatchGen++;
    _volumeEchoTimer?.cancel();
    _brightnessEchoTimer?.cancel();
    _cancelModeChangeReads();
    _brightnessSync.forgetSteps();
  }

  Future<void> _readVolume() async {
    // Left meanwhile: a read would reconnect in the background
    if (!_watching) return;
    final asked = _volumeSync.asking();
    final v = await client.getVolume();
    if (v != null && !_disposed && _volumeSync.accepts(asked)) setVolumeState(v.volume, v.muted);
  }

  Future<void> _readBrightness() async {
    if (!_watching) return;
    final asked = _brightnessSync.asking();
    final level = await client.getBrightness();
    if (level != null && !_disposed && _brightnessSync.accepts(asked)) setBrightnessBar(level);
  }

  /// Runs [send] as one write of [sync]. A send that throws must not leave the
  /// slider deaf to the TV.
  Future<T> _writing<T>(LevelSync sync, Future<T> Function() send) async {
    sync.writeStarted();
    try {
      return await send();
    } finally {
      sync.writeDone();
    }
  }

  void _applyPresence(Presence p) {
    if (!_watching) return; // drop callbacks that arrive after onPause
    final wasConnected = tvConnected;
    switch (p) {
      case PresenceUnknown():
        status = TvStatus.checking;
      case PresenceUnreachable():
        status = TvStatus.disconnected;
      case PresenceNeedsPairing():
        status = TvStatus.pairing;
      case PresenceReported(:final isOn, :final screenOff):
        status = isOn ? TvStatus.connected : TvStatus.disconnected;
        // "Screen Off" still counts as on; the button only lights up then.
        currentScreenOff = isOn && screenOff;
        _screenOffTentative = false;
    }
    final nowConnected = tvConnected;
    // Idempotent: reuses the live pointer session, and reopens one that
    // dropped while the TV was off, so the first d-pad press or touch finds
    // it ready.
    if (nowConnected) client.warmPointer();
    // Not only on a change of status: the status outlives a pause, the poll does not
    if (nowConnected) _startLevelsPoll();
    if (nowConnected && !wasConnected) {
      // Refreshes the cached input list so the after-wake picker has it with
      // the TV off
      unawaited(_readInputs());
      unawaited(_readInstalledApps());
    }
    if (!nowConnected && wasConnected) _stopLevelsPoll();
    _notify();
    // A report can beat the power state, and an unnamed app is only looked up
    // on a TV that is on
    if (nowConnected && !wasConnected) _nowPlayingChanged();
  }

  void _startLevelsPoll() {
    if (_levelsPollActive) return;
    _levelsPollActive = true;
    unawaited(_levelsPollTick());
  }

  void _stopLevelsPoll() {
    _levelsPollActive = false;
    _levelsPollTimer?.cancel();
    _levelsPollTimer = null;
  }

  Future<void> _levelsPollTick() async {
    if (!_levelsPollActive || !tvConnected) {
      _levelsPollActive = false;
      return;
    }
    final askedBrightness = _brightnessSync.asking();
    final askedVolume = _volumeSync.asking();
    final state = await client.getTvState();
    if (state != null && !_disposed) {
      if (state.brightness != null && _brightnessSync.acceptsPoll(askedBrightness)) {
        setBrightnessBar(state.brightness!);
      }
      if (state.volume != null && _volumeSync.acceptsPoll(askedVolume)) {
        setVolumeState(state.volume!, state.muted);
      }
    }
    if (!_levelsPollActive) return;
    // A plain `Future.delayed` here can't be interrupted -- onPause()/dispose()
    // need to cancel this wait immediately, not just stop the recursion once
    // it eventually fires (spec §12: `statusHandler.removeCallbacks`).
    _levelsPollTimer?.cancel();
    _levelsPollTimer = Timer(const Duration(seconds: 5), () {
      unawaited(_levelsPollTick());
    });
  }

  // ---------------------------------------------------------------------
  // sendCommand wrapper (spec §12) -- haptic, run, toast on failure only.
  // ---------------------------------------------------------------------

  Future<void> sendCommand(Future<Result> Function() block) async {
    Haptics.light();
    final result = await block();
    _handleResult(result);
  }

  void toast(String message) {
    if (!_disposed) _toastController.add(ToastMessage(message));
  }

  void _handleResult(Result result) {
    if (_disposed) return; // the toast stream is closed by then
    switch (result) {
      case NeedsPairing():
        _toastController.add(
          const ToastMessage('Accept pairing on your TV, then try again', long: true),
        );
      case CmdError(:final message):
        _toastController.add(ToastMessage(message));
      case Success():
        break;
    }
  }

  /// Every plain pointer-socket key press (spec §3.2 of the protocol spec):
  /// d-pad, OK, Home, Back/Exit, Menu, colours, numpad tiles, CH rocker.
  Future<void> pressSimple(String key) => sendCommand(() => client.pressKey(key));

  // ---------------------------------------------------------------------
  // Play / pause
  // ---------------------------------------------------------------------

  Future<void> tapPlayPause() => _sendPlayKey(_playToggle.press());

  /// The media row's own Play and Pause, which the toggle has to know about.
  Future<void> pressPlayKey(String key) {
    _playToggle.sent(key);
    return _sendPlayKey(key);
  }

  Future<void> _sendPlayKey(String key) {
    // The TV can be switched while the key is on its way
    final toggle = _playToggle;
    return sendCommand(() async {
      final result = await client.pressKey(key);
      toggle.settled(key, delivered: result is Success);
      return result;
    });
  }

  // ---------------------------------------------------------------------
  // Power (spec §4, protocol spec §5)
  // ---------------------------------------------------------------------

  Future<void> tapPower() async {
    Haptics.light();
    final gen = ++_wakeGen;
    final presence = await client.awaitPresence(3000);
    final isOn = presence is PresenceReported && presence.isOn;
    if (isOn) {
      await client.turnOff();
    } else {
      await _wakeTv(gen, () => client.afterWake());
    }
  }

  Future<void> launchShortcut(TvApp app) async {
    Haptics.light();
    final gen = ++_wakeGen;
    final presence = await client.awaitPresence(3000);
    final isOn = presence is PresenceReported && presence.isOn;
    if (isOn) {
      await client.launchApp(app.id);
    } else {
      await _wakeTv(gen, () => client.launchApp(app.id));
    }
  }

  /// WoL once, then one-second-apart attempts of [action], each fired on its
  /// own (unawaited) future; the first `Success` bumps the generation (which
  /// halts the loop) and forces the screen on. Every "the power button doesn't
  /// turn the TV on" report so far was one of two TV settings, so once the TV
  /// has stayed silent for [Prefs.wakeHintAfterS] the hint is requested; each
  /// showing pushes that wait 5 s further (up to a minute) so a TV that is
  /// merely slow to boot doesn't keep triggering it.
  Future<void> _wakeTv(int gen, Future<Result> Function() action) async {
    await client.sendWakeOnLan();
    _heal.onWake();
    final hintAfter = prefs.wakeHintAfterS;
    final rounds = max(wakeRetries, hintAfter + 1);
    var inFlight = false;
    for (var i = 0; i < rounds; i++) {
      if (_wakeGen != gen) return;
      if (i == hintAfter) {
        unawaited(prefs.setWakeHintAfterS(min(hintAfter + wakeHintStepS, wakeHintMaxS)));
        if (!_disposed) _wakeHintController.add(true);
      }
      // Attempts that overlap all wait on the same connecting command session
      // and are released together when it registers, so each would send the
      // action.
      if (!inFlight) {
        inFlight = true;
        unawaited(_attemptWake(gen, action).whenComplete(() => inFlight = false));
      }
      await Future.delayed(const Duration(seconds: 1));
    }
  }

  Future<void> _attemptWake(int gen, Future<Result> Function() action) async {
    if (_wakeGen != gen) return;
    final result = await action();
    if (result is Success) {
      _wakeGen++;
      if (!_disposed) _wakeHintController.add(false);
      await client.turnOnScreen();
    }
  }

  // ---------------------------------------------------------------------
  // Mute / screen off (spec §5)
  // ---------------------------------------------------------------------

  Future<void> toggleMute() async {
    Haptics.light();
    setVolumeState(currentVolume ?? 0, !currentMuted);
    final result = await _writing(_volumeSync, () => client.pressKey('MUTE'));
    _volumeSync.echoing(LevelSync.muteEcho);
    _handleResult(result);
    _scheduleVolumeRefresh(const Duration(milliseconds: 1500));
  }

  Future<void> tapScreenOff() async {
    if (currentScreenOff) return;
    Haptics.light();
    currentScreenOff = true;
    _screenOffTentative = true;
    _notify();
    final result = await client.turnOffScreen();
    if (_screenOffTentative && result is! Success) {
      currentScreenOff = false;
      _notify();
    }
    _screenOffTentative = false;
    _handleResult(result);
  }

  // ---------------------------------------------------------------------
  // Volume pill (spec §6)
  // ---------------------------------------------------------------------

  void setVolumeState(int level, bool muted) {
    currentVolume = level;
    currentMuted = muted;
    unawaited(prefs.setLastVolume(level));
    unawaited(prefs.setLastMuted(muted));
    _notify();
  }

  /// Phone hardware volume keys (spec §6): unlike the pill's
  /// own tap-up/down these go through [sendCommand] so a failure toasts.
  Future<void> hardwareVolumeUp() async {
    _volumeKeys++;
    setVolumeState(((currentVolume ?? 0) + 1).clamp(0, 100), currentMuted);
    await _writing(_volumeSync, () => sendCommand(() => client.pressKey('VOLUMEUP')));
    _scheduleVolumeRefresh(const Duration(milliseconds: 200));
  }

  Future<void> hardwareVolumeDown() async {
    _volumeKeys++;
    setVolumeState(((currentVolume ?? 0) - 1).clamp(0, 100), currentMuted);
    await _writing(_volumeSync, () => sendCommand(() => client.pressKey('VOLUMEDOWN')));
    _scheduleVolumeRefresh(const Duration(milliseconds: 200));
  }

  void volumeTapUp() {
    _volumeKeys++;
    final next = ((currentVolume ?? 0) + 1).clamp(0, 100);
    setVolumeState(next, currentMuted);
    unawaited(() async {
      await _writing(_volumeSync, () => client.pressKey('VOLUMEUP'));
      _scheduleVolumeRefresh(const Duration(milliseconds: 200));
    }());
  }

  void volumeTapDown() {
    _volumeKeys++;
    final next = ((currentVolume ?? 0) - 1).clamp(0, 100);
    setVolumeState(next, currentMuted);
    unawaited(() async {
      await _writing(_volumeSync, () => client.pressKey('VOLUMEDOWN'));
      _scheduleVolumeRefresh(const Duration(milliseconds: 200));
    }());
  }

  void volumeDragMove(int level) {
    // Paint every move (not just the 50ms network tick below) -- the pill's
    // bar/label read straight off currentVolume, so without this the UI sat
    // frozen until the drag ended even though the TV was already being sent
    // intermediate levels.
    _volumeSync.dragging();
    if (!_volumeDragging) {
      _volumeDragging = true;
      if (_volumeSendTimer == null) {
        _volumeStepping = client.volumeNeedsKeys;
        if (_volumeStepping) _volumeSentLevel = currentVolume ?? level;
      }
    }
    currentVolume = level;
    _notify();
    _volumeDragLevel = level;
    _startVolumeSendLoop();
  }

  void _startVolumeSendLoop() {
    // Stepping counts as one write until it has caught up, since each step's
    // report is behind the slider
    if (_volumeSendTimer == null && _volumeStepping) _volumeSync.writeStarted();
    _volumeSendTimer ??= Timer.periodic(
        Duration(milliseconds: _volumeStepping ? 80 : 50), (_) {
      unawaited(_volumeSendTick());
    });
  }

  Future<void> _volumeSendTick() async {
    if (_volumeStepping && !_volumeDragging &&
        _volumeDragLevel == _volumeSentLevel && !_volumeSending) {
      _volumeSendTimer?.cancel();
      _volumeSendTimer = null;
      _volumeSync.writeDone();
      _scheduleVolumeRefresh(const Duration(milliseconds: 200));
      return;
    }
    if (_volumeDragLevel == _volumeSentLevel || _volumeSending) return;
    _volumeSending = true;
    try {
      if (_volumeStepping) {
        final up = _volumeDragLevel > _volumeSentLevel;
        _volumeSentLevel += up ? 1 : -1;
        await (up ? client.volumeUp() : client.volumeDown());
      } else {
        final level = _volumeDragLevel;
        _volumeSentLevel = level;
        final sent = _volumeWrites.write((_) => client.setVolume(level));
        _volumeDragTurn = _volumeWrites.turn;
        await sent;
      }
    } finally {
      _volumeSending = false;
    }
  }

  void volumeDragEnd(int level) {
    _volumeDragging = false;
    _volumeSync.released();
    setVolumeState(level, currentMuted);
    if (_volumeStepping) {
      _volumeDragLevel = level;
      _startVolumeSendLoop();
      return;
    }
    _volumeSendTimer?.cancel();
    _volumeSendTimer = null;
    final keys = _volumeKeys;
    unawaited(() async {
      await _writing(_volumeSync, () => _volumeWrites.write((wanted) async {
        await client.setVolume(level);
        // A step taken since would be undone
        await client.settleVolume(level, () => wanted() && keys == _volumeKeys);
      }));
      _scheduleVolumeRefresh(const Duration(milliseconds: 200));
    }());
  }

  /// The system took the drag away, or the slider went away under the finger.
  /// No last level is sent: nobody chose it, and the TV may have been switched
  /// meanwhile.
  void volumeDragDropped() {
    _volumeWrites.drop(_volumeDragTurn);
    _volumeDragging = false;
    _volumeSync.released();
    if (_volumeStepping && _volumeSendTimer != null) _volumeSync.writeDone();
    _volumeSendTimer?.cancel();
    _volumeSendTimer = null;
    _scheduleVolumeRefresh(const Duration(milliseconds: 200));
  }

  void _scheduleVolumeRefresh(Duration delay) {
    _volumeRefreshTimer?.cancel();
    if (_disposed) return;
    _volumeRefreshTimer = Timer(delay, () => unawaited(_readVolume()));
  }

  // ---------------------------------------------------------------------
  // Brightness pill (spec §6) -- steps of 5, same drag-loop shape.
  // ---------------------------------------------------------------------

  void setBrightnessBar(int level) {
    currentBrightness = level;
    unawaited(prefs.setLastBrightness(level));
    _notify();
  }

  // Any other failure stays silent, since the next level usually gets through
  Future<void> _sendBrightness(int level) async {
    final result = await client.setBrightness(level);
    if (_brightnessRefusalTold || result is! CmdError || result.message != noSettingsMessage) return;
    _brightnessRefusalTold = true;
    _handleResult(result);
  }

  Future<void> _writeBrightness(int level) async {
    await _writing(_brightnessSync,
        () => _brightnessWrites.write((_) => _sendBrightness(level)));
    _scheduleBrightnessRefresh(const Duration(milliseconds: 200));
  }

  /// Each picture mode has a brightness of its own, so the level is read again
  /// after a switch.
  Future<void> setPictureMode(String mode) async {
    final pick = _brightnessSync.modeChanged();
    _modePick = pick;
    _cancelModeChangeReads();
    final watch = _levelWatchGen;
    var switched = false;
    await sendCommand(() async {
      final result = await client.setPictureMode(mode);
      switched = result is Success;
      return result;
    });
    // Paused or restarted meanwhile: the next watch reads the level itself
    if (pick != _modePick || _disposed || watch != _levelWatchGen) return;
    if (!switched) return _takeHeldSteps(pick);
    for (final after in LevelSync.modeChangeReads) {
      _modeChangeTimers.add(Timer(after, () => unawaited(() async {
        await _readBrightness();
        _takeHeldSteps(pick);
      }())));
    }
  }

  void _takeHeldSteps(int pick) {
    final by = _brightnessSync.modeSettled(pick);
    if (by != 0 && !_disposed) _stepBrightness(by);
  }

  void _cancelModeChangeReads() {
    for (final timer in _modeChangeTimers) {
      timer.cancel();
    }
    _modeChangeTimers.clear();
  }

  void brightnessTapUp() => _stepBrightness(5);
  void brightnessTapDown() => _stepBrightness(-5);

  void _stepBrightness(int by) {
    _brightnessRefusalTold = false;
    if (_brightnessSync.holdStep(by)) return;
    final next = ((currentBrightness ?? 50) + by).clamp(0, 100);
    setBrightnessBar(next);
    unawaited(_writeBrightness(next));
  }

  void brightnessDragMove(int level) {
    // See volumeDragMove: the pill reads currentBrightness directly, so the
    // visual needs its own update independent of the 50ms network tick.
    currentBrightness = level;
    _notify();
    _brightnessSync.dragging();
    _brightnessDragLevel = level;
    if (_brightnessSendTimer == null) _brightnessRefusalTold = false;
    _brightnessSendTimer ??= Timer.periodic(const Duration(milliseconds: 50), (_) {
      unawaited(_brightnessSendTick());
    });
  }

  Future<void> _brightnessSendTick() async {
    if (_brightnessDragLevel == _brightnessSentLevel || _brightnessSending) return;
    _brightnessSending = true;
    final level = _brightnessDragLevel;
    _brightnessSentLevel = level;
    try {
      await _writing(_brightnessSync, () {
        final sent = _brightnessWrites.write((_) => _sendBrightness(level));
        _brightnessDragTurn = _brightnessWrites.turn;
        return sent;
      });
    } finally {
      _brightnessSending = false;
      // The drag was taken away while this level was on its way
      if (_brightnessSendTimer == null) _scheduleBrightnessRefresh(const Duration(milliseconds: 200));
    }
  }

  void brightnessDragEnd(int level) {
    if (_brightnessSendTimer == null) _brightnessRefusalTold = false;
    _brightnessSendTimer?.cancel();
    _brightnessSendTimer = null;
    setBrightnessBar(level);
    _brightnessSync.released();
    unawaited(_writeBrightness(level));
  }

  /// As [volumeDragDropped].
  void brightnessDragDropped() {
    _brightnessWrites.drop(_brightnessDragTurn);
    _brightnessSendTimer?.cancel();
    _brightnessSendTimer = null;
    _brightnessSync.released();
    _scheduleBrightnessRefresh(const Duration(milliseconds: 200));
  }

  void _scheduleBrightnessRefresh(Duration delay) {
    _brightnessRefreshTimer?.cancel();
    if (_disposed) return;
    _brightnessRefreshTimer = Timer(delay, () => unawaited(_readBrightness()));
  }

  // ---------------------------------------------------------------------
  // Right pill in channel mode (spec §6) -- no drag, no repeat.
  // ---------------------------------------------------------------------

  Future<void> channelUp() => pressSimple('CHANNELUP');
  Future<void> channelDown() => pressSimple('CHANNELDOWN');
}
