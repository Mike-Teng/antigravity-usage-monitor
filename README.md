# Ubuntu Antigravity Usage Widget

A lightweight, frameless **GTK4** floating desktop widget for Ubuntu (GNOME Wayland/X11) that displays your **Google Antigravity** **5-hour (`5h`)** and **Weekly (`7d`)** remaining quota and reset countdowns in real time.

![Antigravity Usage Widget Demo](assets/demo.gif)

## Features

- **Remaining Quota & Countdown**: Displays remaining percentage bars (`>40%` green, `15–40%` yellow, `≤15%` red) alongside compact reset countdowns (`2h18m`, `3d11h`).
- **Gemini-Only Filter**: Defaults to showing **Gemini Models** only, with a one-click `Gemini` / `All` toggle in the header to show or hide Claude & GPT groups (preference saved to `~/.config/agy-usage-widget/config.json`).
- **Compact & Draggable**: Frameless dark card (`~340×115`), draggable from the top bar, no bottom clutter (last-updated timestamp is available on hover over `↻`).
- **Async Polling**: Refreshes in the background (default every 60s) via the official `agy usage --json` CLI without blocking the UI.
- **Demo Mode**: Preview the UI with mock data (`--demo`) without signing in.

## Requirements

- Ubuntu / Linux with **Python 3.10+** and **GTK4 + PyGObject**:
  ```bash
  sudo apt install python3-gi gir1.2-gtk-4.0
  ```
- **Antigravity CLI (`agy` >= 1.5.22)** signed in with a Google account (quota lookup is not available with raw API keys):
  ```bash
  curl -fsSL https://antigravity.google/cli/install.sh | bash
  agy login
  agy usage --json
  ```

## Usage

```bash
# Preview with mock data (no login required)
python3 app.py --demo

# Run with live usage (defaults to Gemini only, 60s refresh)
python3 app.py

# Show all model groups (including Claude & GPT)
python3 app.py --all-models

# Custom refresh interval (seconds, minimum 15)
python3 app.py --interval 120
```

### Window Controls & Shortcuts

- **Move**: Drag the top `Antigravity` header bar.
- **Resize (Fixed Aspect Ratio)**: Drag any window edge or corner (or use `+` / `-` to zoom, `0` to reset to `100%`). Content scales proportionally and your preferred size is saved automatically.
- **Pin Always on Top (GNOME Wayland)**: Press **`Alt + Space`** and select **Always on Top** (and optionally **Always on Visible Workspace**).
- **Shortcuts**: `R` to refresh immediately, `Q` to close, `+` / `-` / `0` to resize.

## Install to App Menu / Autostart

```bash
chmod +x app.py install_desktop.sh
./install_desktop.sh              # Add to application menu
./install_desktop.sh --autostart  # Also enable autostart on login
```

## Development & Tests

```bash
python3 -m unittest discover -v
```
