<p align="center"><img src="docs/manual/img/icon.svg" width="112" height="112" alt="OpenAux app icon"></p>

<h1 align="center">OpenAux</h1>

<p align="center">All your Mac's sound in one small menu.<br>Switch devices, set each app's volume, and choose where each app plays.</p>

<p align="center"><b>A free, open source alternative to paid apps like SoundSource and Sound Control.</b></p>

<p align="center">
  <a href="https://github.com/oCorvus/openaux/releases/latest/download/OpenAux.zip"><img src="docs/images/download.svg" width="300" alt="Download for Mac"></a>
</p>
<p align="center"><sub>macOS 14.2 or later · <a href="#install">How to open it the first time</a></sub></p>

<p align="center">
  <img src="docs/images/panel-light.jpg" width="380" alt="OpenAux in Light Mode">
  &nbsp;&nbsp;
  <img src="docs/images/panel-dark.jpg" width="380" alt="OpenAux in Dark Mode">
</p>
<p align="center"><sub>Every output and input with its connection type and sample rate (click a rate to change it), and per-app volume, mute and output: here a DAW is sent to AirPods Max, Safari is muted, and the speakers have a slider of their own. Sample devices shown.</sub></p>

<p align="center">
  <img src="docs/images/panel-light-collapsed.jpg" width="380" alt="OpenAux with every section collapsed, Light Mode">
  &nbsp;&nbsp;
  <img src="docs/images/panel-dark-collapsed.jpg" width="380" alt="OpenAux with every section collapsed, Dark Mode">
</p>
<p align="center"><sub>Want it smaller? Collapse any section you don't need. A collapsed Output or Input still shows the device in use.</sub></p>

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/images/feature-devices.jpg" alt="Output list with AirPods Max selected, battery level and sample rates">
      <p><b>Switch devices and sample rates</b><br>Click a device to use it. Click its sample rate, such as 48 kHz, to pick another. Battery levels show here too.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/images/feature-apps.jpg" alt="Apps list with a volume slider and an output button for each app, and a volume slider for the speakers below">
      <p><b>Volume, mute and output for each app</b><br>Drag to set an app's volume, click its icon to mute it, and choose the speakers or headphones it plays through. If an app plays on a second device, that device gets a volume slider too. <b>Sync All</b> sends every app back to your main output in one click.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/images/feature-connect.jpg" alt="Disconnected AirPods Pro in the output list with a Connect button">
      <p><b>Bring your AirPods over from your phone</b><br>Keep them in the list, then click Connect. <a href="#bring-your-airpods-over-from-your-phone">How it works</a></p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/images/feature-boost.jpg" alt="App sliders past their 100% mark, shown in orange">
      <p><b>Turn quiet apps up to 200%</b><br>An optional boost, with a limiter that keeps loud peaks from distorting.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/images/feature-eq.jpg" alt="Crossfeed and EQ under the output in use, with a list of saved EQ profiles">
      <p><b>Correct your headphones, add crossfeed, or listen in mono</b><br>Import a measured EQ profile for your headphones, or make them sound more like speakers with crossfeed. Optional: you add them to the menu in Settings.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/images/feature-output.jpg" alt="An app's output menu: Set by the app, Follow main output, and every device">
      <p><b>See where each app plays</b><br>Leave it to the app, follow your main output, or always send it to one device. The menu names the device.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/images/feature-levels.jpg" alt="The level meter under the volume slider, and an orange line that says how far crossfeed went over">
      <p><b>See your levels, and know when sound clips</b><br>An optional level meter shows how loud your sound is. If crossfeed or EQ pushes it too high, the menu says by how much, and one click makes room for it.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/images/feature-bypass.jpg" alt="Bypass DAW turned on at the bottom of the menu, and the DAW's row marked Bypassed">
      <p><b>Record without added delay</b><br>With the optional <b>Bypass DAW</b> button, your DAW skips OpenAux while you record. Your other apps stay as they are.</p>
    </td>
  </tr>
</table>

## Install

