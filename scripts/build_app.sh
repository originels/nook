#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROJ_DIR="$REPO_ROOT/apps/mac"
BUILD_DIR="$PROJ_DIR/build"
APP_DIR="$BUILD_DIR/Nook.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

INSTALL_TO_DESKTOP=false
if [[ "${1:-}" == "--install" ]]; then
  INSTALL_TO_DESKTOP=true
fi

# Version: every install raises the last number (1.1.0 → 1.1.1) and the build number, so two
# installed builds never share one. NOOK_VERSION=1.2.0 sets it by hand for a bigger change.
PLIST_SRC="$PROJ_DIR/Resources/Info.plist"
OLD_VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST_SRC")
OLD_BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PLIST_SRC")
VERSION="${NOOK_VERSION:-$OLD_VERSION}"
BUILD="$OLD_BUILD"
if [[ "$INSTALL_TO_DESKTOP" == true ]]; then
  [[ -n "${NOOK_VERSION:-}" ]] || VERSION="${OLD_VERSION%.*}.$((${OLD_VERSION##*.} + 1))"
  BUILD=$((OLD_BUILD + 1))
fi
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "error: version must look like 1.2.3 (got '$VERSION')" >&2
  exit 1
fi

echo "→ Building Nook $VERSION ($BUILD) from $PROJ_DIR"
rm -rf "$BUILD_DIR/Mark.app" "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

# Gather Swift sources (CoucouKit + DesignSystem + Core + Shell + Features)
SWIFT_FILES=()
while IFS= read -r -d '' f; do
  SWIFT_FILES+=("$f")
done < <(find "$PROJ_DIR/Sources" -name "*.swift" -print0 | sort -z)

# Compile the vendored zstd decoder
clang -c -O2 -target arm64-apple-macos15.0 "$PROJ_DIR/Sources/Vendor/zstd/zstddeclib.c" -o "$BUILD_DIR/zstddeclib.o"

# Compile Swift sources
swiftc \
  -O -whole-module-optimization \
  -parse-as-library \
  -target arm64-apple-macos15.0 \
  -swift-version 5 \
  "${SWIFT_FILES[@]}" "$BUILD_DIR/zstddeclib.o" \
  -framework AppKit \
  -framework SwiftUI \
  -framework Foundation \
  -framework Combine \
  -framework Network \
  -framework AVFAudio \
  -framework Security \
  -framework ServiceManagement \
  -framework ApplicationServices \
  -framework QuartzCore \
  -framework Carbon \
  -framework CoreAudio \
  -framework AudioToolbox \
  -framework Accelerate \
  -framework CoreMediaIO \
  -framework EventKit \
  -framework Vision \
  -framework ScreenCaptureKit \
  -framework AVFoundation \
  -framework CoreMedia \
  -framework IOBluetooth \
  -framework CoreBluetooth \
  -framework Contacts \
  -framework Speech \
  -framework StoreKit \
  -framework UserNotifications \
  -framework PDFKit \
  -framework CloudKit \
  -framework Intents \
  -framework IOKit \
  -framework LocalAuthentication \
  -framework CryptoKit \
  -lsqlite3 \
  -Xlinker -weak_framework -Xlinker FoundationModels \
  -o "$MACOS_DIR/Nook"

# Build KeePassXC-Browser native messaging proxy inside Nook.app/Contents/MacOS/nook-kpxc-proxy
if [[ -f "$PROJ_DIR/Proxy/kpxc_proxy.swift" ]]; then
  swiftc \
    -O \
    -parse-as-library \
    -target arm64-apple-macos15.0 \
    -swift-version 5 \
    "$PROJ_DIR/Proxy/kpxc_proxy.swift" \
    -framework Foundation \
    -o "$MACOS_DIR/nook-kpxc-proxy"
fi

