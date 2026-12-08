#!/usr/bin/env bash
# End-to-end smoke test for Bing Wallpaper for macOS.
#
#   ./scripts/smoke_test.sh                    # full run: build, network, wallpaper
#                                              # apply+restore, GUI launch, LaunchAgent
#   SKIP_NETWORK=1 ./scripts/smoke_test.sh     # local checks only: build/bundle, CLI
#                                              # menus, LaunchAgent round trip
#   SKIP_GUI=1 ./scripts/smoke_test.sh         # skip the GUI menu bar launch step
#   SKIP_BUILD=1 ./scripts/smoke_test.sh       # reuse an existing build/BingWallpaper.app
#   KEEP_ARTIFACTS=1 ./scripts/smoke_test.sh   # keep the menu bar screenshot
#
# Environment:
#   SKIP_NETWORK=1   Skip every step that needs www.bing.com or changes the
#                    desktop picture (self-test, wallpaper apply, GUI launch).
#   SKIP_GUI=1       Skip the detached GUI menu bar launch (needs a GUI session).
#   SKIP_BUILD=1     Do not run scripts/build_app.sh; assert the existing bundle.
#   KEEP_ARTIFACTS=1 Copy the optional menu bar screenshot to ARTIFACTS_DIR.
#   ARTIFACTS_DIR    Destination for kept screenshots
#                    (default: build/smoke-artifacts).
#   SCREENSHOT_RECT  screencapture -R region (default: 1700,0,1420,50 — menu bar,
#                    right half of the primary display).
#
# Safety guarantees (verified at the end of every run):
#   * the desktop picture is snapshotted first and ALWAYS restored (also from the
#     EXIT trap on failure/interrupt); the restore is verified with
#     `--print-wallpaper`.
#   * the login LaunchAgent is installed and removed again; a pre-existing
#     com.bingwallpaper.mac.launchagent.plist is backed up and restored. Other
#     users' launch agents are never touched.
#   * the GUI process is always terminated (TERM then KILL) and checked gone.
#   * the temporary support directory is removed.
#
# Exit status: 0 = every check passed, 1 = at least one check failed,
#              2 = the run could not continue (setup/build failure).
#
# This script is non-destructive and safe to run repeatedly on a developer
# machine. It never needs sudo, Accessibility or Automation permissions.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$ROOT/build/BingWallpaper.app"
BIN="$APP/Contents/MacOS/BingWallpaper"
LAUNCH_AGENTS_DIR="$HOME/Library/LaunchAgents"
PLIST="$LAUNCH_AGENTS_DIR/com.bingwallpaper.mac.launchagent.plist"

SKIP_NETWORK="${SKIP_NETWORK:-0}"
SKIP_GUI="${SKIP_GUI:-0}"
SKIP_BUILD="${SKIP_BUILD:-0}"
KEEP_ARTIFACTS="${KEEP_ARTIFACTS:-0}"
ARTIFACTS_DIR="${ARTIFACTS_DIR:-$ROOT/build/smoke-artifacts}"
SCREENSHOT_RECT="${SCREENSHOT_RECT:-1700,0,1420,50}"

PASS_COUNT=0
FAIL_COUNT=0
SKIP_COUNT=0
FAILURES=()

TEMP_DIR=""
SELF_TEST_STATE=""
GUI_PID=""
WALLPAPER_ORIGINAL=""
WALLPAPER_MAY_HAVE_CHANGED=0
INITIAL_WALLPAPER_SIGNATURE=""
LAUNCH_AGENT_BACKUP=""
LAUNCH_AGENT_EXISTED_BEFORE=0
# 0 when a pre-existing agent could not be moved aside: in that case the script
# must not touch the login item at all (GUI launch and step f are skipped).
LAUNCH_AGENT_SAFE_TO_TEST=1
OTHER_AGENTS_BEFORE=""
SCREENSHOT_PATH=""

# ---------------------------------------------------------------------------
# Output helpers
# ---------------------------------------------------------------------------

section() { printf '\n== %s ==\n' "$1"; }

pass() {
  printf '  [PASS] %s\n' "$1"
  PASS_COUNT=$((PASS_COUNT + 1))
}

fail() {
  printf '  [FAIL] %s\n' "$1"
  FAIL_COUNT=$((FAIL_COUNT + 1))
  FAILURES+=("$1")
}

skip() {
  printf '  [SKIP] %s\n' "$1"
  SKIP_COUNT=$((SKIP_COUNT + 1))
}

warn() { printf '  [WARN] %s\n' "$1"; }

note() { printf '  %s\n' "$1"; }

# ---------------------------------------------------------------------------
# Small utilities
# ---------------------------------------------------------------------------

# Runs a command with a wall-clock timeout (uses perl, which ships with macOS).
run_with_timeout() {
  local seconds="$1"
  shift
  if command -v perl >/dev/null 2>&1; then
    perl -e 'alarm shift; exec @ARGV' "$seconds" "$@"
  else
    "$@"
  fi
}

# Reads a (dotted) value out of a JSON file. Prints "true"/"false" for booleans,
# nothing when the path does not exist.
json_value() {
  local file="$1"
  local dotted="$2"
  python3 - "$file" "$dotted" 2>/dev/null <<'PY'
import json
import sys

try:
    with open(sys.argv[1], encoding="utf-8") as handle:
        value = json.load(handle)
except Exception:
    sys.exit(1)

for key in sys.argv[2].split("."):
    if key == "":
        continue
    if isinstance(value, list):
        value = value[int(key)]
    else:
        value = value[key]

if isinstance(value, bool):
    print("true" if value else "false")
elif value is None:
    print("")
else:
    print(value)
PY
}

# Prints the resolved desktop picture paths, one per line.
wallpaper_signature() {
  "$BIN" --print-wallpaper 2>/dev/null | python3 -c '
import json
import os
import sys

try:
    payload = json.load(sys.stdin)
except Exception:
    sys.exit(1)
paths = [os.path.realpath(path) if path else "" for path in payload.get("screens") or []]
print("|".join(paths))
' 2>/dev/null
}

