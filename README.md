<p align="center">
  <img src="screenshots/readme/banner.svg" width="100%" alt="Tiny TV Remote. A remote for LG TVs running webOS.">
</p>

<p align="center">
  Your iPhone as the remote for your LG TV, over your own Wi-Fi.<br>
  Free, and it runs on Android too. No ads, no account, nothing tracked.
</p>

<p align="center">
  <a href="https://testflight.apple.com/join/mdTaUyVH"><img src="screenshots/readme/get-testflight.svg" width="49%" alt="Join the TestFlight beta for iPhone"></a>
  <a href="../../releases/latest"><img src="screenshots/readme/get-github.svg" width="49%" alt="Download the Android APK from GitHub"></a>
</p>

### Tap, and the TV answers

<img src="screenshots/readme/tv-answers.svg" width="100%" alt="Each tap on the phone changes the TV: power, arrows, volume, apps">

It talks to the TV over your own network, so there is nothing to point at. Power wakes the TV from standby.

### Seven layouts

<img src="screenshots/readme/layouts.png" width="100%" alt="The seven remote layouts, from the full remote to a plain touchpad">

Start with every button, or pick a simpler one. Each TV can have its own.

### Media keys, numbers and a touchpad

<img src="screenshots/readme/screens.png" width="100%" alt="The remote with media keys, the numpad, the touchpad and the settings">

There is a keyboard too, so you can search by typing on the phone instead of hunting letters on the TV.

### Eight themes

<img src="screenshots/readme/themes.svg" width="100%" alt="The remote in all eight themes">

Or make your own, with a live preview.

<p align="center">
  <a href="../../releases/latest"><picture><source media="(prefers-color-scheme: dark)" srcset="https://img.shields.io/github/v/release/Nicsilver/Tiny-TV-Remote?label=version&style=flat-square&labelColor=2B2B2B&color=E53935"><img alt="Latest version" src="https://img.shields.io/github/v/release/Nicsilver/Tiny-TV-Remote?label=version&style=flat-square&labelColor=000000&color=E53935"></picture></a>
  <a href="https://testflight.apple.com/join/mdTaUyVH"><picture><source media="(prefers-color-scheme: dark)" srcset="https://img.shields.io/badge/iOS-13%20and%20up-0E5FA8?style=flat-square&labelColor=2B2B2B&color=0E5FA8"><img alt="iOS 13 and up" src="https://img.shields.io/badge/iOS-13%20and%20up-0E5FA8?style=flat-square&labelColor=000000&color=0E5FA8"></picture></a>
  <a href="https://gniststudio.com/tinyremote/"><picture><source media="(prefers-color-scheme: dark)" srcset="https://img.shields.io/badge/webOS-every%20version-0B7A55?style=flat-square&labelColor=2B2B2B&color=0B7A55"><img alt="Works on every webOS version" src="https://img.shields.io/badge/webOS-every%20version-0B7A55?style=flat-square&labelColor=000000&color=0B7A55"></picture></a>
  <a href="https://flutter.dev"><picture><source media="(prefers-color-scheme: dark)" srcset="https://img.shields.io/badge/built%20with-Flutter-5B2EA6?style=flat-square&labelColor=2B2B2B&color=5B2EA6"><img alt="Built with Flutter" src="https://img.shields.io/badge/built%20with-Flutter-5B2EA6?style=flat-square&labelColor=000000&color=5B2EA6"></picture></a>
</p>

<details>
<summary><b>Everything it does</b></summary>

- **Every webOS version**, including the 2025 and 2026 sets (webOS 25 and 26) that quietly broke pairing for most remote apps
- **Power** over the network: Wake-on-LAN turns the TV on from standby, and the status dot follows the TV's real power state.
- **Several TVs**: tap the name at the top to switch or add one. Each TV keeps its own pairing, shortcuts and layout.
- **Arrows, OK, Back, Home, Input and Mute**, with hold to repeat on the arrows
- **Volume and brightness** as sliders that follow the TV. Brightness can be swapped for channel buttons.
- **App shortcuts**: up to eight, picked from the apps on your TV
- **Touchpad**: drag from the button to move the pointer, or hold it to lock a full-screen pad
- **Keyboard**: type and send, or let every letter go straight to the TV, with Backspace and Enter. Works in the TV's search and browser.
- **Media keys** (rewind, play, pause, forward) and the four colour keys
- **Numpad** with channels, OK, LIST, Guide, Info, subtitles, Exit and Live TV
- **Picture mode, sound mode and input** pickers, and a Screen Off that blanks the panel while the TV stays on
- **Seven layouts**, and a button editor you can switch on under Settings › Advanced › Experimental features
- **Eight themes**, plus an editor for your own with a live preview
- **Service menu** (Settings › Advanced): EZ-Adjust and IN-Start over Wi-Fi, or over IR on an Android phone with a blaster. Careful in there.
- **Keep screen on** for a spare phone used as the remote, with a warning about OLED burn-in
- A short **guided tour** after setup, replayable from Settings › About

</details>

<details>
<summary><b>Setup</b></summary>

1. Put the phone on the same network as the TV. A TV connected to the phone's own hotspot works too.
2. Open the app. It searches the network and lists the TVs it finds. On iPhone, say yes when it asks to use your local network.
3. Tap your TV, accept the pairing prompt on the TV screen, and give the TV a name.

Pairing is remembered, so later commands connect instantly. If the TV sits on another VLAN, or is wired through a dongle that discovery can't see, use **Enter IP address manually** on the setup screen. Across VLANs the phone needs to reach the TV on TCP port 3001, and Wake-on-LAN only crosses the boundary if your router forwards it.

</details>

<details>
<summary><b>If the TV doesn't turn on</b></summary>

The TV needs **Turn on via Wi-Fi** enabled: Settings › General › Devices › External Devices › TV On With Mobile. On 2025 and newer sets it is Support › IP control settings › Wake on LAN.

If waking only works for a few minutes after switching the TV off, also enable Quick Start+ (Always Ready on 2022 and newer models) so the network stays awake in standby.

</details>

<details>
<summary><b>Build from source</b></summary>

```bash
flutter pub get
flutter run
```

</details>

[Website](https://gniststudio.com/tinyremote/) | [Support](https://gniststudio.com/tinyremote/support/) | [Privacy](https://gniststudio.com/tinyremote/privacy/)

The Android version on Google Play is a separate app with its own repo: [Nicsilver/LGPower](https://github.com/Nicsilver/LGPower).

I am not affiliated with LG Electronics, and neither is this app.
