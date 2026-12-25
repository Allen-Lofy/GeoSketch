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
# Windows 版 MCP 用的空白页：公式设置和 index.html 一样，只载入内核
python3 - "$D" <<'PY'
import re, sys
d = sys.argv[1]
h = open(d + '/index.html', encoding='utf-8').read()
math = re.search(r'<script>MathJax=.*?</script>\n<script src="vendor/tex-svg-full.js"></script>\n', h, re.S).group(0)
tag = re.search(r'<html[^>]*>', h).group(0)
open(d + '/mcp.html', 'w', encoding='utf-8').write(f'<!doctype html>\n{tag}\n<meta charset="utf-8">\n<title>GeoSketch MCP</title>\n{math}<script type="module" src="mcp.js"></script>\n</html>\n')
PY
python3 single.py "$D"
ls -l "$D"
