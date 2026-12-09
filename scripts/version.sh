#!/usr/bin/env bash
# Reads the application version from the single source of truth
# (Sources/BingWallpaperKit/Core/Models.swift) and optionally checks it against
# the built Info.plist and a git tag.
#
#   ./scripts/version.sh              # prints the version, e.g. 1.0.0
#   ./scripts/version.sh --check      # also require Info.plist to match
#   ./scripts/version.sh --check v1.0.0  # also require the tag to match
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODELS="$ROOT/Sources/BingWallpaperKit/Core/Models.swift"
PLIST="$ROOT/Resources/Info.plist"

VERSION="$(sed -n 's/.*public static let version = "\([^"]*\)".*/\1/p' "$MODELS" | head -n 1)"
if [[ -z "$VERSION" ]]; then
  echo "error: could not read AppInfo.version from $MODELS" >&2
  exit 1
fi

case "${1:-}" in
  "")
    printf '%s\n' "$VERSION"
    ;;

  --check)
    tag="${2:-}"
    status=0

    plist_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST" 2>/dev/null || true)"
    if [[ "$plist_version" != "$VERSION" ]]; then
      echo "error: AppInfo.version ($VERSION) does not match Info.plist CFBundleShortVersionString ($plist_version)" >&2
      status=1
    fi

    if [[ -n "$tag" && "$tag" != "v$VERSION" ]]; then
      echo "error: tag $tag does not match AppInfo.version ($VERSION); expected v$VERSION" >&2
      status=1
    fi

    if [[ $status -eq 0 ]]; then
      echo "version $VERSION OK${tag:+ (tag $tag)}"
    fi
    exit $status
    ;;

  *)
    echo "usage: $0 [--check [tag]]" >&2
    exit 64
    ;;
esac
