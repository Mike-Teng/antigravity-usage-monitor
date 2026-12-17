# Antigravity Usage — macOS Menu Bar App (SwiftUI)

Native **SwiftUI** macOS Menu Bar widget (macOS 13+) for monitoring **Google Antigravity** **5-hour (`5h`)** and **Weekly (`7d`)** remaining quotas.

> See the [root README](../README.md) for cross-platform overview, side-by-side demos, and Ubuntu GNOME Shell instructions.

## Features

- **Menu Bar Summary**: Displays compact `5h% · Weekly%` remaining percentages with a colored status dot right in the macOS top menu bar (no Dock icon).
- **Popover Card**: Click the menu bar item to view color-coded progress bars (`>40%` green, `15–40%` yellow, `≤15%` red), reset countdowns, and a one-click `Gemini` / `All` model filter toggle.
- **Launch at Login**: Native `SMAppService` checkbox built right into the popover.
- **Zero External Dependencies**: Pure SwiftUI + Foundation + `agy usage --json`.

## Install Pre-Built `.dmg`

Download **`AntigravityUsage_2.2.0_macos.dmg`** from [GitHub Releases](https://github.com/Mike-Teng/antigravity-usage-monitor/releases), drag **`AntigravityUsage.app`** into **Applications**, and launch from Applications or Spotlight.

> **Note (Unsigned App / Gatekeeper)**: When opening an unsigned `.app` on macOS, if Gatekeeper warns about an unidentified developer, run:
> ```bash
> xattr -cr /Applications/AntigravityUsage.app
> ```

Uninstall cleanly:

```bash
rm -rf /Applications/AntigravityUsage.app
```

## Prerequisites (for Local Development)

1. macOS 13 (Ventura) or newer.
2. Xcode or Xcode Command Line Tools (`xcode-select --install`).
3. [Antigravity CLI (`agy` >= 1.5.22)](https://antigravity.google/docs):
   ```bash
   curl -fsSL https://antigravity.google/cli/install.sh | bash
   agy login
   agy usage --json
   ```

## Run & Develop

```bash
cd macos

# Run unit tests
swift test

# Preview with mock data (no agy login required)
swift run AntigravityUsageApp --demo

# Run single-shot CLI diagnostic check (prints parsed status and exits)
swift run AntigravityUsageApp --check
swift run AntigravityUsageApp --check --demo

# Run with live usage
swift run AntigravityUsageApp

# Open in Xcode (for SwiftUI Canvas Preview & debugging)
open Package.swift
```

## Build `.app` & `.dmg`

Run from the repository root to produce `dist/AntigravityUsage.app` and `dist/AntigravityUsage_2.2.0_macos.dmg`:

```bash
chmod +x macos/packaging/build_dmg.sh
./macos/packaging/build_dmg.sh 2.2.0
```
