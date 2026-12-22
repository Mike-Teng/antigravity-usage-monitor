#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RAW_VERSION="${1:-2.3.0}"
VERSION="${RAW_VERSION#v}"

PKG_NAME="ubuntu-antigravity-usage"
UUID="antigravity-usage@mike.dev"
DIST_DIR="${ROOT_DIR}/dist"
STAGE_DIR="${DIST_DIR}/stage_${VERSION}"
DEB_PATH="${DIST_DIR}/${PKG_NAME}_${VERSION}_all.deb"

rm -rf "${STAGE_DIR}"
mkdir -p \
    "${STAGE_DIR}/DEBIAN" \
    "${STAGE_DIR}/usr/bin" \
    "${STAGE_DIR}/usr/share/${PKG_NAME}/gnome-42" \
    "${STAGE_DIR}/usr/share/${PKG_NAME}/gnome-45" \
    "${STAGE_DIR}/usr/share/${PKG_NAME}/shared"

# Install both GNOME 42-44 (Ubuntu 22.04) and GNOME 45-50 (Ubuntu 24.04+) variants
install -m 0644 "${ROOT_DIR}/extension/gnome-42/extension.js" \
    "${STAGE_DIR}/usr/share/${PKG_NAME}/gnome-42/extension.js"
install -m 0644 "${ROOT_DIR}/extension/gnome-42/metadata.json" \
    "${STAGE_DIR}/usr/share/${PKG_NAME}/gnome-42/metadata.json"

install -m 0644 "${ROOT_DIR}/extension/gnome-45/extension.js" \
    "${STAGE_DIR}/usr/share/${PKG_NAME}/gnome-45/extension.js"
install -m 0644 "${ROOT_DIR}/extension/gnome-45/metadata.json" \
    "${STAGE_DIR}/usr/share/${PKG_NAME}/gnome-45/metadata.json"

install -m 0644 "${ROOT_DIR}/extension/shared/stylesheet.css" \
    "${STAGE_DIR}/usr/share/${PKG_NAME}/shared/stylesheet.css"
install -m 0644 "${ROOT_DIR}/extension/shared/panel-icon-ok.svg" \
    "${STAGE_DIR}/usr/share/${PKG_NAME}/shared/panel-icon-ok.svg"
install -m 0644 "${ROOT_DIR}/extension/shared/panel-icon-warn.svg" \
    "${STAGE_DIR}/usr/share/${PKG_NAME}/shared/panel-icon-warn.svg"
install -m 0644 "${ROOT_DIR}/extension/shared/panel-icon-crit.svg" \
    "${STAGE_DIR}/usr/share/${PKG_NAME}/shared/panel-icon-crit.svg"
install -m 0644 "${ROOT_DIR}/assets/icon.svg" \
    "${STAGE_DIR}/usr/share/${PKG_NAME}/shared/icon.svg"

# Convenient CLI helper for enabling/disabling/checking the extension
cat > "${STAGE_DIR}/usr/bin/agy-usage-extension" <<EOF
#!/usr/bin/env bash
set -euo pipefail

UUID="${UUID}"
CMD="\${1:-status}"

case "\${CMD}" in
    enable)
        gnome-extensions enable "\${UUID}"
        echo "Enabled \${UUID}"
        ;;
    disable)
        gnome-extensions disable "\${UUID}"
        echo "Disabled \${UUID}"
        ;;
    status|info)
        gnome-extensions info "\${UUID}"
        ;;
    --version|-v)
        echo "agy-usage-extension ${VERSION}"
        ;;
    *)
        echo "Usage: agy-usage-extension {enable|disable|status|--version}"
        exit 1
        ;;
esac
EOF
chmod 0755 "${STAGE_DIR}/usr/bin/agy-usage-extension"

# Debian control metadata
cat > "${STAGE_DIR}/DEBIAN/control" <<EOF
Package: ${PKG_NAME}
Version: ${VERSION}
Section: utils
Priority: optional
Architecture: all
Maintainer: Mike-Teng <m88215@gmail.com>
Depends: gnome-shell (>= 42)
Homepage: https://github.com/Mike-Teng/antigravity-usage-monitor
Description: GNOME top bar usage monitor for Google Antigravity
 A native GNOME Shell extension for Ubuntu 22.04 (GNOME 42-44) and
 Ubuntu 24.04+ (GNOME 45-50) that displays Google Antigravity 5-hour (5h)
 and Weekly (7d) remaining quotas in the top bar with a hover-to-expand
 dark card.
EOF

# postinst: auto-detect GNOME Shell version and deploy the matching extension files
cat > "${STAGE_DIR}/DEBIAN/postinst" <<EOF
#!/usr/bin/env bash
set -e

PKG_SHARE="/usr/share/${PKG_NAME}"
EXT_DIR="/usr/share/gnome-shell/extensions/${UUID}"

GNOME_MAJOR="\$(gnome-shell --version 2>/dev/null | grep -oE '[0-9]+' | head -n1 || echo 42)"
if [ "\${GNOME_MAJOR}" -ge 45 ] 2>/dev/null; then
    VARIANT="gnome-45"
else
    VARIANT="gnome-42"
fi

rm -rf "\${EXT_DIR}"
mkdir -p "\${EXT_DIR}"
install -m 0644 "\${PKG_SHARE}/\${VARIANT}/extension.js" "\${EXT_DIR}/extension.js"
install -m 0644 "\${PKG_SHARE}/\${VARIANT}/metadata.json" "\${EXT_DIR}/metadata.json"
install -m 0644 "\${PKG_SHARE}/shared/stylesheet.css" "\${EXT_DIR}/stylesheet.css"
install -m 0644 "\${PKG_SHARE}/shared/panel-icon-ok.svg" "\${EXT_DIR}/panel-icon-ok.svg"
install -m 0644 "\${PKG_SHARE}/shared/panel-icon-warn.svg" "\${EXT_DIR}/panel-icon-warn.svg"
install -m 0644 "\${PKG_SHARE}/shared/panel-icon-crit.svg" "\${EXT_DIR}/panel-icon-crit.svg"
install -m 0644 "\${PKG_SHARE}/shared/icon.svg" "\${EXT_DIR}/icon.svg"

echo "Antigravity Usage Monitor installed for GNOME Shell \${GNOME_MAJOR} (\${VARIANT})."
echo "To activate on Wayland: log out and log back in, then run:"
echo "  agy-usage-extension enable"
EOF
chmod 0755 "${STAGE_DIR}/DEBIAN/postinst"

# postrm: remove deployed system extension on uninstall/purge
cat > "${STAGE_DIR}/DEBIAN/postrm" <<EOF
#!/usr/bin/env bash
set -e

if [ "\${1:-}" = "remove" ] || [ "\${1:-}" = "purge" ]; then
    rm -rf "/usr/share/gnome-shell/extensions/${UUID}"
fi
EOF
chmod 0755 "${STAGE_DIR}/DEBIAN/postrm"

mkdir -p "${DIST_DIR}"
find "${STAGE_DIR}" -type d -exec chmod 0755 {} +
dpkg-deb --build --root-owner-group "${STAGE_DIR}" "${DEB_PATH}"
rm -rf "${STAGE_DIR}"

echo "Built package: ${DEB_PATH}"
