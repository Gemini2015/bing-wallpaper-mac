#!/usr/bin/env bash
# Runs the XCTest suite. XCTest is only shipped with a full Xcode installation,
# so the Xcode toolchain is selected explicitly when it is available.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

XCODE_DEVELOPER="/Applications/Xcode.app/Contents/Developer"
if [[ -z "${DEVELOPER_DIR:-}" && -d "$XCODE_DEVELOPER" ]]; then
  export DEVELOPER_DIR="$XCODE_DEVELOPER"
fi

if ! xcrun --find swift >/dev/null 2>&1; then
  echo "error: no Swift toolchain found" >&2
  exit 1
fi

if ! xcrun --sdk macosx --find swiftc >/dev/null 2>&1; then
  echo "error: no macOS SDK found" >&2
  exit 1
fi

echo "==> swift test (DEVELOPER_DIR=${DEVELOPER_DIR:-<active toolchain>})"
swift test --scratch-path .build-tests "$@"
