#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$REPO_ROOT/apps/mac/build/dist"
FROM_APP=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --from-app)
      FROM_APP="${2:?missing path after --from-app}"
      shift 2
      ;;
    *)
      DIST_DIR="$1"
      shift
      ;;
  esac
done

PROJ_DIR="$REPO_ROOT/apps/mac"
APP_SRC="$PROJ_DIR/build/Nook.app"
DMG_STAGING="$DIST_DIR/dmg-staging"

rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR"

if [[ -n "$FROM_APP" ]]; then
  APP_SRC="$FROM_APP"
  echo "→ Packaging prebuilt bundle: $APP_SRC"
else
  echo "→ Building Nook.app..."
  bash "$REPO_ROOT/scripts/build_app.sh"
fi

if [[ ! -d "$APP_SRC" ]]; then
  echo "error: expected built bundle at $APP_SRC" >&2
  exit 1
fi

echo "→ Packaging Nook.zip..."
ditto -c -k --keepParent "$APP_SRC" "$DIST_DIR/Nook.zip"

echo "→ Packaging Nook.dmg..."
rm -rf "$DMG_STAGING"
mkdir -p "$DMG_STAGING"
cp -R "$APP_SRC" "$DMG_STAGING/Nook.app"
ln -s /Applications "$DMG_STAGING/Applications"
hdiutil create \
  -volname "Nook" \
  -srcfolder "$DMG_STAGING" \
  -ov \
  -format UDZO \
  "$DIST_DIR/Nook.dmg"
rm -rf "$DMG_STAGING"
if [[ -z "$FROM_APP" ]]; then
  rm -rf "$PROJ_DIR/build/Nook.app"
fi

(
  cd "$DIST_DIR"
  shasum -a 256 Nook.dmg Nook.zip > checksums.txt
)

echo "✓ Package artifacts ready in $DIST_DIR:"
ls -lh "$DIST_DIR"
cat "$DIST_DIR/checksums.txt"
