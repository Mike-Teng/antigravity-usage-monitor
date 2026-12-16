# Antigravity Usage — GNOME Shell Top Bar Extension (Hover to Expand)

A native **GNOME Shell Extension** (GNOME 42–44, Ubuntu 22.04+) that displays your **Google Antigravity** `5h · Weekly` remaining quota directly in the Ubuntu top bar and automatically expands into a detailed card when you hover over it.

## Features

- **Top Bar Indicator**: Shows a color-coded status dot (`●`) and compact `5h% · Weekly%` remaining percentages in the top bar.
- **Hover to Expand**: Move your pointer over the indicator to automatically reveal the detailed card (progress bars, reset countdowns, `Gemini` / `All` toggle, manual refresh `↻`); move away to auto-collapse.
- **Non-blocking Async Refresh**: Polls `agy usage --json` every 60 seconds via `Gio.Subprocess` without blocking GNOME Shell.
- **Shared Preference**: Shares `only_gemini` preference with `~/.config/agy-usage-widget/config.json`.

## Install & Enable

```bash
chmod +x gnome-extension/install_extension.sh
./gnome-extension/install_extension.sh
```

> **Wayland note**: The first time you install a new GNOME Shell extension on Wayland, GNOME Shell requires logging out and logging back in once to detect it. After logging back in, enable it with:
> ```bash
> gnome-extensions enable antigravity-usage@mike.dev
> ```
> (On X11, press `Alt + F2`, type `r`, and press Enter to reload GNOME Shell without logging out.)

## Uninstall

```bash
./gnome-extension/install_extension.sh --uninstall
```
