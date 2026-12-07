#!/usr/bin/env python3
"""Archive committed source and local installers; never include private work files."""
import hashlib
import json
import shutil
import subprocess
import zipfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
subprocess.run(['git', 'diff', '--exit-code', 'HEAD', '--'], cwd=root, check=True, stdout=subprocess.DEVNULL)
commit = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=root, text=True).strip()
outputs = root / 'outputs'
outputs.mkdir(exist_ok=True)
source = outputs / '米语遥控器-完整源码.zip'
subprocess.run(['git', 'archive', '--format=zip', '--prefix=miyu-remote/', '--output=' + str(source), 'HEAD'], cwd=root, check=True)
packages = outputs / '免重复授权安装包'
metadata = json.loads((packages / '安装范围与验证状态.json').read_text())
if metadata.get('packaging_revision', 0) < 2:
    raise SystemExit('Rebuild the portable installer with packaging revision 2 first.')
staging = root / 'work/migration-bundle'
if staging.exists():
    shutil.rmtree(staging)
bundle = staging / '米语Mac迁移包'
bundle.mkdir(parents=True)
shutil.copy2(source, bundle / source.name)
shutil.copy2(root / 'docs/MINI_CODEX_PROMPT.md', bundle / '给Macmini上Codex的安装任务.md')
shutil.copy2(root / 'docs/MIGRATION.md', bundle / '安装与迁移.md')
shutil.copy2(root / 'docs/VALIDATION.md', bundle / '验证范围.md')
shutil.copytree(root / 'config', bundle / 'config')
architecture = metadata['architectures']
installer_dir = bundle / ('Apple-Silicon安装包' if architecture == ['arm64'] else '本机构建安装包')
installer_dir.mkdir()
for name in ['米语-免重复授权安装.pkg', '米语-卸载后台采集服务.pkg', '安装范围与验证状态.json']:
    shutil.copy2(packages / name, installer_dir / name)
preferences = outputs / '米语偏好设置.json'
if preferences.exists():
    shutil.copy2(preferences, bundle / preferences.name)
(bundle / '版本.json').write_text(json.dumps({'version': metadata['version'], 'packaging_revision': 2,
    'source_commit': commit, 'repository': 'https://github.com/JackChen1220/miyu-remote',
    'installer_architectures': architecture, 'destination_install_verified': False}, ensure_ascii=False, indent=2) + '\n')
entries = []
for path in sorted(bundle.rglob('*')):
    if path.is_file():
        entries.append(hashlib.sha256(path.read_bytes()).hexdigest() + '  ' + path.relative_to(bundle).as_posix())
(bundle / 'SHA256SUMS.txt').write_text('\n'.join(entries) + '\n')
archive = outputs / '米语-Mac迁移包.zip'
with zipfile.ZipFile(archive, 'w', compression=zipfile.ZIP_DEFLATED) as stream:
    for path in sorted(bundle.rglob('*')):
        if path.is_file():
            stream.write(path, path.relative_to(staging))
shutil.copy2(root / 'docs/MINI_CODEX_PROMPT.md', outputs / '给Macmini上Codex的安装任务.md')
shutil.copy2(root / 'docs/MIGRATION.md', outputs / 'Mac-mini迁移指南.md')
shutil.copy2(root / 'README.md', outputs / '米语遥控器-使用说明.md')
print('Created ' + str(archive))
print('Source commit: ' + commit)
print('SHA256: ' + hashlib.sha256(archive.read_bytes()).hexdigest())
