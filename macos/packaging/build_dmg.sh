#!/usr/bin/env bash
set -euo pipefail

MACOS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT_DIR="$(cd "${MACOS_DIR}/.." && pwd)"
RAW_VERSION="${1:-1.0.0}"
VERSION="${RAW_VERSION#v}"

APP_NAME="AntigravityUsage"
BUNDLE_ID="dev.mike.AgyUsageWidget"
DIST_DIR="${ROOT_DIR}/dist"
APP_BUNDLE="${DIST_DIR}/${APP_NAME}.app"
DMG_PATH="${DIST_DIR}/${APP_NAME}_${VERSION}_macos.dmg"

cd "${MACOS_DIR}"
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/AntigravityUsageApp"

rm -rf "${APP_BUNDLE}" "${DMG_PATH}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

cp "${BIN_PATH}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
chmod +x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"

# Convert shared SVG icon to .icns if macOS tools are available
ICON_SVG="${ROOT_DIR}/assets/icon.svg"
if [[ -f "${ICON_SVG}" ]] && command -v qlmanage >/dev/null 2>&1 && command -v iconutil >/dev/null 2>&1; then
    TMP_ICON_DIR="$(mktemp -d)"
    ICONSET_DIR="${TMP_ICON_DIR}/AppIcon.iconset"
    mkdir -p "${ICONSET_DIR}"
    qlmanage -t -s 1024 -o "${TMP_ICON_DIR}" "${ICON_SVG}" >/dev/null 2>&1 || true
    BASE_PNG="${TMP_ICON_DIR}/icon.svg.png"
    if [[ -f "${BASE_PNG}" ]]; then
        for size in 16 32 128 256 512; do
            sips -z "${size}" "${size}" "${BASE_PNG}" --out "${ICONSET_DIR}/icon_${size}x${size}.png" >/dev/null
            dbl=$((size * 2))
            sips -z "${dbl}" "${dbl}" "${BASE_PNG}" --out "${ICONSET_DIR}/icon_${size}x${size}@2x.png" >/dev/null
        done
        iconutil -c icns "${ICONSET_DIR}" -o "${APP_BUNDLE}/Contents/Resources/AppIcon.icns" || true
    fi
    rm -rf "${TMP_ICON_DIR}"
fi

cat > "${APP_BUNDLE}/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Antigravity Usage</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

# Package .dmg with /Applications symlink for drag-and-drop install
DMG_STAGE="$(mktemp -d)"
cp -R "${APP_BUNDLE}" "${DMG_STAGE}/"
ln -s /Applications "${DMG_STAGE}/Applications"
hdiutil create -volname "Antigravity Usage" -srcfolder "${DMG_STAGE}" -ov -format UDZO "${DMG_PATH}"
rm -rf "${DMG_STAGE}"

echo "Built macOS DMG: ${DMG_PATH}"
