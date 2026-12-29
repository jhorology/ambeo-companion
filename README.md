# Ambeo Companion

[English](README.md) | [日本語](README.ja.md)

A macOS menu bar application designed for seamless control and integration with the Sennheiser AMBEO Soundbar Mini (Plus and Max are unverified).

It resolves volume adjustment limitations in macOS eARC / HDMI passthrough setups, providing keyboard media key integration, automatic Dolby Atmos volume compensation, force wake-up from Eco Standby, on-screen display (OSD), and global shortcut support.

---

## Features

- **Media Key Integration & Volume Sync**:
  - Intercepts volume keys (Volume Up, Volume Down, Mute) from Apple Magic Keyboards and Mac keyboards, synchronizing them in real time with the AMBEO Soundbar's hardware volume—which cannot typically be controlled via eARC from macOS.
- **macOS-Native HUD / OSD (On-Screen Display)**:
  - Displays a clean HUD resembling the native macOS volume indicator whenever volume or sound modes are changed.
  - Detects external adjustments made via the physical remote, hardware buttons, or Web UI in real time using long polling, immediately reflecting them on the OSD.
  - Shows the AMBEO level beside the name. The Atmos, Night, Voice, and Eco badges have a white outline when off and a colored fill when on.
  - Smoothly tracks the active screen in multi-monitor setups with fluid fade animations.
- **Atmos Boost (Automatic Dolby Atmos Volume Compensation)**:
  - Automatically boosts playback volume by a configurable amount (0–40%) during Dolby Atmos playback, eliminating noticeable volume drops when switching between Dolby Atmos (Spatial Audio) and stereo PCM tracks in mixed playlists.
  - The boost is deferred while the soundbar is muted — every AMBEO volume write unmutes the hardware — and is applied as soon as you unmute.
- **Stealth Rewind (Experimental)**:
  - Prevents the beginning of tracks in Apple Music (`Music.app`) from being cut off during HDMI/eARC physical format transitions (e.g., switching between Stereo PCM and Dolby Atmos).
  - When a format change is detected while `Music.app` is playing, the app immediately mutes the AMBEO Soundbar, waits for the soundbar decoder to lock onto the new input format, rewinds `Music.app` to `0:00` via Automation, waits a configurable delay (`Stealth Rewind Delay`, default 250 ms) for pre-seek audio buffers to drain, and then unmutes (the 5-second safety timeout is armed when the transition starts, so it also covers a slow mute request; mute and unmute requests are capped at 2 s each, and the soundbar is never left muted).
- **Fallback Audio Format Control**:
  - Automatically falls back to a designated format (e.g., 48 kHz 2ch) when Dolby Atmos is not playing, preventing macOS from defaulting to 192 kHz and causing unnecessary processing overhead or latency.
- **Auto Standby Control (Authenticated)**:
  - Displays the soundbar's current auto-standby timeout (`Off / 5 min / 10 min / 15 min / 30 min`) in Settings and lets you change it directly—an option hidden in the official Smart Control app and Web UI.
  - On firmware 1.0.138+ where `settings:/system/*` writes require device authentication (`authMode = setData`), prompts for your Smart Control device password on demand and signs the write with `HMAC_SHA256`. The password is kept only in memory for the current session and is never written to disk.
- **Device Password Change (No Factory Reset)**:
  - Changes the soundbar's webserver password (`webserver:changePassword`) directly from **Settings > Network Device > Device Password** (or from the terminal via `./Scripts/change-password.py`) using `HMAC_SHA256_AES256`, avoiding a full factory reset when the Web UI provides no password-change screen.
- **Wake Up Soundbar (One-Click & One-Key Force Wake)**:
  - Instantly wakes the soundbar and restores HDMI TV audio with a single action—via the menu bar "Wake Up Soundbar" item or an assigned global shortcut—even if the soundbar has entered Eco Standby and severed the HDMI/eARC audio link.
  - Eliminates the need for manual workarounds such as toggling between AirPlay and HDMI.
