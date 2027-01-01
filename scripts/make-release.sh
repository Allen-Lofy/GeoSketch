#!/bin/zsh
# 打包发布版：通用二进制（Apple 芯片 + Intel）的 GeoSketch.app → build/release/GeoSketch-<版本>.dmg
#   scripts/make-release.sh 0.1.0
#   scripts/make-release.sh 测试18-1231   测试包：设置里显示“开发版”，版本号还是上一个正式版的，不会挡住以后的更新提示
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${1:?用法：scripts/make-release.sh <版本号，例如 0.1.0>}"

# 1. 先按平常的方式打包（本机架构），再编 x86_64，合成通用二进制
if [[ "$VERSION" == 测试* ]]; then ./build.sh release >/dev/null; else GEOSKETCH_VERSION="$VERSION" ./build.sh release >/dev/null; fi
swift build -c release --arch x86_64 >/dev/null
APP="build/GeoSketch.app"
for exe in GeoSketch geosketch-mcp; do
  lipo -create ".build/arm64-apple-macosx/release/$exe" ".build/x86_64-apple-macosx/release/$exe" \
       -output "$APP/Contents/MacOS/$exe"
done

# 2. 版本号
if [[ "$VERSION" != 测试* ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $VERSION" "$APP/Contents/Info.plist"
fi

# 确认包里只有程序自己的文件：自己的模板、设置都在本机的 ~/Library 里，不应该出现在发布包中
EXTRA=$(find "$APP" -type f | grep -vE '/Contents/(Info\.plist|PkgInfo|_CodeSignature/.*|MacOS/(GeoSketch|geosketch-mcp)|Resources/(AppIcon\.icns|LICENSE|LICENSE-ADDITIONAL\.md|THIRD-PARTY-NOTICES\.md|MathJax/.*|MathLive/.*))$' || true)
if [[ -n "$EXTRA" ]]; then echo "发布包里有不该有的文件："; echo "$EXTRA"; exit 1; fi

# 3. 重新签名（ad-hoc：没有开发者证书）
codesign --force --deep --sign - "$APP" >/dev/null 2>&1
codesign --verify --deep --strict "$APP"

# 4. DMG：App + “应用程序”快捷方式 + 首次打开说明
OUT="build/release"
STAGE="$OUT/stage"
rm -rf "$STAGE"; mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/应用程序"
cat > "$STAGE/首次打开必读.txt" <<'TXT'
GeoSketch 没有经过苹果公证（没有付费开发者证书），第一次打开时 macOS 会拦截：

1. 把 GeoSketch 拖进“应用程序”文件夹。
2. 双击打开，系统提示“无法验证开发者”或“未打开”时，点“完成”/“取消”。
3. 打开“系统设置 → 隐私与安全性”，在页面下方找到 GeoSketch，点“仍要打开”，输入密码确认。
   （macOS 14 也可以直接在“应用程序”里右键 GeoSketch → 打开。）

之后就能正常双击打开了。

入门指南（界面、设置在哪、快捷键、AI 密钥怎么填）：
  https://github.com/Allen-Lofy/GeoSketch/blob/main/docs/入门指南.md
设置在屏幕最上方的菜单栏：GeoSketch → 设置…（或按 ⌘,）

如果提示“已损坏，无法打开”，在“终端”里运行下面这行再打开：
  xattr -dr com.apple.quarantine /Applications/GeoSketch.app

GeoSketch 是免费的自由软件（AGPL-3.0），如果你是花钱买到的，请反馈。官方下载只有 https://github.com/Allen-Lofy/GeoSketch
TXT
DMG="$OUT/GeoSketch-$VERSION.dmg"
rm -f "$DMG"
hdiutil create -volname "GeoSketch $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
rm -rf "$STAGE"
echo "完成：$DMG（$(du -h "$DMG" | cut -f1)）"
lipo -info "$APP/Contents/MacOS/GeoSketch"