# The menu bar helper (from Frost, MIT): its own small app, for macOS 26 and later
MENUBAR_DIR="$PROJ_DIR/MenuBar"
HELPER="$CONTENTS_DIR/Helpers/NookMenuBar.app"
FROST_LIB="$BUILD_DIR/FrostCore"
mkdir -p "$HELPER/Contents/MacOS" "$HELPER/Contents/Resources" "$FROST_LIB"
FROST_FILES=(); while IFS= read -r -d '' f; do FROST_FILES+=("$f"); done < <(find "$MENUBAR_DIR/FrostCore" -name "*.swift" -print0 | sort -z)
HELPER_FILES=(); while IFS= read -r -d '' f; do HELPER_FILES+=("$f"); done < <(find "$MENUBAR_DIR/Frost" "$MENUBAR_DIR/App" -name "*.swift" -print0 | sort -z)
swiftc -emit-module -emit-library -static -O -whole-module-optimization -parse-as-library \
  -module-name FrostCore -target arm64-apple-macos26.0 -swift-version 6 "${FROST_FILES[@]}" \
  -emit-module-path "$FROST_LIB/FrostCore.swiftmodule" -o "$FROST_LIB/libFrostCore.a"
swiftc -O -whole-module-optimization -parse-as-library \
  -module-name NookMenuBar -target arm64-apple-macos26.0 -swift-version 6 -I "$FROST_LIB" -L "$FROST_LIB" -lFrostCore \
  "${HELPER_FILES[@]}" "$PROJ_DIR/Sources/Features/Productivity/MenuBar/MenuBarMessages.swift" -o "$HELPER/Contents/MacOS/NookMenuBar"
cp "$MENUBAR_DIR/Resources/Info.plist" "$HELPER/Contents/Info.plist"
cp -R "$MENUBAR_DIR/Resources/fr.lproj" "$MENUBAR_DIR/Resources/en.lproj" "$MENUBAR_DIR/LICENSE-Frost" "$HELPER/Contents/Resources/"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $BUILD" "$HELPER/Contents/Info.plist"

# Generate Info.plist with resolved variables
cp "$PROJ_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleDevelopmentRegion en" "$CONTENTS_DIR/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleExecutable Nook" "$CONTENTS_DIR/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $BUILD" "$CONTENTS_DIR/Info.plist"
GIT_HASH=$(git -C "$REPO_ROOT" rev-parse --short HEAD 2>/dev/null || echo "unknown")
/usr/libexec/PlistBuddy -c "Add :NookGitHash string $GIT_HASH" "$CONTENTS_DIR/Info.plist" 2>/dev/null || \
/usr/libexec/PlistBuddy -c "Set :NookGitHash $GIT_HASH" "$CONTENTS_DIR/Info.plist"

# Copy sounds, Hooks scripts and whats-new.json
if [[ -d "$PROJ_DIR/Resources/sounds" ]]; then
  cp -R "$PROJ_DIR/Resources/sounds" "$RESOURCES_DIR/sounds"
fi
if [[ -d "$PROJ_DIR/Resources/LangLogos" ]]; then
  cp -R "$PROJ_DIR/Resources/LangLogos" "$RESOURCES_DIR/LangLogos"
fi
if [[ -d "$PROJ_DIR/Resources/Hooks" ]]; then
  cp -R "$PROJ_DIR/Resources/Hooks" "$RESOURCES_DIR/Hooks"
  chmod +x "$RESOURCES_DIR/Hooks/"*.sh "$RESOURCES_DIR/Hooks/"*.py 2>/dev/null || true
fi
if [[ -f "$PROJ_DIR/Resources/whats-new.json" ]]; then
  cp "$PROJ_DIR/Resources/whats-new.json" "$RESOURCES_DIR/whats-new.json"
fi

