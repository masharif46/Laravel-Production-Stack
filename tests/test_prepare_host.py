#!/usr/bin/env python3
"""Non-destructive tests for host-preparation state and mocked firewall commands."""
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LIB = ROOT / 'tools' / 'prepare-host.sh'


def shell(body, *args, check=True):
    # Only exercise pure functions and mocks. No live systemctl, mount, grubby or DNF.
    prefix = 'set -Eeuo pipefail\nsource "$1"\nshift\nfail(){ printf "ERROR: %s\\n" "$*" >&2; exit 1; }\n'
    return subprocess.run(['bash', '-c', prefix + body, 'test', str(LIB), *args],
                          text=True, capture_output=True, stdin=subprocess.DEVNULL, check=check)


class PrepareHostTests(unittest.TestCase):
    def test_selinux_transition_table(self):
        cases = [
            ('Enforcing', '', '', 'boot1', '0', 'ready'),
            ('Disabled', '', '', 'boot1', '0', 'enable'),
            ('Disabled', 'enable', 'boot1', 'boot1', '0', 'wait-reboot'),
            ('Disabled', 'enable', 'boot1', 'boot2', '0', 'disabled-after-reboot'),
            ('Permissive', 'enable', 'boot1', 'boot2', '0', 'relabel'),
            ('Permissive', '', '', 'boot1', '0', 'relabel'),
            ('Permissive', 'relabel', 'boot1', 'boot1', '1', 'wait-reboot'),
            ('Permissive', 'relabel', 'boot1', 'boot2', '1', 'pending-relabel'),
            ('Permissive', 'relabel', 'boot1', 'boot2', '0', 'review'),
            ('Enforcing', 'relabel', 'boot1', 'boot2', '0', 'review'),
            ('Enforcing', 'enable', 'boot1', 'boot2', '0', 'unexpected-enforcing'),
            ('Enforcing', '', '', 'boot1', '1', 'pending-relabel'),
            ('Unknown', '', '', 'boot1', '0', 'invalid-mode'),
            ('Enforcing', 'wrong', 'boot1', 'boot2', '0', 'invalid-phase'),
            ('Enforcing', 'ready', 'boot1', 'boot1', '0', 'ready'),
            ('Enforcing', 'ready', 'boot1', 'boot2', '0', 'ready'),
            ('Permissive', 'ready', 'boot1', 'boot2', '0', 'prepared-host-changed'),
            ('Enforcing', 'ready', 'boot1', 'boot2', '1', 'pending-relabel'),
        ]
        for *inputs, expected in cases:
            with self.subTest(inputs=inputs):
                self.assertEqual(shell('prep_selinux_action "$@"', *inputs).stdout.strip(), expected)

    def test_resume_settings_literal_and_whitelisted(self):
        with tempfile.TemporaryDirectory() as temp:
            result = shell(r'''
PREP_STATE="$1/state"
# Simulate root ownership while tests themselves run as an ordinary CI user.
stat(){ if [[ $* == *"$PREP_STATE" ]]; then printf '0:700\n'; else printf '0:600\n'; fi; }
for k in "${prep_keys[@]}"; do printf -v "$k" '%s' ''; done
DOMAIN=example.com
TLS_EMAIL=admin@example.com
CF_DNS_CREDENTIALS='literal $(false) path=with space'
prep_save
[[ $(command stat -c '%a' "$PREP_STATE/options") == 600 ]]
DOMAIN=wrong.example.com
CF_DNS_CREDENTIALS=''
prep_load
[[ $DOMAIN == example.com && $CF_DNS_CREDENTIALS == 'literal $(false) path=with space' ]]
printf 'restored\n'
''', temp)
            self.assertIn('restored', result.stdout)
            # Corrupt root-owned options data; parsing must fail instead of executing it.
            bad = shell(r'''
PREP_STATE="$1/state"
stat(){ if [[ $* == *"$PREP_STATE" ]]; then printf '0:700\n'; else printf '0:600\n'; fi; }
printf 'UNEXPECTED=not-a-setting\n' >> "$PREP_STATE/options"
prep_load
''', temp, check=False)
            self.assertNotEqual(bad.returncode, 0)
            self.assertIn('Unknown or duplicate', bad.stderr)

    def test_reboot_requires_explicit_authorization(self):
        body = r'''
AUTO_REBOOT="$1"
SCRIPT_DIR=/opt/Laravel-Production-Stack
systemctl(){ printf 'MOCK SYSTEMCTL %s\n' "$*"; }
prep_reboot 'test reboot'
'''
        paused = shell(body, '0', check=False)
        self.assertEqual(paused.returncode, 75)
        self.assertNotIn('MOCK SYSTEMCTL', paused.stdout)
        self.assertIn('install.sh --resume', paused.stdout)
        authorized = shell(body, '1', check=False)
        self.assertEqual(authorized.returncode, 75)
        self.assertIn('MOCK SYSTEMCTL reboot', authorized.stdout)

    def test_preflight_reboot_resume_instruction(self):
        result = shell("PREPARE_ONLY=1; AUTO_REBOOT=0; SCRIPT_DIR=/opt/LPS; prep_reboot 'test'", check=False)
        self.assertEqual(result.returncode, 75)
        self.assertIn('preflight.sh --resume', result.stdout)

    def test_firewall_mock(self):
        body = r'''
active="$1"
conflict="$2"
FIREWALL_ZONE=auto
SSH_PORT=22
SSH_ALLOW_CIDR=''
DISABLE_ZONE_FORWARD=1
prep_check_ssh_zone(){ :; }
systemctl(){
    printf 'SYSTEMCTL %s\n' "$*" >&2
    case "$*" in
        'is-active --quiet nftables.service'|'is-enabled --quiet nftables.service') [[ $conflict == 1 ]];;
        'is-active --quiet firewalld') [[ $active == 1 ]];;
        'enable --now firewalld') active=1;;
        *) return 0;;
    esac
}
firewall-offline-cmd(){
    printf 'OFFLINE %s\n' "$*" >&2
    case "$*" in --get-default-zone|--get-zones) printf 'public\n';; *--get-target) printf 'default\n';; esac
}
firewall-cmd(){
    printf 'ONLINE %s\n' "$*" >&2
    case "$*" in --get-default-zone|--get-zones) printf 'public\n';; *--get-target) printf 'default\n';; --get-active-zones) printf 'public\n  interfaces: eth0\n';; esac
}
prepare_firewall
'''
        fresh = shell(body, '0', '0').stderr
        self.assertIn('OFFLINE --zone=public --add-service=ssh', fresh)
        self.assertIn('OFFLINE --zone=public --remove-service-from-zone=cockpit', fresh)
        self.assertIn('ONLINE --permanent --zone=public --remove-service=cockpit', fresh)
        self.assertIn('ONLINE --permanent --zone=public --remove-forward', fresh)
        self.assertIn('SYSTEMCTL disable --now cockpit.socket', fresh)
        self.assertNotIn('--reload', fresh)
        existing = shell(body, '1', '0').stderr
        self.assertNotIn('--add-service=ssh', existing)
        self.assertNotIn('OFFLINE ', existing)
        self.assertIn('--remove-service=cockpit', existing)
        refused = shell(body, '1', '1', check=False)
        self.assertNotEqual(refused.returncode, 0)
        self.assertIn('Independent nftables.service', refused.stderr)
        self.assertNotIn('SYSTEMCTL enable', refused.stderr)

    def test_missing_php_is_explicitly_deferred(self):
        with tempfile.TemporaryDirectory() as temp:
            os.symlink(shutil.which('bash'), Path(temp) / 'bash')
            env = dict(os.environ, PATH=temp)
            cmd = [sys.executable, '-B', str(ROOT / 'tests' / 'validate_embedded.py')]
            strict = subprocess.run(cmd, env=env, capture_output=True, text=True)
            self.assertNotEqual(strict.returncode, 0)
            self.assertIn('PHP CLI is required', strict.stderr)
            deferred = subprocess.run(cmd + ['--allow-missing-php'], env=env,
                                      capture_output=True, text=True, check=True)
            self.assertIn('DEFERRED: 3 PHP blocks', deferred.stdout)
            self.assertIn('Embedded helper matches: backup.sh', deferred.stdout)


if __name__ == '__main__':
    unittest.main()
