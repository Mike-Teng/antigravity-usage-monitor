# Ubuntu Antigravity Usage Monitor (GNOME Top Bar Extension)

A native **GNOME Shell Extension** for **Ubuntu 22.04 (GNOME 42–44)** and **Ubuntu 24.04+ (GNOME 45–48)** that displays your **Google Antigravity** **5-hour (`5h`)** and **Weekly (`7d`)** remaining quotas right in the top bar — hover to expand a sleek dark card with progress bars and reset countdowns.

![Antigravity Usage Monitor Demo](assets/demo.gif)

## Features

- **Top Bar Indicator**: Always visible in the GNOME top bar (Wayland & X11, across all workspaces), showing the Antigravity icon, a color-coded status dot (`●`), and compact `5h% · Weekly%` remaining percentages.
- **Hover to Expand**: Move your pointer over the top bar indicator to smoothly expand the full-bleed dark card (non-modal — never steals focus from your editor or terminal); move away to auto-collapse.
- **Gemini-Only Filter**: Defaults to showing **Gemini Models** only, with a one-click `Gemini` / `All` toggle in the card header to show or hide Claude & GPT groups (preference saved to `~/.config/agy-usage-widget/config.json`).
- **Color-Coded Remaining Bars**: `>40%` green, `15–40%` yellow, `≤15%` red, anchored cleanly from the left with compact reset countdowns (`2h18m`, `3d11h`).
- **Async Background Refresh**: Polls `agy usage --json` every 60 seconds via `Gio.Subprocess` without blocking GNOME Shell.
- **Ubuntu 22.04 & 24.04+ Ready**: A single `.deb` package automatically detects your GNOME Shell version and installs the matching build (GNOME 42–44 legacy GJS or GNOME 45–48 ESM).

## Prerequisites

Install and sign in to the **Antigravity CLI (`agy` >= 1.5.22)** with your Google account (quota lookup is not available with raw API keys):

```bash
curl -fsSL https://antigravity.google/cli/install.sh | bash
agy login
agy usage --json
```

## Installation

### Option 1: Install `.deb` Package (Recommended)

Download the latest `.deb` from the [GitHub Releases](https://github.com/Mike-Teng/ubuntu-antigravity-usage/releases) page, then install:

```bash
sudo apt install ./ubuntu-antigravity-usage_2.0.0_all.deb
```

On **Wayland**, log out and log back in once so GNOME Shell discovers the newly installed extension, then enable it:

```bash
agy-usage-extension enable
```

Manage or uninstall anytime:

```bash
agy-usage-extension status                 # Check extension status
agy-usage-extension disable                # Temporarily disable
sudo apt remove ubuntu-antigravity-usage   # Cleanly uninstall
```

### Option 2: Install from Source

```bash
git clone https://github.com/Mike-Teng/ubuntu-antigravity-usage.git
cd ubuntu-antigravity-usage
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

## Development & Building `.deb` Locally

```bash
# Run syntax & parser tests for both GNOME 42-44 and GNOME 45-48
node tests/test_extension.mjs

# Build a .deb package into dist/
./packaging/build_deb.sh 2.0.0
```
