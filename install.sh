#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
UUID="antigravity-usage@mike.dev"
DEST_DIR="${HOME}/.local/share/gnome-shell/extensions/${UUID}"

if [[ "${1:-}" == "--uninstall" ]]; then
    gnome-extensions disable "${UUID}" >/dev/null 2>&1 || true
    rm -rf "${DEST_DIR}"
    echo "Uninstalled GNOME Shell extension: ${UUID}"
    exit 0
fi

# Detect GNOME Shell major version (default to 42 if unavailable)
GNOME_MAJOR="$(gnome-shell --version 2>/dev/null | grep -oE '[0-9]+' | head -n1 || echo 42)"
if [[ "${GNOME_MAJOR}" -ge 45 ]]; then
    VARIANT="gnome-45"
else
    VARIANT="gnome-42"
fi

mkdir -p "${DEST_DIR}"
cp "${ROOT_DIR}/extension/${VARIANT}/extension.js" "${DEST_DIR}/extension.js"
cp "${ROOT_DIR}/extension/${VARIANT}/metadata.json" "${DEST_DIR}/metadata.json"
cp "${ROOT_DIR}/extension/shared/stylesheet.css" "${DEST_DIR}/stylesheet.css"
cp "${ROOT_DIR}/extension/shared/panel-icon-ok.svg" "${DEST_DIR}/panel-icon-ok.svg"
cp "${ROOT_DIR}/extension/shared/panel-icon-warn.svg" "${DEST_DIR}/panel-icon-warn.svg"
cp "${ROOT_DIR}/extension/shared/panel-icon-crit.svg" "${DEST_DIR}/panel-icon-crit.svg"
cp "${ROOT_DIR}/assets/icon.svg" "${DEST_DIR}/icon.svg"

echo "Detected GNOME Shell ${GNOME_MAJOR} -> installed ${VARIANT} to: ${DEST_DIR}"

if gnome-extensions info "${UUID}" >/dev/null 2>&1; then
    gnome-extensions enable "${UUID}"
    echo "Enabled extension: ${UUID}"
    echo "Note (Wayland): If you updated extension.js, log out and log back in for GNOME Shell to reload JS."
else
    echo ""
    echo "NOTE (Wayland): Log out and log back in so GNOME Shell discovers the extension, then run:"
    echo "  gnome-extensions enable ${UUID}"
fi