- **Global Shortcuts**:
  - Assign customizable hotkeys to control key functions at any time:
    - Volume Up / Volume Down / Mute (Available when Media Key Interception is turned off)
    - Wake Up Soundbar (Instantly wake from standby and restore HDMI)
    - Toggle AMBEO 3D Mode (On / Off)
    - Cycle AMBEO 3D Level (Light / Standard / Boost)
    - Switch Sound Presets (Adaptive, Music, Movie, News, Neutral, Sports)
    - Toggle Night Mode (On / Off)
    - Toggle Voice Enhancement (On / Off)
    - Cycle LED Brightness (All LEDs together, or LED Bar / AMBEO Logo / Codec LED individually: Off / 25% / 50% / 100%)
- **Launch at Login**:
  - Fully compliant with macOS 13+ `ServiceManagement` (`SMAppService.mainApp`). Easily enable background launch at Mac startup with a single click in Settings.
- **mDNS Device Auto-Discovery**:
  - Automatically discovers AMBEO Soundbars on the local network, allowing instant connection without manually specifying an IP address.

---

## Requirements

- **OS**: macOS 14.0 (Sonoma) or later
- **Swift / Xcode**: Swift 6.0+ / Xcode 16+
- **Supported Devices**: Sennheiser AMBEO Soundbar Mini / Plus / Max (Plus and Max are unverified)

---

## Build & Packaging

Build using SPM (Swift Package Manager). Xcode is not required.

### 1. Debug Run

```bash
swift run AmbeoCompanion
```

### 2. Debug Build

```bash
swift build
```

### 3. Release Build
```bash
swift build -c release --product AmbeoCompanion
```

### 4. Package macOS App Bundle (`AmbeoCompanion.app`)
Run the included packaging script to compile the release build, bundle resources, and apply ad-hoc code signing automatically:

```bash
swift Scripts/PackageApp.swift
```

What the script does:
1. Builds an optimized binary via `swift build -c release --product AmbeoCompanion`
2. Creates the standard `AmbeoCompanion.app` bundle structure (`Contents/MacOS`, `Contents/Resources`)
3. Copies the executable, `Info.plist`, app icon (`AppIcon.icns`), and dependency package resources (`KeyboardShortcuts_KeyboardShortcuts.bundle`)
4. Applies ad-hoc code signing with `codesign --deep --force --options runtime --sign - AmbeoCompanion.app`

### 4. Launching the App
The generated app bundle can be launched directly:

```bash
open AmbeoCompanion.app
```

### 5. Install to `/Applications`
The following script handles building, signing, copying to `/Applications/AmbeoCompanion.app`, and resetting privacy permissions that are invalidated by re-signing:

```bash
Scripts/install.sh
```

Capturing media keys requires **System & App Protection Override** with **Override System Protections** (macOS 27.3+; **Choose Apps** is not enough), **Device Control and Data Access** (macOS 27.0–27.2), or **Accessibility** (earlier macOS), because an active event tap intercepts and consumes the events. In addition, **Stealth Rewind** requires **Automation (`Music.app`)** permission. The script resets TCC registrations and launches the app. Its Permissions window shows each permission status and opens the corresponding System Settings pane. Enable the switches manually; the app checks for changes and activates each feature once its required permissions are allowed. You can set up later and reopen the Permissions window from the menu bar.

---

## Required Permissions & Security Settings

Volume keys from Magic Keyboards or Macs are captured via `CGEventTap`, consumed, and forwarded to the AMBEO Soundbar. In addition, **Stealth Rewind** controls `Music.app` via AppleEvents:

- **System Settings > Privacy & Security > System & App Protection Override** (macOS 27.3+), **Device Control and Data Access** (macOS 27.0–27.2) or **Accessibility** (earlier macOS)
- **System Settings > Privacy & Security > Automation > Ambeo Companion > Music** (required when Stealth Rewind is enabled)
- **System Settings > Privacy & Security > Local Network** (macOS 15+; required for mDNS device discovery)

If `AmbeoCompanion.app` is not listed, click `+` to add `/Applications/AmbeoCompanion.app` and toggle the switch on. On macOS 27.3+, choose **Override System Protections** when asked and confirm each warning; with **Choose Apps** the Permissions window reports that the media keys cannot be captured. For Automation, click **Allow Access** in the app's Permissions window to trigger the macOS consent prompt.

Local Network access has no public API, so the app's Permissions window can only infer it: it reports **Allowed** once mDNS discovery returns a soundbar, and **No soundbar found - check Local Network** when the result stays empty.

