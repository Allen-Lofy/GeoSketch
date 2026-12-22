#!/bin/zsh
# 快速检查：不打包，只看 iPad 代码能不能编译（模拟器 SDK）。错误写到 $O/check.log
set -uo pipefail
cd "$(dirname "$0")"
O="${GEOPAD_CHECK_DIR:-../build/ipad-check}"; mkdir -p "$O"
SDK=$(xcrun --sdk iphonesimulator --show-sdk-path); T=arm64-apple-ios17.0-simulator
build() { # 名字 源码…
  local n=$1; shift
  [[ -e "$O/$n.swiftmodule" && -z "$(find -L "$@" -newer "$O/$n.swiftmodule" 2>/dev/null | head -1)" ]] && return
  xcrun swiftc -sdk "$SDK" -target $T -parse-as-library -emit-module -module-name $n -emit-module-path "$O/$n.swiftmodule" -I "$O" "$@" 2>&1 | grep error: 
}
build AppKit Shims/AppKit/*.swift &
build GeoKernel Sources/GeoKernel/*.swift & wait
xcrun swiftc -wmo -continue-building-after-errors -sdk "$SDK" -target $T -typecheck -parse-as-library -module-name GeoPad -I "$O" Sources/GeoPad/**/*.swift > "$O/check.log" 2>&1
grep -E '^/.*error:|^Sources.*error:' "$O/check.log" | sort -u > "$O/errors.txt"
echo "错误 $(wc -l < "$O/errors.txt")"
