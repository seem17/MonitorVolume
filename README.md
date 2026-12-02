# MonitorVolume

Tiny macOS menu bar app that controls an external monitor's built-in speakers over DDC/CI
(VCP `0x62` volume, `0x8D` mute). macOS can't set volume on HDMI / DisplayPort / USB-C monitor audio,
so this talks to the monitor directly, the same way BetterDisplay and MonitorControl do.

- Menu bar buttons: volume down, mute, volume up, plus a slider
- Keyboard volume keys control the monitor when it's the active output (Shift+Option for fine steps)
- On-screen volume indicator
- Apple Silicon only (uses the private `IOAVService` API)

## Build

```sh
./build.sh
open build/MonitorVolume.app
```

Needs Xcode command line tools. No dependencies.

## Permissions

Keyboard keys need **Accessibility** (System Settings > Privacy & Security > Accessibility).
The app is ad-hoc signed, so re-grant it after every rebuild.

## Monitor setup

Enable DDC/CI in the monitor's OSD menu and select the monitor as the sound output.
