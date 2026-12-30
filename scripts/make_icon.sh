#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RESOURCES="$ROOT/Resources"
MASTER="$RESOURCES/AppIcon-1024.png"
ICONSET="$RESOURCES/AppIcon.iconset"

echo "==> 绘制 1024px 图标母版"
SWIFT_MODULE_CACHE_PATH="${TMPDIR:-/tmp}/clipboard-swift-cache" \
    swift "$ROOT/scripts/make_icon.swift" "$MASTER"

rm -rf "$ICONSET"
mkdir -p "$ICONSET"

for size in 16 32 128 256 512; do
    /usr/bin/sips -z "$size" "$size" "$MASTER" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    if [ "$double" -eq 1024 ]; then
        cp "$MASTER" "$ICONSET/icon_${size}x${size}@2x.png"
    else
        /usr/bin/sips -z "$double" "$double" "$MASTER" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
    fi
done

/usr/bin/iconutil -c icns "$ICONSET" -o "$RESOURCES/AppIcon.icns"
rm -rf "$ICONSET"
echo "==> 已生成 ${RESOURCES}/AppIcon.icns"
