# Changelog

All notable changes to this project are documented in this file. The format
follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project
uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Fixed

- "Update Now" clicked while another update was already running was silently
  ignored. It is now queued and runs as soon as the in-flight update finishes;
  a manual update always asks Bing again and re-downloads the image.

## [1.0.0] - 2026-12-09

First public release: a native macOS port of
[`kompiuter/bing-wallpaper`](https://github.com/kompiuter/bing-wallpaper).

### Added

- Menu bar application (`LSUIElement`, no Dock icon) that sets Bing's image of
  the day as the desktop wallpaper on every connected display.
- Automatic refresh: on launch, hourly, when the Mac wakes from sleep and when
  the display configuration changes. Manual "Update Now" bypasses the cache.
- Menu bar controls: image credit and title, Update Now, Save Wallpaper… (JPEG
  save panel), open the Bing source page, Launch at Login, Sync Lock Screen and
  Quit.
- Resolution selection: Automatic (based on the widest display), 4K UHD
  (3840×2160) or Full HD (1920×1080), with an automatic fallback to the URL
  advertised by Bing.
- Market-aware downloads: uses the user's locale (`en-US`, `zh-CN`, …) by
  default; `--set-market` persists an explicit market.
- Offline-friendly cache in `~/Library/Application Support/BingWallpaperMac`
  (last 30 images kept), atomic writes and JPEG validation before applying.
- Login item implemented as a per-user LaunchAgent, so it works for ad-hoc
  signed builds without admin rights.
- "Sync Lock Screen" mirrors the current image to the support directory; on
  macOS the lock screen itself always follows the desktop wallpaper.
- Notices via a non-activating in-process toast, plus a best-effort Notification
  Center banner when running from a bundled, authorized app.
- Command line interface for diagnostics and automation: `--self-test`,
  `--print-wallpaper`, `--apply-wallpaper`, `--print-settings`,
  `--set-launch-at-login`, `--set-market`, `--set-resolution`, `--dump-menu`,
  `--dump-status-menu` and `--support-dir`.
- 135 XCTest cases covering the Bing client, image store, settings, LaunchAgent,
  lock screen service, menu construction, models and the update coordinator.
- Non-destructive end-to-end smoke test that snapshots and restores the desktop
  picture and any pre-existing login item.
- GitHub Actions CI (build, tests, universal app bundle, CLI checks) and a
  tag-driven release workflow that publishes a universal zip with SHA-256
  checksum.

### Notes

- Requires macOS 13 Ventura or later; the release binary is universal
  (Apple silicon + Intel).
- The app is ad-hoc signed and not notarized, so the first launch needs
  confirmation in System Settings → Privacy & Security.