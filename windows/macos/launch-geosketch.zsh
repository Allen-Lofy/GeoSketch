#!/bin/zsh
set -eu
umask 077

cd -- "${0:A:h}"
compat_dir="$PWD"
wine_app="$compat_dir/runtime/MetalSharp-Wine-x86_64.app"
prefix="$compat_dir/prefix"
program='C:\GeoSketch-Wine\GeoSketch.exe'
reader="$compat_dir/geosketch-clipboard"

if [[ ! -x "$wine_app/Contents/MacOS/wine" ||
      ! -f "$prefix/drive_c/GeoSketch-Wine/GeoSketch.exe" ||
      ! -x "$reader" ]]; then
  print -u2 '找不到 GeoSketch、MetalSharp Wine 或剪贴板桥接程序。'
  exit 1
fi

requests="$(/usr/bin/mktemp -d "$prefix/drive_c/geosketch-clipboard.XXXXXXXX")"
"$reader" "$requests" &
reader_pid=$!
trap 'kill "$reader_pid" 2>/dev/null || true; /bin/rm -rf -- "$requests"' EXIT

/usr/bin/open -n -W -a "$wine_app" \
  --env "HOME=$compat_dir/home" \
  --env "WINEPREFIX=$prefix" \
  --env "GEOSKETCH_MAC_CLIPBOARD=C:\\${requests:t}" \
  --args "$program" "$@"
