#!/usr/bin/env bash
# Usage: ./scripts/release.sh 1.0.0
set -euo pipefail

VERSION="${1:?Usage: $0 <version>}"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="/tmp/nook-release-$VERSION"
PUBLIC_REPO="${NOOK_PUBLIC_REPO:-originels/nook}"

bash "$REPO_ROOT/scripts/package_release.sh" "$DIST_DIR"
# Nook installs an update only when Nook.zip matches this signature (key in the macOS Keychain).
bash "$REPO_ROOT/scripts/sign_release.sh" --file "$DIST_DIR/Nook.zip"

echo "→ Publishing release v$VERSION to $PUBLIC_REPO..."
gh release create "v$VERSION" \
  "$DIST_DIR/Nook.dmg" \
  "$DIST_DIR/Nook.zip" \
  "$DIST_DIR/Nook.zip.sig" \
  "$DIST_DIR/checksums.txt" \
  --repo "$PUBLIC_REPO" \
  --title "Nook v$VERSION" \
  --notes "$(cat <<EOF
## Install Nook $VERSION

- **DMG Installer (recommended):** download **Nook.dmg**, open it, and drag **Nook.app** to **Applications**.
- **ZIP Archive:** download **Nook.zip**, unzip, and move **Nook.app** to **Applications**.
- **1-Line Terminal Installer:**
  \`\`\`bash
  curl -fsSL https://originels.github.io/nook/install.sh | bash
  \`\`\`

> **Gatekeeper note:** Community GitHub builds are ad-hoc signed without a paid Developer ID certificate. If macOS warns on first launch, open **System Settings → Privacy & Security → Open Anyway**, or run \`xattr -cr /Applications/Nook.app\`.

## Checksums (SHA-256)
\`\`\`
$(cat "$DIST_DIR/checksums.txt")
\`\`\`
EOF
)"

echo "✓ Released v$VERSION at https://github.com/$PUBLIC_REPO/releases/tag/v$VERSION"
