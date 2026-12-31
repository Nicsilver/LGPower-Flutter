/// Mirrors `ReleaseNotes.kt`. `code` is the versionCode that shipped the
/// release; everything before 1.22.0 shipped as versionCode 1, which is
/// harmless because [ReleaseNotes.since] is only ever compared against codes
/// from 1.30.0 onwards (the first release that stored a `last_seen_version`
/// marker). Keep notes to one line each — the dialog renders each as a row.
class Release {
  const Release(this.code, this.name, this.date, this.notes);

  final int code;
  final String name;
  final String date;
  final List<String> notes;
}

class ReleaseNotes {
  ReleaseNotes._();

  static List<Release> since(int lastSeenCode) =>
      all.where((r) => r.code > lastSeenCode).toList();

  /// Notes that mention IR only make sense on a phone with a blaster. On any
  /// other phone the feature does not exist, so its history is dropped too
  /// (and a release left with no notes disappears with it).
  static List<Release> forDevice(List<Release> releases, {required bool hasIr}) {
    if (hasIr) return releases;
    return [
      for (final r in releases)
        if (r.notes.any(_isNotIr))
          Release(r.code, r.name, r.date, r.notes.where(_isNotIr).toList()),
    ];
  }

  static final RegExp _irWord = RegExp(r'\bIR\b');

  static bool _isNotIr(String note) => !_irWord.hasMatch(note);

