#!/usr/bin/env bash
set -euo pipefail

MACOS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT_DIR="$(cd "${MACOS_DIR}/.." && pwd)"
RAW_VERSION="${1:-2.2.0}"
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

# Generate native macOS HIG icon (824x824 squircle centered on 1024x1024 transparent canvas)
ICON_RENDERER="${MACOS_DIR}/packaging/render_icon.swift"
if [[ -f "${ICON_RENDERER}" ]] && command -v swift >/dev/null 2>&1 && command -v iconutil >/dev/null 2>&1; then
    TMP_ICON_DIR="$(mktemp -d)"
    ICONSET_DIR="${TMP_ICON_DIR}/AppIcon.iconset"
    mkdir -p "${ICONSET_DIR}"
    if swift "${ICON_RENDERER}" "${ICONSET_DIR}"; then
        if iconutil -c icns "${ICONSET_DIR}" -o "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"; then
            echo "Generated AppIcon.icns via render_icon.swift"
        else
            echo "Warning: iconutil failed to generate AppIcon.icns"
        fi
    else
        echo "Warning: render_icon.swift failed; skipping AppIcon.icns"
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

# Ad-hoc sign the app bundle so Apple Silicon runs it cleanly
if command -v codesign >/dev/null 2>&1; then
    codesign --force --deep --sign - "${APP_BUNDLE}"
fi

# Package .dmg with /Applications symlink for drag-and-drop install
DMG_STAGE="$(mktemp -d)"
cp -R "${APP_BUNDLE}" "${DMG_STAGE}/"
ln -s /Applications "${DMG_STAGE}/Applications"
hdiutil create -volname "Antigravity Usage" -srcfolder "${DMG_STAGE}" -ov -format UDZO "${DMG_PATH}"
rm -rf "${DMG_STAGE}"

echo "Built macOS DMG: ${DMG_PATH}"
