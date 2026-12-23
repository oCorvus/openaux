<h1 align="center">OpenAux</h1>

<p align="center">A free, open source menu bar app for controlling your Mac's audio. A lightweight alternative to SoundSource.</p>

<p align="center">
  <a href="https://github.com/oCorvus/openaux/releases/latest/download/OpenAux.zip"><img src="docs/images/download.svg" width="300" alt="Download for Mac"></a>
</p>
<p align="center"><sub>macOS 14.2 or later · <a href="#install">How to open it the first time</a></sub></p>

<p align="center">
  <img src="docs/images/panel-light.png" width="330" alt="OpenAux in Light Mode">
  &nbsp;&nbsp;
  <img src="docs/images/panel-dark.png" width="330" alt="OpenAux in Dark Mode">
</p>
<p align="center"><sub>Every output and input with its connection type and sample rate (click a rate to change it), and per-app volume, mute and output: here a DAW is sent to AirPods Max and Safari is muted. Sample devices shown.</sub></p>

<p align="center">
  <img src="docs/images/panel-light-collapsed.png" width="330" alt="OpenAux with every section collapsed, Light Mode">
  &nbsp;&nbsp;
  <img src="docs/images/panel-dark-collapsed.png" width="330" alt="OpenAux with every section collapsed, Dark Mode">
</p>
<p align="center"><sub>Collapse any section you don't need. A collapsed Output or Input still shows the device in use.</sub></p>

## Install

1. **[Download OpenAux](https://github.com/oCorvus/openaux/releases/latest/download/OpenAux.zip)** and double-click the file to unzip it. A one-page Installation Instructions PDF is included.
2. Drag **OpenAux** into your **Applications** folder and open it.
3. macOS blocks it the first time, because it isn't notarized with a paid Apple Developer account. Click **Done**, then open **System Settings › Privacy & Security**, scroll down and click **Open Anyway**. Confirm with your password.
4. The first time you route or change the volume of an app, macOS asks to allow **audio recording**. OpenAux needs this to reroute an app's sound. Nothing is recorded or sent anywhere.

macOS may ask for these again after you install a new version.

OpenAux lives in the menu bar (the faders icon). If a full menu bar hides it, open OpenAux again from Spotlight or Finder to get a window.

## What it does

OpenAux uses only Apple's built-in audio APIs. It installs **no audio driver**, so quitting OpenAux always hands your Mac's audio straight back to macOS. No reboots to get your sound back.

**Devices**
- Pick your output and input devices from the menu bar, with volume and mute.
- **Output priority**: OpenAux uses your highest-ranked output that's connected. Pick AirPods once, and they take over whenever they connect and hand back to the next device when they disconnect. Fine-tune the order in Settings. Every switch is checked, and retried if macOS ignored it.
- Each output remembers its own volume.
- Scroll over the menu bar icon to change the volume.
- **Battery level**: see the battery percentage of AirPods and other Bluetooth headphones that report it.
- See and change each device's sample rate.
- Hide devices you never use (hover and click the eye), or hide all virtual devices at once.
- **Keep mic on**: keeps AirPods' mic awake so dictation starts instantly. This lowers headphone quality while it's on.

**Apps**
- **Per-app output**: send one app to any device without touching its own settings. Great for DAWs (see below).
- **Per-app volume**: a slider for every app that's playing, including browsers and chat apps such as Chrome, Safari and Discord. Quiet apps can go up to 200% if you turn on **Allow volume boost** in Settings.
- **Per-app mute**: click an app's icon.
- **Sync All**: one click sends every app back to the Mac output.
- Your choices are remembered and come back when the app opens again.

**When sound gets stuck**
- OpenAux notices when an app is playing but the output device has stalled, and reconnects it.
- **Reset Audio** restarts macOS's audio service when nothing plays even though the right device is selected. No reboot needed.

**Everything else**
- Compact panel that looks and feels like Control Center, in Light and Dark Mode. Collapse any section you don't use.
- Open at login.
- Speaks English, Spanish, German, French, Japanese, Simplified Chinese and Brazilian Portuguese, following your Mac's language.
- Check for Updates, plus a quiet daily check that tells you when a new version is out.

### Working with a DAW
A DAW (music and recording app) can stop or crash when its audio device disconnects, which makes wireless headphones risky. Leave your DAW's own output on a device that never disconnects, such as your Mac's speakers. Then pick your listening device (AirPods, headphones, an interface) next to the DAW in OpenAux's Apps section. You can switch outputs mid-session without the DAW stopping.

## User manual

A full guide to every feature, with troubleshooting tips (PDF):

[English](docs/manual/UserManual.pdf) · [Español](docs/manual/UserManual-es.pdf) · [Deutsch](docs/manual/UserManual-de.pdf) · [Français](docs/manual/UserManual-fr.pdf) · [日本語](docs/manual/UserManual-ja.pdf) · [简体中文](docs/manual/UserManual-zh-Hans.pdf) · [Português (Brasil)](docs/manual/UserManual-pt-BR.pdf)

The translations (manual and app) were made with AI and may contain mistakes. If you spot one, please open an issue.

The manual is also built into the app under **More › User Manual**.

## Requirements

macOS 14.2 or later. Developed and tested on macOS 26 with Apple silicon. The download also includes an Intel version, which hasn't been tested.

## Build from source

Needs Xcode 26 (for the Light/Dark app icon) or just the Xcode Command Line Tools.

```sh
scripts/build-app.sh --install
```

This builds `build/OpenAux.app`, copies it to Applications and opens it. Optional: run `scripts/create-signing-cert.sh` once first, so macOS remembers OpenAux's permissions across rebuilds.

## Tip: no sound and OpenAux isn't running?

The same fix that Reset Audio uses works from Terminal:

```sh
sudo killall coreaudiod
```

## License

GPL-3.0. You can use, study, share and modify OpenAux freely. Any modified version you distribute must also be open source under the same licence.
