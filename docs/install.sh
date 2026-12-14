#!/usr/bin/env bash
set -euo pipefail

REPO="originels/nook"
ZIP_URL="https://github.com/$REPO/releases/latest/download/Nook.zip"
CHECKSUMS_URL="https://github.com/$REPO/releases/latest/download/checksums.txt"
INSTALL_DIR="/Applications"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "→ Downloading latest Nook release..."
curl -fL --progress-bar "$ZIP_URL" -o "$TMP_DIR/Nook.zip"

if curl -fsSL "$CHECKSUMS_URL" -o "$TMP_DIR/checksums.txt" 2>/dev/null; then
  expected="$(grep -E '\sNook\.zip$' "$TMP_DIR/checksums.txt" | awk '{print $1}' | head -n1 || true)"
  if [[ -n "$expected" ]]; then
    actual="$(shasum -a 256 "$TMP_DIR/Nook.zip" | awk '{print $1}')"
    if [[ "$actual" != "$expected" ]]; then
      echo "error: SHA-256 checksum mismatch for Nook.zip" >&2
      exit 1
    fi
    echo "✓ Verified SHA-256 ($actual)"
  fi
fi

echo "→ Extracting Nook.app..."
ditto -x -k "$TMP_DIR/Nook.zip" "$TMP_DIR/unpack"
if [[ ! -d "$TMP_DIR/unpack/Nook.app" ]]; then
  echo "error: Nook.app not found inside archive" >&2
  exit 1
fi

pkill -x Nook 2>/dev/null || true
rm -rf "$INSTALL_DIR/Nook.app"
cp -R "$TMP_DIR/unpack/Nook.app" "$INSTALL_DIR/Nook.app"
xattr -cr "$INSTALL_DIR/Nook.app" 2>/dev/null || true

echo "✓ Installed to $INSTALL_DIR/Nook.app"
echo "→ Launching Nook..."
open -a "$INSTALL_DIR/Nook.app"
