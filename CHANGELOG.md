# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [2.3.0] - 2026-12-22

### Added
- **Live Running Tasks Badge & Active Sessions Strip**: Automatically switches the `16×16` macOS Menu Bar & Ubuntu GNOME Top Bar icon to a centered task-count badge (`1`–`9`, `9+`) with a quota-severity border whenever Antigravity sessions are actively running (reverting to the original icon when idle), and displays an in-card **Running Tasks** section showing each active turn's latest prompt and model.
- **macOS Demo Tasks Preview Flag**: Added `--demo-tasks <N>` CLI flag to preview active task badges (`1`–`9`, `9+`) in demo mode.

### Performance
- **Lightweight O(1) Transcript Detection**: Replaced full-file reads during 8-second running-session polls with bounded Head (`16 KB`) + Tail (`128 KB`) file slicing and `(conversationId, mtime, size)` in-memory caching, reducing I/O by 88–99% (12–400× faster with 0-byte warm cache hits).

## [2.2.1] - 2026-12-18

### Added
- **GNOME Shell 49 / 50 (Ubuntu 26.04) Compatibility**: Added `"49"` and `"50"` to `shell-version` in `extension/gnome-45/metadata.json` and added a version-aware `St.BoxLayout` helper that uses `orientation: Clutter.Orientation.VERTICAL` on GNOME 48+ while keeping `vertical: true` on GNOME 45–47 (#1).

### Fixed
- **GNOME 50 Startup Error (`affectsInputRegion`)**: Removed the deprecated/removed `affectsInputRegion` option from `Main.layoutManager.addChrome()` in the GNOME 45+ extension (#1).
- **Popup Visibility on Login / Overview / Fullscreen**: Removed `trackFullscreen: true` from `Main.layoutManager.addChrome()` in both GNOME 42–44 and GNOME 45–50 variants so the popup card stays hidden until hovered or clicked (#1).

## [2.2.0] - 2026-12-17

### Added
- **Local Transcript Token Analytics**: One-click stats toggle (`1h / 5h / 24h / 7d`) on both macOS and Ubuntu parsing local `~/.gemini/antigravity/brain` transcripts to show per-model burn rates (`In / Out / Cache`) and top token-consuming conversations.
- **Offline Stale-Cache Retention**: Retain the last valid quota snapshot on both macOS and Ubuntu when `agy usage --json` fails or times out, displaying a subtle stale/cached warning banner instead of replacing the card with an error screen.
- **Model Group Descriptions & Tooltips**: Surface each quota group's included model descriptions via subtle hover/toggle tooltips on both macOS and Ubuntu (plus exact reset timestamp tooltips on macOS).
- **In-Card GitHub Releases Update Notification**: Check GitHub Releases at most once every 24 hours and display a compact clickable update pill in the card header on macOS and Ubuntu when a newer release is available.
- **Low-Quota Native Desktop Alerts**: Trigger native macOS and GNOME Shell notifications once when a quota bucket drops to `≤20%` (with hysteresis re-arming and recovery alerts) alongside an in-card notification toggle.

### Fixed
- **Swift 5.10 Type-Checker & Unified Icon Polish**: Extracted `modelStatRow` in `MenuBarView.swift` for clean Swift 5.10 compilation and unified the in-card `AntigravityLogoView` with the updated macOS/GNOME status icon.

## [2.1.0] - 2026-12-16

### Added
- **macOS 13+ SwiftUI Menu Bar App**: Native `AntigravityUsage.app` featuring live menu bar quota indicators, dark popover usage card, Gemini/All filter toggle, and **Launch at Login** support.
- **Native macOS HIG AppIcon**: CoreGraphics-generated macOS app icon bundled into `.app` and `.dmg` builds.
- **macOS Demo GIF**: Sharp 960×560 macOS menu bar demo recording (`assets/demo-macos.gif`).
- **Unified Cross-Platform Release CI**: Automated GitHub Actions release workflow building both `.dmg` (macOS) and `.deb` (Ubuntu) packages, plus dedicated macOS CI with concurrency control and timeouts.
- **README Badges & Cross-Platform Docs**: Added release, Swift, GNOME, full-color macOS/Ubuntu, and CI status badges along with collapsible install/build sections.

## [2.0.0] - 2026-12-16

### Added
- **Native GNOME Shell Top Bar Extension**: Replaced the floating window with a native GNOME Shell top bar indicator supporting both Ubuntu 22.04 (GNOME 42–44) and Ubuntu 24.04+ (GNOME 45–48) on Wayland and X11.
- **Hover-to-Expand Dark Usage Card**: Non-modal dark `#181a20` card with zero hover flicker, left-anchored color-coded progress bars, live reset countdowns, and a Gemini/All filter toggle.
- **Unified `.deb` Packaging & Extension Test Suite**: Single cross-version `.deb` package with `agy-usage-extension` helper CLI and automated syntax/parser tests (`tests/test_extension.mjs`).

## [1.0.0] - 2026-12-16

### Added
- **Initial Ubuntu GTK4 Floating Widget**: Standalone GTK4 floating quota monitor with Wayland-safe proportional drag resizing and `--autostart` support.
- **Packaging & Release Workflow**: Initial `.deb` packaging script and GitHub Release automation.

[Unreleased]: https://github.com/Mike-Teng/antigravity-usage-monitor/compare/v2.3.0...HEAD
[2.3.0]: https://github.com/Mike-Teng/antigravity-usage-monitor/compare/v2.2.1...v2.3.0
[2.2.1]: https://github.com/Mike-Teng/antigravity-usage-monitor/compare/v2.2.0...v2.2.1
[2.2.0]: https://github.com/Mike-Teng/antigravity-usage-monitor/compare/v2.1.0...v2.2.0
[2.1.0]: https://github.com/Mike-Teng/antigravity-usage-monitor/compare/v2.0.0...v2.1.0
[2.0.0]: https://github.com/Mike-Teng/antigravity-usage-monitor/compare/v1.0.0...v2.0.0
[1.0.0]: https://github.com/Mike-Teng/antigravity-usage-monitor/releases/tag/v1.0.0
