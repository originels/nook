<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/mark-white.svg">
  <img src="docs/assets/mark-black.svg" width="110" alt="Nook">
</picture>

# Nook

**Turn your MacBook’s notch into a pure black companion & productivity workspace.**

Monitor AI quotas live, control per-app audio & 10-band EQ, unlock KeePassXC passwords & passkeys with Touch ID, swipe across clipboard, media, calendar and camera mirror, all directly from the notch.

[![Version](https://img.shields.io/github/v/release/originels/nook?label=version&color=000000)](https://github.com/originels/nook/releases/latest)
[![Swift 5 / SwiftUI](https://img.shields.io/badge/Swift-5%20%2F%20SwiftUI-F05138?logo=swift&logoColor=white)](https://originels.github.io/nook)
[![License: All rights reserved](https://img.shields.io/badge/license-all%20rights%20reserved-lightgrey)](LICENSE)
[![Download DMG](https://img.shields.io/badge/Download-Nook.dmg-38BDF8)](https://github.com/originels/nook/releases/latest/download/Nook.dmg)

<br>

<a href="https://github.com/originels/nook/releases/latest/download/Nook.dmg">
  <img src="docs/assets/download-macos-black.png" width="220" alt="Download macOS App">
</a>

<picture><img src="docs/assets/macos.svg" width="16" height="16" alt=""></picture>&nbsp;<b>macOS 15 or later</b>&nbsp;&nbsp;&nbsp;&nbsp;<picture><img src="docs/assets/product-hunt.svg" width="16" height="16" alt=""></picture>&nbsp;<b>On Product Hunt</b>

**[Interactive Website (`originels.github.io/nook`)](https://originels.github.io/nook) · [Latest Release](https://github.com/originels/nook/releases/latest) · [Support](https://originels.github.io/nook/support.html)**

</div>

---

## See it in action

<div align="center">

<img src="docs/assets/demo/ai-at-work.gif" width="720" alt="Nook following Claude Code live in the notch, then a screenshot, the clipboard and a screen recording">

**Watch your AI work from the notch**: live code edits, screenshots, clipboard and screen recording.

<br><br>

<img src="docs/assets/demo/nook-loop.gif" width="720" alt="Nook unlocking, saying hello, then turning into a Dynamic Island and back">

**Notch or Dynamic Island**: unlock, a hello from Mark, and a liquid switch on Macs without a notch.

</div>

## Highlights

- **Pure black notch UI**: Matches the physical MacBook notch seamlessly with smooth concave/convex curves, an animated companion (**Mark** by default, customizable in Nook Hub), **Nook** shown on the idle right wing, and a Dynamic Island-style low-battery warning (`≤ 20%`).
- **Live Multi-AI Quota & Activity Monitor**: Automatically detects active AI tools (Claude Code, Codex, Gemini CLI, Antigravity, Copilot CLI) and displays rolling 5h / 7d consumption gauges cleanly on the closed notch right wing + action approval cards when needed.
- **Per-App Audio Mixer & 10-Band EQ**: CoreAudio process tapping attaches on demand only when EQ or per-app gain differs from neutral, keeping idle CPU usage near zero.
- **KeePassXC Vault, Passkeys & Touch ID**: Native `.kdbx` unlocking via Touch ID and Chromium/Firefox Native Messaging proxy (`nook-kpxc-proxy`), formatted cleanly inside the notch.
- **Media, EventKit Calendar & Camera Mirror**: Apple Music / Spotify controls with artwork waves, upcoming EventKit events & reminders, and an instant live camera mirror that replaces the calendar card whenever enabled.
- **Quick Strip, Clipboard & 3-Finger Swipe**: Swipe across pages with 3 fingers on your trackpad or use the top SVG icon tabs; quick access to Screenshot, Color Picker (`NSColorSampler`), Replay Buffer Clip, Mic Recording, and Nook Hub.
- **Unified Monochrome Hub & Permission Checklist**: Pure black Settings Hub with an interactive macOS setup checklist (`Installation & Autorisations`) covering Accessibility, Screen Recording, Camera, Microphone, Calendar, Bluetooth, and Music Automation.

---

## All Features

> Listed from the source code. Several integrations need your own account, API key or companion tool, and not every module has been tested end to end.

### Notch & companion
- Closed and open notch in pure black, with a floating pill shape on Macs without a physical notch
- Optional Liquid Glass on the open notch, towards the middle of the screen (macOS 26 or later, off by default)
- **Mark**, the animated cat companion (renameable in Nook Hub)
- Place: at the notch, as a floating island on screens without one, or along any edge of the screen (right-click to unlock it, then drag)
- Touch Bar on the MacBook Pros that have one: Mark, AI usage, music, sliders, apps and approvals, arranged in Nook Hub (not yet tried on a real Touch Bar)
- Live AI usage gauge (rolling 5h / 7d) for Claude Code, Codex, Gemini CLI, Antigravity and Copilot CLI, in auto or always-on mode
- A message when an AI usage limit has reset
- Live code page that leaves the notch after 30 minutes without activity and comes back with it
- Configurable completion sound and animation when an AI task finishes
- 3-finger swipe and icon tabs to move between pages
- Low-battery warning (20% and below)
- **Closed-Lid Keep Awake** toggle

### Media, calendar & camera
- Apple Music and Spotify controls with artwork and waves
- Synced scrolling lyrics, per track (fetched from `lrclib.net`)
- Upcoming calendar events and reminders
- Live camera mirror

### Audio
- Per-app volume mixer (CoreAudio process taps), with the live sound level in each volume bar
- 10-band equalizer
- Output and input device control

### Capture & recording
- Screenshots with area selection, annotation and text recognition (OCR)
- System color picker
- Replay buffer to save the last moments as a clip
- Screen recording and one-click microphone mute
- Clip and recording previews in Nook Hub
- File drop and upload

### Clipboard & notes
- Clipboard history for text, images, files, links and colors, with pinning and search
- Markdown notes with checklists and a detachable floating window

### Passwords & privacy
- KeePassXC `.kdbx` vaults: open or create, CSV import and export, TOTP codes, trash
- Passkeys and Touch ID unlock
- Optional camera face unlock (clipboard, and the Mac lock screen) using a user-installed ArcFace model with a blink check. It is **not** as secure as Face ID: a video of you can pass
- Browser extension proxy for Chromium and Firefox
- Screen sharing detection to hide Nook from shared screens

### AI, voice & translation
- AI chat, including a local model (Ollama)
- Offline translation (Argos Translate)
- Voice dictation
- Voice assistant, with optional ElevenLabs voices
- Call notes with on-device transcription (Parakeet)

### Agents & developer tools
- Agent activity and approval cards in the notch
- Mark’s room and desktop companion
- System vitals and developer tools

### Phone
- Mac-side pairing for iPhone and Android companions

### Productivity
- Weekly recap of your activity

### Nook Hub
- One place for modules, shortcuts, voice, privacy, devices and agent settings
- Guided setup with a macOS permission checklist
- App in English, French, German and Spanish, switched without relaunching
- In-app updates from GitHub, signed (see below)

---

## Quick Install

### Option 1: Download Installer (Recommended)

1. Download **[`Nook.dmg`](https://github.com/originels/nook/releases/latest/download/Nook.dmg)** from **[Releases](https://github.com/originels/nook/releases/latest)**.
2. Open `Nook.dmg` and drag **Nook.app** to `/Applications`.
3. Launch **Nook**.

> **Gatekeeper note:** Community GitHub releases are ad-hoc signed (no paid Developer ID certificate yet). On first launch, if macOS says it cannot verify the developer, open **System Settings → Privacy & Security → Open Anyway**, or run:
> ```bash
> xattr -cr /Applications/Nook.app
> ```

### Option 2: One-Line Terminal Install

```bash
curl -fsSL https://originels.github.io/nook/install.sh | bash
```

### Updates

- **Automatic (default):** Nook downloads the new version on its own and installs it when you quit. A **Relaunch** button installs it right away.
- **Off:** Nook only says "Nook X is available", with an **Update** button. The setting is in the Hub, under Settings, App.
- **Security:** Nook only installs a release whose `Nook.zip` matches `Nook.zip.sig`, signed with the developer's key. A file changed on the way is refused.
- **Privacy:** to check for a new version, Nook asks GitHub. GitHub sees your Mac's IP address, nothing about you or what you do in Nook.

---

## Build from Source

Requirements: macOS 15+, Xcode Command Line Tools (or Xcode 16+ & optional [XcodeGen](https://github.com/yonaskolb/XcodeGen)).

```bash
git clone https://github.com/originels/nook.git
cd nook
bash scripts/build_app.sh --install
```

To generate `Nook.xcodeproj` and open in Xcode:

```bash
brew install xcodegen
cd apps/mac
xcodegen generate
open Nook.xcodeproj
```

To build `Nook.dmg`, `Nook.zip` and `checksums.txt`:

```bash
bash scripts/package_release.sh /tmp/nook-dist
```

---

## Architecture

- **`apps/mac/Sources/Core/`**: App lifecycle, `HookServer` UNIX socket IPC (`nb-hook`), input/trackpad gestures, Keychain & window controller.
- **`apps/mac/Sources/Shell/`**: `NookClosedNotchView`, `NookNotchShape`, `IslandRootView`, `NotchHomeView`, `FlowHub` OLED Settings & `HubPermissionsSetupPage`.
- **`apps/mac/Sources/Features/`**: Multi-AI usage monitor, CoreAudio `ProcessTapEngine`, Apple Music / Spotify / EventKit / Camera Mirror, KeePassXC + `kpxc_proxy`, Clipboard, Replay Buffer.
- **`docs/`**: Static interactive demo & installer hosted at [`https://originels.github.io/nook`](https://originels.github.io/nook).
- **`scripts/`**: Direct `swiftc` builder, `.dmg`/`.zip` release packager, and clean public sync helper.

Zero telemetry. To show real quotas, Nook may ask each AI service for your own usage with the sign-in already on this Mac; it is never copied or sent elsewhere. All keys stay in macOS Keychain and local app data stays under `~/Library/Application Support/Nook`.

---

## Credits & Acknowledgments

Nook was built by combining, adapting and extending ideas from the following open-source projects and tools (listed explicitly here for full attribution):

- **[Coucou](https://github.com/Louis-CFM/coucou)**: MIT-licensed original macOS notch companion architecture, HookServer IPC, agent pills, KeePassXC bridge and Flow Hub foundation.
- **[boring.notch](https://github.com/TheBoredTeam/boring.notch)**: Design inspiration for the closed/open notch geometry, sliding capsule navigation tabs, music player card and EventKit calendar layout.
- **[CodeNotch](https://github.com/vinzdg/codenotch)**: MIT, © 2026 Vinz. Method for reading the real Claude, Codex, Antigravity and Cursor quotas, multi-provider rolling 5h / 7d usage windows, burn-rate pace and compact live gauge.
- **[Frost](https://github.com/frostbar/frost)**: MIT, © 2026 Kyle Zhang. The menu bar icon manager (`apps/mac/MenuBar`), adapted to run as a helper inside Nook and to be set from the Hub.
- **[MTMR](https://github.com/Toxblh/MTMR)**: MIT, © 2018 Anton Palgunov. Touch Bar sliders, row of open apps and permanent bar, adapted (see [THIRD_PARTY.md](THIRD_PARTY.md)).
- **[Zstandard](https://github.com/facebook/zstd)**: BSD-3-Clause, © Meta Platforms. Decode-only library (`Sources/Vendor/zstd`), used to read the Claude app's cached usage.
- **[KeePassXC](https://keepassxc.org)**: `.kdbx` vault compatibility and `org.keepassxc.keepassxc_browser` Native Messaging protocol.
- **Parakeet**: On-device speech-to-text & call note transcription support.

All **Nook** app icons, menu bar icons, room backdrop assets and synthesized UI sound effects in this repository are freshly created for Nook.

---

## License

- **Code:** © 2026 originels, all rights reserved ([LICENSE](LICENSE)). Free to download and use, the code is here to read. Copying, changing, sharing or selling it needs written permission.
- **Earlier versions:** up to 0.24.7, Nook was published under the MIT License, and copies of those versions keep it.
