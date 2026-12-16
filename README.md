# Ubuntu Antigravity Usage Widget

A lightweight, frameless **GTK4** floating desktop widget for Ubuntu (GNOME Wayland/X11) that displays your **Google Antigravity** **5-hour (`5h`)** and **Weekly (`7d`)** remaining quota and reset countdowns in real time.

![Antigravity Usage Widget Demo](assets/demo.gif)

## Features

- **Remaining Quota & Countdown**: Displays remaining percentage bars (`>40%` green, `15–40%` yellow, `≤15%` red) alongside compact reset countdowns (`2h18m`, `3d11h`).
- **Gemini-Only Filter**: Defaults to showing **Gemini Models** only, with a one-click `Gemini` / `All` toggle in the header to show or hide Claude & GPT groups (preference saved to `~/.config/agy-usage-widget/config.json`).
- **Compact, Draggable & Resizable**: Frameless dark card, draggable from the top bar, proportionally resizable from the right/bottom edge or bottom-right corner (with fixed aspect ratio & saved scale).
- **Async Polling**: Refreshes in the background (default every 60s) via the official `agy usage --json` CLI without blocking the UI.
- **Demo Mode**: Preview the UI with mock data (`--demo`) without signing in.

## Prerequisites

Install and sign in to the **Antigravity CLI (`agy` >= 1.5.22)** with your Google account (quota lookup is not available with raw API keys):

```bash
curl -fsSL https://antigravity.google/cli/install.sh | bash
agy login
agy usage --json
```

## Installation

### Option 1: Install `.deb` Package (Recommended)

Download the latest `.deb` from the [GitHub Releases](https://github.com/Mike-Teng/ubuntu-antigravity-usage/releases) page, then install it with `apt` (automatically installs `python3-gi` and `gir1.2-gtk-4.0`):

```bash
sudo apt install ./ubuntu-antigravity-usage_1.0.0_all.deb
```

Launch **Antigravity Usage** from your Ubuntu application menu, or run from terminal:

```bash
agy-usage-widget                 # Live usage (Gemini only, 60s refresh)
agy-usage-widget --demo          # Preview with mock data
agy-usage-widget --all-models    # Show all model groups (including Claude & GPT)
agy-usage-widget --interval 120  # Custom refresh interval (seconds, minimum 15)
```

Enable or disable autostart on login:

```bash
agy-usage-widget --autostart on
agy-usage-widget --autostart off
```

Uninstall cleanly:

```bash
sudo apt remove ubuntu-antigravity-usage
```

### Option 2: Run from Source

Requires **Python 3.10+** and **GTK4 + PyGObject**:

```bash
sudo apt install python3-gi gir1.2-gtk-4.0
git clone https://github.com/Mike-Teng/ubuntu-antigravity-usage.git
cd ubuntu-antigravity-usage
python3 app.py --demo   # Preview
python3 app.py          # Live usage
```

Optional desktop launcher & autostart for source installs:

```bash
./install_desktop.sh              # Add to application menu
./install_desktop.sh --autostart  # Also enable autostart on login
```

## Window Controls & Shortcuts

- **Move**: Drag the top `Antigravity` header bar.
- **Resize (Fixed Aspect Ratio)**: Drag the right edge, bottom edge, or bottom-right corner (or use `+` / `-` to zoom, `0` to reset to `100%`). Content scales proportionally and your preferred size is saved automatically.
- **Pin Always on Top (GNOME Wayland)**: Press **`Alt + Space`** and select **Always on Top** (and optionally **Always on Visible Workspace**).
- **Shortcuts**: `R` to refresh immediately, `Q` to close, `+` / `-` / `0` to resize.

## Development & Building `.deb` Locally

```bash
# Run unit tests
python3 -m unittest discover -v

# Build a .deb package into dist/
./packaging/build_deb.sh 1.0.0
```
