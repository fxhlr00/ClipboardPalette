#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

CONFIG="${1:-release}"
APP_NAME="剪贴板"
EXECUTABLE="ClipboardPalette"
DIST="$ROOT/dist"
APP="$DIST/$APP_NAME.app"

echo "==> 编译 ${EXECUTABLE}（${CONFIG}）"
swift build -c "$CONFIG" --product "$EXECUTABLE"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

if [ ! -f "$ROOT/Resources/AppIcon.icns" ]; then
    echo "==> 生成应用图标"
    bash "$ROOT/scripts/make_icon.sh"
fi

echo "==> 组装 ${APP_NAME}.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$EXECUTABLE" "$APP/Contents/MacOS/$EXECUTABLE"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

/usr/bin/codesign --force --deep --sign - "$APP" >/dev/null
/usr/bin/touch "$APP"

echo "==> 完成：$APP"
