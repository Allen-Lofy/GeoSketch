#!/bin/zsh
# 打包 Windows 桌面版（在 Mac 上也能编译）：windows/build.sh → build/GeoSketch-Windows.zip、build/GeoSketch-Setup.exe
# GEOSKETCH_VERSION=0.5.0 windows/build.sh 打出带版本号的包。先运行过 web/build.sh（界面和内核都来自网页版）。需要 .NET SDK 8，默认在 build/dotnet 里找
set -euo pipefail
cd "$(dirname "$0")"
B="$(cd ../build && pwd)"
export DOTNET_ROOT="${DOTNET_ROOT:-$B/dotnet}" DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1 DOTNET_CLI_HOME="$B/dotnet-home" NUGET_PACKAGES="$B/nuget"
python3 icon.py
# 版本号：发布时给 GEOSKETCH_VERSION；平常取最新的 git 标签，标成开发版（设置窗口左下角显示）
TAG="$(git describe --tags --abbrev=0 2>/dev/null || echo v0.0.0)"
V="${GEOSKETCH_VERSION:-${TAG#v}}"
INFO="$V"; [[ -n "${GEOSKETCH_VERSION:-}" ]] || INFO="$V-dev+$(git rev-parse --short HEAD 2>/dev/null || echo local).$(date +%m%d)"
"$DOTNET_ROOT/dotnet" build GeoSketch.csproj -c Release -o "$B/windows-bin" -p:BaseIntermediateOutputPath="$B/windows-obj/" \
  -p:Version="$V" -p:InformationalVersion="$INFO" -p:IncludeSourceRevisionInInformationalVersion=false "$@"
# MCP 服务：不用浏览器，内核是翻译成机器码的 geo.wasm
zsh kernel/build.sh
"$DOTNET_ROOT/dotnet" build mcp/geosketch-mcp.csproj -c Release -o "$B/windows-mcp" -p:BaseIntermediateOutputPath="$B/windows-mcp-obj/" \
  -p:Version="$V" -p:InformationalVersion="$INFO" -p:IncludeSourceRevisionInInformationalVersion=false "$@"
python3 package.py "$B" "${GEOSKETCH_VERSION:-}"
# 安装程序：把上面的压缩包装进一个 exe。文件名用英文：GitHub 会把发布文件名里的中文去掉
ZIP="$B/GeoSketch-Windows${GEOSKETCH_VERSION:+-$GEOSKETCH_VERSION}.zip"
"$DOTNET_ROOT/dotnet" build setup/Setup.csproj -c Release -o "$B/windows-setup" -p:BaseIntermediateOutputPath="$B/windows-setup-obj/" \
  -p:Version="$V" -p:InformationalVersion="$INFO" -p:IncludeSourceRevisionInInformationalVersion=false -p:Payload="$ZIP" "$@"
cp "$B/windows-setup/GeoSketch-Setup.exe" "$B/GeoSketch-Setup${GEOSKETCH_VERSION:+-$GEOSKETCH_VERSION}.exe"
ls -l "$B/GeoSketch-Setup${GEOSKETCH_VERSION:+-$GEOSKETCH_VERSION}.exe"
