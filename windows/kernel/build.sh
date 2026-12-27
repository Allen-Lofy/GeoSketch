#!/bin/zsh
# 内核、公式引擎 → 原生的 Windows DLL：windows/kernel/build.sh → build/windows-kernel/geosketch-kernel.dll
# 内核直接翻译 geo.wasm；公式引擎是 QuickJS + MathJax（../../Resources/MathJax），先启动好再把内存存进去。
# 用的是编译网页版的那套 Swift 工具链里的 clang、lld。先运行 web/build.sh
set -euo pipefail
cd "$(dirname "$0")"
B="$(cd ../../build && pwd)"; T="${GEOSKETCH_WASM_TOOLCHAIN:-$B/wasm-toolchain}"; BIN="$T/swift/usr/bin"; O="$B/windows-kernel"
SDK=("$T"/swift-*_wasm.artifactbundle/*/wasm32-unknown-wasip1)
stamp() { cat "$WASM" *.* quickjs/* ../../Resources/MathJax/**/*.js ../../web/site/index.html | shasum }
mkdir -p "$O/c"
WASM="$B/web-dist/geo.wasm"
if [[ -f "$O/geosketch-kernel.dll" && -f "$O/stamp" && "$(stamp)" == "$(cat "$O/stamp")" ]]; then echo "内核没有变，不用重编"; exit 0; fi
find "$O/c" -type f -delete
python3 wasm2c.py "$WASM" geo "$O/c" 48
"$BIN/clang" --target=wasm32-unknown-wasip1 --sysroot="$SDK/WASI.sdk" -resource-dir "$SDK/swift.xctoolchain/usr/lib/swift_static/clang" -mexec-model=reactor \
  -Os -D_GNU_SOURCE -DNDEBUG -w js.c quickjs/quickjs-amalgam.c -o "$O/js.wasm" -Wl,-z,stack-size=4194304,--stack-first,--strip-all
node snapshot.mjs "$O/js.wasm" "$O/js.mem"
python3 wasm2c.py "$O/js.wasm" js "$O/c" 6 "$O/js.mem"
cp rt.h env.h rt.c "$O/c/"
cd "$O/c"
CC=("$BIN/clang" --target=x86_64-pc-windows-msvc -c -Os -msse4.2 -mpopcnt -ffreestanding -fwrapv -fno-strict-aliasing -fno-math-errno -ffp-contract=off -fno-stack-protector -w)
printf '%s\n' *.c | xargs -P "$(sysctl -n hw.ncpu)" -I{} "${CC[@]}" {} -o {}.obj
printf 'LIBRARY kernel32.dll\nEXPORTS\nVirtualAlloc\nVirtualFree\nAddVectoredExceptionHandler\n' > kernel32.def
"$BIN/lld-link" /lib /machine:x64 /def:kernel32.def /out:kernel32.lib
"$BIN/lld-link" /dll /noentry /machine:x64 /nodefaultlib /opt:ref,icf /dynamicbase /highentropyva /nxcompat /out:"$O/geosketch-kernel.dll" *.obj kernel32.lib
cd - >/dev/null
stamp > "$O/stamp"
ls -l "$O/geosketch-kernel.dll"
