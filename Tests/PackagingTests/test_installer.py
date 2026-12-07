"""Exercise destination-user binding without modifying the host system."""
import importlib.util
import os
import plistlib
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location('package_capture_service', ROOT / 'script/package_capture_service.py')
package = importlib.util.module_from_spec(spec)
spec.loader.exec_module(package)
HASH = 'a' * 40


class InstallerTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.library = self.root / 'Library'
        self.support = self.library / 'Application Support'
        self.support.mkdir(parents=True)
        self.policy_dir = self.support / 'MiVoice/HCIService'
        self.policy = self.policy_dir / 'client.plist'
        self.bin = self.root / 'bin'
        self.bin.mkdir()
        mock = self.bin / 'mock'
        mock.write_text('#!' + sys.executable + '\n' + '''import os, stat, sys
from pathlib import Path
name = Path(sys.argv[0]).name
args = sys.argv[1:]
uid = os.environ.get('TEST_CONSOLE_UID', '702')
if name == 'id':
    print('testuser' if args[0] == '-un' else uid if len(args) > 1 else '0')
elif name == 'stat':
    if args[-1] == '/dev/console': print(uid)
    elif args[1] == '%u': print('0')
    else: print(format(stat.S_IMODE(os.stat(args[-1]).st_mode), 'o'))
elif name == 'codesign' and args[0] != '--verify':
    print('CDHash=' + os.environ.get('TEST_INSTALLED_HASH', 'a' * 40), file=sys.stderr)
''')
        mock.chmod(0o755)
        for name in ['id', 'stat', 'codesign', 'chown', 'launchctl', 'pkgutil']:
            (self.bin / name).symlink_to(mock)

    def tearDown(self):
        self.temp.cleanup()

    def run_script(self, script, uid=702, code_hash=HASH, target='/'):
        # Remap fixed production paths only in this test sandbox. Real PlistBuddy,
        # mkdir, mktemp, chmod and mv exercise the policy serialization and mode.
        script = script.replace('/Library', str(self.library))
        script = script.replace('/Applications/', str(self.root / 'Applications') + '/')
        for command in ['id', 'stat', 'codesign']:
            script = script.replace('/usr/bin/' + command, str(self.bin / command))
        script = script.replace('/usr/sbin/chown', str(self.bin / 'chown'))
        script = script.replace('/usr/sbin/pkgutil', str(self.bin / 'pkgutil'))
        script = script.replace('/bin/launchctl', str(self.bin / 'launchctl'))
        path = self.root / 'install.sh'
        path.write_text(script)
        env = dict(os.environ, TEST_CONSOLE_UID=str(uid), TEST_INSTALLED_HASH=code_hash)
        return subprocess.run(['/bin/sh', str(path), 'package', '/', target], env=env, capture_output=True, text=True)

    def test_binds_each_destination_user_and_keeps_hash(self):
        for uid in [501, 702]:
            result = self.run_script(package.install_script(HASH), uid=uid)
            self.assertEqual(result.returncode, 0, result.stderr)
            with self.policy.open('rb') as stream:
                self.assertEqual(plistlib.load(stream), {'userID': uid, 'clientCodeHash': HASH})
            self.assertEqual(stat.S_IMODE(self.policy.stat().st_mode), 0o600)
            self.assertEqual(list(self.policy_dir.glob('.client.*')), [])

    def test_no_logged_in_user_rejected_before_payload(self):
        result = self.run_script(package.INSTALL_GUARD, uid=0)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(self.policy.exists())

    def test_other_volume_rejected(self):
        result = self.run_script(package.INSTALL_GUARD, target='/Volumes/Other')
        self.assertNotEqual(result.returncode, 0)

    def test_hash_mismatch_does_not_write_policy(self):
        result = self.run_script(package.install_script(HASH), code_hash='b' * 40)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(self.policy.exists())

    def test_symlink_directory_rejected(self):
        elsewhere = self.root / 'elsewhere'
        elsewhere.mkdir()
        (self.support / 'MiVoice').symlink_to(elsewhere)
        result = self.run_script(package.install_script(HASH))
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(list(elsewhere.iterdir()), [])

    def test_writable_directory_rejected(self):
        self.policy_dir.mkdir(parents=True)
        self.policy_dir.chmod(0o777)
        result = self.run_script(package.install_script(HASH))
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(self.policy.exists())

    def test_uninstall_reads_destination_policy(self):
        self.policy_dir.mkdir(parents=True)
        with self.policy.open('wb') as stream:
            plistlib.dump({'userID': 702, 'clientCodeHash': HASH}, stream)
        result = self.run_script(package.UNINSTALL_SCRIPT)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(self.policy.exists())

    def test_invalid_hash_rejected(self):
        with self.assertRaises(ValueError):
            package.install_script("'; exit 0; #")


if __name__ == '__main__':
    unittest.main()
