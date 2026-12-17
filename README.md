<h1 align="center">
  <img src="assets/icon.svg" alt="Antigravity Usage Monitor" width="32" align="absmiddle" />
  &nbsp;Antigravity Usage Monitor
</h1>

<p align="center">
  <a href="https://github.com/Mike-Teng/antigravity-usage-monitor/releases"><img src="https://img.shields.io/github/v/release/Mike-Teng/antigravity-usage-monitor?label=release" alt="Release" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-yellow" alt="License: MIT" /></a>
  <img src="https://img.shields.io/badge/Swift-5.9+-F05138?logo=swift&logoColor=white" alt="Swift" />
  <img src="https://img.shields.io/badge/GNOME-42--48-4A86CF?logo=gnome&logoColor=white" alt="GNOME" />
  <img src="https://img.shields.io/badge/macOS%2013%2B-000000?logo=apple&logoColor=white" alt="macOS" />
  <img src="https://img.shields.io/badge/Ubuntu%2022.04%20%7C%2024.04-E95420?logo=ubuntu&logoColor=white" alt="Ubuntu" />
</p>

<p align="center">
  <a href="https://github.com/Mike-Teng/antigravity-usage-monitor/actions/workflows/macos-ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/Mike-Teng/antigravity-usage-monitor/macos-ci.yml?logo=github&label=macOS%20CI" alt="macOS CI" /></a>
  <a href="https://github.com/Mike-Teng/antigravity-usage-monitor/actions/workflows/release.yml"><img src="https://img.shields.io/github/actions/workflow/status/Mike-Teng/antigravity-usage-monitor/release.yml?logo=github&label=Build%20%26%20Release" alt="Build & Release" /></a>
</p>

A lightweight, native quota monitor for **macOS 13+** (SwiftUI Menu Bar app) and **Ubuntu 22.04 / 24.04** (GNOME Shell extension) that displays your **Google Antigravity** **5-hour (`5h`)** and **Weekly (`7d`)** remaining quotas right in your menu bar / top bar — with a sleek dark usage card, progress bars, and reset countdowns.

| macOS Menu Bar | Ubuntu GNOME Top Bar |
| :---: | :---: |
| ![Antigravity Usage Monitor on macOS](assets/demo-macos.gif) | ![Antigravity Usage Monitor on Ubuntu](assets/demo.gif) |

## Features

- **Menu Bar / Top Bar Indicator**: Live `5h% · Weekly%` remaining quotas with a colored status dot in the macOS menu bar or GNOME top bar (Wayland & X11).
- **Dark Usage Card**: Click (macOS) or hover (Ubuntu) to expand the dark usage card with detailed model quotas without disrupting your workflow.
- **Gemini / All Toggle**: Defaults to Gemini only, with one-click switching to show Claude & GPT models.
- **Color-Coded Bars & Countdowns**: Green (`>40%`), yellow (`15–40%`), red (`≤15%`) with live reset timers (`2h18m`, `3d11h`).
- **Model Group Tooltips**: Hover or toggle info details on each quota group to inspect included models (plus exact reset timestamps on macOS).
- **Low-Quota Desktop Alerts**: Native macOS and GNOME Shell notifications when remaining quota drops low (`≤20%`) or recovers, with an in-card mute toggle.
- **Offline Stale-Cache Retention**: Keeps showing your last known quotas with a subtle cached indicator whenever `agy` is offline or temporarily unavailable.
- **In-Card Update Notifications**: Quietly checks GitHub Releases every 24 hours and displays a clickable update pill in the card header when a newer version is available.
- **Auto-Refresh & Launch at Login**: Polls `agy usage --json` every 60s, with a native **Launch at Login** toggle built into the macOS popover.
- **Native Packages**: Pre-built `.dmg` for macOS 13+ and a single `.deb` supporting both Ubuntu 22.04 and 24.04.

## Prerequisites

Install and sign in to the **Antigravity CLI (`agy` >= 1.5.22)** with your Google account on macOS or Ubuntu (quota lookup is not available with raw API keys):