When that happens the menu bar loses its soundbar controls (Preset, AMBEO Mode / Level, Night Mode, Voice Enhancement) because they need a connected soundbar. The app opens its **Permissions** window on its own once discovery stays silent for 15 seconds, and the menu shows **Open Local Network Settings...** - allow Ambeo Companion there. This app has no Local Network prompt of its own (it runs as an accessory app), so the toggle is the only way in.

`Scripts/install.sh` resets this grant on every reinstall and opens that pane for you. Running the app with `swift run AmbeoCompanion` is not gated: a bare binary has no `Info.plist`, so `NSBonjourServices` does not apply to it.

Every time the app is rebuilt, its ad-hoc signature checksum changes, which invalidates existing permissions even if the toggles appear on. Running `Scripts/install.sh` will reset the TCC registrations and launch permission onboarding. If media keys or Stealth Rewind do not work, run the script or toggle the switches off and back on in each pane.

---

## The Mystery of AMBEO Standby Mode (Technical Notes)

When using an AMBEO Soundbar with a Mac through a PC monitor's eARC output (e.g., Dell AW3225QF), Auto Standby (`settings:/system/maxIdleTime`) behaves in counter-intuitive ways due to how StreamSDK / `imx8af:playlogic` manages HDMI input:

1. **HDMI is modeled as a virtual "live broadcast" player**:
   - Internally, AMBEO abstracts AirPlay, Spotify, Bluetooth, and HDMI onto a single `player:player/data` state machine (`serviceID = "HDMI"`, `live = true`, `audioType = "audioBroadcast"`).
   - `powermanager` decides whether to run the Auto Standby timer (`maxIdleTime`) solely from `player.state`, **not** from HDMI audio presence or hardware silence detection (`uipopcorn:ecoModeState`).
2. **Two opposite failure modes**:
   - **Never enters Standby (`player.state == "playing"`)**: After a reboot, after ending an AirPlay session, or after activating `ui:/inputs/hdmiTv`, AMBEO runs `stopped -> transitioning -> playing` and stays in `playing` even when the Mac is completely silent and `ecoModeState == true`. While `playing`, `maxIdleTime` never fires.
   - **Drops to Standby mid-playback (`player.state == "transitioning"` or `"stopped"`)**: Conversely, if `player.state` is `transitioning` or `stopped`, AMBEO enters `networkStandby` after `maxIdleTime` even while audio (such as YouTube) is actively playing over HDMI.
3. **HDMI-CEC wake limitations**:
   - When connected behind a monitor's eARC port, direct CEC wake frames from macOS (Playback Device `4`) to AMBEO (Audio System `5`)—such as `System Audio Mode Request` (`0x70`) or `Power On` (`0x44 0x6D`)—are ACKed on the bus but do not wake AMBEO from `networkStandby`.
4. **How Ambeo Companion solves this (Sync HDMI State for Auto Standby)**:
   - When **Auto Standby** is non-zero and **Auto Wake** is set to **On Audio Playback**, the optional **Sync HDMI State for Auto Standby** setting (enabled by default) synchronizes Mac CoreAudio playback (`isRunning`) with AMBEO's `player.state`:
     - After **30 seconds of Mac silence**, if AMBEO is online on the `HDMI` input in `playing` state, Ambeo Companion sends `player:player/control` (`stop`) so AMBEO's own `maxIdleTime` timer starts reliably. Other inputs such as AirPlay or Spotify are never touched.
     - When Mac audio playback starts, Ambeo Companion activates `ui:/inputs/hdmiTv` not only from `networkStandby`, but also from `stopped` (during the countdown before Standby) or HDMI `transitioning` (preventing mid-playback Standby drops).
   - You can inspect AMBEO's live `powermanager:target`, `player.state`, `ecoModeState`, CoreAudio state, and decoded HDMI-CEC frames with `swift Scripts/monitor_standby.swift` (use `--cec-mode listen` or `--cec-mode off` to avoid sending CEC probes).

---

## Regenerate App Icon (Optional)

To modify or regenerate the app icon, run the vector generation script to automatically produce a multi-resolution `.icns` file from a 1024x1024 PNG:

```bash
swift Scripts/GenerateAppIcon.swift
```

---

## License

[MIT License](LICENSE)
