#!/usr/bin/env bash
# Builds the Swift package and assembles build/BingWallpaper.app.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

CONFIG="${CONFIG:-release}"
BUNDLE_ID="com.bingwallpaper.mac"
APP="$ROOT/build/BingWallpaper.app"

echo "==> Building (configuration: $CONFIG)"
swift build -c "$CONFIG" --product BingWallpaper
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
BIN="$BIN_DIR/BingWallpaper"

if [[ ! -x "$BIN" ]]; then
  echo "error: executable not found at $BIN" >&2
  exit 1
fi

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/BingWallpaper"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
else
  echo "warning: Resources/AppIcon.icns is missing; the app will use the generic icon" >&2
fi

/usr/bin/plutil -lint "$APP/Contents/Info.plist" >/dev/null

echo "==> Signing (ad hoc)"
codesign --force --sign - --identifier "$BUNDLE_ID" --timestamp=none "$APP" >/dev/null 2>&1 || {
  echo "warning: ad hoc code signing failed; the app still runs from the build directory" >&2
}
codesign --verify --strict "$APP" >/dev/null 2>&1 || echo "warning: code signature verification failed" >&2

echo "==> Built $APP"
echo "    $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist") $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
