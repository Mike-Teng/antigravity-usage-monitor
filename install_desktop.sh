#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_ID="dev.mike.AgyUsageWidget"
APP_EXEC="python3 ${SCRIPT_DIR}/app.py"
ICON_SRC="${SCRIPT_DIR}/assets/icon.svg"
ICON_DIR="${HOME}/.local/share/icons/hicolor/scalable/apps"
ICON_DEST="${ICON_DIR}/${APP_ID}.svg"

if [[ -f "${ICON_SRC}" ]]; then
    mkdir -p "${ICON_DIR}"
    cp "${ICON_SRC}" "${ICON_DEST}"
    if command -v gtk-update-icon-cache >/dev/null 2>&1; then
        gtk-update-icon-cache -f -t "${HOME}/.local/share/icons/hicolor" >/dev/null 2>&1 || true
    fi
    echo "Installed app icon: ${ICON_DEST}"
fi

DESKTOP_CONTENT="[Desktop Entry]
Type=Application
Name=Antigravity Usage
Comment=Compact floating widget for Antigravity 5h & Weekly usage
Exec=${APP_EXEC}
Icon=${ICON_DEST}
Terminal=false
Categories=Utility;
StartupWMClass=${APP_ID}
"

APPS_DIR="${HOME}/.local/share/applications"
mkdir -p "${APPS_DIR}"
printf "%s" "${DESKTOP_CONTENT}" > "${APPS_DIR}/agy-usage-widget.desktop"
echo "Installed application launcher: ${APPS_DIR}/agy-usage-widget.desktop"

if [[ "${1:-}" == "--autostart" ]]; then
    AUTOSTART_DIR="${HOME}/.config/autostart"
    mkdir -p "${AUTOSTART_DIR}"
    printf "%s" "${DESKTOP_CONTENT}" > "${AUTOSTART_DIR}/agy-usage-widget.desktop"
    echo "Enabled autostart: ${AUTOSTART_DIR}/agy-usage-widget.desktop"
fi
