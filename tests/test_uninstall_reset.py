"""Exercise the actual uninstall control flow in a disposable fixture.

All mutating host commands are mocked; real rm is confined to the fixture.
No RPM, systemd, SELinux, mount or production data is modified.
"""
import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CONFIRM = 'DELETE LARAVEL DATA AND BACKUPS\n'


class ResetTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.state = self.root / 'var/lib/laravel-installer'
        self.backup = self.root / 'backup'
        self.archive = self.backup / 'laravel-uninstall-20260101T000000Z.Abc123xy'
        self.key = self.root / 'root/.laravel-restic-password'
        self.site = self.root / 'var/www/laravel'
        self.recovery = self.root / 'var/lib/laravel-nginx-failure.Abc123xy'
        self.unrelated = self.backup / 'other-backup'
        self.packages = self.root / 'rpms'
        self.log = self.root / 'calls'
        for path in [self.state, self.backup, self.archive, self.site, self.recovery,
                     self.backup/'laravel-restic', self.backup/'.laravel-v1-stage',
                     self.unrelated, self.root/'etc', self.root/'root',
                     self.root/'run/systemd/system', self.root/'var/lib/mysql',
                     self.root/'var/lib/valkey', self.root/'etc/nginx',
                     self.root/'var/cache/laravel-restic']:
            path.mkdir(parents=True, exist_ok=True, mode=0o700)
        for filename, content in [('version','1'),('domain','example.com'),
                                  ('complete','example.com'),('backup-uuid','test-uuid')]:
            path=self.state/filename; path.write_text(content+'\n'); path.chmod(0o600)
        (self.root/'etc/os-release').write_text('ID=almalinux\nVERSION_ID=10.3\n')
        self.key.write_text('fixture only\n'); self.key.chmod(0o600)
        (self.site/'index.php').write_text('fixture')
        (self.unrelated/'keep').write_text('keep')
        (self.archive/'laravel.tar.gz').write_text('fixture archive')
        self.packages.write_text('restic\n')
        (self.root/'preflight.sh').write_text('printf "fixture preflight\\n"; exit "${PREFLIGHT_EXIT:-0}"\n')
        src=(ROOT/'uninstall.sh').read_text()
        src=re.sub(r'(?<![\w.])/(?:var|root|etc|usr/local|backup|run|opt)(?=/|\b)',
                   lambda m: str(self.root)+m.group(), src)
        src=src.replace('[[ $EUID -eq 0 ]] || fail \'Run with sudo (root is required to inspect the install).\'', ': # test-only UID simulation')
        prefix=r'''
stat() {
    case "$2" in
        %u) printf '0\n';;
        %u:%a) printf '0:%s\n' "$(command stat -c %a "$3")";;
        %d) if [[ $3 == "$FIXTURE_ROOT/backup" ]]; then echo 222; else echo 111; fi;;
        *) command stat "$@";;
    esac
}
mountpoint() { [[ ${MOUNT_OK:-1} == 1 ]]; }
findmnt() {
    case " $* " in
        *' UUID '*) printf '%s\n' "${MOUNT_UUID:-test-uuid}";;
        *' TARGET '*) printf '%s\n' "$FIXTURE_ROOT/backup"; if [[ -n ${EXTRA_MOUNT:-} ]]; then printf '%s\n' "$EXTRA_MOUNT"; fi;;
    esac
}
rpm() {
    if [[ $1 == -q ]]; then grep -Fxq "$2" "$FIXTURE_ROOT/rpms"; else cat "$FIXTURE_ROOT/rpms"; fi
}
dnf() {
    printf 'dnf\n' >> "$FIXTURE_ROOT/calls"
    [[ ${DNF_FAIL:-0} == 0 ]] || return 1
    : > "$FIXTURE_ROOT/rpms"
}
systemctl() {
    case $1 in
        show) echo not-found;;
        daemon-reload|stop|disable) printf 'systemctl %s\n' "$1" >> "$FIXTURE_ROOT/calls";;
        *) :;;
    esac
}
pgrep(){ [[ ${RUNNING_DB:-0} == 1 ]]; }
getent(){ return 2; }
nft(){ return 1; }
semanage(){ :; }
restorecon(){ :; }
getsebool(){ :; }
sysctl(){ :; }
firewall-cmd(){ :; }
userdel(){ return 99; }
groupdel(){ return 99; }
certbot(){
    [[ $1 == delete && $2 == --cert-name && $3 == example.com ]] || return 99
    command rm -rf -- "$FIXTURE_ROOT/etc/letsencrypt/live/example.com" "$FIXTURE_ROOT/etc/letsencrypt/archive/example.com" "$FIXTURE_ROOT/etc/letsencrypt/renewal/example.com.conf"
}
rm(){
    local arg
    for arg in "$@"; do
        case $arg in -*) ;; "$FIXTURE_ROOT/"*) ;; *) printf 'unsafe test rm: %s\n' "$arg" >&2; return 99;; esac
    done
    command rm "$@"
}
'''
        self.script=self.root/'uninstall.sh'
        self.script.write_text(prefix+src)

    def run_reset(self, *args, input_text='', **extra):
        return subprocess.run(['bash',str(self.script),*args], input=input_text,
                              text=True, capture_output=True,
                              env={**os.environ,'FIXTURE_ROOT':str(self.root),**extra}, timeout=20)

    def assert_preserved(self):
        for p in [self.state,self.site,self.archive,self.key,self.unrelated]:
            self.assertTrue(p.exists(),str(p))

    def test_dry_run_and_default_do_not_mutate(self):
        for args in [('--clean-reset','--dry-run'),('--dry-run',),('--clean-reset',)]:
            r=self.run_reset(*args); self.assertEqual(r.returncode,0,r.stderr)
            self.assertIn('DRY RUN',r.stdout); self.assert_preserved()
        self.assertFalse(self.log.exists())

    def test_confirmation_required_even_with_yes(self):
        r=self.run_reset('--uninstall','--clean-reset','--yes',input_text='YES\n')
        self.assertNotEqual(r.returncode,0); self.assertIn('Confirmation did not match',r.stderr)
        self.assert_preserved(); self.assertFalse(self.log.exists())

    def test_successful_clean_reset(self):
        r=self.run_reset('--uninstall','--clean-reset','--yes',input_text=CONFIRM)
        self.assertEqual(r.returncode,0,r.stdout+r.stderr)
        self.assertIn('No new archive was created',r.stdout)
        self.assertIn('Clean reset: preflight passed',r.stdout)
        for p in [self.state,self.site,self.archive,self.key,self.recovery,
                  self.backup/'laravel-restic',self.backup/'.laravel-v1-stage',self.root/'var/lib/mysql']:
            self.assertFalse(p.exists(),str(p))
        self.assertEqual(list(self.backup.iterdir()),[self.unrelated])
        self.assertEqual((self.unrelated/'keep').read_text(),'keep')
        self.assertEqual(self.packages.read_text(),'')

    def make_node(self):
        prefix=self.root/'opt/laravel-node'
        (prefix/'bin').mkdir(parents=True)
        links=self.root/'usr/local/bin'
        links.mkdir(parents=True)
        for name in ('node','npm','npx'):
            (prefix/'bin'/name).write_text('fixture runtime')
            (links/name).symlink_to(prefix/'bin'/name)
        (links/'unrelated-tool').write_text('keep')
        return prefix, links

    def test_reset_removes_managed_node_and_links_only(self):
        prefix,links=self.make_node()
        r=self.run_reset('--uninstall','--clean-reset',input_text=CONFIRM)
        self.assertEqual(r.returncode,0,r.stdout+r.stderr)
        self.assertFalse(prefix.exists())
        for name in ('node','npm','npx'):
            self.assertFalse((links/name).is_symlink())
        self.assertEqual((links/'unrelated-tool').read_text(),'keep')

    def test_reset_refuses_mounted_node_before_mutation(self):
        prefix,links=self.make_node()
        r=self.run_reset('--uninstall','--clean-reset',input_text=CONFIRM,EXTRA_MOUNT=str(prefix/'bin'))
        self.assertNotEqual(r.returncode,0)
        self.assertIn('Mounted Node.js directory',r.stderr)
        self.assert_preserved(); self.assertFalse(self.log.exists())

    def test_standard_uninstall_keeps_node(self):
        prefix,links=self.make_node()
        r=self.run_reset('--uninstall','--yes')
        self.assertEqual(r.returncode,0,r.stdout+r.stderr)
        self.assertTrue(prefix.exists()); self.assertTrue((links/'npm').is_symlink())

    def test_uuid_mismatch_no_mutation(self):
        r=self.run_reset('--uninstall','--clean-reset','--backup-uuid','wrong',input_text=CONFIRM)
        self.assertNotEqual(r.returncode,0); self.assertIn('UUID mismatch',r.stderr)
        self.assert_preserved(); self.assertFalse(self.log.exists())

    def test_recorded_uuid_cannot_be_overridden(self):
        r=self.run_reset('--uninstall','--clean-reset','--backup-uuid','wrong',input_text=CONFIRM,MOUNT_UUID='wrong')
        self.assertNotEqual(r.returncode,0); self.assertIn('UUID mismatch',r.stderr)
        self.assert_preserved()

    def test_partial_requires_explicit_uuid_when_missing(self):
        (self.state/'complete').unlink(); (self.state/'backup-uuid').unlink()
        r=self.run_reset('--dry-run','--clean-reset'); self.assertNotEqual(r.returncode,0)
        self.assertIn('No recorded UUID',r.stderr)
        r=self.run_reset('--dry-run','--clean-reset','--backup-uuid','test-uuid')
        self.assertEqual(r.returncode,0,r.stderr); self.assertIn('example.com',r.stdout)
        self.assert_preserved()

    def test_unmounted_backup_refused(self):
        r=self.run_reset('--clean-reset','--uninstall',input_text=CONFIRM,MOUNT_OK='0')
        self.assertNotEqual(r.returncode,0); self.assert_preserved()
        self.assertFalse(self.log.exists())

    def test_symlink_backup_refused(self):
        path=self.backup/'laravel-uninstall-20261214T000000Z.Abc123xy'
        path.symlink_to(self.unrelated,target_is_directory=True)
        r=self.run_reset('--clean-reset','--uninstall',input_text=CONFIRM)
        self.assertNotEqual(r.returncode,0); self.assertIn('symlink',r.stderr)
        self.assert_preserved()

    def test_nested_mount_refused(self):
        r=self.run_reset('--clean-reset','--uninstall',input_text=CONFIRM,EXTRA_MOUNT=str(self.archive/'nested'))
        self.assertNotEqual(r.returncode,0); self.assertIn('Mounted reset target',r.stderr)
        self.assert_preserved()

    def test_dnf_failure_keeps_state_and_backups(self):
        r=self.run_reset('--uninstall','--clean-reset',input_text=CONFIRM,DNF_FAIL='1')
        self.assertNotEqual(r.returncode,0); self.assertIn('phase packages',r.stderr)
        self.assert_preserved()

    def test_database_process_refusal(self):
        r=self.run_reset('--uninstall','--clean-reset',input_text=CONFIRM,RUNNING_DB='1')
        self.assertNotEqual(r.returncode,0); self.assertIn('Database process still running',r.stderr)
        self.assert_preserved()

    def test_standard_uninstall_retains_site_and_creates_archive(self):
        r=self.run_reset('--uninstall','--yes')
        self.assertEqual(r.returncode,0,r.stdout+r.stderr); self.assert_preserved()
        archives=list(self.backup.glob('laravel-uninstall-*'))
        self.assertEqual(len(archives),2)
        new=next(p for p in archives if p!=self.archive)
        self.assertTrue((new/'SHA256SUMS').is_file())
        self.assertIn('Verified cold backup',r.stdout)

    def test_post_reset_preflight_failure_is_reported(self):
        r=self.run_reset('--uninstall','--clean-reset',input_text=CONFIRM,PREFLIGHT_EXIT='1')
        self.assertNotEqual(r.returncode,0); self.assertIn('preflight found remaining blockers',r.stderr)
        self.assertTrue(self.unrelated.exists()); self.assertFalse(self.state.exists())

    def test_no_state_refuses_to_guess(self):
        (self.state/'version').unlink()
        r=self.run_reset('--uninstall','--clean-reset',input_text=CONFIRM)
        self.assertNotEqual(r.returncode,0); self.assert_preserved()
        self.assertFalse(self.log.exists())

    def test_orphan_certificate_refused(self):
        (self.root/'etc/letsencrypt/live/example.com').mkdir(parents=True)
        r=self.run_reset('--clean-reset','--uninstall',input_text=CONFIRM)
        self.assertNotEqual(r.returncode,0); self.assertIn('Orphan certificate',r.stderr)
        self.assert_preserved()

    def test_exact_certificate_deleted(self):
        for p in ['etc/letsencrypt/live/example.com','etc/letsencrypt/archive/example.com',
                  'etc/letsencrypt/renewal','etc/letsencrypt/live/other.example.com']:
            (self.root/p).mkdir(parents=True,exist_ok=True)
        (self.root/'etc/letsencrypt/renewal/example.com.conf').write_text('fixture')
        r=self.run_reset('--uninstall','--clean-reset',input_text=CONFIRM)
        self.assertEqual(r.returncode,0,r.stdout+r.stderr)
        self.assertFalse((self.root/'etc/letsencrypt/live/example.com').exists())
        self.assertTrue((self.root/'etc/letsencrypt/live/other.example.com').exists())


if __name__ == '__main__':
    unittest.main()