```bash
curl -fsSL https://antigravity.google/cli/install.sh | bash
agy login
agy usage --json
```

## macOS Installation & Usage

### Option 1: Install `.dmg` (Recommended)

1. Download **`AntigravityUsage_2.1.0_macos.dmg`** from the [GitHub Releases](https://github.com/Mike-Teng/antigravity-usage-monitor/releases) page.
2. Open the `.dmg` and drag **`AntigravityUsage.app`** into **Applications**.
3. Launch **AntigravityUsage** from **Applications** or Spotlight — it appears in the top-right menu bar with no Dock icon.
4. Click the menu bar item to view remaining quotas, toggle between **`Gemini`** and **`All`**, or enable **Launch at Login**.

> **Note (Unsigned App / Gatekeeper)**: Because the release `.app` is not Apple-notarized, macOS may warn about an unidentified developer on first launch. Clear the quarantine flag and open the app again:
>
> ```bash
> xattr -cr /Applications/AntigravityUsage.app
> ```

To uninstall cleanly, quit the app from the menu bar popover and run:

```bash
rm -rf /Applications/AntigravityUsage.app
```

<details>
<summary><strong>Build from Source &amp; Local <code>.dmg</code></strong></summary>

Requires macOS 13+ and Xcode / Xcode Command Line Tools (`xcode-select --install`). See [`macos/README.md`](macos/README.md) for additional development notes.

```bash
git clone https://github.com/Mike-Teng/antigravity-usage-monitor.git
cd antigravity-usage-monitor

# Run unit tests
cd macos && swift test

# Preview with mock data (no agy login required)
swift run AntigravityUsageApp --demo

# Run single-shot CLI diagnostic check
swift run AntigravityUsageApp --check

# Build AntigravityUsage.app & dist/AntigravityUsage_2.1.0_macos.dmg (from repo root)
cd ..
./macos/packaging/build_dmg.sh 2.1.0
```

</details>

## Ubuntu Installation & Usage

### Option 1: Install `.deb` Package (Recommended)

Download **`ubuntu-antigravity-usage_2.1.0_all.deb`** from the [GitHub Releases](https://github.com/Mike-Teng/antigravity-usage-monitor/releases) page, then install:

```bash
sudo apt install ./ubuntu-antigravity-usage_2.1.0_all.deb
```

On **Wayland**, log out and log back in once so GNOME Shell discovers the newly installed extension, then enable it:

```bash
agy-usage-extension enable
```

Hover over the top bar indicator to expand the dark usage card without stealing focus, move away to auto-collapse, or click inside the card to switch between **`Gemini`** and **`All`**.

Manage or uninstall anytime:

```bash
agy-usage-extension status                 # Check extension status
agy-usage-extension disable                # Temporarily disable
sudo apt remove ubuntu-antigravity-usage   # Cleanly uninstall
```

<details>
<summary><strong>Option 2: Install from Source</strong></summary>

```bash
git clone https://github.com/Mike-Teng/antigravity-usage-monitor.git
cd antigravity-usage-monitor
./install.sh
```

On **Wayland**, log out and log back in once, then run:

```bash
gnome-extensions enable antigravity-usage@mike.dev
```

Uninstall source install:

```bash
./install.sh --uninstall
```

> **Note**: If you previously installed from source (`~/.local/share/gnome-shell/extensions/antigravity-usage@mike.dev`), run `./install.sh --uninstall` before switching to the `.deb` package so the user-level copy does not shadow the system package.

</details>

<details>
<summary><strong>Development &amp; Building <code>.deb</code> Locally</strong></summary>

```bash
# Run syntax & parser tests for both GNOME 42-44 and GNOME 45-48
node tests/test_extension.mjs

# Build dist/ubuntu-antigravity-usage_2.1.0_all.deb
./packaging/build_deb.sh 2.1.0
```

</details>

## Changelog & License

- See [`CHANGELOG.md`](CHANGELOG.md) for release history and upcoming changes.
- Licensed under the [MIT License](LICENSE).
