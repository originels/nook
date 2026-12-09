<div align="center">

<img src="docs/assets/nook-icon.png" width="96" alt="Nook app icon">

# Nook

**Turn your MacBook’s notch into a pure OLED (`#000000`) companion & productivity workspace.**

Monitor AI quotas live, control per-app audio & 10-band EQ, unlock KeePassXC passwords & passkeys with Touch ID, swipe across clipboard, media, calendar and camera mirror — all directly from the notch.

[![macOS 15+](https://img.shields.io/badge/macOS-15%2B-000000?logo=apple)](https://originels.github.io/nook)
[![Swift 5 / SwiftUI](https://img.shields.io/badge/Swift-5%20%2F%20SwiftUI-F05138?logo=swift&logoColor=white)](https://originels.github.io/nook)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)
[![Download DMG](https://img.shields.io/badge/Download-Nook.dmg-38BDF8)](https://github.com/originels/nook/releases/latest/download/Nook.dmg)

<br>

<a href="https://github.com/originels/nook/releases/latest/download/Nook.dmg">
  <img src="docs/assets/download-macos-black.png" width="220" alt="Download macOS App">
</a>

**[Interactive Website (`originels.github.io/nook`)](https://originels.github.io/nook) · [Latest Release](https://github.com/originels/nook/releases/latest) · [Support](https://originels.github.io/nook/support.html)**

</div>

---

## Highlights

- **Pure `#000000` OLED Notch UI** — Matches the physical MacBook notch seamlessly with smooth concave/convex curves, an animated companion (**Mark** by default, customizable in Nook Hub), **Nook** shown on the idle right wing, and a Dynamic Island-style low-battery warning (`≤ 20%`).
- **Live Multi-AI Quota & Activity Monitor** — Automatically detects active AI tools (Claude Code, Codex, Gemini CLI, Antigravity, Copilot CLI) and displays rolling 5h / 7d consumption gauges cleanly on the closed notch right wing + action approval cards when needed.
- **Per-App Audio Mixer & 10-Band EQ** — CoreAudio process tapping attaches on demand only when EQ or per-app gain differs from neutral, keeping idle CPU usage near zero.
- **KeePassXC Vault, Passkeys & Touch ID** — Native `.kdbx` unlocking via Touch ID and Chromium/Firefox Native Messaging proxy (`nook-kpxc-proxy`), formatted cleanly inside the notch.
- **Media, EventKit Calendar & Camera Mirror** — Apple Music / Spotify controls with artwork waves, upcoming EventKit events & reminders, and an instant live camera mirror that replaces the calendar card whenever enabled.
- **Quick Strip, Clipboard & 3-Finger Swipe** — Swipe across pages with 3 fingers on your trackpad or use the top SVG icon tabs; quick access to Screenshot, Color Picker (`NSColorSampler`), Replay Buffer Clip, Mic Recording, and Nook Hub.
- **Unified Monochrome Hub & Permission Checklist** — Pure OLED `#000000` Settings Hub with an interactive macOS setup checklist (`Installation & Autorisations`) covering Accessibility, Screen Recording, Camera, Microphone, Calendar, Bluetooth, and Music Automation.

---

## Quick Install

### Option 1 — Download Installer (Recommended)

1. Download **[`Nook.dmg`](https://github.com/originels/nook/releases/latest/download/Nook.dmg)** (or [`Nook.zip`](https://github.com/originels/nook/releases/latest/download/Nook.zip)) from **[Releases](https://github.com/originels/nook/releases/latest)**.
2. Open `Nook.dmg` and drag **Nook.app** to `/Applications`.
3. Launch **Nook**.

> **Gatekeeper note:** Community GitHub releases are ad-hoc signed (no paid Developer ID certificate yet). On first launch, if macOS says it cannot verify the developer, open **System Settings → Privacy & Security → Open Anyway**, or run:
> ```bash
> xattr -cr /Applications/Nook.app
> ```

### Option 2 — One-Line Terminal Install

```bash
curl -fsSL https://originels.github.io/nook/install.sh | bash
```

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

- **`apps/mac/Sources/Core/`** — App lifecycle, `HookServer` UNIX socket IPC (`nb-hook`), input/trackpad gestures, Keychain & window controller.
- **`apps/mac/Sources/Shell/`** — `NookClosedNotchView`, `NookNotchShape`, `IslandRootView`, `NotchHomeView`, `FlowHub` OLED Settings & `HubPermissionsSetupPage`.
- **`apps/mac/Sources/Features/`** — Multi-AI usage monitor, CoreAudio `ProcessTapEngine`, Apple Music / Spotify / EventKit / Camera Mirror, KeePassXC + `kpxc_proxy`, Clipboard, Replay Buffer.
- **`docs/`** — Static interactive demo & installer hosted at [`https://originels.github.io/nook`](https://originels.github.io/nook).
- **`scripts/`** — Direct `swiftc` builder, `.dmg`/`.zip` release packager, and clean public sync helper.

Zero telemetry. All keys stay in macOS Keychain and local app data stays under `~/Library/Application Support/Nook`.

---

## Credits & Acknowledgments

Nook was built by combining, adapting and extending ideas from the following open-source projects and tools (listed explicitly here for full attribution):

- **[Coucou](https://github.com/Louis-CFM/coucou)** — MIT-licensed original macOS notch companion architecture, HookServer IPC, agent pills, KeePassXC bridge and Flow Hub foundation.
- **[boring.notch](https://github.com/TheBoredTeam/boring.notch)** — Design inspiration for the closed/open notch geometry, sliding capsule navigation tabs, music player card and EventKit calendar layout.
- **CodeNotch** — Inspiration for multi-provider rolling 5h / 7d AI usage windows, burn-rate pace estimation and compact live activity gauge.
- **[KeePassXC](https://keepassxc.org)** — `.kdbx` vault compatibility and `org.keepassxc.keepassxc_browser` Native Messaging protocol.
- **Parakeet** — On-device speech-to-text & call note transcription support.

All **Nook** app icons, menu bar icons, room backdrop assets and synthesized UI sound effects in this repository are freshly created for Nook.

---

## License

- **Code:** [MIT License](LICENSE)
