#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_EXEC="python3 ${SCRIPT_DIR}/app.py"
DESKTOP_CONTENT="[Desktop Entry]
Type=Application
Name=Antigravity Usage
Comment=Compact floating widget for Antigravity 5h & Weekly usage
Exec=${APP_EXEC}
Terminal=false
Categories=Utility;
StartupWMClass=dev.mike.AgyUsageWidget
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
