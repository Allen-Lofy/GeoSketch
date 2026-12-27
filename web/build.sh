#!/bin/zsh
# 编译网页版：web/build.sh → build/web-dist（静态文件，放到任何网站上都能用）
set -euo pipefail
cd "$(dirname "$0")"
T="${GEOSKETCH_WASM_TOOLCHAIN:-$PWD/../build/wasm-toolchain}"
export PATH="$T/swift/usr/bin:$PATH"
swift build -c release --product GeoWeb --swift-sdk swift-6.4.3-RELEASE_wasm --swift-sdks-path "$T" --scratch-path ../build/web-build "$@"
D="../build/web-dist"
mkdir -p "$D/vendor"
llvm-objcopy --strip-all ../build/web-build/out/Products/Release-webassembly-wasm32/GeoWeb.wasm "$D/geo.wasm"
cp site/* "$D/"
rm -rf "$D/vendor/mathlive"; cp -RL vendor/* "$D/vendor/"; rm -f "$D/vendor/mathlive/editor.html"
sips -z 512 512 ../Icon/icon_1024.png --out "$D/icon.png" >/dev/null
cp ../LICENSE ../LICENSE-ADDITIONAL.md ../THIRD-PARTY-NOTICES.md "$D/"
python3 single.py "$D"
ls -l "$D"
