#!/usr/bin/env bash
# Builds the app bundle and (re)launches it.
# Extra arguments are forwarded to the app, e.g.:
#   scripts/run.sh --support-dir /tmp/bing-wallpaper-test
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$ROOT/build/BingWallpaper.app"

"$ROOT/scripts/build_app.sh"

# Stop a previously running copy so the fresh build is used.
pkill -f "BingWallpaper.app/Contents/MacOS/BingWallpaper" 2>/dev/null || true
sleep 0.3

if [[ $# -gt 0 ]]; then
  open "$APP" --args "$@"
else
  open "$APP"
fi
echo "Launched $APP"
