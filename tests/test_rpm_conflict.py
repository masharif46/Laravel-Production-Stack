#!/usr/bin/env python3
"""Non-destructive regression checks for the EL10 package-family conflict.

The recovery script is executed only as a rewritten fixture: all host paths
are redirected to a temporary directory and system inspection is mocked.
No DNF/RPM transactions, host filesystem edits, or live services are used.
"""
import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class RpmConflictTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.state = self.root / 'var/lib/laravel-installer'
        self.state.mkdir(parents=True, mode=0o700)
        for name, value in [('version', '1'), ('release', '1.2.0'), ('domain', 'example.com')]:
            path = self.state / name
            path.write_text(value + '\n')
            path.chmod(0o600)
        self.log = self.root / 'var/log/laravel-install.log'
        self.log.parent.mkdir(parents=True)
        self.log.write_text('Error: Transaction test error:\n'
                            '  file /usr/bin/mysql conflicts between attempted installs of mysql8.4-example and mysql-community-client-example\n'
                            f'Installation stopped (exit 1, line 375). Inspect {self.log}; do not blindly rerun.\n')
        self.log.chmod(0o600)
        src = (ROOT / 'tools/retry-rpm-conflict.sh').read_text()
        # Rewrite host-path tokens (including the expected log's filename) and
        # mock root UID for CI. The production file retains its root check.
        src = re.sub(r'(?<![\w.])/(?:var/lib|var/log|var/www|root|etc|usr/local|backup|run)(?=/|\b)',
                     lambda m: str(self.root) + m.group(), src)
        src = src.replace("[[ $EUID == 0 ]] || fail 'Run as root.'", ': # fixture only')
        # Mock only read-only host inspection; real stat, copy and mv operate
        # exclusively on the temporary fixture tree. Simulate root ownership.
        prefix = '''
stat(){
    if [[ $2 == '%u' ]]; then printf '0\\n';
    elif [[ $2 == '%u:%a' ]]; then printf '0:%s\\n' "$(command stat -c '%a' "$3")";
    else command stat "$@"; fi
}
rpm(){ printf '%s\\n' "${FIXTURE_PACKAGES:-mysql84-community-release}"; }
getent(){ return 2; }
ss(){ printf '%s' "${FIXTURE_LISTENERS:-}"; }
'''
        self.script = self.root / 'retry-fixture.sh'
        self.script.write_text(prefix + src)

    def run_fixture(self, flag, **env):
        return subprocess.run(['bash', str(self.script), flag], text=True,
                              capture_output=True, env={**os.environ, **env})

    def test_policy_scoped_to_native_family(self):
        src = (ROOT / 'install.sh').read_text()
        policy = "dnf config-manager --save --setopt='appstream.excludepkgs=mysql8.4*' appstream"
        transaction = "dnf -y --exclude='mysql8.4*' install \"nginx-${NGINX_VERSION}\" mysql-community-server mysql-selinux"
        self.assertIn(policy, src)
        self.assertIn(transaction, src)
        self.assertLess(src.index(policy), src.index(transaction))
        self.assertIn("grep -q '^mysql8\\.4'", src)

    def test_check_does_not_change_state(self):
        result = self.run_fixture('--check')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(self.state.is_dir())
        self.assertEqual(list(self.root.glob('var/lib/laravel-rpm-failure.*')), [])

    def test_archive_preserves_state_and_log(self):
        result = self.run_fixture('--archive-state')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(self.state.exists())
        archives = list(self.root.glob('var/lib/laravel-rpm-failure.*'))
        self.assertEqual(len(archives), 1)
        self.assertEqual((archives[0] / 'state/release').read_text(), '1.2.0\n')
        self.assertEqual((archives[0] / 'laravel-install.log').read_bytes(), self.log.read_bytes())

    def test_refuses_if_application_package_present(self):
        result = self.run_fixture('--archive-state', FIXTURE_PACKAGES='mysql-community-server')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Application RPM already present', result.stderr)
        self.assertTrue(self.state.exists())

    def test_refuses_if_later_stage(self):
        (self.state / 'complete').write_text('example.com\n')
        result = self.run_fixture('--archive-state')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Unexpected or later-stage state', result.stderr)
        self.assertTrue(self.state.exists())

    def test_refuses_if_log_not_known_failure(self):
        self.log.write_text('Unrelated error\n')
        result = self.run_fixture('--archive-state')
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue(self.state.exists())

    def test_refuses_if_data_path_present(self):
        (self.root / 'var/lib/mysql').mkdir()
        result = self.run_fixture('--archive-state')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Existing application/service path', result.stderr)
        self.assertTrue(self.state.exists())


if __name__ == '__main__':
    unittest.main()
