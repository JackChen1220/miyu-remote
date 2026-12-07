#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-run}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_BUNDLE="$ROOT_DIR/outputs/米语遥控器.app"
if [[ "$MODE" == "package" ]]; then APP_BUNDLE="$ROOT_DIR/work/helper-release/米语遥控器.app"; fi
cd "$ROOT_DIR"
APP_VERSION="$(cat VERSION)"
[[ "$APP_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo 'Invalid VERSION' >&2; exit 1; }
# Remove debug information before signing, then audit the actual release package.
# Do not remap SDK module paths: dsymutil may try to open those remapped paths.
BUILD_FLAGS=(-Xswiftc -gnone)
# A delivered output shortcut may point to the root-owned installed application.
# Never compile/copy into that target; updates go through the reviewed installer.
if [[ -L "$APP_BUNDLE" && "$MODE" != "package" ]]; then
  case "$MODE" in
    run|--verify|verify) /usr/bin/open "$APP_BUNDLE"; exit 0 ;;
    build|--build) swift build -c release; exit 0 ;;
    --debug|debug) lldb -- "$APP_BUNDLE/Contents/MacOS/MiVoice"; exit 0 ;;
    --logs|logs|--telemetry|telemetry)
      /usr/bin/log stream --info --style compact --predicate 'process == "MiVoice"'; exit 0 ;;
    *) echo 'Use package to build an installed-version update.' >&2; exit 2 ;;
  esac
fi
if [[ "$MODE" != "package" ]] && pgrep -x MiVoice >/dev/null; then
  pkill -TERM -x MiVoice || true
  for _ in {1..30}; do
    if ! pgrep -x MiVoice >/dev/null; then break; fi
    sleep 0.1
  done
  if pgrep -x MiVoice >/dev/null; then
    echo 'MiVoice has not exited; close it before rebuilding.' >&2
    exit 1
  fi
fi
swift build -c release "${BUILD_FLAGS[@]}"
BUILD_DIR="$(swift build -c release "${BUILD_FLAGS[@]}" --show-bin-path)"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$BUILD_DIR/MiVoice" "$APP_BUNDLE/Contents/MacOS/MiVoice"
/usr/bin/strip -S "$APP_BUNDLE/Contents/MacOS/MiVoice"
cp THIRD_PARTY_NOTICES.md "$APP_BUNDLE/Contents/Resources/THIRD_PARTY_NOTICES.md"
cp Resources/MiVoiceIcon.png Resources/MiVoiceBrand.png Resources/MiVoice.icns "$APP_BUNDLE/Contents/Resources/"
SERVICE_BINARY="$ROOT_DIR/work/helper-release/local.mivoice.hci.service"
mkdir -p "$(dirname "$SERVICE_BINARY")"
cp "$BUILD_DIR/MiVoiceHCIService" "$SERVICE_BINARY"
/usr/bin/strip -S "$SERVICE_BINARY"
codesign --force --sign - --identifier local.mivoice.hci.service "$SERVICE_BINARY"
python3 - "$SERVICE_BINARY" "$APP_BUNDLE/Contents/Resources/HCIHelperIdentity.plist" <<'PY'
import subprocess,sys,re,plistlib
result=subprocess.run(['codesign','-dv','--verbose=4',sys.argv[1]],capture_output=True,text=True,check=True)
code_hash=re.search(r'^CDHash=([a-f0-9]{40})$',result.stderr,re.M).group(1)
with open(sys.argv[2],'wb') as f: plistlib.dump({'codeHash':code_hash},f)
PY
cat > "$APP_BUNDLE/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>米语遥控器</string>
<key>CFBundleDisplayName</key><string>米语遥控器</string>
<key>CFBundleExecutable</key><string>MiVoice</string>
<key>CFBundleIdentifier</key><string>local.mivoice.control</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>VERSION_PLACEHOLDER</string>
<key>CFBundleVersion</key><string>6</string>
<key>CFBundleIconFile</key><string>MiVoice</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSHighResolutionCapable</key><true/>
<key>LSUIElement</key><true/>
<key>NSInputMonitoringUsageDescription</key><string>读取已连接的小米遥控器按键，控制语音和快捷键。</string>
</dict></plist>
PLIST
python3 - "$APP_BUNDLE/Contents/Info.plist" "$APP_VERSION" <<'PYVERSION'
import pathlib,sys
p=pathlib.Path(sys.argv[1])
p.write_text(p.read_text().replace('VERSION_PLACEHOLDER',sys.argv[2]))
PYVERSION
codesign --force --sign - --identifier local.mivoice.control --requirements '=designated => identifier "local.mivoice.control"' "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/Library/LaunchDaemons" "$APP_BUNDLE/Contents/Helpers"
cp "$SERVICE_BINARY" "$APP_BUNDLE/Contents/Helpers/local.mivoice.hci.service"
python3 - "$APP_BUNDLE/Contents/Library/LaunchDaemons/local.mivoice.hci.capture.plist" <<'PYPLIST'
import plistlib,sys
with open(sys.argv[1],'wb') as f:
    plistlib.dump({'Label':'local.mivoice.hci.capture','BundleProgram':'Contents/Helpers/local.mivoice.hci.service','MachServices':{'local.mivoice.hci.capture':True},'ProcessType':'Background'},f)
PYPLIST
codesign --force --sign - --identifier local.mivoice.control --requirements '=designated => identifier "local.mivoice.control"' "$APP_BUNDLE"
codesign --verify --strict "$APP_BUNDLE"
case "$MODE" in
  package)
    python3 script/package_capture_service.py "$APP_BUNDLE" "$SERVICE_BINARY" "$ROOT_DIR/outputs/免重复授权安装包"
    python3 script/privacy_audit.py --artifact "$ROOT_DIR/outputs/免重复授权安装包/米语-免重复授权安装.pkg" --artifact "$ROOT_DIR/outputs/免重复授权安装包/米语-卸载后台采集服务.pkg"
    ;;
  build|--build) ;;
  run) /usr/bin/open -n "$APP_BUNDLE" ;;
  --verify|verify)
    /usr/bin/open -n "$APP_BUNDLE"
    sleep 1
    pgrep -x MiVoice >/dev/null
    ;;
  --debug|debug) lldb -- "$APP_BUNDLE/Contents/MacOS/MiVoice" ;;
  --logs|logs|--telemetry|telemetry)
    /usr/bin/open -n "$APP_BUNDLE"
    /usr/bin/log stream --info --style compact --predicate 'process == "MiVoice"'
    ;;
  *) echo "usage: $0 [run|build|package|--verify|--debug|--logs|--telemetry]" >&2; exit 2 ;;
esac
