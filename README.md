# Bing Wallpaper for macOS

[![CI](https://github.com/Gemini2015/bing-wallpaper-mac/actions/workflows/ci.yml/badge.svg)](https://github.com/Gemini2015/bing-wallpaper-mac/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/Gemini2015/bing-wallpaper-mac)](https://github.com/Gemini2015/bing-wallpaper-mac/releases/latest)

Keep your desktop wallpaper up to date with Bing's image of the day — a native
macOS port of the Windows application [`kompiuter/bing-wallpaper`](https://github.com/kompiuter/bing-wallpaper).
Prebuilt universal (Apple silicon + Intel) releases are available on the
[releases page](https://github.com/Gemini2015/bing-wallpaper-mac/releases).

The app lives in the menu bar (no Dock icon), downloads Bing's image of the day
and applies it to every connected display. It re-checks hourly, wakes up when
the Mac wakes from sleep, and lets you force an update, save the current
wallpaper or open the source page at any time.

<p align="center">
  <img src="docs/app-icon.png" width="140" alt="Bing Wallpaper for macOS icon">
</p>

## Features

- **Image of the day, automatically** — sets Bing's current image as the desktop
  wallpaper on every display at launch and whenever the image changes.
- **Menu bar controls** — view the image credit, force an update ("Update Now"),
  save the current image (JPEG) with a proper save panel, jump to the source
  page, toggle *Launch at Login* and *Sync Lock Screen*, or quit.
- **4K support** — picks Bing's `UHD` (3840×2160) or `Full HD` (1920×1080)
  variant based on your displays, or you can pin one.
- **Market aware** — uses your locale's Bing market by default (`en-US`,
  `zh-CN`, …); change it with `BingWallpaper --set-market` (persisted) or edit
  `settings.json`.
- **Offline friendly** — downloads are cached in
  `~/Library/Application Support/BingWallpaperMac/wallpapers/`, so the current
  wallpaper keeps working and "Save Wallpaper" works without a network.
- **Small and self contained** — Swift + AppKit, no third-party dependencies,
  no daemon, no kernel extension, no admin rights.

## Requirements

| | |
|---|---|
| macOS | 13 Ventura or later (tested on macOS 27) |
| Build | Swift 5.9+ toolchain. Command Line Tools are enough to build the app; a full Xcode installation is required to run the XCTest suite. |
| Network | `www.bing.com` must be reachable for updates |

## Build and run

```bash
cd bing-wallpaper-mac

# Build build/BingWallpaper.app
./scripts/build_app.sh

# Build a universal (arm64 + x86_64) app, as used for releases
UNIVERSAL=1 ./scripts/build_app.sh

# Build and launch it (extra flags are forwarded to the app)
./scripts/run.sh
```

Plain SwiftPM commands work too:

```bash
swift build -c release
swift run BingWallpaper          # starts the menu bar app
```

## Install

1. Download the latest universal build from the
   [releases page](https://github.com/Gemini2015/bing-wallpaper-mac/releases), or
   build it yourself with `./scripts/build_app.sh`.
2. Move `BingWallpaper.app` to `/Applications`.
3. Open it once. Because the app is only ad-hoc signed, macOS may ask you to
   confirm the first launch (System Settings → Privacy & Security → "Open
   Anyway"). If you prefer a fully notarized app, sign it with your own
   Developer ID certificate and keep the bundle identifier `com.bingwallpaper.mac`.
4. Leave *Launch at Login* enabled (the default) so the wallpaper keeps updating.

## Menu bar menu

| Item | What it does |
|---|---|
| *Copyright / title line* | Opens the Bing page about the current image |
| *Update Now* | Forces a fresh download and applies it immediately |
| *Save Wallpaper…* | Saves the current image as JPEG to a location of your choice (the saved file is then opened) |
| *Launch at Login* | Enables/disables a per-user LaunchAgent that starts the app at login |
| *Sync Lock Screen* | Keeps a copy of the image for the lock screen; see [Lock screen](#lock-screen) |
| *Quit Bing Wallpaper* | Stops the app; the login item and cached images stay in place |

While an update is running the menu shows "Updating…" and is disabled; problems
are reported both as a notice and in the log.

## Command line

The same binary powers a few non-GUI commands, which are used by the smoke
tests and are handy for troubleshooting:

```text
BingWallpaper --self-test [--apply] [--market <code>] [--resolution auto|uhd|full-hd]
BingWallpaper --print-wallpaper            # JSON: current desktop picture per display
BingWallpaper --apply-wallpaper <file>     # apply a local image to every display
BingWallpaper --print-settings             # JSON: persisted settings
BingWallpaper --set-launch-at-login true|false
BingWallpaper --set-market <code>          # persist en-US, zh-CN, auto, ...
BingWallpaper --set-resolution auto|uhd|full-hd
BingWallpaper --dump-menu                  # the menu bar menu as text
BingWallpaper --dump-status-menu           # debug: dump the real NSMenu
BingWallpaper --support-dir <path>         # isolate state (used by tests)
BingWallpaper --help | --version
```

`--self-test` prints a single JSON object on stdout and exits non-zero on
failure, e.g.:

```json
{"bytes":3683472,"copyright":"...","dayKey":"20261208","file":"/Users/me/Library/Application Support/BingWallpaperMac/wallpapers/bing-20261208.jpg","ok":true,"resolution":"uhd","title":"..."}
```

## Where the app stores data

| Path | Contents |
|---|---|
| `~/Library/Application Support/BingWallpaperMac/settings.json` | Settings and the last applied image |
| `~/Library/Application Support/BingWallpaperMac/wallpapers/` | Downloaded wallpapers (last 30 kept) |
| `~/Library/Application Support/BingWallpaperMac/lock-screen/` | Copy used for lock screen sync |
| `~/Library/Application Support/BingWallpaperMac/logs/bingwallpaper.log` | Log (rotated at ~1 MB) |
| `~/Library/LaunchAgents/com.bingwallpaper.mac.launchagent.plist` | Login item (only while *Launch at Login* is on) |

Set `BINGWALLPAPER_LOG_STDERR=1` to mirror log lines to stderr when running the
binary from a terminal.

## Lock screen

macOS has no public API to set a lock screen wallpaper separately: **the lock
screen uses the desktop wallpaper**, so on macOS the lock screen follows the
image automatically. System Settings › Wallpaper only offers one picture for
the desktop and lock screen (see the [Apple Mac User Guide](https://support.apple.com/guide/mac-help/welcome/mac)).

The *Sync Lock Screen* toggle mirrors the Windows feature: when it is on, each
new image is also copied to the app's `lock-screen/` directory and checked, and
the menu/log reports the outcome ("mirrored by macOS"). The login window
(before any user logs in) is managed by macOS itself and is intentionally not
modified by this app — doing so needs root privileges and is unreliable on
current macOS releases (see [Troubleshooting](#troubleshooting)).

## How it works

```
Sources/
├── BingWallpaper/            thin executable shim
└── BingWallpaperKit/
    ├── App/                  entry point, app delegate, update coordinator, CLI, self test
    ├── Core/                 Bing client, image cache, wallpaper setter, settings,
    │                         LaunchAgent manager, lock screen service
    ├── UI/                   menu bar status item, notices, save panel
    └── Support/              AppPaths, file logger, single instance lock
Tests/BingWallpaperKitTests/  XCTest suite for the non-UI logic
scripts/                      build_app.sh, run.sh, test.sh, smoke_test.sh, make_icon.swift
```

The update flow is: fetch `HPImageArchive.aspx` → download the JPEG → validate →
store in the cache directory → `NSWorkspace.setDesktopImageURL(_:for:options:)`
for every display → record the day in `settings.json` → (optionally) sync the
lock screen copy → update the menu and show a notice.

Updates are polled hourly instead of re-applying every 24 hours like the
original: the app only downloads when Bing publishes a new image, and applies
again when the wallpaper was changed by someone else or a display was added.

## Testing

```bash
./scripts/test.sh        # XCTest suite (needs full Xcode for the XCTest framework)
./scripts/smoke_test.sh  # end-to-end: network, cache, wallpaper apply + restore, GUI launch
```

The unit tests (135 at the time of writing) cover the Bing client (URL
building, JSON parsing, error handling, download fallbacks), the image cache,
settings persistence, the LaunchAgent plist, the lock screen service, menu
construction, model/CLI parsing and the update coordinator (with fake
services). The smoke test is non-destructive: it snapshots the current desktop
picture, backs up any existing launch agent and restores both afterwards.

The same checks run on GitHub Actions: every push to `main` and every pull
request builds the package, runs the XCTest suite, assembles a universal
`BingWallpaper.app` and exercises the CLI tools on a macOS runner.

## Troubleshooting

- **The wallpaper changes back / flickers** — another wallpaper app is fighting
  for control. Microsoft's official *Bing Wallpaper* app can be installed at
  `/Applications/Microsoft Bing Wallpaper.app`; quit it and remove its
  `~/Library/LaunchAgents/Microsoft Bing Wallpaper.plist` login item before
  using this app.
- **Nothing happens** — check the log
  (`~/Library/Application Support/BingWallpaperMac/logs/bingwallpaper.log`).
  A menu bar app needs a logged-in GUI session; it does not work over plain SSH.
- **"Bing returned HTTP 404"** — the chosen resolution is unavailable for
  today's image; the app falls back to the archive URL automatically. Try
  `--resolution full-hd`.
- **Login item does not start the app** — make sure the app bundle still exists
  at the path recorded in
  `~/Library/LaunchAgents/com.bingwallpaper.mac.launchagent.plist`; toggling
  *Launch at Login* twice rewrites it with the current path.
- **Lock screen shows a different picture** — the login window (pre-login)
  background is controlled by macOS and may fall back to the system wallpaper,
  especially when FileVault is enabled. The lock screen after login follows the
  desktop wallpaper.

## Uninstall

1. Quit the app from the menu.
2. Turn off *Launch at Login* (or delete
   `~/Library/LaunchAgents/com.bingwallpaper.mac.launchagent.plist`).
3. Delete `BingWallpaper.app` and `~/Library/Application Support/BingWallpaperMac`.

## CI, versioning and releases

- **CI** — [`.github/workflows/ci.yml`](.github/workflows/ci.yml) runs on
  pushes to `main` and on pull requests: version metadata check, XCTest suite,
  universal app bundle, bundle verification and CLI smoke checks.
- **Single source of truth** — the version lives in
  `Sources/BingWallpaperKit/Core/Models.swift` (`AppInfo.version`).
  `./scripts/version.sh` prints it, and
  `./scripts/version.sh --check vX.Y.Z` verifies it against `Resources/Info.plist`
  and the git tag. `build_app.sh` stamps it into the assembled bundle.
- **Releasing** — bump `AppInfo.version`, add a `CHANGELOG.md` entry and, for a
  new release, `docs/release-notes/vX.Y.Z.md`, then commit and push a tag:

  ```bash
  git push origin main
  git tag -a v1.0.0 -m "Bing Wallpaper for macOS 1.0.0"
  git push origin v1.0.0
  ```

  Push `main` first and the tag afterwards: when the branch and the tag are
  pushed in one `git push`, GitHub can process the tag event before the new
  workflow exists on the default branch and skip the run. If that happens,
  delete and re-push the tag (`git push --delete origin vX.Y.Z` followed by
  `git push origin vX.Y.Z`) to trigger the release again.

  [`.github/workflows/release.yml`](.github/workflows/release.yml) verifies that
  the tag matches the version, runs the tests, builds the universal app,
  packages it as `BingWallpaper-<version>-macos-universal.zip` with a SHA-256
  checksum, and publishes a GitHub release. No secrets are required: the
  workflow uses the repository's `GITHUB_TOKEN` with `contents: write`.

## License and credits

MIT — see [LICENSE](LICENSE). macOS port of
[`kompiuter/bing-wallpaper`](https://github.com/kompiuter/bing-wallpaper) by
Kyriacos Kyriacou (MIT, © 2016). Bing is a trademark of Microsoft Corporation;
this project is not affiliated with Microsoft.