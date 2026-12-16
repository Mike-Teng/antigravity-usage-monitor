#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RAW_VERSION="${1:-1.0.0}"
VERSION="${RAW_VERSION#v}"

PKG_NAME="ubuntu-antigravity-usage"
APP_ID="dev.mike.AgyUsageWidget"
DIST_DIR="${ROOT_DIR}/dist"
STAGE_DIR="${DIST_DIR}/stage_${VERSION}"
DEB_PATH="${DIST_DIR}/${PKG_NAME}_${VERSION}_all.deb"

rm -rf "${STAGE_DIR}"
mkdir -p \
    "${STAGE_DIR}/DEBIAN" \
    "${STAGE_DIR}/usr/bin" \
    "${STAGE_DIR}/usr/share/${PKG_NAME}" \
    "${STAGE_DIR}/usr/share/applications" \
    "${STAGE_DIR}/usr/share/icons/hicolor/scalable/apps"

# Application source files
install -m 0644 "${ROOT_DIR}/app.py" "${STAGE_DIR}/usr/share/${PKG_NAME}/app.py"
install -m 0644 "${ROOT_DIR}/usage_parser.py" "${STAGE_DIR}/usr/share/${PKG_NAME}/usage_parser.py"

# CLI launcher
cat > "${STAGE_DIR}/usr/bin/agy-usage-widget" <<EOF
#!/usr/bin/env bash
exec python3 /usr/share/${PKG_NAME}/app.py "\$@"
EOF
chmod 0755 "${STAGE_DIR}/usr/bin/agy-usage-widget"

# Desktop entry & scalable icon
cat > "${STAGE_DIR}/usr/share/applications/${APP_ID}.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Antigravity Usage
Comment=Compact floating widget for Antigravity 5h & Weekly usage
Exec=agy-usage-widget
Icon=${APP_ID}
Terminal=false
Categories=Utility;
StartupWMClass=${APP_ID}
EOF
chmod 0644 "${STAGE_DIR}/usr/share/applications/${APP_ID}.desktop"

install -m 0644 "${ROOT_DIR}/assets/icon.svg" \
    "${STAGE_DIR}/usr/share/icons/hicolor/scalable/apps/${APP_ID}.svg"

# Debian control metadata
cat > "${STAGE_DIR}/DEBIAN/control" <<EOF
Package: ${PKG_NAME}
Version: ${VERSION}
Section: utils
Priority: optional
Architecture: all
Maintainer: Mike-Teng <m88215@gmail.com>
Depends: python3 (>= 3.10), python3-gi, gir1.2-gtk-4.0
Homepage: https://github.com/Mike-Teng/ubuntu-antigravity-usage
Description: Compact floating GTK4 widget for Google Antigravity usage
 A lightweight, frameless GTK4 floating desktop widget for Ubuntu that
 displays your Google Antigravity 5-hour (5h) and Weekly (7d) remaining
 quota and reset countdowns in real time via the official agy CLI.
EOF

# Refresh icon & desktop caches on install/remove
cat > "${STAGE_DIR}/DEBIAN/postinst" <<'EOF'
#!/usr/bin/env bash
set -e
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -f -t /usr/share/icons/hicolor >/dev/null 2>&1 || true
fi
if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database /usr/share/applications >/dev/null 2>&1 || true
fi
EOF
chmod 0755 "${STAGE_DIR}/DEBIAN/postinst"

cat > "${STAGE_DIR}/DEBIAN/postrm" <<'EOF'
#!/usr/bin/env bash
set -e
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -f -t /usr/share/icons/hicolor >/dev/null 2>&1 || true
fi
if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database /usr/share/applications >/dev/null 2>&1 || true
fi
EOF
chmod 0755 "${STAGE_DIR}/DEBIAN/postrm"

mkdir -p "${DIST_DIR}"
find "${STAGE_DIR}" -type d -exec chmod 0755 {} +
dpkg-deb --build --root-owner-group "${STAGE_DIR}" "${DEB_PATH}"
rm -rf "${STAGE_DIR}"

echo "Built package: ${DEB_PATH}"
