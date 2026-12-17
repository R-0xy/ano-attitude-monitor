#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "${1:-$SCRIPT_DIR/../build}"
OUT_DIR="$(cd "${1:-$SCRIPT_DIR/../build}" && pwd)"
ARCH="${2:-$(uname -m)}"
APP_NAME="ANO-Mac"
APP_BUNDLE="$OUT_DIR/${APP_NAME}.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RES_DIR="$CONTENTS/Resources"
BUILD_TMP="$(mktemp -d "$SCRIPT_DIR/.build.XXXXXXXX")"
trap 'rm -rf "$BUILD_TMP"' EXIT

mkdir -p "$MACOS_DIR" "$RES_DIR"

echo ">>> 1. 编译 ${APP_NAME} (${ARCH})..."
(
    cd "$SCRIPT_DIR"
    swiftc \
        -O -j 4 -warnings-as-errors \
        -target "${ARCH}-apple-macosx13.0" \
        -import-objc-header "Sources/SerialBridge.h" \
        -framework AppKit \
        -framework SceneKit -framework Metal -framework IOKit \
        Sources/*.swift \
        -o "$MACOS_DIR/$APP_NAME"
)

echo ">>> 2. 生成应用图标 AppIcon.icns..."
ICONSET="$BUILD_TMP/AppIcon.iconset"
(
    cd "$SCRIPT_DIR"
    swift "make_icon.swift" "$ICONSET"
)
iconutil -c icns "$ICONSET" -o "$RES_DIR/AppIcon.icns"

cp "$SCRIPT_DIR/../assets/QuadModel.usdz" "$RES_DIR/QuadModel.usdz"

cp "$SCRIPT_DIR/../LICENSE" "$RES_DIR/LICENSE"

echo ">>> 3. 写入 Info.plist..."
cat > "$CONTENTS/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>ANO-Mac 四轴姿态监视器</string>
    <key>CFBundleExecutable</key>
    <string>ANO-Mac</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>io.github.r-0xy.ano-attitude-monitor</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>ANO-Mac</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

echo ">>> 4. 本地 Ad-Hoc 签名..."
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"
file "$MACOS_DIR/$APP_NAME"
du -sh "$APP_BUNDLE"

echo ">>> 编译打包完成：$APP_BUNDLE"
