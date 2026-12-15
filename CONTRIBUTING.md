# Contributing to Nook

Thanks for helping improve **Nook**!

## Getting started

```bash
git clone https://github.com/originels/nook.git
cd nook
bash scripts/build_app.sh --install
```

To work with Xcode:

```bash
brew install xcodegen
cd apps/mac && xcodegen generate && open Nook.xcodeproj
```

Never edit `Nook.xcodeproj` by hand: edit `apps/mac/project.yml` and run `xcodegen generate`.

## Guidelines

- Native Swift / SwiftUI / AppKit targeting macOS 15+, with zero external Swift package dependencies.
- Keep secrets inside macOS Keychain, never in git or plain preferences.
- Zero telemetry: network calls must only target endpoints explicitly initiated by the user.
- Never block external CLI hooks (`nb-hook` must fail fast with exit `0` when Nook is closed).
- Keep idle CPU near `0%` when the notch & CoreAudio mixer are inactive.

## Pull requests

- Keep PRs focused on one topic and include screenshots or a short recording for UI changes.
- Verify `bash scripts/build_app.sh` succeeds cleanly before opening a PR.

## License of contributions

Nook is not open source: its code is © originels, all rights reserved (see [LICENSE](LICENSE)). By sending a pull request or an issue, you agree that originels may use, change and publish your contribution as part of Nook, under this license or any other, without payment.
