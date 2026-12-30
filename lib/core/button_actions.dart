import '../net/webos_client.dart' show WebOsClient;
import 'remote_actions.dart';

/// What has to be there for an action to do anything.
enum Need {
  irBlaster,

  /// Some TVs lack the service behind it: webOS 1.x answers 404.
  tvSupport,

  /// An app on the TV, named by the action's id.
  app,

  /// An input on the TV, named by the action's id.
  input,
}

enum ActionGroup {
  tv('TV'),
  navigation('Navigation'),
  watch('Watch'),
  numbers('Numbers'),
  playback('Playback'),
  soundPicture('Sound and picture'),
  opens('Opens more'),
  colorKeys('Color keys'),
  inputs('Inputs'),
  apps('Apps');

  const ActionGroup(this.label);

  final String label;
}

sealed class ActionIcon {
  const ActionIcon();
}

/// `assets/icons/<name>.svg`; [tinted] is false for a drawing with colours of
/// its own.
final class SvgActionIcon extends ActionIcon {
  const SvgActionIcon(this.name, {this.size = 24, this.tinted = true});
  final String name;
  final double size;
  final bool tinted;
}

final class WordActionIcon extends ActionIcon {
  const WordActionIcon(this.text);
  final String text;
}

/// Nothing but the button's own fill, as on the colour keys.
final class BlankActionIcon extends ActionIcon {
  const BlankActionIcon();
}

final class AppActionIcon extends ActionIcon {
  const AppActionIcon(this.appId);
  final String appId;
}

sealed class ActionHold {
  const ActionHold();
}

/// Something else once the button has been held.
final class LongPressHold extends ActionHold {
  const LongPressHold(this.name, this.run, {this.needs = const {}});
  final String name;
  final void Function(RemoteActions) run;
  final Set<Need> needs;
}

/// Sends [key] on touch and goes on while held.
final class RepeatHold extends ActionHold {
  const RepeatHold(this.key);
  final String key;
}

/// The button answers to the finger itself: drag from it to move the pointer,
/// hold still to lock the pad open.
final class TouchpadHold extends ActionHold {
  const TouchpadHold();
}

/// One thing a button can do. [id] is stored on the phone, so it is never renamed
/// or reused.
class RemoteAction {
  const RemoteAction(
    this.id,
    this.name,
    this.group,
    this.icon,
    this.tap, {
    String? label,
    String? short,
    String? description,
    this.fill,
    this.needs = const {},
    this.hold,
  }) : label = label ?? name,
       short = short ?? label ?? name,
       description = description ?? name;

  final String id;
  final String name;
  final ActionGroup group;
  final ActionIcon icon;

  /// The word under the button; empty where the button already says it all.
  final String label;

  /// For a crowded row that has no room for [label].
  final String short;

  /// What a screen reader says for it.
  final String description;

  /// The same where [name] would do for it: a number by its digit.
  String get spoken => group == ActionGroup.numbers ? description : name;

  /// An ARGB fill of its own in place of the theme's button colour.
  final int? fill;
  final Set<Need> needs;
  final ActionHold? hold;
  final void Function(RemoteActions) tap;

  /// The hold job this phone can do; without an IR blaster nothing mentions one.
  ActionHold? holdOn({required bool hasIr}) {
    final hold = this.hold;
    return hold is LongPressHold && hold.needs.contains(Need.irBlaster) && !hasIr ? null : hold;
  }
}

/// Every action a button can have.
abstract final class ButtonActions {
  static const power = 'power';
  static const appPrefix = 'app:';
  static const inputPrefix = 'input:';
  static const soundPrefix = 'sound_mode:';
  static const picturePrefix = 'picture_mode:';

