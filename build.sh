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
# SwiftMath 的字体资源包放进 Contents/Resources（.app 根目录不能放文件，否则无法签名）；
# 启动时由 SwiftMathResources.preload() 引导 SwiftMath 去那里找
cp -R "$BIN/SwiftMath_SwiftMath.bundle" "$APP/Contents/Resources/"

# 许可证和第三方声明（分发时要带上）
cp LICENSE LICENSE-ADDITIONAL.md THIRD-PARTY-NOTICES.md "$APP/Contents/Resources/"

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
  <!-- AI 助手可以连本机的服务（Ollama），它只有 http -->
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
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

# ad-hoc 签名整个 .app（没有开发者证书；别人下载后需要在“隐私与安全性”里允许打开）
codesign --force --deep --sign - "$APP" >/dev/null 2>&1
codesign --verify --deep --strict "$APP"
echo "完成：$PWD/$APP"
