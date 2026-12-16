#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
UUID="antigravity-usage@mike.dev"
SRC_DIR="${SCRIPT_DIR}/${UUID}"
DEST_DIR="${HOME}/.local/share/gnome-shell/extensions/${UUID}"

if [[ "${1:-}" == "--uninstall" ]]; then
    gnome-extensions disable "${UUID}" >/dev/null 2>&1 || true
    rm -rf "${DEST_DIR}"
    echo "Uninstalled GNOME Shell extension: ${UUID}"
    exit 0
fi

mkdir -p "$(dirname "${DEST_DIR}")"
rm -rf "${DEST_DIR}"
cp -R "${SRC_DIR}" "${DEST_DIR}"

echo "Installed extension to: ${DEST_DIR}"

if gnome-extensions info "${UUID}" >/dev/null 2>&1; then
    gnome-extensions enable "${UUID}"
    echo "Enabled extension: ${UUID}"
else
    echo ""
    echo "NOTE (Wayland): GNOME Shell only discovers newly installed extensions after a session restart."
    echo "Please log out and log back in, then run:"
    echo "  gnome-extensions enable ${UUID}"
fi