  static const _red = 0xFFE53935;
  static const _digits = ['Zero', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine'];

  /// The actions every TV has; apps, inputs and modes come on top, by id.
  static final List<RemoteAction> fixed = List.unmodifiable([
    // TV
    RemoteAction(
      power,
      'Power',
      ActionGroup.tv,
      const SvgActionIcon('ic_power', tinted: false),
      (r) => r.power(),
      fill: _red,
      hold: LongPressHold('Power by IR', (r) => r.powerIr(), needs: const {Need.irBlaster}),
    ),
    RemoteAction(
      'power_ir',
      'Power by IR',
      ActionGroup.tv,
      const SvgActionIcon('ic_power', tinted: false),
      (r) => r.powerIr(),
      label: 'IR Power',
      short: 'IR',
      fill: _red,
      needs: const {Need.irBlaster},
    ),
    RemoteAction(
      'screen_off',
      'Screen Off',
      ActionGroup.tv,
      const SvgActionIcon('ic_screen_off'),
      (r) => r.screenOff(),
      short: 'Screen',
      needs: const {Need.tvSupport},
    ),
    RemoteAction(
      'input',
      'Input',
      ActionGroup.tv,
      const SvgActionIcon('ic_input'),
      (r) => r.openInputs(),
      description: 'Input Source',
    ),
    _key('home', 'Home', ActionGroup.tv, const SvgActionIcon('ic_home'), 'HOME'),
    RemoteAction(
      'menu',
      'Menu',
      ActionGroup.tv,
      const SvgActionIcon('ic_settings'),
      (r) => r.press('MENU'),
      description: 'Settings',
      hold: LongPressHold('Home', (r) => r.press('HOME')),
    ),
    RemoteAction(
      'back',
      'Back',
      ActionGroup.tv,
      const SvgActionIcon('ic_back'),
      (r) => r.press('BACK'),
      hold: LongPressHold('Exit', (r) => r.press('EXIT')),
    ),
    _key('exit', 'Exit', ActionGroup.tv, const SvgActionIcon('ic_exit'), 'EXIT'),
    RemoteAction(
      'service_menu',
      'Service menu',
      ActionGroup.tv,
      const SvgActionIcon('ic_service'),
      (r) => r.openServiceMenu(),
      label: 'Service',
      short: 'SVC',
      needs: const {Need.tvSupport},
    ),
    // Navigation
    _arrow('up', 'Up', 'ic_arrow_up', 'UP'),
    _arrow('down', 'Down', 'ic_arrow_down', 'DOWN'),
    _arrow('left', 'Left', 'ic_arrow_left', 'LEFT'),
    _arrow('right', 'Right', 'ic_arrow_right', 'RIGHT'),
    _key('ok', 'OK', ActionGroup.navigation, const WordActionIcon('OK'), 'ENTER'),
    // Watch
    _key('guide', 'Guide', ActionGroup.watch, const SvgActionIcon('ic_guide'), 'GUIDE'),
    _key('info', 'Info', ActionGroup.watch, const SvgActionIcon('ic_info'), 'INFO'),
    RemoteAction(
      'live_tv',
      'Live TV',
      ActionGroup.watch,
      const SvgActionIcon('ic_live_tv'),
      (r) => r.liveTv(),
      short: 'Live',
    ),
    _key(
      'channel_list',
      'Channel list',
      ActionGroup.watch,
      const SvgActionIcon('ic_channel_list'),
      'LIST',
      label: 'Channels',
      short: 'List',
    ),
    RemoteAction(
      'channel_up',
      'Channel up',
      ActionGroup.watch,
      const SvgActionIcon('ic_channel_up'),
      (r) => r.channel(true),
      label: 'CH +',
    ),
    RemoteAction(
      'channel_down',
      'Channel down',
      ActionGroup.watch,
      const SvgActionIcon('ic_channel_down'),
      (r) => r.channel(false),
      label: 'CH −',
    ),
    _key('subtitles', 'Subtitles', ActionGroup.watch, const SvgActionIcon('ic_subtitles'), 'CC', short: 'Subs'),
    // Numbers
    for (final (i, word) in _digits.indexed)
      _key('digit_$i', word, ActionGroup.numbers, WordActionIcon('$i'), '$i', description: '$i'),
    _key('dash', 'Dash', ActionGroup.numbers, const WordActionIcon('–'), 'DASH'),
    // Playback
    RemoteAction(
      'play_pause',
      'Play/Pause',
      ActionGroup.playback,
      const SvgActionIcon('ic_play_pause', size: 28),
      (r) => r.playPause(),
      short: 'Play',
    ),
    RemoteAction('play', 'Play', ActionGroup.playback, const SvgActionIcon('ic_play'), (r) => r.playKey('PLAY')),
    RemoteAction('pause', 'Pause', ActionGroup.playback, const SvgActionIcon('ic_pause'), (r) => r.playKey('PAUSE')),
    _key('rewind', 'Rewind', ActionGroup.playback, const SvgActionIcon('ic_rewind'), 'REWIND'),
    _key(
      'forward',
      'Forward',
      ActionGroup.playback,
      const SvgActionIcon('ic_fast_forward'),
      'FASTFORWARD',
      short: 'Fwd',
      description: 'Fast forward',
    ),
    // Sound and picture
    RemoteAction(
      'mute',
      'Mute',
      ActionGroup.soundPicture,
      const SvgActionIcon('ic_mute', size: 28),
      (r) => r.toggleMute(),
    ),
    RemoteAction(
      'volume_up',
      'Volume up',
      ActionGroup.soundPicture,
      const SvgActionIcon('ic_volume_up'),
      (r) => r.stepVolume(true),
      label: 'Vol +',
    ),
    RemoteAction(
      'volume_down',
      'Volume down',
      ActionGroup.soundPicture,
      const SvgActionIcon('ic_volume_down'),
      (r) => r.stepVolume(false),
      label: 'Vol −',
    ),
    RemoteAction(
      'sound',
      'Sound',
      ActionGroup.soundPicture,
      const SvgActionIcon('ic_sound', size: 28),
      (r) => r.openSoundModes(),
      description: 'Sound Mode',
      needs: const {Need.tvSupport},
    ),
    RemoteAction(
      'picture',
      'Picture',
      ActionGroup.soundPicture,
      const SvgActionIcon('ic_picture'),
      (r) => r.openPictureModes(),
      description: 'Picture Mode',
      needs: const {Need.tvSupport},
    ),
    RemoteAction(
      'brightness_up',
      'Brightness up',
      ActionGroup.soundPicture,
      const SvgActionIcon('ic_brightness_up'),
      (r) => r.stepBrightness(true),
      label: 'Bright +',
      short: 'Br +',
      needs: const {Need.tvSupport},
    ),
    RemoteAction(
      'brightness_down',
      'Brightness down',
      ActionGroup.soundPicture,
      const SvgActionIcon('ic_brightness_down'),
      (r) => r.stepBrightness(false),
      label: 'Bright −',
      short: 'Br −',
      needs: const {Need.tvSupport},
    ),
    // Opens more
    RemoteAction(
      'touchpad',
      'Touchpad',
      ActionGroup.opens,
      const SvgActionIcon('ic_touchpad', size: 28),
      // A plain tap does nothing: the button answers to the finger itself
      (r) {},
      short: 'Pad',
      hold: const TouchpadHold(),
    ),
    RemoteAction(
      'keyboard',
      'Keyboard',
      ActionGroup.opens,
      const SvgActionIcon('ic_keyboard', size: 28),
      (r) => r.openKeyboard(),
      short: 'Keys',
    ),
    RemoteAction('numpad', 'Numpad', ActionGroup.opens, const WordActionIcon('123'), (r) => r.openNumpad()),
    RemoteAction(
      'colors',
      'Colors',
      ActionGroup.opens,
      const SvgActionIcon('ic_colors', size: 28, tinted: false),
      (r) => r.openColorKeys(),
      description: 'Color Buttons',
    ),
    RemoteAction(
      'media',
      'Media',
      ActionGroup.opens,
      const SvgActionIcon('ic_film', size: 28),
      (r) => r.openMediaKeys(),
      description: 'Media keys',
    ),
    // Color keys
    _colorKey('red', 'Red', _red),
    _colorKey('green', 'Green', 0xFF2E7D32),
    _colorKey('yellow', 'Yellow', 0xFFF9A825),
    _colorKey('blue', 'Blue', 0xFF1565C0),
  ]);

  static final Map<String, RemoteAction> _byId = {for (final a in fixed) a.id: a};

  /// The fixed actions this phone can offer.
  static List<RemoteAction> offered({required bool hasIr}) => [
    for (final a in fixed)
      if (hasIr || !a.needs.contains(Need.irBlaster)) a,
  ];

  static RemoteAction app(String appId, String title) => RemoteAction(
    '$appPrefix$appId',
    title,
    ActionGroup.apps,
    AppActionIcon(appId),
    (r) => r.launchApp(appId, title),
    short: title.split(' ').first,
    needs: const {Need.app},
  );

  static RemoteAction input(String inputId, String label) => RemoteAction(
    '$inputPrefix$inputId',
    label,
    ActionGroup.inputs,
    const SvgActionIcon('ic_input'),
    (r) => r.switchInput(inputId),
    needs: const {Need.input},
  );

  // Modes are named with their group, since "Standard" alone says nothing on a
  // button
  static RemoteAction soundMode(String mode, String label) => RemoteAction(
    '$soundPrefix$mode',
    'Sound: $label',
    ActionGroup.soundPicture,
    const SvgActionIcon('ic_sound', size: 28),
    (r) => r.setSoundMode(mode),
    short: label,
    needs: const {Need.tvSupport},
  );

  static RemoteAction pictureMode(String mode, String label) => RemoteAction(
    '$picturePrefix$mode',
    'Picture: $label',
    ActionGroup.soundPicture,
    const SvgActionIcon('ic_picture'),
    (r) => r.setPictureMode(mode),
    short: label,
    needs: const {Need.tvSupport},
  );

  /// The action stored as [id], or null where there is none to offer: an id from
  /// a newer version, an app, input or mode that the lookup cannot name, or one
  /// that needs an IR blaster the phone lacks.
  static RemoteAction? find(
    String id, {
    required bool hasIr,
    String? Function(String appId)? appTitle,
    String? Function(String inputId)? inputLabel,
    String? Function(String mode)? pictureLabel,
  }) {
    RemoteAction? named(
      String prefix,
      String? Function(String)? label,
      RemoteAction Function(String, String) make,
    ) {
      final rest = id.substring(prefix.length);
      final found = label?.call(rest);
      return found == null ? null : make(rest, found);
    }

    if (id.startsWith(appPrefix)) return named(appPrefix, appTitle, app);
    if (id.startsWith(inputPrefix)) return named(inputPrefix, inputLabel, input);
    if (id.startsWith(picturePrefix)) return named(picturePrefix, pictureLabel, pictureMode);
    if (id.startsWith(soundPrefix)) {
      return named(
        soundPrefix,
        (mode) => WebOsClient.soundModes.where((m) => m.$1 == mode).firstOrNull?.$2,
        soundMode,
      );
    }
    final action = _byId[id];
    return action == null || (!hasIr && action.needs.contains(Need.irBlaster)) ? null : action;
  }

  static RemoteAction _key(
    String id,
    String name,
    ActionGroup group,
    ActionIcon icon,
    String key, {
    String? label,
    String? short,
    String? description,
  }) => RemoteAction(id, name, group, icon, (r) => r.press(key), label: label, short: short, description: description);

  static RemoteAction _arrow(String id, String name, String icon, String key) => RemoteAction(
    id,
    name,
    ActionGroup.navigation,
    SvgActionIcon(icon),
    (r) => r.press(key),
    hold: RepeatHold(key),
  );

  static RemoteAction _colorKey(String id, String name, int fill) => RemoteAction(
    id,
    name,
    ActionGroup.colorKeys,
    const BlankActionIcon(),
    (r) => r.press(name.toUpperCase()),
    fill: fill,
  );
}
