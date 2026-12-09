# Nook — Guide for AI Coding Agents

Nook is a native macOS 15+ `#000000` OLED Dynamic Notch companion and productivity workspace (`io.github.originels.nook`) featuring the customizable **Mark** companion, Multi-AI usage monitoring, per-app CoreAudio mixing, KeePassXC + Touch ID Passkeys, media/EventKit/camera mirror controls, clipboard history, quick capture tools and **Nook Hub**.

## Layout
- `apps/mac/Sources/` — Swift application source (`Core/`, `Shell/`, `Features/`, `DesignSystem/`, `CoucouKit/`).
- `apps/mac/Resources/` — `Info.plist`, synthesized WAVs in `Resources/sounds/`, hook relays in `Resources/Hooks/`.
- `apps/mac/project.yml` — XcodeGen spec (always regenerate `Nook.xcodeproj` via `xcodegen generate`).
- `scripts/build_app.sh` — Direct `swiftc` arm64 build & local install script.
- `scripts/package_release.sh` — Packages `Nook.dmg`, `Nook.zip` and `checksums.txt`.
- `docs/` — GitHub Pages landing page (`https://originels.github.io/nook`) with interactive notch preview and `install.sh`.

## Build & Verify
```bash
bash scripts/build_app.sh --install
```

## Rules
- Keep bundle identifier `io.github.originels.nook` (`io.github.originels.nook.appstore` for sandboxed target).
- Pure `#000000` OLED aesthetic for Nook Hub and Notch surfaces.
- Secrets stay in macOS Keychain (`io.github.originels.nook`), never on disk or in git.
- Never block Claude Code or CLI hooks (`nb-hook` exits cleanly if Nook is unavailable).
- Keep idle CPU minimal: CoreAudio ProcessTap attaches only when EQ/gain differs from neutral; TCC-gated monitors respect permission status cleanly.