# True when every display reports `$1` (resolved) as its desktop picture.
# NOTE: `python3 -c` (not `python3 -` + heredoc) is required here so Python
# reads the JSON from the pipe on stdin.
wallpaper_all_screens_are() {
  "$BIN" --print-wallpaper 2>/dev/null | python3 -c '
import json
import os
import sys

target = os.path.realpath(sys.argv[1])
try:
    payload = json.load(sys.stdin)
except Exception:
    sys.exit(2)
screens = [path for path in payload.get("screens") or [] if path]
if not screens:
    sys.exit(3)
sys.exit(0 if all(os.path.realpath(path) == target for path in screens) else 1)
' "$1"
}

# True when any display reports the given file as its desktop picture.
# (Uses `python3 -c` so stdin stays connected to the JSON pipe.)
wallpaper_has_path() {
  "$BIN" --print-wallpaper 2>/dev/null | python3 -c '
import json
import os
import sys

target = os.path.realpath(sys.argv[1])
try:
    payload = json.load(sys.stdin)
except Exception:
    sys.exit(2)
screens = [path for path in payload.get("screens") or [] if path]
sys.exit(0 if any(os.path.realpath(path) == target for path in screens) else 1)
' "$1"
}

# True when the file lives inside the given directory (after resolving symlinks,
# so /var vs /private/var does not matter).
path_is_inside() {
  python3 - "$1" "$2" <<'PY'
import os
import sys

path = os.path.realpath(sys.argv[1])
root = os.path.realpath(sys.argv[2])
sys.exit(0 if path == root or path.startswith(root + os.sep) else 1)
PY
}

list_other_launch_agents() {
  ls -1 "$LAUNCH_AGENTS_DIR" 2>/dev/null \
    | grep -v '^com\.bingwallpaper\.mac\.launchagent\.plist$' \
    | sort || true
}

assert_file_exists() {
  if [[ -f "$1" ]]; then
    pass "$2"
  else
    fail "$2 (missing: $1)"
  fi
}

assert_dir_exists() {
  if [[ -d "$1" ]]; then
    pass "$2"
  else
    fail "$2 (missing directory: $1)"
  fi
}

assert_contains() {
  local haystack="$1"
  local needle="$2"
  local label="$3"
  if [[ "$haystack" == *"$needle"* ]]; then
    pass "$label"
  else
    fail "$label (missing '$needle')"
  fi
}

# ---------------------------------------------------------------------------
# Wallpaper + LaunchAgent restoration (idempotent, also called from the trap)
# ---------------------------------------------------------------------------

restore_wallpaper() {
  local quiet="${1:-0}"
  [[ "$WALLPAPER_MAY_HAVE_CHANGED" == "1" ]] || return 0

  if [[ -z "$WALLPAPER_ORIGINAL" || ! -f "$WALLPAPER_ORIGINAL" ]]; then
    if [[ "$quiet" == "1" ]]; then
      printf '  [cleanup] cannot restore the wallpaper: original path unknown or missing\n'
    else
      fail "cannot restore the wallpaper: original path unknown or missing"
    fi
    return 1
  fi

  # The EXIT trap may re-run this after the temp dir was already removed.
  local output="/dev/null"
  local error_output="/dev/null"
  if [[ -n "$TEMP_DIR" && -d "$TEMP_DIR" ]]; then
    output="$TEMP_DIR/restore-wallpaper.json"
    error_output="$TEMP_DIR/restore-wallpaper.err"
  fi
  if run_with_timeout 90 "$BIN" --apply-wallpaper "$WALLPAPER_ORIGINAL" >"$output" 2>"$error_output" \
     && wallpaper_all_screens_are "$WALLPAPER_ORIGINAL"; then
    WALLPAPER_MAY_HAVE_CHANGED=0
    if [[ "$quiet" == "1" ]]; then
      printf '  [cleanup] wallpaper restored to %s\n' "$WALLPAPER_ORIGINAL"
    else
      pass "wallpaper restored to $WALLPAPER_ORIGINAL"
    fi
    return 0
  fi

  if [[ "$quiet" == "1" ]]; then
    printf '  [cleanup] FAILED to restore the wallpaper to %s\n' "$WALLPAPER_ORIGINAL"
  else
    fail "wallpaper could not be restored to $WALLPAPER_ORIGINAL"
  fi
  return 1
}

restore_launch_agent() {
  local quiet="${1:-0}"

  if [[ -n "$LAUNCH_AGENT_BACKUP" && -f "$LAUNCH_AGENT_BACKUP" ]]; then
    mkdir -p "$LAUNCH_AGENTS_DIR"
    # Overwrite in place: the original plist stays recoverable if the copy fails.
    if cp -p "$LAUNCH_AGENT_BACKUP" "$PLIST" && cmp -s "$LAUNCH_AGENT_BACKUP" "$PLIST"; then
      rm -f "$LAUNCH_AGENT_BACKUP"
      LAUNCH_AGENT_BACKUP=""
      if [[ "$quiet" == "1" ]]; then
        printf '  [cleanup] restored the pre-existing login LaunchAgent\n'
        note "note: the restored agent is not re-bootstrapped into launchd by this script."
      else
        pass "pre-existing login LaunchAgent restored"
      fi
      return 0
    fi
    if [[ "$quiet" == "1" ]]; then
      printf '  [cleanup] FAILED to restore the pre-existing login LaunchAgent\n'
    else
      fail "could not restore the pre-existing login LaunchAgent"
    fi
    return 1
  fi

  if [[ -e "$PLIST" ]]; then
    if rm -f "$PLIST"; then
      if [[ "$quiet" == "0" ]]; then
        pass "login LaunchAgent removed again"
      fi
      return 0
    fi
    if [[ "$quiet" == "1" ]]; then
      printf '  [cleanup] FAILED to remove the login LaunchAgent\n'
    else
      fail "could not remove the login LaunchAgent"
    fi
    return 1
  fi
  return 0
}

