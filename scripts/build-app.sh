#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/Alex.app"
RESOURCES_DIR="$APP_BUNDLE/Contents/Resources"
ICON_SRC="$ROOT_DIR/Resources/AppIcon.icon"

echo "Building Alex (arm64 release)..."
cd "$ROOT_DIR"
swift build -c release --arch arm64

BIN_PATH="$(swift build -c release --arch arm64 --show-bin-path)/Alex"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: Built binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "Packaging $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$RESOURCES_DIR"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/Alex"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
chmod +x "$APP_BUNDLE/Contents/MacOS/Alex"

if [[ -d "$ICON_SRC" ]]; then
  echo "Compiling macOS Liquid Glass AppIcon (Light, Dark, Tinted)..."
  PARTIAL_PLIST="$BUILD_DIR/AppIcon-Info.plist"
  xcrun actool "$ICON_SRC" \
    --compile "$RESOURCES_DIR" \
    --platform macosx \
    --minimum-deployment-target 15.0 \
    --app-icon AppIcon \
    --output-partial-info-plist "$PARTIAL_PLIST" >/dev/null

  # Export Light & Dark runtime icon images for manual in-app theme overrides.
  ICTOOL="/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool"
  if [[ -x "$ICTOOL" ]]; then
    "$ICTOOL" "$ICON_SRC" --export-image --output-file "$RESOURCES_DIR/AlexIconLight.png" \
      --platform macOS --rendition Default --width 512 --height 512 --scale 2 >/dev/null
    "$ICTOOL" "$ICON_SRC" --export-image --output-file "$RESOURCES_DIR/AlexIconDark.png" \
      --platform macOS --rendition Dark --width 512 --height 512 --scale 2 >/dev/null
  fi
fi

# Ad-hoc code sign for clean local launch on Apple Silicon.
codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true

# Refresh Finder / LaunchServices icon cache for the updated bundle.
touch "$APP_BUNDLE"

echo "Done! Launch with: open \"$APP_BUNDLE\""