# Copy Room assets directly into Resources/Room (used without actool)
ROOM_SRC="$PROJ_DIR/Assets.xcassets/Room"
if [[ -d "$ROOM_SRC" ]]; then
  mkdir -p "$RESOURCES_DIR/Room"
  find "$ROOM_SRC" -type f \( -name "*.png" -o -name "*.jpg" -o -name "*.svg" \) -exec cp {} "$RESOURCES_DIR/Room/" \;
fi

# Convert Localizable.xcstrings and InfoPlist.xcstrings (macOS permission texts) into .lproj bundles
XCSTRINGS="$PROJ_DIR/Resources/Localizable.xcstrings"
if [[ -f "$XCSTRINGS" ]]; then
  python3 - "$XCSTRINGS" "$PROJ_DIR/Resources/InfoPlist.xcstrings" "$RESOURCES_DIR" <<'PY'
import json, os, sys

src, info_src, dst = sys.argv[1:4]
with open(src, 'r', encoding='utf-8') as f:
    data = json.load(f)
with open(info_src, 'r', encoding='utf-8') as f:
    info = json.load(f)["strings"]

strings = data.get("strings", {})
# Only the complete languages are shipped, even if the catalog holds pieces of others.
langs = {"en", "fr", "de", "es"}

def esc(s: str) -> str:
    return (s.replace("\\", "\\\\")
             .replace('"', '\\"')
             .replace("\n", "\\n")
             .replace("\r", "\\r")
             .replace("\t", "\\t"))

for lang in sorted(langs):
    lproj = os.path.join(dst, f"{lang}.lproj")
    os.makedirs(lproj, exist_ok=True)
    out_path = os.path.join(lproj, "Localizable.strings")
    lines = []
    for key, entry in strings.items():
        locs = entry.get("localizations", {})
        val = None
        if lang in locs:
            su = locs[lang].get("stringUnit", {})
            val = su.get("value")
        if val is None and "en" in locs:
            val = locs["en"].get("stringUnit", {}).get("value")
        if val is None:
            val = key
        # Handle plural/substitutions gracefully if stringUnit missing
        lines.append(f'"{esc(key)}" = "{esc(val)}";\n')
    with open(out_path, 'w', encoding='utf-8') as out:
        out.writelines(lines)
    with open(os.path.join(lproj, "InfoPlist.strings"), 'w', encoding='utf-8') as out:
        for key, entry in info.items():
            locs = entry["localizations"]
            out.write(f'"{key}" = "{esc(locs.get(lang, locs["en"])["stringUnit"]["value"])}";\n')
print(f"Generated {len(langs)} .lproj bundles from Localizable.xcstrings")
PY
fi