# Never removes a pre-existing agent that could not be backed up.
restore_launch_agent_safely() {
  local quiet="${1:-0}"
  if [[ "$LAUNCH_AGENT_SAFE_TO_TEST" != "1" ]]; then
    if [[ "$quiet" == "0" ]]; then
      pass "login LaunchAgent left untouched (it could not be backed up safely)"
    fi
    return 0
  fi
  restore_launch_agent "$quiet"
}

stop_gui_process() {
  [[ -n "$GUI_PID" ]] || return 0
  local pid="$GUI_PID"
  GUI_PID=""

  if kill -0 "$pid" 2>/dev/null; then
    kill -TERM "$pid" 2>/dev/null || true
    local i
    for ((i = 0; i < 40; i++)); do
      kill -0 "$pid" 2>/dev/null || break
      sleep 0.125
    done
    if kill -0 "$pid" 2>/dev/null; then
      kill -KILL "$pid" 2>/dev/null || true
    fi
  fi
  wait "$pid" 2>/dev/null || true
  return 0
}

cleanup() {
  # Safety net: runs on every exit path. The explicit finalize below normally
  # already restored everything, which makes these calls no-ops.
  set +u
  stop_gui_process
  restore_wallpaper 1
  restore_launch_agent_safely 1
  if [[ -n "$TEMP_DIR" && -d "$TEMP_DIR" ]]; then
    if [[ "$KEEP_ARTIFACTS" == "1" && -n "$SCREENSHOT_PATH" && -s "$SCREENSHOT_PATH" ]]; then
      mkdir -p "$ARTIFACTS_DIR" 2>/dev/null || true
      cp "$SCREENSHOT_PATH" "$ARTIFACTS_DIR/menu-bar-$(date +%Y%m%d-%H%M%S).png" 2>/dev/null || true
    fi
    rm -rf "$TEMP_DIR"
  fi
}

trap 'exit 130' INT TERM
trap cleanup EXIT

# ---------------------------------------------------------------------------
# Setup
# ---------------------------------------------------------------------------

TEMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/bingwallpaper-smoke.XXXXXX")" \
  || { printf 'error: could not create a temporary directory\n' >&2; exit 2; }
SELF_TEST_STATE="$TEMP_DIR/self-test-state"
mkdir -p "$SELF_TEST_STATE"

command -v python3 >/dev/null 2>&1 \
  || { printf 'error: python3 is required for the JSON assertions\n' >&2; exit 2; }

printf 'Bing Wallpaper smoke test\n'
printf '  repository:    %s\n' "$ROOT"
printf '  temp dir:      %s\n' "$TEMP_DIR"
printf '  SKIP_NETWORK:  %s\n' "$SKIP_NETWORK"
printf '  SKIP_GUI:      %s\n' "$SKIP_GUI"
printf '  SKIP_BUILD:    %s\n' "$SKIP_BUILD"

# ---------------------------------------------------------------------------
# a) Build the app bundle and validate it
# ---------------------------------------------------------------------------

section "Build and app bundle"

if [[ "$SKIP_BUILD" == "1" ]]; then
  skip "scripts/build_app.sh (SKIP_BUILD=1)"
else
  BUILD_LOG="$TEMP_DIR/build.log"
  if run_with_timeout 900 "$ROOT/scripts/build_app.sh" >"$BUILD_LOG" 2>&1; then
    pass "scripts/build_app.sh succeeded"
  else
    fail "scripts/build_app.sh failed (see log below)"
    tail -n 30 "$BUILD_LOG" 2>/dev/null | sed 's/^/      /'
  fi
fi

if [[ ! -x "$BIN" ]]; then
  fail "app executable missing: $BIN"
  printf '\nCannot continue without a built app bundle.\n' >&2
  section "Smoke test summary"
  printf '  PASS: %d  FAIL: %d  SKIP: %d\n' "$PASS_COUNT" "$FAIL_COUNT" "$SKIP_COUNT"
  exit 2
fi

assert_dir_exists "$APP" "build/BingWallpaper.app exists"
assert_file_exists "$APP/Contents/Info.plist" "bundle Info.plist exists"
assert_file_exists "$APP/Contents/MacOS/BingWallpaper" "bundle executable exists"
assert_dir_exists "$APP/Contents/Resources" "bundle Resources directory exists"

if run_with_timeout 30 /usr/bin/plutil -lint "$APP/Contents/Info.plist" >/dev/null 2>&1; then
  pass "Info.plist passes plutil -lint"
else
  fail "Info.plist does not pass plutil -lint"
fi

BUNDLE_IDENTIFIER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist" 2>/dev/null)"
if [[ "$BUNDLE_IDENTIFIER" == "com.bingwallpaper.mac" ]]; then
  pass "CFBundleIdentifier is com.bingwallpaper.mac"
else
  fail "CFBundleIdentifier is '$BUNDLE_IDENTIFIER' (expected com.bingwallpaper.mac)"
fi

LSUI_ELEMENT="$(/usr/libexec/PlistBuddy -c 'Print :LSUIElement' "$APP/Contents/Info.plist" 2>/dev/null)"
if [[ "$LSUI_ELEMENT" == "true" ]]; then
  pass "LSUIElement is true (menu bar only app)"
else
  fail "LSUIElement is '$LSUI_ELEMENT' (expected true)"
fi

if run_with_timeout 30 /usr/bin/codesign --verify --strict "$APP" >/dev/null 2>&1; then
  pass "codesign --verify --strict passes"
else
  fail "codesign --verify --strict failed"
fi

# ---------------------------------------------------------------------------
# Local CLI sanity checks (no network, no side effects)
# ---------------------------------------------------------------------------

section "CLI basics"

VERSION_OUTPUT="$(run_with_timeout 30 "$BIN" --version 2>/dev/null || true)"
assert_contains "$VERSION_OUTPUT" "Bing Wallpaper" "--version prints the app name"

