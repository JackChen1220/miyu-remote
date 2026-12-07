#!/usr/bin/env bash
# Build locally, then use the standard macOS Installer. Never run as root.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE="${1:-install}"
case "$MODE" in
  --help|-h)
    cat <<'HELP'
米语安装
  ./install.sh               检查依赖、本机构建、打开 macOS 安装向导
  ./install.sh --check       仅检查构建及运行依赖
  ./install.sh --build-only  只构建安装包，不打开窗口或改动系统
需要 macOS 14+、Swift 6、Python 3。正常使用还需微信输入法、BlackHole 2ch。
安装和首次权限批准由 macOS 提示，详见 docs/INSTALL.md。
HELP
    exit 0 ;;
  --check) exec "$ROOT_DIR/script/preflight.sh" --strict ;;
  --build-only|install) ;;
  *) echo '未知选项；运行 ./install.sh --help 查看用法。' >&2; exit 2 ;;
esac
[ "$(id -u)" != 0 ] || { echo '请用自己的普通登录账号运行，不要 sudo ./install.sh。' >&2; exit 1; }
cd "$ROOT_DIR"
if [[ "$MODE" == --build-only ]]; then
  ./script/preflight.sh --build
else
  ./script/preflight.sh --strict
  if /usr/bin/pgrep -x MiVoice >/dev/null; then
    echo '请先在米语“权限与设置”移除旧后台服务，再从菜单退出，之后重试安装。' >&2
    exit 1
  fi
fi
./script/build_and_run.sh package
if [[ "$MODE" == --build-only ]]; then
  echo '安装包已生成：outputs/免重复授权安装包/米语-免重复授权安装.pkg'
  exit 0
fi
echo '请在 macOS 安装向导完成安装，并关闭安装向导；随后会核验磁盘中的应用。'
/usr/bin/open -W "$ROOT_DIR/outputs/免重复授权安装包/米语-免重复授权安装.pkg"
APP='/Applications/米语遥控器.app'
EXPECTED="$ROOT_DIR/work/helper-release/米语遥控器.app"
read_hash() { /usr/bin/codesign -dv --verbose=4 "$1" 2>&1 | /usr/bin/sed -n 's/^CDHash=//p'; }
if [[ ! -d "$APP" ]] || ! /usr/bin/codesign --verify --strict "$APP" || [[ "$(read_hash "$APP")" != "$(read_hash "$EXPECTED")" ]]; then
  echo '未检测到本次匹配的安装结果，请查看安装向导；尚未完成安装。' >&2
  exit 1
fi
echo '应用已安装；还需审核安装 HCI 描述文件，并在米语内授予输入监控、辅助功能、启用后台服务。'
/usr/bin/open "$ROOT_DIR/config/MiVoice-HCI.mobileconfig"
/usr/bin/open "$APP"
echo '详细步骤：docs/INSTALL.md；此时尚未代表遥控器语音测试成功。'
