#!/usr/bin/env bash
# Signs a published release with Nook's update key (in the macOS Keychain) and adds Nook.zip.sig to it.
# Nook installs an update only when Nook.zip matches this signature.
# Usage: sign_release.sh v0.24.40      (a release GitHub built, or one release.sh published)
#        sign_release.sh --file Nook.zip   (only writes Nook.zip.sig next to the file)
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PUBLIC_REPO="${NOOK_PUBLIC_REPO:-originels/nook}"

sign_file() {
  local zip="$1"
  swift "$REPO_ROOT/scripts/update_key.swift" sign "$zip" > "$zip.sig"
  swift "$REPO_ROOT/scripts/update_key.swift" verify "$zip" "$zip.sig" >/dev/null
  echo "✓ Signed $(basename "$zip") → $(basename "$zip").sig"
}

if [[ "${1:-}" == "--file" ]]; then
  sign_file "${2:?Usage: $0 --file <Nook.zip>}"
  exit 0
fi

TAG="${1:?Usage: $0 <tag> | --file <Nook.zip>}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "→ Downloading Nook.zip from $PUBLIC_REPO $TAG..."
gh release download "$TAG" --repo "$PUBLIC_REPO" --pattern Nook.zip --dir "$WORK"
sign_file "$WORK/Nook.zip"
gh release upload "$TAG" "$WORK/Nook.zip.sig" --repo "$PUBLIC_REPO" --clobber
echo "✓ Nook.zip.sig added to $TAG"