HELP_OUTPUT="$(run_with_timeout 30 "$BIN" --help 2>/dev/null || true)"
assert_contains "$HELP_OUTPUT" "--self-test" "--help documents --self-test"
assert_contains "$HELP_OUTPUT" "--support-dir" "--help documents --support-dir"
assert_contains "$HELP_OUTPUT" "--set-launch-at-login" "--help documents --set-launch-at-login"

# Snapshot the desktop picture before anything is allowed to change it.
WALLPAPER_SNAPSHOT="$TEMP_DIR/wallpaper-before.json"
if run_with_timeout 30 "$BIN" --print-wallpaper >"$WALLPAPER_SNAPSHOT" 2>/dev/null; then
  INITIAL_WALLPAPER_SIGNATURE="$(wallpaper_signature)"
  WALLPAPER_ORIGINAL="$(json_value "$WALLPAPER_SNAPSHOT" screens.0 || true)"
  if [[ -n "$WALLPAPER_ORIGINAL" ]]; then
    pass "current desktop picture recorded: $WALLPAPER_ORIGINAL"
  else
    fail "could not read the current desktop picture (no screen?)"
  fi
else
  fail "could not snapshot the current desktop picture"
fi

# Move a pre-existing login LaunchAgent aside; it is restored by the trap.
OTHER_AGENTS_BEFORE="$(list_other_launch_agents)"
if [[ -e "$PLIST" ]]; then
  LAUNCH_AGENT_BACKUP="$TEMP_DIR/launchagent-original.plist"
  if cp -p "$PLIST" "$LAUNCH_AGENT_BACKUP" && rm -f "$PLIST"; then
    LAUNCH_AGENT_EXISTED_BEFORE=1
    warn "moved an existing login LaunchAgent aside for the duration of this test"
    note "it will be restored when the smoke test finishes"
  else
    LAUNCH_AGENT_BACKUP=""
    LAUNCH_AGENT_SAFE_TO_TEST=0
    fail "could not move the existing login LaunchAgent aside; it will not be touched"
    note "GUI launch and the LaunchAgent round trip are skipped to protect it"
  fi
fi

if pgrep -f "Microsoft Bing Wallpaper.app" >/dev/null 2>&1; then
  warn "Microsoft Bing Wallpaper appears to be running; it may fight for the desktop picture"
fi

# ---------------------------------------------------------------------------
# d) Menu dumps (local; the GUI step is not required for these)
# ---------------------------------------------------------------------------

section "Menu commands"

DUMP_MENU="$(run_with_timeout 60 "$BIN" --dump-menu --support-dir "$SELF_TEST_STATE" 2>/dev/null || true)"
if [[ -n "$DUMP_MENU" ]]; then
  pass "--dump-menu produced output"
else
  fail "--dump-menu produced no output"
fi
for expected in "Update Now" "Save Wallpaper" "Launch at Login" "Sync Lock Screen" "Quit Bing Wallpaper"; do
  assert_contains "$DUMP_MENU" "$expected" "--dump-menu contains '$expected'"
done

if run_with_timeout 60 "$BIN" --dump-status-menu --support-dir "$SELF_TEST_STATE" >"$TEMP_DIR/status-menu.txt" 2>"$TEMP_DIR/status-menu.err"; then
  pass "--dump-status-menu succeeded (real NSMenu)"
  DUMP_STATUS_MENU="$(cat "$TEMP_DIR/status-menu.txt")"
  for expected in "Update Now" "Save Wallpaper" "Launch at Login" "Sync Lock Screen" "Quit Bing Wallpaper"; do
    assert_contains "$DUMP_STATUS_MENU" "$expected" "--dump-status-menu contains '$expected'"
  done
else
  fail "--dump-status-menu failed: $(tail -n 2 "$TEMP_DIR/status-menu.err" 2>/dev/null | tr '\n' ' ')"
fi

# ---------------------------------------------------------------------------
# b) Self-test download into an isolated support directory (network)
# ---------------------------------------------------------------------------

SECTION_SELF_TEST_FILE=""
if [[ "$SKIP_NETWORK" == "1" ]]; then
  section "Self-test download"
  skip "self-test download (SKIP_NETWORK=1)"
