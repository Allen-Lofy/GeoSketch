#!/bin/zsh
# 编译并打包成 build/GeoSketch.app
set -euo pipefail
cd "$(dirname "$0")"

CONFIG="${1:-release}"
swift build -c "$CONFIG"
BIN=".build/$CONFIG"

APP="build/GeoSketch.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/GeoSketch" "$APP/Contents/MacOS/GeoSketch"
# 模板库的 MCP 服务（给 Claude 等 MCP 客户端用，见 README）
cp "$BIN/geosketch-mcp" "$APP/Contents/MacOS/geosketch-mcp"
# SwiftMath 在 Bundle.main.bundleURL（即 .app 根目录）下查找字体资源包
cp -R "$BIN/SwiftMath_SwiftMath.bundle" "$APP/"

# 图标
if [[ ! -f Icon/AppIcon.icns ]]; then
  swift Icon/render-icon.swift Icon/icon_1024.png
  SET=Icon/AppIcon.iconset; rm -rf $SET; mkdir -p $SET
  for s in 16 32 128 256 512; do
    sips -z $s $s Icon/icon_1024.png --out $SET/icon_${s}x${s}.png >/dev/null
    sips -z $((s*2)) $((s*2)) Icon/icon_1024.png --out $SET/icon_${s}x${s}@2x.png >/dev/null
  done
  iconutil -c icns $SET -o Icon/AppIcon.icns
  rm -rf $SET
fi
cp Icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>GeoSketch</string>
  <key>CFBundleDisplayName</key><string>GeoSketch</string>
  <key>CFBundleIdentifier</key><string>local.geosketch</string>
  <key>CFBundleExecutable</key><string>GeoSketch</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>GeoSketch 画板</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>LSHandlerRank</key><string>Owner</string>
      <key>LSItemContentTypes</key><array><string>local.geosketch.sketch</string></array>
    </dict>
  </array>
  <key>UTExportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key><string>local.geosketch.sketch</string>
      <key>UTTypeDescription</key><string>GeoSketch 画板</string>
      <key>UTTypeConformsTo</key><array><string>public.json</string></array>
      <key>UTTypeTagSpecification</key>
      <dict><key>public.filename-extension</key><array><string>geosketch</string></array></dict>
    </dict>
  </array>
</dict>
</plist>
PLIST

# 注意：资源包放在 .app 根目录会让整体 codesign 报 “unsealed contents”。
# 本机使用时，链接器已对可执行文件做了 ad-hoc 签名，可以直接运行；分发前需改用 Xcode 工程。
echo "完成：$PWD/$APP"
