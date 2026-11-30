#!/bin/zsh
# TikZ 导出比对：对 Tests/tikz/*.txt（构造脚本）逐个生成 画布 PNG / TikZ PDF / 对比图
#   scripts/tikz-compare.sh [输出目录] [样例名…]
set -uo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-build/tikz-compare}"; shift 2>/dev/null || true
APP="build/GeoSketch.app/Contents/MacOS/GeoSketch"
mkdir -p "$OUT"
swiftc -O scripts/compare-images.swift -o "$OUT/compare-images" 2>/dev/null || { echo "编译 compare-images 失败"; exit 1; }
CASES=("$@")
[[ ${#CASES[@]} -eq 0 ]] && CASES=(Tests/tikz/*.txt(:t:r))
for name in $CASES; do
  dir="$OUT/$name"; rm -rf "$dir"; mkdir -p "$dir"
  "$APP" --tikz-compare "Tests/tikz/$name.txt" "$dir" > "$dir/run.log" 2>&1 || { echo "$name: 导出失败"; cat "$dir/run.log"; continue; }
  (cd "$dir" && xelatex -interaction=nonstopmode -halt-on-error figure.tex > compile.log 2>&1) || {
    echo "$name: 编译失败"; grep -A3 "^!" "$dir/compile.log" | head -8; continue; }
  printf "%-22s %s\n" "$name" "$("$OUT/compare-images" "$dir/app.png" "$dir/figure.pdf" "$dir/compare.png")"
done
