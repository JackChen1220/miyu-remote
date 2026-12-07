#!/usr/bin/env python3
"""Check repository history and release artifacts for common private-data markers.

This is a publication check, not a complete security or secret-scanning audit.
Matched values are never printed. It does not read live user preferences or logs.
"""
import argparse
import io
import re
import subprocess
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RULES = {
    'user-home-path': re.compile(rb'/(?:Users|home)/[^/\x00\s]{1,80}/'),
    'private-key': re.compile(rb'-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----'),
    'github-token': re.compile(rb'(?:gh[pousr]_[A-Za-z0-9_]{20,}|github_pat_[A-Za-z0-9_]{25,})'),
    'aws-access-key': re.compile(rb'AKIA[A-Z0-9]{16}'),
    'private-ip': re.compile(rb'(?<![0-9.])(?:192\.168\.[0-9]{1,3}\.[0-9]{1,3}|10\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3})(?![0-9.])'),
    'device-mac-address': re.compile(rb'(?i)(?<![a-f0-9])(?:[a-f0-9]{2}:){5}[a-f0-9]{2}(?![a-f0-9])'),
}
PRIVATE_NAMES = {'diagnostics.json', 'interface-state.json', 'client.plist', '米语偏好设置.json'}


def markers(data):
    return [name for name, pattern in RULES.items() if pattern.search(data)]


def scan_blob(label, data, issues, depth=0):
    if depth > 5 or len(data) > 150_000_000:
        issues.add((label, 'archive-limit'))
        return
    if Path(label.rsplit('!', 1)[-1]).name in PRIVATE_NAMES:
        issues.add((label, 'private-runtime-or-preference-file'))
    for rule in markers(data):
        issues.add((label, rule))
    if zipfile.is_zipfile(io.BytesIO(data)):
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            if sum(item.file_size for item in archive.infolist()) > 300_000_000:
                issues.add((label, 'archive-limit'))
                return
            for item in archive.infolist():
                if not item.is_dir():
                    scan_blob(label + '!' + item.filename, archive.read(item), issues, depth + 1)
    elif data.startswith(b'xar!') and label.endswith('.pkg'):
        # Expand only, never install or execute package scripts.
        with tempfile.TemporaryDirectory(prefix='miyu-audit-') as temp:
            source = Path(temp) / 'input.pkg'
            source.write_bytes(data)
            expanded = Path(temp) / 'expanded'
            subprocess.run(['/usr/sbin/pkgutil', '--expand-full', str(source), str(expanded)], check=True, capture_output=True)
            for path in expanded.rglob('*'):
                if path.is_symlink():
                    continue
                if path.is_file():
                    scan_blob(label + '!' + path.relative_to(expanded).as_posix(), path.read_bytes(), issues, depth + 1)


def repository_issues(history=False):
    issues = set()
    files = subprocess.check_output(['git', 'ls-files', '-z'], cwd=ROOT).decode().split('\0')
    for name in filter(None, files):
        scan_blob(name, (ROOT / name).read_bytes(), issues)
    if history:
        objects = subprocess.check_output(['git', 'rev-list', '--objects', '--all'], cwd=ROOT, text=True).splitlines()
        for line in objects:
            sha, _, name = line.partition(' ')
            if subprocess.check_output(['git', 'cat-file', '-t', sha], cwd=ROOT, text=True).strip() == 'blob':
                data = subprocess.check_output(['git', 'cat-file', 'blob', sha], cwd=ROOT)
                scan_blob('history:' + name, data, issues)
    return issues


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--history', action='store_true')
    parser.add_argument('--artifact', action='append', type=Path, default=[])
    args = parser.parse_args()
    issues = repository_issues(args.history)
    for path in args.artifact:
        scan_blob(path.name, path.read_bytes(), issues)
    if issues:
        for label, rule in sorted(issues):
            print(rule + ': ' + label)
        raise SystemExit(1)
    print('Publication marker checks passed. No guarantee of complete secret detection or application security.')


if __name__ == '__main__':
    main()