else
  section "Self-test download (isolated --support-dir)"

  SELF_TEST_JSON="$TEMP_DIR/self-test.json"
  SELF_TEST_LOG="$TEMP_DIR/self-test.log"
  if run_with_timeout 180 "$BIN" --self-test --support-dir "$SELF_TEST_STATE" >"$SELF_TEST_JSON" 2>"$SELF_TEST_LOG"; then
    pass "--self-test exit code 0"
  else
    status=$?
    fail "--self-test exited $status: $(tail -n 3 "$SELF_TEST_LOG" 2>/dev/null | tr '\n' ' ')"
  fi

  SELF_TEST_OK="$(json_value "$SELF_TEST_JSON" ok || true)"
  if [[ "$SELF_TEST_OK" == "true" ]]; then
    pass "--self-test JSON ok:true"
  else
    fail "--self-test JSON ok is '$SELF_TEST_OK'"
    tail -n 5 "$SELF_TEST_JSON" 2>/dev/null | sed 's/^/      /'
  fi

  SECTION_SELF_TEST_FILE="$(json_value "$SELF_TEST_JSON" file || true)"
  if [[ -n "$SECTION_SELF_TEST_FILE" && -f "$SECTION_SELF_TEST_FILE" ]]; then
    pass "self-test file exists: $SECTION_SELF_TEST_FILE"
    if path_is_inside "$SECTION_SELF_TEST_FILE" "$SELF_TEST_STATE"; then
      pass "self-test file lives inside the isolated support dir"
    else
      fail "self-test file escaped the isolated support dir: $SECTION_SELF_TEST_FILE"
    fi
  else
    fail "self-test file is missing ('$SECTION_SELF_TEST_FILE')"
  fi

  SELF_TEST_BYTES="$(json_value "$SELF_TEST_JSON" bytes || true)"
  if [[ "$SELF_TEST_BYTES" =~ ^[0-9]+$ ]] && ((SELF_TEST_BYTES > 200000)); then
    pass "downloaded image is larger than 200000 bytes ($SELF_TEST_BYTES)"
  else
    fail "downloaded image size is '$SELF_TEST_BYTES' (expected > 200000)"
  fi

  if [[ -n "$SECTION_SELF_TEST_FILE" && -f "$SECTION_SELF_TEST_FILE" ]]; then
    SIPS_OUTPUT="$(/usr/bin/sips -g pixelWidth -g pixelHeight "$SECTION_SELF_TEST_FILE" 2>/dev/null || true)"
    PIXEL_WIDTH="$(printf '%s\n' "$SIPS_OUTPUT" | awk '/pixelWidth/ {print $2; exit}')"
    PIXEL_HEIGHT="$(printf '%s\n' "$SIPS_OUTPUT" | awk '/pixelHeight/ {print $2; exit}')"
    if [[ "$PIXEL_WIDTH" =~ ^[0-9]+$ ]] && ((PIXEL_WIDTH >= 1920)); then
      pass "image pixel width >= 1920 ($PIXEL_WIDTH)"
    else
      fail "image pixel width is '$PIXEL_WIDTH' (expected >= 1920)"
    fi
    if [[ "$PIXEL_HEIGHT" =~ ^[0-9]+$ ]] && ((PIXEL_HEIGHT >= 1080)); then
      pass "image pixel height >= 1080 ($PIXEL_HEIGHT)"
    else
      fail "image pixel height is '$PIXEL_HEIGHT' (expected >= 1080)"
    fi
  fi

  SELF_TEST_MARKET="$(json_value "$SELF_TEST_JSON" market || true)"
  SELF_TEST_RESOLUTION="$(json_value "$SELF_TEST_JSON" resolution || true)"
  if [[ -n "$SELF_TEST_MARKET" && -n "$SELF_TEST_RESOLUTION" ]]; then
    pass "self-test reports market '$SELF_TEST_MARKET' and resolution '$SELF_TEST_RESOLUTION'"
  else
    fail "self-test did not report market/resolution"
  fi

  SETTINGS_FILE="$SELF_TEST_STATE/settings.json"
  if [[ -f "$SETTINGS_FILE" ]]; then
    pass "self-test wrote settings.json inside the isolated support dir"
    if run_with_timeout 30 python3 -c 'import json, sys; json.load(open(sys.argv[1], encoding="utf-8"))' "$SETTINGS_FILE" >/dev/null 2>&1; then
      pass "isolated settings.json is valid JSON"
    else
      fail "isolated settings.json is not valid JSON"
    fi
  else
    fail "self-test did not write settings.json to the isolated support dir"
  fi
fi

# ---------------------------------------------------------------------------
# c) Apply the downloaded image, verify it, then ALWAYS restore the wallpaper
# ---------------------------------------------------------------------------

if [[ "$SKIP_NETWORK" == "1" ]]; then
  section "Wallpaper apply and restore"
  skip "wallpaper apply + restore (SKIP_NETWORK=1)"
else
  section "Wallpaper apply and restore"

  if [[ -z "$WALLPAPER_ORIGINAL" || ! -f "$WALLPAPER_ORIGINAL" ]]; then
    fail "refusing to change the wallpaper: the original desktop picture is unknown"
  else
    APPLY_JSON="$TEMP_DIR/self-test-apply.json"
    APPLY_LOG="$TEMP_DIR/self-test-apply.log"
    # From here on the desktop picture may change: the trap MUST restore it.
    WALLPAPER_MAY_HAVE_CHANGED=1
    if run_with_timeout 240 "$BIN" --self-test --apply --support-dir "$SELF_TEST_STATE" >"$APPLY_JSON" 2>"$APPLY_LOG"; then
      pass "--self-test --apply exit code 0"
    else
      status=$?
      fail "--self-test --apply exited $status: $(tail -n 3 "$APPLY_LOG" 2>/dev/null | tr '\n' ' ')"
    fi

    APPLY_OK="$(json_value "$APPLY_JSON" ok || true)"
    APPLY_VERIFIED="$(json_value "$APPLY_JSON" verified || true)"
    APPLY_FILE="$(json_value "$APPLY_JSON" file || true)"
    if [[ "$APPLY_OK" == "true" ]]; then
      pass "--self-test --apply JSON ok:true"
    else
      fail "--self-test --apply JSON ok is '$APPLY_OK'"
    fi
    if [[ "$APPLY_VERIFIED" == "true" ]]; then
      pass "macOS verified the applied desktop picture (verified:true)"
    else
      fail "macOS did not verify the applied desktop picture (verified:'$APPLY_VERIFIED')"
    fi

    if [[ -n "$APPLY_FILE" && -f "$APPLY_FILE" ]]; then
      pass "applied wallpaper file exists: $APPLY_FILE"
      APPLIED_PATH_FOUND=0
      for ((i = 0; i < 20; i++)); do
        if wallpaper_has_path "$APPLY_FILE"; then
          APPLIED_PATH_FOUND=1
          break
        fi
        sleep 0.5
      done
      if [[ "$APPLIED_PATH_FOUND" == "1" ]]; then
        pass "--print-wallpaper reports the cached wallpaper path"
      else
        fail "--print-wallpaper never reported the cached wallpaper path"
      fi
    else
      fail "applied wallpaper file is missing ('$APPLY_FILE')"
    fi

    # Restore immediately (the trap repeats this if the script dies earlier).
    restore_wallpaper
  fi
fi

# ---------------------------------------------------------------------------
# Settings persistence round trip (local CLI, isolated support dir)
# ---------------------------------------------------------------------------

section "Settings persistence"

