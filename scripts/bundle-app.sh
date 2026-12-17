#!/usr/bin/env bash
set -euo pipefail

APP_NAME="KuraTako"
PRODUCT_NAME="DBDock"
VERSION="0.1.1"
BUILD_NUMBER="2"
BUNDLE_ID="dev.kuratako.app"
BUILD_DIR=".build/release"
APP_BUNDLE="dist/${APP_NAME}.app"

echo "Building ${APP_NAME} (${PRODUCT_NAME}, release)..."
if [ "${1:-}" != "--skip-build" ]; then
  swift build -c release
fi

echo "Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS"
mkdir -p "${APP_BUNDLE}/Contents/Resources"

cp "${BUILD_DIR}/${PRODUCT_NAME}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
chmod +x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"

# Copy App Icon
if [ -f "Resources/AppIcon.icns" ]; then
  cp "Resources/AppIcon.icns" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
fi

# Copy SwiftPM resource bundle if generated
if [ -d "${BUILD_DIR}/${PRODUCT_NAME}_${PRODUCT_NAME}.bundle" ]; then
  cp -R "${BUILD_DIR}/${PRODUCT_NAME}_${PRODUCT_NAME}.bundle" "${APP_BUNDLE}/Contents/Resources/"
fi

cat > "${APP_BUNDLE}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

# Ad-hoc sign so Apple Silicon macOS launches cleanly
codesign --force --deep --sign - "${APP_BUNDLE}"

echo "Done! App bundle created at: ${APP_BUNDLE}"
echo "Launch with: open ${APP_BUNDLE}"
