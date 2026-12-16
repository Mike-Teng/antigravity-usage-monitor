# Ubuntu Antigravity Usage Monitor

A native **GNOME Shell Extension** for **Ubuntu 22.04 and Ubuntu 24.04** that displays your **Google Antigravity** **5-hour (`5h`)** and **Weekly (`7d`)** remaining quotas right in the top bar — hover to expand a sleek dark card with progress bars and reset countdowns.

![Antigravity Usage Monitor Demo](assets/demo.gif)

## Features

- **Top Bar Indicator**: Live `5h% · Weekly%` remaining quotas with status dot in the GNOME top bar (Wayland & X11).
- **Hover to Expand**: Hover to reveal the dark usage card without stealing focus; move away to auto-collapse.
- **Gemini / All Toggle**: Defaults to Gemini only, with one-click switching to show Claude & GPT models.
- **Color-Coded Bars & Countdowns**: Green (`>40%`), yellow (`15–40%`), red (`≤15%`) with reset timers (`2h18m`, `3d11h`).
- **Auto-Refresh & Easy Install**: Polls `agy usage --json` every 60s; single `.deb` supports both Ubuntu 22.04 and 24.04.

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

<details>
<summary><strong>Option 2: Install from Source</strong></summary>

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

</details>

<details>
<summary><strong>Development &amp; Building <code>.deb</code> Locally</strong></summary>

```bash
# Run syntax & parser tests for both GNOME 42-44 and GNOME 45-48
node tests/test_extension.mjs

# Build a .deb package into dist/
./packaging/build_deb.sh 2.0.0
```

</details>
