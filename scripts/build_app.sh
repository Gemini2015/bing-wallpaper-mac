#!/usr/bin/env bash
# Builds the Swift package and assembles build/BingWallpaper.app.
#
#   ./scripts/build_app.sh               # native build of the current machine
#   UNIVERSAL=1 ./scripts/build_app.sh   # arm64 + x86_64 universal app (for releases)
#   CONFIG=debug ./scripts/build_app.sh  # debug build
#
# The version is read from Sources/BingWallpaperKit/Core/Models.swift and written
# into the assembled Info.plist, so the source stays the single source of truth.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

CONFIG="${CONFIG:-release}"
UNIVERSAL="${UNIVERSAL:-0}"
BUNDLE_ID="com.bingwallpaper.mac"
APP="$ROOT/build/BingWallpaper.app"
VERSION="$("$ROOT/scripts/version.sh")"

echo "==> Version $VERSION"
echo "==> Building (configuration: $CONFIG, universal: $UNIVERSAL)"

BINARIES=()
if [[ "$UNIVERSAL" == "1" ]]; then
  # Both slices target the minimum supported macOS version declared in
  # Package.swift; lipo merges them into one universal executable.
  TRIPLES=("arm64-apple-macosx13.0" "x86_64-apple-macosx13.0")
  # SwiftPM writes every triple to the same products directory, so each slice
  # is copied out before the next build replaces it.
  SLICES_DIR="$(mktemp -d "${TMPDIR:-/tmp}/bingwallpaper-slices.XXXXXX")"
  trap 'rm -rf "$SLICES_DIR"' EXIT
  for triple in "${TRIPLES[@]}"; do
    echo "==> Building for $triple"
    swift build -c "$CONFIG" --product BingWallpaper --triple "$triple"
    BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path --triple "$triple")"
    BIN="$BIN_DIR/BingWallpaper"
    if [[ ! -x "$BIN" ]]; then
      echo "error: executable not found at $BIN" >&2
      exit 1
    fi
    cp "$BIN" "$SLICES_DIR/$triple"
    BINARIES+=("$SLICES_DIR/$triple")
  done
else
  swift build -c "$CONFIG" --product BingWallpaper
  BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
  BIN="$BIN_DIR/BingWallpaper"
  if [[ ! -x "$BIN" ]]; then
    echo "error: executable not found at $BIN" >&2
    exit 1
  fi
  BINARIES+=("$BIN")
fi

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

if [[ "$UNIVERSAL" == "1" ]]; then
  lipo -create "${BINARIES[@]}" -output "$APP/Contents/MacOS/BingWallpaper"
else
  cp "$BIN" "$APP/Contents/MacOS/BingWallpaper"
fi
chmod +x "$APP/Contents/MacOS/BingWallpaper"

cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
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
echo "    architectures: $(lipo -archs "$APP/Contents/MacOS/BingWallpaper")"