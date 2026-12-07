#!/usr/bin/env python3
"""Build local Installer packages. Bind the client on the destination Mac."""
import json
import plistlib
import re
import shutil
import subprocess
import sys
from pathlib import Path

APP_PATH = '/Applications/米语遥控器.app'
POLICY_DIR = '/Library/Application Support/MiVoice/HCIService'
POLICY_PATH = POLICY_DIR + '/client.plist'
VERSION = (Path(__file__).resolve().parents[1] / 'VERSION').read_text().strip()

# Validate both before payload replacement and immediately before policy writing.
# Runtime installation requires no Python, developer tools, or source account.
INSTALL_GUARD = '''#!/bin/sh
set -eu
fail() { echo "MiVoice: $*" >&2; exit 1; }
[ "$(/usr/bin/id -u)" = 0 ] || fail 'Installer must run as root.'
[ "${3:-/}" = / ] || fail 'Install on the running system volume.'
console_uid="$(/usr/bin/stat -f %u /dev/console)"
case "$console_uid" in ''|*[!0-9]*) fail 'No valid console user.' ;; esac
[ "$console_uid" -ge 501 ] && [ "$console_uid" -le 2147483647 ] || fail 'Log into the destination user account first.'
console_user="$(/usr/bin/id -un "$console_uid")"
[ "$(/usr/bin/id -u "$console_user")" = "$console_uid" ] || fail 'Console user lookup failed.'
for path in '/Library' '/Library/Application Support' '/Library/Application Support/MiVoice' '/Library/Application Support/MiVoice/HCIService'; do
    [ ! -L "$path" ] || fail "Symlink is not allowed: $path"
    if [ -e "$path" ]; then
        [ -d "$path" ] || fail "Not a directory: $path"
        [ "$(/usr/bin/stat -f %u "$path")" = 0 ] || fail "Directory is not owned by root: $path"
        mode="$(/usr/bin/stat -f %Lp "$path")"
        case "$mode" in ''|*[!0-7]*) fail 'Invalid directory permissions.' ;; esac
        [ $((0$mode & 022)) -eq 0 ] || fail "Directory is writable by another user: $path"
    fi
done
[ ! -L '/Library/Application Support/MiVoice/HCIService/client.plist' ] || fail 'Policy must not be a symlink.'
'''


def install_script(code_hash):
    if not re.fullmatch(r'[a-f0-9]{40}', code_hash):
        raise ValueError('Invalid application code hash')
    return INSTALL_GUARD + '''
/usr/bin/codesign --verify --strict '/Applications/米语遥控器.app'
installed_hash="$(/usr/bin/codesign -dv --verbose=4 '/Applications/米语遥控器.app' 2>&1 | /usr/bin/sed -n 's/^CDHash=//p')"
[ "$installed_hash" = '@CODE_HASH@' ] || fail 'Installed application does not match this package.'
/bin/mkdir -p '/Library/Application Support/MiVoice/HCIService'
/usr/sbin/chown root:wheel '/Library/Application Support/MiVoice' '/Library/Application Support/MiVoice/HCIService'
/bin/chmod 755 '/Library/Application Support/MiVoice' '/Library/Application Support/MiVoice/HCIService'
policy_tmp="$(/usr/bin/mktemp '/Library/Application Support/MiVoice/HCIService/.client.XXXXXX')"
trap '/bin/rm -f "$policy_tmp"' EXIT HUP INT TERM
/bin/chmod 600 "$policy_tmp"
printf '%s\\n' '<?xml version="1.0" encoding="UTF-8"?>' '<plist version="1.0"><dict/></plist>' > "$policy_tmp"
/usr/libexec/PlistBuddy -c "Add :userID integer $console_uid" "$policy_tmp" >/dev/null
/usr/libexec/PlistBuddy -c 'Add :clientCodeHash string @CODE_HASH@' "$policy_tmp" >/dev/null
/usr/sbin/chown root:wheel "$policy_tmp"
/bin/mv -f "$policy_tmp" '/Library/Application Support/MiVoice/HCIService/client.plist'
trap - EXIT HUP INT TERM
/bin/launchctl bootout system/local.mivoice.hci.capture >/dev/null 2>&1 || true
/bin/rm -f /Library/LaunchDaemons/local.mivoice.hci.capture.plist /Library/PrivilegedHelperTools/local.mivoice.hci.service
echo "MiVoice: installed for console user $console_user ($console_uid). Enable the service in the app."
'''.replace('@CODE_HASH@', code_hash)


