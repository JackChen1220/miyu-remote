"""Run install.sh in a sandbox with mocked macOS commands, never system installation."""
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


class SourceInstallTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        (self.root / 'script').mkdir()
        (self.root / 'config').mkdir()
        (self.root / 'config/MiVoice-HCI.mobileconfig').write_text('test fixture')
        preflight = self.root / 'script/preflight.sh'
        preflight.write_text('#!/bin/sh\necho preflight >> "$TEST_EVENTS"\nexit "${TEST_PREFLIGHT_EXIT:-0}"\n')
        preflight.chmod(0o755)
        build = self.root / 'script/build_and_run.sh'
        build.write_text('''#!/bin/sh
set -eu
echo build >> "$TEST_EVENTS"
mkdir -p 'work/helper-release/米语遥控器.app' 'outputs/免重复授权安装包'
touch 'outputs/免重复授权安装包/米语-免重复授权安装.pkg'
''')
        build.chmod(0o755)
        mock = self.root / 'mock'
        mock.write_text('#!' + sys.executable + '\n' + '''import os, sys
from pathlib import Path
name = Path(sys.argv[0]).name
args = sys.argv[1:]
if name == 'id': print(os.environ.get('TEST_UID', '702'))
elif name == 'pgrep': sys.exit(int(os.environ.get('TEST_RUNNING', '1')))
elif name == 'codesign':
    if args[0] == '-dv': print('CDHash=' + ('b' if os.environ.get('TEST_HASH_MISMATCH') and '/Applications/' in args[-1] else 'a') * 40, file=sys.stderr)
elif name == 'open':
    with open(os.environ['TEST_EVENTS'], 'a') as f: f.write('open:' + args[-1] + '\\n')
    if args[0] == '-W' and os.environ.get('TEST_INSTALL_SUCCESS') == '1':
        (Path(os.environ['TEST_ROOT']) / 'Applications/米语遥控器.app').mkdir(parents=True, exist_ok=True)
''')
        mock.chmod(0o755)
        for name in ['id', 'pgrep', 'codesign', 'open']:
            (self.root / name).symlink_to(mock)
        source = (ROOT / 'install.sh').read_text()
        source = source.replace('$(id -u)', '$(' + str(self.root / 'id') + ' -u)')
        for name in ['pgrep', 'codesign', 'open']:
            source = source.replace('/usr/bin/' + name, str(self.root / name))
        source = source.replace('/Applications/米语遥控器.app', str(self.root / 'Applications/米语遥控器.app'))
        (self.root / 'install.sh').write_text(source)
        self.events = self.root / 'events'

    def tearDown(self):
        self.temp.cleanup()

    def run_install(self, *args, **values):
        env = dict(os.environ, TEST_ROOT=str(self.root), TEST_EVENTS=str(self.events), **values)
        result = subprocess.run(['/bin/bash', str(self.root / 'install.sh'), *args], env=env, capture_output=True, text=True)
        events = self.events.read_text() if self.events.exists() else ''
        return result, events

    def test_build_only_never_opens_or_installs(self):
        result, events = self.run_install('--build-only')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('build', events)
        self.assertNotIn('open:', events)

    def test_running_app_blocks_upgrade_before_build(self):
        result, events = self.run_install(TEST_RUNNING='0')
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn('build', events)

    def test_root_rejected(self):
        result, events = self.run_install('--build-only', TEST_UID='0')
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(events, '')

    def test_missing_dependency_blocks_before_build(self):
        result, events = self.run_install(TEST_PREFLIGHT_EXIT='1')
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn('build', events)

    def test_cancelled_install_never_opens_profile_or_app(self):
        result, events = self.run_install()
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn('MiVoice-HCI.mobileconfig', events)
        self.assertEqual(events.count('open:'), 1)

    def test_mismatched_install_never_opens_profile(self):
        result, events = self.run_install(TEST_INSTALL_SUCCESS='1', TEST_HASH_MISMATCH='1')
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn('MiVoice-HCI.mobileconfig', events)

    def test_matching_install_opens_profile_and_installed_app(self):
        result, events = self.run_install(TEST_INSTALL_SUCCESS='1')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('MiVoice-HCI.mobileconfig', events)
        self.assertEqual(events.count('open:'), 3)


if __name__ == '__main__':
    unittest.main()