SET_MARKET_JSON="$TEMP_DIR/set-market.json"
if run_with_timeout 60 "$BIN" --set-market en-GB --support-dir "$SELF_TEST_STATE" >"$SET_MARKET_JSON" 2>"$TEMP_DIR/set-market.err"; then
  pass "--set-market en-GB exit code 0"
else
  fail "--set-market failed: $(tail -n 2 "$TEMP_DIR/set-market.err" 2>/dev/null | tr '\n' ' ')"
fi
if [[ "$(json_value "$SET_MARKET_JSON" market || true)" == "en-GB" ]]; then
  pass "--set-market reports market en-GB"
else
  fail "--set-market did not report market en-GB"
fi

SET_RESOLUTION_JSON="$TEMP_DIR/set-resolution.json"
if run_with_timeout 60 "$BIN" --set-resolution full-hd --support-dir "$SELF_TEST_STATE" >"$SET_RESOLUTION_JSON" 2>"$TEMP_DIR/set-resolution.err"; then
  pass "--set-resolution full-hd exit code 0"
else
  fail "--set-resolution failed: $(tail -n 2 "$TEMP_DIR/set-resolution.err" 2>/dev/null | tr '\n' ' ')"
fi
if [[ "$(json_value "$SET_RESOLUTION_JSON" resolution || true)" == "full-hd" ]]; then
  pass "--set-resolution reports resolution full-hd"
else
  fail "--set-resolution did not report resolution full-hd"
fi

PRINT_SETTINGS_JSON="$TEMP_DIR/print-settings.json"
if run_with_timeout 60 "$BIN" --print-settings --support-dir "$SELF_TEST_STATE" >"$PRINT_SETTINGS_JSON" 2>"$TEMP_DIR/print-settings.err"; then
  pass "--print-settings exit code 0"
else
  fail "--print-settings failed: $(tail -n 2 "$TEMP_DIR/print-settings.err" 2>/dev/null | tr '\n' ' ')"
fi
if [[ "$(json_value "$PRINT_SETTINGS_JSON" settings.market || true)" == "en-GB" ]]; then
  pass "--print-settings shows the persisted market (en-GB)"
else
  fail "--print-settings does not show the persisted market"
fi
if [[ "$(json_value "$PRINT_SETTINGS_JSON" settings.resolution || true)" == "full-hd" ]]; then
  pass "--print-settings shows the persisted resolution (full-hd)"
else
  fail "--print-settings does not show the persisted resolution"
fi
if [[ "$(json_value "$PRINT_SETTINGS_JSON" settings.launchAtLogin || true)" == "true" ]]; then
  pass "--print-settings shows the default launchAtLogin=true"
else
  fail "--print-settings does not show launchAtLogin"
fi

# ---------------------------------------------------------------------------
# e) GUI menu bar launch (detached, isolated support dir)
# ---------------------------------------------------------------------------

if [[ "$SKIP_GUI" == "1" ]]; then
  section "GUI menu bar launch"
  skip "GUI launch (SKIP_GUI=1)"
elif [[ "$SKIP_NETWORK" == "1" ]]; then
  section "GUI menu bar launch"
  skip "GUI launch (needs network: SKIP_NETWORK=1)"
elif [[ "$LAUNCH_AGENT_SAFE_TO_TEST" != "1" ]]; then
  section "GUI menu bar launch"
  skip "GUI launch (a pre-existing login LaunchAgent could not be backed up)"
else
  section "GUI menu bar launch"

  GUI_STATE="$TEMP_DIR"
  GUI_LOG="$GUI_STATE/logs/bingwallpaper.log"
  GUI_SETTINGS="$GUI_STATE/settings.json"
  # Seed the settings so the GUI does not install a login item or sync the lock
  # screen during the test (the LaunchAgent is installed by hand in step f).
  python3 - "$GUI_SETTINGS" <<'PY'
import json
import sys

with open(sys.argv[1], "w", encoding="utf-8") as handle:
    json.dump(
        {"launchAtLogin": False, "syncLockScreen": False, "market": "auto", "resolution": "auto"},
        handle,
        indent=2,
        sort_keys=True,
    )
    handle.write("\n")
