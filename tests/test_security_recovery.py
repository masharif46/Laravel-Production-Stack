#!/usr/bin/env python3
"""Regression tests for the generated-file permission bug and narrow checkpoint."""
import importlib.util
import os
import pwd
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('security_recovery', ROOT / 'tools/validate-security-recovery.py')
recovery = importlib.util.module_from_spec(spec)
spec.loader.exec_module(recovery)
SOURCE = (ROOT / 'install.sh').read_text()


def templates():
    result = {}
    for name in recovery.FILES:
        pattern = r'(?m)^cat > "\$APP_DIR/' + re.escape(name) + r'" <<\'(?P<label>PHP|BLADE)\'\n(?P<body>[\s\S]*?)^(?P=label)$'
        result[name] = re.search(pattern, SOURCE)['body']
    return result


class SecurityRecoveryTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.app = Path(self.tmp.name).resolve() / 'app'
        self.app.mkdir()
        for name, text in templates().items():
            self.write(name, text, 0o640)
        for name, text in {
            'config/database.php': 'REDIS_CACHE_PORT REDIS_CACHE_PASSWORD REDIS_RATE_LIMIT_DB',
            'config/cache.php': "'limiter' => 'ratelimits'\n'ratelimits' => [",
            'bootstrap/app.php': 'VerifyTurnstile::class',
            'bootstrap/providers.php': 'LaravelSecurityServiceProvider::class',
        }.items():
            self.write(name, text, 0o640)
        self.write('.env', '\n'.join(['APP_ENV=production', 'APP_KEY=', 'APP_DEBUG=false', 'APP_URL=https://example.com', 'DB_CONNECTION=mysql', 'DB_HOST=127.0.0.1', 'DB_DATABASE=laravel', 'DB_USERNAME=laravel', 'REDIS_HOST=127.0.0.1', 'REDIS_PORT=6379', 'REDIS_CACHE_PORT=6380', 'SESSION_SECURE_COOKIE=true']) + '\n', 0o600)

    def write(self, name, text, mode):
        p = self.app / name
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text)
        p.chmod(mode)
        return p

    def validate(self):
        # On unprivileged CI only, emulate root ownership of fixture files.
        # The production script still checks actual uid 0 and never accepts an override.
        original = Path.lstat
        def fixture_lstat(path):
            v = original(path)
            if path.relative_to(self.app).as_posix() in recovery.FILES:
                fields = list(v)
                fields[4] = 0
                return os.stat_result(fields)
            return v
        with patch.object(Path, 'lstat', fixture_lstat):
            recovery.validate(self.app, 'example.com', os.getuid())

    def test_exact_checkpoint_templates(self):
        self.validate()

    def test_refuse_modified_generated_file(self):
        self.write(recovery.FILES[0], '<?php return [];\n', 0o640)
        with self.assertRaisesRegex(ValueError, 'differs'):
            self.validate()

    def test_refuse_world_writable_file(self):
        (self.app / recovery.FILES[0]).chmod(0o666)
        with self.assertRaisesRegex(ValueError, 'Unsafe generated'):
            self.validate()

    def test_refuse_already_generated_key(self):
        p = self.app / '.env'
        p.write_text(p.read_text().replace('APP_KEY=\n', 'APP_KEY=already-set\n'))
        with self.assertRaisesRegex(ValueError, 'APP_KEY'):
            self.validate()

    def test_refuse_wrong_domain(self):
        p = self.app / '.env'
        p.write_text(p.read_text().replace('https://example.com', 'https://example.net'))
        with self.assertRaisesRegex(ValueError, 'APP_URL'):
            self.validate()

    def test_refuse_repeated_patch(self):
        p = self.app / 'bootstrap/providers.php'
        p.write_text(p.read_text() + '\nLaravelSecurityServiceProvider::class')
        with self.assertRaisesRegex(ValueError, 'Unexpected prior patch'):
            self.validate()

    def test_permission_fix_before_lint_and_recovery_skips_fresh_stage(self):
        a = SOURCE.index('fi # initial provisioning; a validated recovery resumes immediately below')
        b = SOURCE.index('\nsecurity_files_permissions\n')
        c = SOURCE.index('    app php -l "$f"\n', b)
        self.assertLess(a, b)
        self.assertLess(b, c)
        self.assertIn('if (( RECOVERY == 1 )); then', SOURCE)
        self.assertIn('recovery_check\n', SOURCE)
        self.assertIn('recovery_begin\n', SOURCE)
        self.assertIn('if (( RECOVERY == 0 )); then\nstep \'Installing application repositories', SOURCE)

    @unittest.skipUnless(os.geteuid() == 0 and shutil.which('runuser') and shutil.which('php'), 'requires isolated root fixture and PHP CLI')
    def test_real_unprivileged_php_readability(self):
        # Temporary fixture only; no real application or service changes.
        account = pwd.getpwnam('daemon')
        import grp
        group = grp.getgrgid(account.pw_gid).gr_name
        if group != account.pw_name:
            self.skipTest('fixture account must have a same-name group')
        Path(self.tmp.name).chmod(0o755)
        for p in self.app.rglob('*'):
            if p.is_dir():
                p.chmod(0o755)
        f = self.app / recovery.FILES[0]
        before = subprocess.run(['runuser', '-u', 'daemon', '--', 'php', '-l', str(f)], capture_output=True)
        self.assertNotEqual(before.returncode, 0)
        result = subprocess.run(['bash', '-c', 'set -Eeuo pipefail; fail(){ echo "$*" >&2; exit 1; }; APP_DIR=$1; APP_USER=daemon; source "$2"; security_files_permissions', 'fixture', str(self.app), str(ROOT / 'tools/app-security-files.sh')], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        for name in recovery.FILES:
            p = self.app / name
            self.assertEqual(p.stat().st_gid, account.pw_gid)
            self.assertEqual(p.stat().st_uid, 0)
            self.assertEqual(p.stat().st_mode & 0o777, 0o640)
            self.assertEqual(subprocess.run(['runuser', '-u', 'daemon', '--', 'php', '-l', str(p)], capture_output=True).returncode, 0)


if __name__ == '__main__':
    unittest.main()
