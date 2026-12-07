import importlib.util
import io
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location('privacy_audit', ROOT / 'script/privacy_audit.py')
audit = importlib.util.module_from_spec(spec)
spec.loader.exec_module(audit)


class PrivacyAuditTests(unittest.TestCase):
    def test_private_markers_report_rule_without_value(self):
        sample = b'/' + b'Users/' + b'example-account/project/source.swift'
        self.assertEqual(audit.markers(sample), ['user-home-path'])
        key = b'ghp_' + b'A' * 30
        self.assertIn('github-token', audit.markers(key))

    def test_nested_archive_scans_private_files(self):
        inner = io.BytesIO()
        with zipfile.ZipFile(inner, 'w') as archive:
            archive.writestr('diagnostics.json', '{}')
        outer = io.BytesIO()
        with zipfile.ZipFile(outer, 'w') as archive:
            archive.writestr('nested.zip', inner.getvalue())
        issues = set()
        audit.scan_blob('release.zip', outer.getvalue(), issues)
        self.assertTrue(any(rule == 'private-runtime-or-preference-file' for _, rule in issues))

    def test_clean_content_is_accepted(self):
        issues = set()
        audit.scan_blob('README.md', b'MiVoice open source setup guide.', issues)
        self.assertEqual(issues, set())


if __name__ == '__main__':
    unittest.main()