PY
  if [[ -f "$GUI_SETTINGS" ]]; then
    pass "seeded isolated settings.json (launchAtLogin=false, syncLockScreen=false)"
  else
    fail "could not seed the isolated settings.json"
  fi

  # The GUI downloads and applies the wallpaper, so it may change the picture.
  WALLPAPER_MAY_HAVE_CHANGED=1
  BINGWALLPAPER_LOG_STDERR=1 "$BIN" --support-dir "$GUI_STATE" \
    >"$TEMP_DIR/gui.out" 2>"$TEMP_DIR/gui.err" &
  GUI_PID=$!

  GUI_READY=0
  for ((i = 0; i < 60; i++)); do
    if [[ -f "$GUI_LOG" ]] && grep -q "Menu bar app ready" "$GUI_LOG" 2>/dev/null; then
      GUI_READY=1
      break
    fi
    if ! kill -0 "$GUI_PID" 2>/dev/null; then
      break
    fi
    sleep 0.25
  done

  if kill -0 "$GUI_PID" 2>/dev/null; then
    pass "GUI process is running (pid $GUI_PID)"
  else
    fail "GUI process exited prematurely: $(tail -n 3 "$TEMP_DIR/gui.err" 2>/dev/null | tr '\n' ' ')"
  fi
  if [[ "$GUI_READY" == "1" ]]; then
    pass "log contains 'Menu bar app ready'"
  else
    fail "log never contained 'Menu bar app ready'"
    tail -n 10 "$GUI_LOG" 2>/dev/null | sed 's/^/      /'
  fi

  GUI_WALLPAPER=""
  for ((i = 0; i < 120; i++)); do
    GUI_WALLPAPER="$(ls "$GUI_STATE"/wallpapers/bing-*.jpg 2>/dev/null | head -n 1 || true)"
    [[ -n "$GUI_WALLPAPER" ]] && break
    if ! kill -0 "$GUI_PID" 2>/dev/null; then
      break
    fi
    sleep 0.25
  done
  if [[ -n "$GUI_WALLPAPER" && -f "$GUI_WALLPAPER" ]]; then
    pass "GUI downloaded a wallpaper into the isolated support dir: $(basename "$GUI_WALLPAPER")"
  else
    fail "GUI did not write a wallpaper file to $GUI_STATE/wallpapers"
  fi

  # Optional artifact: the menu bar strip. Missing Screen Recording permission
  # only produces a warning, it must not fail the run.
  SCREENSHOT_PATH="$TEMP_DIR/menu-bar.png"
  if command -v screencapture >/dev/null 2>&1; then
    if run_with_timeout 20 screencapture -x -R "$SCREENSHOT_RECT" "$SCREENSHOT_PATH" >/dev/null 2>&1 \
       && [[ -s "$SCREENSHOT_PATH" ]]; then
      pass "menu bar screenshot captured ($(wc -c <"$SCREENSHOT_PATH" | tr -d ' ') bytes)"
    else
      warn "menu bar screenshot not captured (locked display or screen recording permission?); continuing"
      SCREENSHOT_PATH=""
    fi
  else
    warn "screencapture is unavailable; skipping the menu bar screenshot"
    SCREENSHOT_PATH=""
  fi

  # Verify the seeded setting was honoured before stopping the app.
  if [[ "$(json_value "$GUI_SETTINGS" launchAtLogin || true)" == "false" ]]; then
    pass "GUI kept launchAtLogin=false (no login item requested)"
  else
    fail "GUI changed launchAtLogin in the isolated settings"
  fi

  GUI_PID_AFTER_STOP="$GUI_PID"
  stop_gui_process
  if [[ -n "$GUI_PID_AFTER_STOP" ]] && kill -0 "$GUI_PID_AFTER_STOP" 2>/dev/null; then
    fail "GUI process is still running (pid $GUI_PID_AFTER_STOP)"
  else
    pass "GUI process terminated"
  fi

  if [[ ! -e "$PLIST" ]]; then
    pass "GUI launch did not create a login LaunchAgent"
  else
    fail "GUI launch created a login LaunchAgent: $PLIST"
  fi

  restore_wallpaper
fi

# ---------------------------------------------------------------------------
# f) LaunchAgent round trip
# ---------------------------------------------------------------------------

section "LaunchAgent round trip"

if [[ "$LAUNCH_AGENT_SAFE_TO_TEST" != "1" ]]; then
  skip "LaunchAgent round trip (a pre-existing login LaunchAgent could not be backed up)"
elif [[ -e "$PLIST" ]]; then
  fail "a login LaunchAgent already exists before the round trip: $PLIST"