1. **[Download OpenAux](https://github.com/oCorvus/openaux/releases/latest/download/OpenAux.zip)** and double-click the file to unzip it. A one-page Installation Instructions PDF is included.
2. Drag **OpenAux** into your **Applications** folder and open it.
3. macOS blocks it the first time, because it isn't notarized with a paid Apple Developer account. Click **Done**, then open **System Settings › Privacy & Security**, scroll down and click **Open Anyway**. Confirm with your password.
4. The first time you route or change the volume of an app, macOS asks to allow **audio recording**. OpenAux needs this to reroute an app's sound. Nothing is recorded or sent anywhere. It asks for **Bluetooth** only if you choose to keep a Bluetooth device in the list.

You only do this once. Later versions install from inside OpenAux: when a blue dot appears on the gear, click it, then **Install Update**.

OpenAux lives in the menu bar (the faders icon). If a full menu bar hides it, open OpenAux again from Spotlight or Finder to get a window.

## What it does

OpenAux uses only Apple's built-in audio APIs. It installs **no audio driver**, so quitting OpenAux always hands your Mac's audio straight back to macOS. No reboots to get your sound back.

**Devices**
- Pick your output and input devices from the menu bar, with volume and mute.
- **Output priority**: OpenAux uses your highest-ranked output that's connected. Pick AirPods once, and they take over whenever they connect and hand back to the next device when they disconnect. Drag them into the order you want in Settings. Every switch is checked, and retried if macOS ignored it.
- **Connect AirPods with one click**: keep the Bluetooth headphones and speakers you choose in the list while they're disconnected, and click **Connect** to bring them over from your phone ([how it works](#bring-your-airpods-over-from-your-phone)).
- Each output remembers its own volume.
- Scroll over the menu bar icon to change the volume.
- **Level meter** (optional; turn it on in Settings › General): the level of your sound before the volume, with the left side on top and the right side below. It reads sample peaks, only while the menu is open.
- **Battery level**: see the battery percentage of AirPods and other Bluetooth headphones that report it.
- See and change each device's sample rate.
- Hide devices you never use (hover and click the eye), or hide all virtual devices at once.
- **Keep mic on**: keeps AirPods' mic awake so dictation starts instantly. This lowers headphone quality while that mic is selected.

**Apps**
- **Per-app output**: send one app to any device without touching its own settings. Great for DAWs (see below).
- **Per-app volume**: a slider for every app that's playing, including browsers and chat apps such as Chrome, Safari and Discord. Quiet apps can go up to 200% if you turn on **Allow volume boost** in Settings: the slider turns orange past its 100% mark, and the menu shows when the limiter is turning peaks down.
- **Per-app mute**: click an app's icon.
- **Volume for a second device**: when an app plays on a device that isn't your main output, that device's own volume slider appears below the apps, and tells you if it's at zero or muted.
- **Sync All**: one click sends every app back to your main output.
- **Excluded apps**: apps you add in Settings › Advanced always skip OpenAux, for example games or software instruments.
- Your choices are remembered and come back when the app opens again.

**Headphone EQ, crossfeed and mono** (optional; add them in Settings › Effects)
- **EQ**: import measured headphone profiles (ParametricEQ.txt files) from any source. We recommend [autoeq.app](https://autoeq.app), a great free resource; if you like it too, give [the project](https://github.com/jaakkopasanen/AutoEq) a star. A short guide is in Settings › Effects. Save several for each device and switch between them in the menu.
- **Crossfeed**: puts some of each side into the other ear, as speakers do. Pick Light, Medium or Strong ([Bauer's method](https://bs2b.sourceforge.net/)), or set your own cutoff and level.
- **Mono**: plays the same sound on both sides, for example to check a mix.
- **Headroom**: crossfeed and EQ can push peaks past full scale. The menu tells you whenever that happens, and headroom prevents it by playing at least 3 dB quieter while either is on. It's off until you turn it on.
- Each output remembers its own EQ, crossfeed and mono. They change only what you hear, not files you export from a DAW, and add about 0.02 seconds of delay while they're on.

**When sound gets stuck**
- OpenAux notices when an app is playing but the output device has stalled, and reconnects it.
- **Reset Audio** restarts macOS's audio service when nothing plays even though the right device is selected. No reboot needed.

**Everything else**
- Compact panel that looks and feels like Control Center, in Light and Dark Mode. Collapse any section you don't use. It always fits your screen: the lists scroll if they need to, and Settings has its own window.
- Open at login.
- Speaks English, Spanish, German, French, Japanese, Simplified Chinese and Brazilian Portuguese, following your Mac's language.
- **One-click updates**: a quiet daily check puts a blue dot on the gear when a new version is out. See what's new right in OpenAux, click **Install Update**, and it updates itself and reopens. It never installs anything without asking.

### Settings

<p align="center">
  <img src="docs/images/settings-devices.png" width="440" alt="OpenAux Settings window, Devices tab">
</p>
<p align="center"><sub>Settings has its own window. Drag your outputs into the order you prefer.</sub></p>

### Bring your AirPods over from your phone

<p align="center"><img src="docs/images/connect.jpg" width="680" alt="AirPods Pro in the output list with a Connect button, then connecting"></p>

1. Click the gear in OpenAux and choose **Devices**. Under **Keep in list when disconnected**, turn on your AirPods. macOS asks once to allow Bluetooth.
2. While they're connected to your phone, they stay in the list with a **Connect** button.
3. Click it. After a few seconds, they're connected to your Mac and your sound plays through them.

You can also turn it on for other Bluetooth headphones and speakers paired with your Mac. OpenAux connects a device only when you click, and doesn't change the automatic switching built into AirPods. To remove a device you no longer have, remove it in **System Settings › Bluetooth**.

### Working with a DAW
A DAW (music and recording app) can stop or crash when its audio device disconnects, which makes wireless headphones risky. Leave your DAW's own output on a device that never disconnects, such as your Mac's speakers. Then pick your listening device (AirPods, headphones, an interface) next to the DAW in OpenAux's Apps section. You can switch outputs mid-session without the DAW stopping.

Sound that passes through OpenAux arrives about 0.02 seconds later. To record while you hear yourself through the DAW, turn on **Bypass DAW** in Settings › Advanced, then click it in the menu between takes. Your DAW then plays straight to the device in its own settings, and OpenAux adds no delay. If you hear clicks on a very busy Mac, try a larger **Buffer size** in the same place.

## Similar apps

OpenAux is a free, open source alternative to paid Mac audio apps such as [SoundSource](https://rogueamoeba.com/soundsource/) and [Sound Control](https://staticz.com/soundcontrol/). It covers device switching, per-app volume and per-app output. It also has headphone EQ from imported profiles, crossfeed and a mono button, but no equalizer you adjust by hand and no effect plugins. If you need those, take a look at them. OpenAux isn't affiliated with either.

## User manual

A full guide to every feature, with troubleshooting tips (PDF):

[English](docs/manual/UserManual.pdf) · [Español](docs/manual/UserManual-es.pdf) · [Deutsch](docs/manual/UserManual-de.pdf) · [Français](docs/manual/UserManual-fr.pdf) · [日本語](docs/manual/UserManual-ja.pdf) · [简体中文](docs/manual/UserManual-zh-Hans.pdf) · [Português (Brasil)](docs/manual/UserManual-pt-BR.pdf)

The translations (manual and app) were made with AI and may contain mistakes. If you spot one, please [say so](#feedback).

The manual is also built into the app: click the gear, then **About › User Manual**.

## Feedback

Found a problem, or have an idea? Tell us in whichever way suits you:

- **[Quick form](https://docs.google.com/forms/d/e/1FAIpQLSe2-YK2dYcvDw-PapUDL_vnFuxxDqAFsoPmnnI60MKkWkiD1g/viewform)**: no account needed.
- **[GitHub](https://github.com/oCorvus/openaux/issues/new/choose)**: public, and you can get replies. Needs a GitHub account.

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

GPL-3.0, with [Sparkle](https://sparkle-project.org) (MIT licence) for updates. You can use, study, share and modify OpenAux freely. Any modified version you distribute must also be open source under the same licence.
