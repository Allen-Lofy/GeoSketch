#!/bin/zsh
# 编译 iPad 版给模拟器用：ipad/run.sh [模拟器 UDID]，打好的 App 在 build/ipad-dd/…/GeoSketch.app
set -euo pipefail
cd "$(dirname "$0")/App"
D="${1:-}"; [[ -n "$D" ]] && DEST="platform=iOS Simulator,id=$D" || DEST="generic/platform=iOS Simulator"
xcodebuild -project GeoSketch.xcodeproj -scheme GeoSketch -configuration Debug -destination "$DEST" \
  -derivedDataPath ../../build/ipad-dd build CODE_SIGNING_ALLOWED=NO -quiet 2>&1 | grep -E "error:|BUILD" | sort -u || true
ls -d "$PWD/../../build/ipad-dd/Build/Products/Debug-iphonesimulator/GeoSketch.app"