UNINSTALL_SCRIPT = '''#!/bin/sh
set -eu
[ "$(/usr/bin/id -u)" = 0 ] || exit 1
[ "${3:-/}" = / ] || exit 1
policy='/Library/Application Support/MiVoice/HCIService/client.plist'
# Registration belongs to the destination account, never the package builder.
# Prefer removing it from the app before running this cleanup package.
uid="$(/usr/libexec/PlistBuddy -c 'Print :userID' "$policy" 2>/dev/null || true)"
case "$uid" in
    ''|*[!0-9]*) ;;
    *) if [ "$uid" -ge 501 ] && [ "$uid" -le 2147483647 ]; then
        /bin/launchctl asuser "$uid" /usr/bin/sudo -u "#$uid" '/Applications/米语遥控器.app/Contents/MacOS/MiVoice' --service-unregister >/dev/null 2>&1 || true
       fi ;;
esac
/bin/launchctl bootout system/local.mivoice.hci.capture >/dev/null 2>&1 || true
/bin/rm -f /Library/LaunchDaemons/local.mivoice.hci.capture.plist /Library/PrivilegedHelperTools/local.mivoice.hci.service
/bin/rm -f "$policy" '/Library/Application Support/MiVoice/HCIService/install-check.json'
/bin/rmdir '/Library/Application Support/MiVoice/HCIService' 2>/dev/null || true
/usr/sbin/pkgutil --forget local.mivoice.hci.capture.install >/dev/null 2>&1 || true
'''


def write_executable(path, contents):
    path.write_text(contents)
    path.chmod(0o755)


def main():
    app, helper, destination = map(lambda p: Path(p).resolve(), sys.argv[1:])
    root = Path(__file__).resolve().parents[1]
    staging = root / 'work/helper-package'
    if staging.exists():
        shutil.rmtree(staging)
    payload = staging / 'payload'
    scripts = staging / 'scripts'
    scripts.mkdir(parents=True)
    signature = subprocess.run(['codesign', '-dv', '--verbose=4', str(app)], capture_output=True, text=True, check=True)
    code_hash = re.search(r'^CDHash=([a-f0-9]{40})$', signature.stderr, re.M).group(1)
    if (app / 'Contents/Helpers/local.mivoice.hci.service').read_bytes() != helper.read_bytes():
        raise ValueError('Embedded helper must match the signed helper')
    application_path = payload / 'Applications' / app.name
    application_path.parent.mkdir(parents=True)
    shutil.copytree(app, application_path, symlinks=True)
    write_executable(scripts / 'preinstall', INSTALL_GUARD)
    write_executable(scripts / 'postinstall', install_script(code_hash))
    destination.mkdir(parents=True, exist_ok=True)
    components = staging / 'components.plist'
    with components.open('wb') as stream:
        plistlib.dump([{'RootRelativeBundlePath': 'Applications/米语遥控器.app', 'BundleIsRelocatable': False,
                       'BundleHasStrictIdentifier': True, 'BundleIsVersionChecked': True, 'BundleOverwriteAction': 'upgrade'}], stream)
    subprocess.run(['pkgbuild', '--root', str(payload), '--component-plist', str(components), '--scripts', str(scripts), '--ownership', 'recommended',
                    '--identifier', 'local.mivoice.hci.capture.install', '--version', VERSION, '--install-location', '/',
                    str(destination / '米语-免重复授权安装.pkg')], check=True)
    uninstall_scripts = staging / 'uninstall-scripts'
    uninstall_scripts.mkdir()
    write_executable(uninstall_scripts / 'postinstall', UNINSTALL_SCRIPT)
    subprocess.run(['pkgbuild', '--nopayload', '--scripts', str(uninstall_scripts), '--identifier', 'local.mivoice.hci.capture.uninstall',
                    '--version', VERSION, str(destination / '米语-卸载后台采集服务.pkg')], check=True)
    architectures = subprocess.check_output(['lipo', '-archs', str(app / 'Contents/MacOS/MiVoice')], text=True).strip().split()
    inventory = {'version': VERSION, 'packaging_revision': 3, 'installed': False,
                 'client_user_binding': 'destination console user at install time', 'client_code_hash': code_hash,
                 'architectures': architectures, 'application': APP_PATH,
                 'helper': APP_PATH + '/Contents/Helpers/local.mivoice.hci.service',
                 'launch_daemon': APP_PATH + '/Contents/Library/LaunchDaemons/local.mivoice.hci.capture.plist',
                 'policy': POLICY_PATH, 'registration': 'SMAppService.daemon; GUI registration and system approval required',
                 'modifies_authorization_database': False, 'sets_skip_auth': False,
                 'signed_for_distribution': False,
                 'verification_pending': ['destination system approval', 'destination HCI stream', 'reboot', 'sleep/wake']}
    (destination / '安装范围与验证状态.json').write_text(json.dumps(inventory, ensure_ascii=False, indent=2) + '\n')
    print('Prepared packages; system installation has not been performed.')


if __name__ == '__main__':
    main()
