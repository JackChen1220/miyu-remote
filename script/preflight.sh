#!/bin/sh
# Read-only prerequisites check. It does not install, authorize, or start capture.
set -eu
[ "$(uname -s)" = Darwin ] || { echo 'MiVoice requires macOS.' >&2; exit 1; }
echo "macOS: $(/usr/bin/sw_vers -productVersion)"
echo "Architecture: $(uname -m)"
if /usr/bin/xcrun --find swift >/dev/null 2>&1; then
    /usr/bin/xcrun swift --version
else
    echo 'Build prerequisite missing: Xcode Command Line Tools with Swift 6.'
fi
if /usr/bin/xcrun --find python3 >/dev/null 2>&1; then
    /usr/bin/xcrun python3 --version
else
    echo 'Build prerequisite missing: python3 (included in Command Line Tools).'
fi
if [ -d '/Library/Audio/Plug-Ins/HAL/BlackHole2ch.driver' ]; then
    echo 'BlackHole 2ch: installed'
else
    echo 'BlackHole 2ch: not found in the standard location'
fi
if [ -d '/Library/Input Methods/WeType.app' ] || [ -d "$HOME/Library/Input Methods/WeType.app" ]; then
    echo 'WeType: installed'
else
    echo 'WeType: not found in the standard location'
fi
if [ -d '/Applications/米语遥控器.app' ]; then
    echo 'MiVoice: installed'
    /usr/bin/lipo -archs '/Applications/米语遥控器.app/Contents/MacOS/MiVoice'
else
    echo 'MiVoice: not installed'
fi
