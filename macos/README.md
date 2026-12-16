# Antigravity Usage — macOS Menu Bar App (SwiftUI)

Native **SwiftUI** macOS Menu Bar widget (macOS 13+) for monitoring **Google Antigravity** **5-hour (`5h`)** and **Weekly (`7d`)** remaining quotas.

## Features

- **Menu Bar Summary**: Displays compact `5h · Weekly` remaining percentages right in the macOS top menu bar.
- **Popover Card**: Click the menu bar item to view color-coded progress bars (`>40%` green, `15–40%` yellow, `≤15%` red), reset countdowns, and a one-click `Gemini` / `All` model filter toggle.
- **Launch at Login**: Native `SMAppService` checkbox built right into the popover.
- **Zero External Dependencies**: Pure SwiftUI + Foundation + `agy usage --json`.

## Prerequisites (on macOS)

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

# Run with live usage
swift run AntigravityUsageApp

# Open in Xcode (for SwiftUI Canvas Preview & debugging)
open Package.swift
```

## Build `.app` & `.dmg`

```bash
chmod +x macos/packaging/build_dmg.sh
./macos/packaging/build_dmg.sh 1.0.0
```

> **Note (Unsigned App)**: When opening a locally built or CI-built unsigned `.app` on macOS, if Gatekeeper warns about an unidentified developer, run:
> ```bash
> xattr -cr /Applications/AntigravityUsage.app
> ```
