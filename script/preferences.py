#!/usr/bin/env python3
"""Transfer shortcuts and voice preferences only; never transfer device state."""
import argparse
import json
import plistlib
import re
import subprocess
from pathlib import Path

DOMAIN = 'local.mivoice.control'
BUTTONS = {'confirm', 'back', 'up', 'down', 'left', 'right', 'menu', 'home', 'power'}


def clean(settings):
    result = {}
    for name in ['manageInput', 'rightCommand']:
        if name in settings:
            if type(settings[name]) is not bool:
                raise ValueError(name + ' must be a boolean')
            result[name] = settings[name]
    if 'shortcuts' in settings:
        shortcuts = settings['shortcuts']
        if not isinstance(shortcuts, dict) or not set(shortcuts).issubset(BUTTONS):
            raise ValueError('Invalid shortcut keys')
        if any(not isinstance(value, str) or not re.fullmatch(r'[a-z0-9+]{1,80}', value) for value in shortcuts.values()):
            raise ValueError('Invalid shortcut value')
        result['shortcuts'] = shortcuts
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('operation', choices=['export', 'import'])
    parser.add_argument('file', type=Path)
    args = parser.parse_args()
    if args.operation == 'export':
        result = subprocess.run(['/usr/bin/defaults', 'export', DOMAIN, '-'], capture_output=True, check=True)
        settings = clean(plistlib.loads(result.stdout))
        args.file.write_text(json.dumps(settings, ensure_ascii=False, indent=2) + '\n')
        print('Exported voice preferences and shortcuts only.')
    else:
        if subprocess.run(['/usr/bin/pgrep', '-x', 'MiVoice'], capture_output=True).returncode == 0:
            parser.error('Quit MiVoice from its menu before importing preferences.')
        settings = clean(json.loads(args.file.read_text()))
        for key in ['manageInput', 'rightCommand']:
            if key in settings:
                subprocess.run(['/usr/bin/defaults', 'write', DOMAIN, key, '-bool', str(settings[key]).lower()], check=True)
        if 'shortcuts' in settings:
            entries = [item for pair in sorted(settings['shortcuts'].items()) for item in pair]
            subprocess.run(['/usr/bin/defaults', 'write', DOMAIN, 'shortcuts', '-dict', *entries], check=True)
            subprocess.run(['/usr/bin/defaults', 'write', DOMAIN, 'backDeleteGestureV1', '-bool', 'true'], check=True)
        print('Imported preferences. Open MiVoice to use them.')


if __name__ == '__main__':
    main()