  // Newest first — ported verbatim from the Kotlin source (spec 5.3).
  static const List<Release> all = [
    Release(72, '1.46.1', '2026-12-31', [
      'Old LG TVs (2014, webOS 1.x): autocorrect and cutting text in Direct no longer leave letters behind on the TV',
    ]),
    Release(71, '1.46.0', '2026-12-30', [
      'New: make the remote your own. Swap, add, remove and drag buttons, also numbers and TV apps, and every TV can have its own. Turn on Edit buttons under Settings > Advanced > Experimental features. Hold a button to start',
      'Lock buttons in Settings keeps your buttons as you set them',
      'Remote layouts are now for everyone, under Settings > Appearance',
    ]),
    Release(68, '1.45.2', '2026-12-30', [
      'Hold Backspace in the keyboard to keep deleting, one letter at a time, until you let go',
      'Old LG TVs (2014, webOS 1.x): cutting text in Direct now removes all of it on the TV',
    ]),
    Release(67, '1.45.1', '2026-12-27', [
      'Volume and brightness now follow the TV, also when you use its own remote or change the picture mode',
      'Dragging a slider always ends on the level you let go at',
      'New in the Input menu: TV, for antenna and cable channels',
      'A quick double tap in a list no longer closes the remote',
    ]),
    Release(66, '1.45.0', '2026-12-27', [
      'New keyboard with two modes. Direct sends every letter to the TV as you type. Type and send works as before, and now stays open after sending',
      "Backspace and Enter from the phone now work on the TV",
      "The keyboard says when the TV is off or can't be reached, and keeps your text",
    ]),
    Release(65, '1.44.2', '2026-12-26', [
      'Old LG TVs (2014, webOS 1.x): Power now turns the TV off, and the status dot, volume level and app shortcuts work',
      'Screen Off no longer stays lit when the TV refuses it',
      "The app now says so when a TV can't change picture or sound settings from an app",
    ]),
    Release(63, '1.44.1', '2026-12-25', [
      "Settings > About > Contact now writes to the app's own address, tinyremote@gniststudio.com",
    ]),
    Release(62, '1.44.0', '2026-12-25', [
      'New: remote layouts. Six other remotes, like Big dial, Slabs and Touch, and each TV can have its own. Pick one under Settings > Appearance > Remote layouts',
      'New Play/Pause button in the row with Power. Media now has a film strip icon and still opens rewind and forward',
      "The Picture list now matches your TV's model year",
    ]),
    Release(59, '1.43.1', '2026-12-23', [
      'Choosing Standard under Picture now switches the TV to Standard. Before, nothing happened',
    ]),
    Release(58, '1.43.0', '2026-12-09', [
      'If your router gives the TV a new address, the app now finds it again by itself and keeps your pairing',
    ]),
    Release(57, '1.42.0', '2026-11-15', [
      "Settings: new switches to turn off swiping to change the volume or brightness, so the pills can't jump by accident. Taps still work",
    ]),
    Release(56, '1.41.1', '2026-10-28', [
      'Arrow keys show one press highlight again instead of two',
    ]),
    Release(55, '1.41.1', '2026-10-28', [
      'The app is now called Tiny TV Remote',
    ]),
    Release(54, '1.41.0', '2026-10-26', [
      'Service menu over Wi-Fi, so it works on any phone',
      'The IR service menu has its own page',
      'New option: touchpad instead of the D-pad, with a D-pad button to swap the arrows back in',
      'Buttons show a ripple when pressed, and you can tap anywhere on a settings row to toggle it',
      'Keyboard: clearer messages, and on newer TVs that block typing, Send searches on the TV instead',
      'Touchpad moves the full distance and no longer jumps or freezes when the connection hiccups',
      'Faster, smoother d-pad and touchpad on slow TVs or Wi-Fi; the first press after coming back to the app is near-instant',
      'Settings > About > Copy connection report',
    ]),
    Release(53, '1.40.7', '2026-10-16', [
      'The remote fits on phones around 400 points wide instead of cutting off the right-hand buttons',
      'Removed a stray dot on the channel-up button',
      'Phones with an IR blaster can skip setup and go straight to the IR service remote',
    ]),
    Release(52, '1.40.6', '2026-10-06', [
      'Small fixes behind the scenes',
    ]),
    Release(51, '1.40.5', '2026-10-06', [
      'The app is now called Power Remote',
    ]),
    Release(50, '1.40.4', '2026-10-04', [
      'Settings > About shows the app version up top',
      "On iPhone you can leave an optional tip there if you like the app. It doesn't unlock anything",
    ]),
    Release(49, '1.40.3', '2026-10-04', [
      'Load apps from TV shows every app icon on the first try',
    ]),
    Release(48, '1.40.2', '2026-09-28', [
      'Finding the TV right after allowing local network access, no need to search again',
    ]),
    Release(46, '1.40.0', '2026-09-26', [
      'Back button at the top of Settings on iPhone',
      'Power wakes TVs on a network cable too: both the Wi-Fi and the wired address get the wake signal',
    ]),
    Release(45, '1.39.0', '2026-09-23', [
      "Phone volume buttons change the TV's volume while the remote is open",
      'Volume slider works with a receiver or soundbar on HDMI ARC or optical, by stepping the volume keys',
    ]),
    Release(44, '1.38.0', '2026-09-18', [
      "Power: when the TV doesn't answer a wake, a hint names the two TV settings it needs",
    ]),
    Release(43, '1.37.0', '2026-09-15', [
      'Haptic ticks on iPhone',
      'The tour ends back on the remote',
    ]),
    Release(41, '1.36.1', '2026-09-13', [
      "The after-wake picker lists the TV's inputs even while the TV is off, from the last connection",
    ]),
    Release(40, '1.36.0', '2026-09-13', [
      'Choose what the TV shows after waking it: Home, leave as is, an input or one of your shortcuts (Settings › Controls)',
      'Volume slider: the level you let go at is checked against the TV and corrected if a set ignored it',
    ]),
    Release(39, '1.35.0', '2026-09-12', [
      'Several TVs: tap the name at the top to switch or add; Settings › TVs to rename or remove',
      'Media keys: rewind, play, pause and forward behind a new Media button under the d-pad',
      'Up to 8 app shortcuts in two rows',
      'OK and Live TV keys on the numpad page',
      'Channel buttons can replace the brightness slider (Settings › Controls)',
      'Guided tour of the remote after setup, replayable from Settings › About',
      'Theme editor: Light/Dark swaps the base palette, the preview is interactive',
      "Finds a TV connected to the phone's own hotspot",
      "Wake-on-LAN also sent directly to the TV's address, for TVs on another VLAN",
    ]),
    Release(38, '1.34.0', '2026-09-11', [
      'Settings gear and status dot no longer hide under the status bar on Android 15',
    ]),
    Release(37, '1.33.0', '2026-09-11', [
      'Keep screen on toggle in Settings, for a phone used as a dedicated remote',
    ]),
    Release(36, '1.32.0', '2026-09-11', [
      "Enter the TV's IP address by hand in setup, for TVs on another VLAN or wired through a dongle",
    ]),
    Release(35, '1.31.2', '2026-09-11', [
      'Touchpad lock grows out of the button, 0.6 s hold',
      'Touchpad overlay follows light themes',
    ]),
    Release(34, '1.31.1', '2026-09-11', [
      'Locked to portrait',
      'Picker rows light up when tapped',
      'No flash of the old theme when switching themes',
    ]),
    Release(33, '1.31.0', '2026-09-10', [
      'Power widget works over Wi-Fi and Wake-on-LAN, IR only as a fallback',
      'Widgets no longer name a specific TV model in the widget picker',
    ]),
    Release(32, '1.30.0', '2026-09-07', [
      "Connection dot follows the TV's real power state, no more flicker",
      'Power button works when the TV is in standby',
      'TV shows as off the instant you turn it off',
      'Release notes in Settings › About',
    ]),
    Release(31, '1.29.1', '2026-09-07', [
      'Brightness and picture mode work again on the newest TV firmware',
    ]),
    Release(30, '1.29.0', '2026-09-01', [
      'Numpad mode behind the 123 button',
    ]),
    Release(29, '1.28.1', '2026-08-31', [
      'Main remote fits 360dp screens',
      'Pairing screen gives up after 30 seconds instead of spinning forever',
    ]),
    Release(28, '1.28.0', '2026-08-31', [
      'Pairing fixed on the newest TV firmware',
      'Netflix replaces Stremio as a default shortcut',
    ]),
    Release(27, '1.27.0', '2026-08-31', [
      'IR service remote for factory menus, under Settings › Advanced',
    ]),
    Release(26, '1.26.0', '2026-08-31', [
      'TV traffic always goes over Wi-Fi, even if the phone prefers mobile data',
      'Fixed a crash, discovery matching other devices, and the IP saving too early',
    ]),
    Release(25, '1.25.0', '2026-08-31', [
      'Color button row stays open for repeated presses',
    ]),
    Release(24, '1.24.0', '2026-07-22', [
      'Under the hood only: automatic Play Store publishing',
    ]),
    Release(23, '1.23.0', '2026-07-21', [
      'Targets Android 16',
    ]),
    Release(22, '1.22.0', '2026-07-14', [
      'First Google Play release',
      'Theme editor and more built-in themes',
    ]),
    Release(1, '1.21.0', '2026-05-11', [
      'First-time setup: find, pick and pair your TV',
    ]),
    Release(1, '1.20.0', '2026-05-11', [
      'One persistent connection, snappier commands',
      'Faster on/off detection',
      'Redesigned picker sheets',
    ]),
    Release(1, '1.19.0', '2026-05-10', [
      'Keyboard no longer pushes the remote around',
    ]),
    Release(1, '1.18.0', '2026-05-10', [
      'Press animations on the d-pad, pills and buttons',
      'Monochrome icon for themed icons on Android 13 and up',
      'Light theme fixes for mute and screen-off',
    ]),
    Release(1, '1.17.0', '2026-05-08', [
      'Themes: light, dark and Darcula',
    ]),
    Release(1, '1.16.0', '2026-05-08', [
      'Redesigned settings screen',
      'IR power moved to a long-press on Power',
      'Color buttons',
      'Long-press Back sends Exit',
    ]),
    Release(1, '1.15.0', '2026-05-05', [
      'Sound mode picker',
    ]),
    Release(1, '1.14.0', '2026-05-04', [
      'Wake on LAN: Power and shortcuts turn the TV on',
      'Home button above the d-pad',
      'Channel up/down as an alternative to brightness',
      'Fixed a crash when no TV IP was set',
    ]),
    Release(1, '1.13.0', '2026-04-13', [
      'Picture mode picker with the current mode highlighted',
      'Back and Menu moved below the d-pad',
    ]),
    Release(1, '1.12.0', '2026-04-13', [
      'Two-finger scroll in locked touchpad mode',
    ]),
    Release(1, '1.11.0', '2026-04-13', [
      'New keyboard sheet',
      "Screen-off and input icons match the TV's own",
    ]),
    Release(1, '1.10.0', '2026-04-12', [
      'Long-press Power turns the TV off over Wi-Fi',
      'More accurate connection dot',
      'Touchpad: tap to click, faster lock, smoother tracking',
    ]),
    Release(1, '1.9.0', '2026-04-12', [
      'Volume and brightness pills drag like sliders, with haptic ticks',
      'Mute and screen-off buttons show their state',
      'Input source picker',
      'Last volume and brightness restored on open',
    ]),
    Release(1, '1.8.0', '2026-04-12', [
      'Volume and brightness levels shown in the pills',
    ]),
    Release(1, '1.7.0', '2026-04-10', [
      'Connection dot refreshes while the app is open',
    ]),
    Release(1, '1.6.0', '2026-04-10', [
      'Connection status dot',
      'TV found automatically on startup',
    ]),
    Release(1, '1.5.0', '2026-04-10', [
      'Fixed the app switcher icon',
    ]),
    Release(1, '1.4.0', '2026-04-10', [
      'Phone volume keys control the TV',
      'New app icon',
    ]),
    Release(1, '1.3.0', '2026-04-09', [
      'Brightness up and down buttons',
    ]),
    Release(1, '1.2.0', '2026-04-09', [
      'Widget icons dimmed to match system icons',
    ]),
    Release(1, '1.1.0', '2026-04-09', [
      'Home screen widgets for app shortcuts',
    ]),
    Release(1, '1.0.0', '2026-04-09', [
      'First release: d-pad, volume, touchpad, keyboard and app shortcuts over Wi-Fi',
      'IR power, OK and screen-off widgets',
      'Finds the TV on your network automatically',
    ]),
  ];
}