# Convert Menubar images into Resources root
MENUBAR_IMG="$PROJ_DIR/Assets.xcassets/MenuBarIcon.imageset"
if [[ -d "$MENUBAR_IMG" ]]; then
  cp "$MENUBAR_IMG"/*.png "$RESOURCES_DIR/" 2>/dev/null || true
  if [[ -f "$MENUBAR_IMG/menubar.png" ]]; then
    cp "$MENUBAR_IMG/menubar.png" "$RESOURCES_DIR/MenuBarIcon.png"
  fi
  if [[ -f "$MENUBAR_IMG/menubar@2x.png" ]]; then
    cp "$MENUBAR_IMG/menubar@2x.png" "$RESOURCES_DIR/MenuBarIcon@2x.png"
  fi
  if [[ -f "$MENUBAR_IMG/menubar@3x.png" ]]; then
    cp "$MENUBAR_IMG/menubar@3x.png" "$RESOURCES_DIR/MenuBarIcon@3x.png"
  fi
fi

# Build AppIcon.icns from AppIcon.appiconset if iconutil is available
ICONSET_SRC="$PROJ_DIR/Assets.xcassets/AppIcon.appiconset"
if command -v iconutil >/dev/null 2>&1 && [[ -d "$ICONSET_SRC" ]]; then
  TMP_ICONSET="$BUILD_DIR/AppIcon.iconset"
  rm -rf "$TMP_ICONSET"
  mkdir -p "$TMP_ICONSET"
  cp "$ICONSET_SRC/icon_16x16.png"      "$TMP_ICONSET/icon_16x16.png"      2>/dev/null || true
  cp "$ICONSET_SRC/icon_16x16@2x.png"   "$TMP_ICONSET/icon_16x16@2x.png"   2>/dev/null || true
  cp "$ICONSET_SRC/icon_32x32.png"      "$TMP_ICONSET/icon_32x32.png"      2>/dev/null || true
  cp "$ICONSET_SRC/icon_32x32@2x.png"   "$TMP_ICONSET/icon_32x32@2x.png"   2>/dev/null || true
  cp "$ICONSET_SRC/icon_128x128.png"    "$TMP_ICONSET/icon_128x128.png"    2>/dev/null || true
  cp "$ICONSET_SRC/icon_128x128@2x.png" "$TMP_ICONSET/icon_128x128@2x.png" 2>/dev/null || true
  cp "$ICONSET_SRC/icon_256x256.png"    "$TMP_ICONSET/icon_256x256.png"    2>/dev/null || true
  cp "$ICONSET_SRC/icon_256x256@2x.png" "$TMP_ICONSET/icon_256x256@2x.png" 2>/dev/null || true
  cp "$ICONSET_SRC/icon_512x512.png"    "$TMP_ICONSET/icon_512x512.png"    2>/dev/null || true
  cp "$ICONSET_SRC/icon_512x512@2x.png" "$TMP_ICONSET/icon_512x512@2x.png" 2>/dev/null || true
  if iconutil -c icns "$TMP_ICONSET" -o "$RESOURCES_DIR/AppIcon.icns" 2>/dev/null; then
    /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$CONTENTS_DIR/Info.plist" 2>/dev/null || \
    /usr/libexec/PlistBuddy -c "Set :CFBundleIconFile AppIcon" "$CONTENTS_DIR/Info.plist"
  fi
  rm -rf "$TMP_ICONSET"
fi

# Copy MenuBarIcon if present
MENUBAR_PDF="$PROJ_DIR/Assets.xcassets/MenuBarIcon.imageset"
if [[ -d "$MENUBAR_PDF" ]]; then
  cp "$MENUBAR_PDF"/* "$RESOURCES_DIR/" 2>/dev/null || true
fi

# macOS ties permissions (microphone, camera, accessibility…) to the signature. With the local
# "Nook Signing" certificate it stays the same from one build to the next, so they are kept.
# Ad-hoc otherwise: each build is then a new app for macOS. The certificate is self-signed, so
# it is not listed by `find-identity -v`.
SIGN_IDENTITY="-"
if security find-identity -p codesigning 2>/dev/null | grep -q '"Nook Signing"'; then
  SIGN_IDENTITY="Nook Signing"
elif security find-identity -v -p codesigning 2>/dev/null | grep -q 'Apple Development'; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/{print $2; exit}')"
else
  echo "⚠ No signing certificate: macOS will ask for Nook's permissions again after this build"
fi
codesign --force --deep --sign "$SIGN_IDENTITY" --entitlements "$PROJ_DIR/Resources/Mark.entitlements" "$APP_DIR"

echo "✓ Built: $APP_DIR (identity: $SIGN_IDENTITY)"

if [[ "$INSTALL_TO_DESKTOP" == true ]]; then
  INSTALL_DIR="${NOOK_INSTALL_DIR:-$HOME/Desktop}"
  INSTALL_APP="$INSTALL_DIR/Nook.app"
  mkdir -p "$INSTALL_DIR"
  rm -rf "$INSTALL_DIR/Mark.app" "$INSTALL_APP"
  cp -R "$APP_DIR" "$INSTALL_APP"
  rm -rf "$APP_DIR"

  # Unregister stale build LaunchServices entries so macOS TCC shows "Nook" cleanly.
  LSREG="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
  if [[ -x "$LSREG" ]]; then
    "$LSREG" -u "$BUILD_DIR/Mark.app" 2>/dev/null || true
    "$LSREG" -u "$APP_DIR" 2>/dev/null || true
    "$LSREG" -u "$INSTALL_DIR/Mark.app" 2>/dev/null || true
    "$LSREG" -f "$INSTALL_APP" 2>/dev/null || true
  fi
  # Keep the new numbers, now that this version is installed. project.yml generates Info.plist.
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $BUILD" "$PLIST_SRC"
  perl -0pi -e "s/CFBundleVersion: \"$OLD_BUILD\"\n(\s+)CFBundleShortVersionString: \"\Q$OLD_VERSION\E\"/CFBundleVersion: \"$BUILD\"\n\$1CFBundleShortVersionString: \"$VERSION\"/" "$PROJ_DIR/project.yml"
  echo "✓ Installed Nook $VERSION ($BUILD) to $INSTALL_APP"

  # Register KeePassXC-Browser Native Messaging manifests for installed Chromium/Firefox browsers
  PROXY_BIN="$INSTALL_APP/Contents/MacOS/nook-kpxc-proxy"
  if [[ -x "$PROXY_BIN" ]]; then
    install_chrome_manifest() {
      local dir="$1/NativeMessagingHosts"
      mkdir -p "$dir"
      cat > "$dir/org.keepassxc.keepassxc_browser.json" <<EOF
{
  "allowed_origins": [
    "chrome-extension://pdffhmdngciaglkoonimfcmckehcpafo/",
    "chrome-extension://oboonakemofpalcgghocfoadofidjkkk/"
  ],
  "description": "Nook KeePassXC integration with native messaging support",
  "name": "org.keepassxc.keepassxc_browser",
  "path": "$PROXY_BIN",
  "type": "stdio"
}
EOF
    }
    [[ -d "/Applications/Google Chrome.app" || -d "$HOME/Library/Application Support/Google/Chrome" ]] && install_chrome_manifest "$HOME/Library/Application Support/Google/Chrome"
    [[ -d "/Applications/Brave Browser.app" || -d "$HOME/Library/Application Support/BraveSoftware/Brave-Browser" ]] && install_chrome_manifest "$HOME/Library/Application Support/BraveSoftware/Brave-Browser"
    [[ -d "/Applications/Arc.app" || -d "$HOME/Library/Application Support/Arc/User Data" ]] && install_chrome_manifest "$HOME/Library/Application Support/Arc/User Data"
    [[ -d "/Applications/Microsoft Edge.app" || -d "$HOME/Library/Application Support/Microsoft Edge" ]] && install_chrome_manifest "$HOME/Library/Application Support/Microsoft Edge"
    [[ -d "/Applications/Chromium.app" || -d "$HOME/Library/Application Support/Chromium" ]] && install_chrome_manifest "$HOME/Library/Application Support/Chromium"
    [[ -d "/Applications/Vivaldi.app" || -d "$HOME/Library/Application Support/Vivaldi" ]] && install_chrome_manifest "$HOME/Library/Application Support/Vivaldi"
    if [[ -d "/Applications/Firefox.app" || -d "$HOME/Library/Application Support/Firefox" ]]; then
      mkdir -p "$HOME/Library/Application Support/Mozilla/NativeMessagingHosts"
      cat > "$HOME/Library/Application Support/Mozilla/NativeMessagingHosts/org.keepassxc.keepassxc_browser.json" <<EOF
{
  "allowed_extensions": [
    "keepassxc-browser@keepassxc.org"
  ],
  "description": "Nook KeePassXC integration with native messaging support",
  "name": "org.keepassxc.keepassxc_browser",
  "path": "$PROXY_BIN",
  "type": "stdio"
}
EOF
    fi
    echo "✓ Browser extension manifests updated"
  fi
fi
