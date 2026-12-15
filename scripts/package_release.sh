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
# The window that opens with the disk: Nook on the left, Applications on the right,
# an arrow between them on a black background (scripts/dmg/background.tiff).
mkdir -p "$DMG_STAGING/.background"
cp "$REPO_ROOT/scripts/dmg/background.tiff" "$DMG_STAGING/.background/background.tiff"
RW_DMG="$DIST_DIR/Nook-rw.dmg"
hdiutil create -volname "Nook" -srcfolder "$DMG_STAGING" -ov -format UDRW -fs HFS+ "$RW_DMG" >/dev/null
MOUNT_DIR="$(hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG" | awk -F'\t' '/\/Volumes\// { print $NF; exit }')"
VOLUME="$(basename "$MOUNT_DIR")"
if ! osascript <<APPLESCRIPT
tell application "Finder"
  tell disk "$VOLUME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 840, 548}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 112
    set text size of viewOptions to 13
    set background picture of viewOptions to file ".background:background.tiff"
    set position of item "Nook.app" of container window to {170, 215}
    set position of item "Applications" of container window to {470, 215}
    update without registering applications
    delay 1
    close
  end tell
end tell
APPLESCRIPT
then
  echo "warning: Finder could not lay out the disk window; Nook.dmg opens as a plain window" >&2
fi
chmod -Rf go-w "$MOUNT_DIR" 2>/dev/null || true
sync
hdiutil detach "$MOUNT_DIR" -quiet || hdiutil detach "$MOUNT_DIR" -force -quiet
hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -ov -o "$DIST_DIR/Nook.dmg" >/dev/null
rm -f "$RW_DMG"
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
