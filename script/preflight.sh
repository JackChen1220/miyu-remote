#!/bin/sh
# Read-only checks. --build requires build tools; --strict also requires runtime dependencies.
set -eu
mode="${1:-info}"
case "$mode" in info|--build|--strict) ;; *) echo 'usage: preflight.sh [--build|--strict]' >&2; exit 2 ;; esac
[ "$(uname -s)" = Darwin ] || { echo '米语需要 macOS。' >&2; exit 1; }
failed=0
system_version="$(/usr/bin/sw_vers -productVersion)"
major="${system_version%%.*}"
echo "macOS: $system_version · CPU: $(uname -m)"
if [ "$major" -lt 14 ]; then echo '需要 macOS 14 或更新版本。' >&2; failed=1; fi
case "$(uname -m)" in arm64|x86_64) ;; *) echo '不支持的 CPU 架构。' >&2; failed=1 ;; esac
if /usr/bin/xcode-select -p >/dev/null 2>&1 && /usr/bin/xcrun --find swift >/dev/null 2>&1; then
    swift_version="$(/usr/bin/xcrun swift --version)"
    echo "$swift_version"
    swift_major="$(printf '%s\n' "$swift_version" | /usr/bin/sed -nE 's/.*Swift version ([0-9]+).*/\1/p' | /usr/bin/head -1)"
    if [ -z "$swift_major" ] || [ "$swift_major" -lt 6 ]; then echo '需要 Swift 6 或更新版本。' >&2; failed=1; fi
else
    echo '缺少构建工具。请运行 xcode-select --install，完成后再试。' >&2
    failed=1
fi
if command -v python3 >/dev/null 2>&1; then python3 --version
else echo '缺少 Python 3，请先安装 Command Line Tools。' >&2; failed=1
fi
if [ -d '/Library/Audio/Plug-Ins/HAL/BlackHole2ch.driver' ]; then
    echo 'BlackHole 2ch: 已安装'
else
    echo 'BlackHole 2ch: 未安装。官方入口 https://existential.audio/blackhole/ （已有 Homebrew 可运行 brew install blackhole-2ch）'
    if [ "$mode" = --strict ]; then failed=1; fi
fi
if [ -d '/Library/Input Methods/WeType.app' ] || [ -d "$HOME/Library/Input Methods/WeType.app" ]; then
    echo '微信输入法: 已安装'
else
    echo '微信输入法: 未安装。官方入口 https://z.weixin.qq.com/'
    if [ "$mode" = --strict ]; then failed=1; fi
fi
if [ -d '/Applications/米语遥控器.app' ]; then
    echo '米语: 已安装，升级前请在应用内移除后台服务并退出。'
else echo '米语: 未安装'
fi
if [ "$mode" != info ]; then exit "$failed"; fi