else
  ENABLE_JSON="$TEMP_DIR/set-launch-true.json"
  if run_with_timeout 90 "$BIN" --set-launch-at-login true --support-dir "$SELF_TEST_STATE" >"$ENABLE_JSON" 2>"$TEMP_DIR/set-launch-true.err"; then
    pass "--set-launch-at-login true exit code 0"
  else
    status=$?
    fail "--set-launch-at-login true exited $status: $(tail -n 3 "$TEMP_DIR/set-launch-true.err" 2>/dev/null | tr '\n' ' ')"
  fi
  if [[ "$(json_value "$ENABLE_JSON" ok || true)" == "true" ]]; then
    pass "--set-launch-at-login true JSON ok:true"
  else
    fail "--set-launch-at-login true JSON ok is not true"
  fi
  if [[ "$(json_value "$ENABLE_JSON" exists || true)" == "true" ]]; then
    pass "--set-launch-at-login true reports the plist as written"
  else
    fail "--set-launch-at-login true did not report the plist"
  fi

  if [[ -f "$PLIST" ]]; then
    pass "login LaunchAgent plist exists"
  else
    fail "login LaunchAgent plist was not created: $PLIST"
  fi

  if [[ -f "$PLIST" ]] && run_with_timeout 30 /usr/bin/plutil -lint "$PLIST" >/dev/null 2>&1; then
    pass "login LaunchAgent plist passes plutil -lint"
  else
    fail "login LaunchAgent plist does not pass plutil -lint"
  fi

  if [[ -f "$PLIST" ]]; then
    PLIST_LABEL="$(/usr/libexec/PlistBuddy -c 'Print :Label' "$PLIST" 2>/dev/null)"
    if [[ "$PLIST_LABEL" == "com.bingwallpaper.mac.launchagent" ]]; then
      pass "LaunchAgent label is com.bingwallpaper.mac.launchagent"
    else
      fail "LaunchAgent label is '$PLIST_LABEL'"
    fi

    PROGRAM_ARGUMENT="$(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments:0' "$PLIST" 2>/dev/null)"
    if [[ "$PROGRAM_ARGUMENT" == /* ]] && python3 - "$PROGRAM_ARGUMENT" "$BIN" <<'PY'
import os
import sys

sys.exit(0 if os.path.realpath(sys.argv[1]) == os.path.realpath(sys.argv[2]) else 1)
PY
    then
      pass "LaunchAgent ProgramArguments[0] is the absolute app executable path"
    else
      fail "LaunchAgent ProgramArguments[0] is '$PROGRAM_ARGUMENT' (expected $BIN)"
    fi

    RUN_AT_LOAD="$(/usr/libexec/PlistBuddy -c 'Print :RunAtLoad' "$PLIST" 2>/dev/null)"
    if [[ "$RUN_AT_LOAD" == "true" ]]; then
      pass "LaunchAgent RunAtLoad is true"
    else
      fail "LaunchAgent RunAtLoad is '$RUN_AT_LOAD'"
    fi

    HIDDEN_ARGUMENT="$(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments:1' "$PLIST" 2>/dev/null)"
    if [[ "$HIDDEN_ARGUMENT" == "--hidden" ]]; then
      pass "LaunchAgent starts the app with --hidden"
    else
      fail "LaunchAgent second argument is '$HIDDEN_ARGUMENT' (expected --hidden)"
    fi
  fi

  DISABLE_JSON="$TEMP_DIR/set-launch-false.json"
  if run_with_timeout 90 "$BIN" --set-launch-at-login false --support-dir "$SELF_TEST_STATE" >"$DISABLE_JSON" 2>"$TEMP_DIR/set-launch-false.err"; then
    pass "--set-launch-at-login false exit code 0"
  else
    status=$?
    fail "--set-launch-at-login false exited $status: $(tail -n 3 "$TEMP_DIR/set-launch-false.err" 2>/dev/null | tr '\n' ' ')"
  fi
  if [[ "$(json_value "$DISABLE_JSON" ok || true)" == "true" ]]; then
    pass "--set-launch-at-login false JSON ok:true"
  else
    fail "--set-launch-at-login false JSON ok is not true"
  fi
  if [[ ! -e "$PLIST" ]]; then
    pass "login LaunchAgent plist removed again"
  else
    fail "login LaunchAgent plist still exists after disabling: $PLIST"
  fi
fi

# ---------------------------------------------------------------------------
# Finalize: confirm the machine is exactly as it was
# ---------------------------------------------------------------------------

section "Cleanup verification"

stop_gui_process

if [[ -n "$SCREENSHOT_PATH" && -s "$SCREENSHOT_PATH" && "$KEEP_ARTIFACTS" == "1" ]]; then
  mkdir -p "$ARTIFACTS_DIR" 2>/dev/null || true
  if cp "$SCREENSHOT_PATH" "$ARTIFACTS_DIR/menu-bar-$(date +%Y%m%d-%H%M%S).png" 2>/dev/null; then
    pass "menu bar screenshot kept in $ARTIFACTS_DIR"
  else
    warn "could not keep the menu bar screenshot"
  fi
else
  skip "no screenshot artifact requested"
fi

restore_wallpaper
if [[ "$WALLPAPER_MAY_HAVE_CHANGED" == "1" ]]; then
  fail "the desktop picture could not be restored"
fi

restore_launch_agent_safely
if [[ "$LAUNCH_AGENT_SAFE_TO_TEST" != "1" ]]; then
  if [[ -f "$PLIST" ]]; then
    pass "pre-existing login LaunchAgent left untouched"
  else
    fail "pre-existing login LaunchAgent disappeared"
  fi
elif [[ "$LAUNCH_AGENT_EXISTED_BEFORE" == "1" ]]; then
  if [[ -f "$PLIST" ]]; then
    pass "pre-existing login LaunchAgent is back in place"
  else
    fail "pre-existing login LaunchAgent was not restored"
  fi
else
  if [[ ! -e "$PLIST" ]]; then
    pass "no login LaunchAgent left behind"
  else
    fail "a login LaunchAgent was left behind: $PLIST"
  fi
fi

OTHER_AGENTS_AFTER="$(list_other_launch_agents)"
if [[ "$OTHER_AGENTS_AFTER" == "$OTHER_AGENTS_BEFORE" ]]; then
  pass "other launch agents are untouched"
else
  fail "the LaunchAgents directory changed unexpectedly: before='$OTHER_AGENTS_BEFORE' after='$OTHER_AGENTS_AFTER'"
fi

if pgrep -f "$BIN --support-dir" >/dev/null 2>&1; then
  fail "an orphan BingWallpaper process is still running"
  pgrep -fl "$BIN --support-dir" | sed 's/^/      /'
else
  pass "no orphan BingWallpaper process left running"
fi

if [[ "$SKIP_NETWORK" == "1" ]]; then
  FINAL_WALLPAPER_SIGNATURE="$(wallpaper_signature)"
  if [[ -n "$INITIAL_WALLPAPER_SIGNATURE" && "$FINAL_WALLPAPER_SIGNATURE" == "$INITIAL_WALLPAPER_SIGNATURE" ]]; then
    pass "desktop picture unchanged (no wallpaper step was run)"
  elif [[ -z "$INITIAL_WALLPAPER_SIGNATURE" ]]; then
    skip "desktop picture comparison (snapshot unavailable)"
  else
    fail "desktop picture changed unexpectedly: '$INITIAL_WALLPAPER_SIGNATURE' -> '$FINAL_WALLPAPER_SIGNATURE'"
  fi
else
  if [[ -n "$WALLPAPER_ORIGINAL" ]] && wallpaper_all_screens_are "$WALLPAPER_ORIGINAL"; then
    pass "final desktop picture is the original one"
  else
    fail "final desktop picture is not the original one"
  fi
fi

if [[ -n "$TEMP_DIR" && -d "$TEMP_DIR" ]]; then
  rm -rf "$TEMP_DIR"
fi
if [[ -n "$TEMP_DIR" && -d "$TEMP_DIR" ]]; then
  fail "temporary directory could not be removed: $TEMP_DIR"
else
  pass "temporary directory removed"
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------

printf '\n================ SMOKE TEST SUMMARY ================\n'
printf '  PASS: %d  FAIL: %d  SKIP: %d\n' "$PASS_COUNT" "$FAIL_COUNT" "$SKIP_COUNT"
printf '  wallpaper:   %s\n' "$WALLPAPER_ORIGINAL"
if [[ "$LAUNCH_AGENT_SAFE_TO_TEST" != "1" ]]; then
  printf '  launchagent: pre-existing, left untouched\n'
elif [[ "$LAUNCH_AGENT_EXISTED_BEFORE" == "1" ]]; then
  printf '  launchagent: pre-existing, restored\n'
else
  printf '  launchagent: none before, none after\n'
fi
if [[ "$FAIL_COUNT" -gt 0 ]]; then
  printf '\n  Failures:\n'
  for failure in "${FAILURES[@]}"; do
    printf '   - %s\n' "$failure"
  done
  printf '\n  RESULT: FAIL\n'
  printf '====================================================\n'
  exit 1
fi
printf '\n  RESULT: PASS\n'
printf '====================================================\n'
exit 0
