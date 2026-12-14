#!/usr/bin/env python3
"""Regenerate or verify release checksums for the explicitly shipped source tree."""
import argparse
import hashlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ROOT_FILES = ('.gitignore', 'install.sh', 'uninstall.sh', 'backup.sh', 'restore.sh',
              'check-updates.sh', 'preflight.sh', 'README.md', 'TESTING.md', 'VERSION', 'CHANGELOG.md',
              'SECURITY.md', 'CONTRIBUTING.md', 'LICENSE')
SUFFIXES = {'.sh', '.py', '.md', '.yml', '.yaml', '.svg'}


def manifest():
    files = [ROOT / name for name in ROOT_FILES]
    for folder in ('.github', 'tools', 'tests', 'docs'):
        files += [p for p in (ROOT / folder).rglob('*') if p.is_file() and p.suffix in SUFFIXES]
    lines = []
    for path in sorted(files):
        if path.is_symlink() or not path.is_file() or not path.resolve().is_relative_to(ROOT):
            raise ValueError(f'Unsafe or missing release file: {path}')
        name = path.relative_to(ROOT).as_posix()
        if '\n' in name or '\\' in name:
            raise ValueError('Invalid release filename')
        digest = hashlib.sha256(path.read_bytes()).hexdigest()
        lines.append(f'{digest}  {name}\n')
    return ''.join(lines)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true', help='Verify without modifying files')
    args = parser.parse_args()
    target = ROOT / 'SHA256SUMS'
    try:
        if target.is_symlink():
            raise ValueError('Refusing symlink checksum manifest')
        expected = manifest()
        if args.check:
            if target.read_text() != expected:
                raise ValueError('Checksum manifest differs. Review changes, then regenerate with python3 tools/checksums.py.')
            print('Release checksum manifest verified.')
        else:
            target.write_text(expected)
            print('Release checksum manifest regenerated.')
    except (ValueError, OSError) as exc:
        parser.exit(1, f'{exc}\n')
