#!/usr/bin/env bash
set -euo pipefail

APP_NAME="KuraTako"
VERSION="0.1.1"
ARCH="$(uname -m)"
APP_BUNDLE="${1:-dist/${APP_NAME}.app}"
BG_PNG="Resources/dmg/dmg_background.png"
VOL_ICNS="Resources/AppIcon.icns"
VOLUME_NAME="${APP_NAME} ${VERSION}"
OUT_DMG="dist/${APP_NAME}-${VERSION}-${ARCH}.dmg"

if [[ ! -d "${APP_BUNDLE}" ]]; then
    echo "Error: App bundle not found at ${APP_BUNDLE}. Run scripts/bundle-app.sh first." >&2
    exit 1
fi

if [[ ! -f "${BG_PNG}" ]]; then
    echo "Error: DMG background image not found at ${BG_PNG}." >&2
    exit 1
fi

APP_BASENAME="$(basename "${APP_BUNDLE}")"
TMP_DIR="$(mktemp -d)"
STAGE_DIR="${TMP_DIR}/stage"
RW_DMG="${TMP_DIR}/temp.dmg"
MOUNT_DEVICE=""

cleanup() {
    if [[ -n "${MOUNT_DEVICE:-}" ]]; then
        hdiutil detach "${MOUNT_DEVICE}" -quiet 2>/dev/null || hdiutil detach "${MOUNT_DEVICE}" -force -quiet 2>/dev/null || true
    fi
    rm -rf "${TMP_DIR}"
}
trap cleanup EXIT

mkdir -p "${STAGE_DIR}/.background" "$(dirname "${OUT_DMG}")"
ditto "${APP_BUNDLE}" "${STAGE_DIR}/${APP_BASENAME}"
ln -s /Applications "${STAGE_DIR}/Applications"
cp "${BG_PNG}" "${STAGE_DIR}/.background/background.png"

if [[ -f "${VOL_ICNS}" ]]; then
    cp "${VOL_ICNS}" "${STAGE_DIR}/.VolumeIcon.icns"
elif [[ -f "${APP_BUNDLE}/Contents/Resources/AppIcon.icns" ]]; then
    cp "${APP_BUNDLE}/Contents/Resources/AppIcon.icns" "${STAGE_DIR}/.VolumeIcon.icns"
fi

if [[ -d "/Volumes/${VOLUME_NAME}" ]]; then
    hdiutil detach "/Volumes/${VOLUME_NAME}" -quiet 2>/dev/null || true
fi

STAGING_KB="$(du -sk "${STAGE_DIR}" | awk '{print $1}')"
DMG_MB=$(( (STAGING_KB / 1024) + 32 ))

echo "Creating temporary read-write DMG (${DMG_MB} MB)..."
hdiutil create \
    -volname "${VOLUME_NAME}" \
    -srcfolder "${STAGE_DIR}" \
    -size "${DMG_MB}m" \
    -fs HFS+ \
    -format UDRW \
    -ov \
    "${RW_DMG}"

ATTACH_OUTPUT="$(hdiutil attach -readwrite -noverify -noautoopen "${RW_DMG}")"
MOUNT_DEVICE="$(echo "${ATTACH_OUTPUT}" | awk '/Apple_HFS|GUID_partition_scheme/ {if ($1 ~ /^\/dev\/disk/) {dev=$1}} END {print dev}')"
MOUNT_DIR="$(echo "${ATTACH_OUTPUT}" | awk -F'\t' '/\/Volumes\// {print $NF; exit}')"

if [[ -z "${MOUNT_DIR}" || ! -d "${MOUNT_DIR}" ]]; then
    echo "Error: Failed to determine mounted DMG path." >&2
    exit 1
fi

chflags hidden "${MOUNT_DIR}/.background" 2>/dev/null || true
if [[ -f "${MOUNT_DIR}/.VolumeIcon.icns" ]]; then
    chflags hidden "${MOUNT_DIR}/.VolumeIcon.icns" 2>/dev/null || true
    if command -v SetFile >/dev/null 2>&1; then
        SetFile -a C "${MOUNT_DIR}" 2>/dev/null || true
    elif xcrun -f SetFile >/dev/null 2>&1; then
        xcrun SetFile -a C "${MOUNT_DIR}" 2>/dev/null || true
    fi
fi

echo "Applying Finder layout..."
osascript <<EOF
tell application "Finder"
    tell disk "${VOLUME_NAME}"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 140, 860, 608}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 96
        set text size of viewOptions to 13
        set background picture of viewOptions to file ".background:background.png"
        set position of item "${APP_BASENAME}" of container window to {175, 250}
        set position of item "Applications" of container window to {485, 250}
        close
        open
        update without registering applications
        delay 2
        close
    end tell
end tell
EOF

rm -rf "${MOUNT_DIR}/.fseventsd" "${MOUNT_DIR}/.Trashes" 2>/dev/null || true
sync
sleep 1

for attempt in 1 2 3 4 5; do
    if hdiutil detach "${MOUNT_DEVICE}" -quiet 2>/dev/null; then
        MOUNT_DEVICE=""
        break
    fi
    sleep 1
done

if [[ -n "${MOUNT_DEVICE}" ]]; then
    hdiutil detach "${MOUNT_DEVICE}" -force -quiet
    MOUNT_DEVICE=""
fi

echo "Compressing final UDZO DMG..."
hdiutil convert "${RW_DMG}" -format UDZO -imagekey zlib-level=9 -ov -o "${OUT_DMG}"
hdiutil verify "${OUT_DMG}"

echo "Done! Styled DMG created at: ${OUT_DMG}"
