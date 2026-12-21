#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="ScreenTranslator"
APP_BUNDLE="${PROJECT_DIR}/dist/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

SDK_PATH="/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk"
if [[ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]]; then
  SDK_PATH="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
fi

echo "▶ Building ${APP_NAME} (release via swiftc, SDK: $(basename "${SDK_PATH}"))..."
cd "${PROJECT_DIR}"
mkdir -p "${PROJECT_DIR}/build"
BIN_PATH="${PROJECT_DIR}/build/${APP_NAME}"

env -u SDKROOT swiftc -O \
  -sdk "${SDK_PATH}" \
  -parse-as-library \
  -target arm64-apple-macosx14.0 \
  -framework AppKit \
  -framework SwiftUI \
  -framework Carbon \
  -framework CoreGraphics \
  -framework Vision \
  -o "${BIN_PATH}" \
  "${PROJECT_DIR}"/Sources/ScreenTranslator/*.swift

if [[ ! -f "${BIN_PATH}" ]]; then
  echo "✗ Binary not found at ${BIN_PATH}"
  exit 1
fi

echo "▶ Packaging ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${BIN_PATH}" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"

# Build AppIcon.icns from SVG if available
ICON_SVG="${PROJECT_DIR}/assets/icon.svg"
ICON_ICNS="${RESOURCES_DIR}/AppIcon.icns"
if [[ -f "${ICON_SVG}" ]]; then
  echo "▶ Generating AppIcon.icns from assets/icon.svg..."
  TMP_ICON_DIR="$(mktemp -d)"
  ICONSET_DIR="${TMP_ICON_DIR}/AppIcon.iconset"
  mkdir -p "${ICONSET_DIR}"
  qlmanage -t -s 1024 -o "${TMP_ICON_DIR}" "${ICON_SVG}" >/dev/null 2>&1
  SRC_PNG="${TMP_ICON_DIR}/icon.svg.png"
  if [[ -f "${SRC_PNG}" ]]; then
    for size in 16 32 128 256 512; do
      sips -z "${size}" "${size}" "${SRC_PNG}" --out "${ICONSET_DIR}/icon_${size}x${size}.png" >/dev/null
      double=$((size * 2))
      sips -z "${double}" "${double}" "${SRC_PNG}" --out "${ICONSET_DIR}/icon_${size}x${size}@2x.png" >/dev/null
    done
    iconutil -c icns "${ICONSET_DIR}" -o "${ICON_ICNS}"
  fi
  rm -rf "${TMP_ICON_DIR}"
fi

cat > "${CONTENTS_DIR}/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>ScreenTranslator</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.local.ScreenTranslator</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>语境截图翻译</string>
    <key>CFBundleDisplayName</key>
    <string>语境截图翻译</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSScreenCaptureUsageDescription</key>
    <string>需要屏幕录制权限以框选并翻译屏幕上的文字。</string>
</dict>
</plist>
EOF

printf "APPL????" > "${CONTENTS_DIR}/PkgInfo"

echo "▶ Ad-hoc signing ${APP_BUNDLE}..."
codesign --force --deep --sign - "${APP_BUNDLE}"

# Create distributable DMG installer in ~/Downloads
DMG_NAME="${APP_NAME}.dmg"
DMG_OUT="${HOME}/Downloads/${DMG_NAME}"
DMG_STAGE="$(mktemp -d)"
echo "▶ Creating installer DMG: ${DMG_OUT}..."
cp -R "${APP_BUNDLE}" "${DMG_STAGE}/"
ln -s /Applications "${DMG_STAGE}/Applications"
rm -f "${DMG_OUT}"
hdiutil create -volname "语境截图翻译" -srcfolder "${DMG_STAGE}" -ov -format UDZO "${DMG_OUT}" >/dev/null
rm -rf "${DMG_STAGE}"

echo "✓ Build complete: ${APP_BUNDLE}"
echo "✓ Installer DMG:  ${DMG_OUT}"
echo "  Run with: open \"${APP_BUNDLE}\""
