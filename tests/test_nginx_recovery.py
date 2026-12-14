#!/usr/bin/env python3
"""Regression tests; temporary fixtures only, no real service or network changes."""
import base64
import importlib.util
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / 'install.sh').read_text()
spec = importlib.util.spec_from_file_location('nginx_recovery', ROOT/'tools/validate-nginx-recovery.py')
recovery = importlib.util.module_from_spec(spec)
spec.loader.exec_module(recovery)


class NginxRecoveryTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        for old, new in recovery.FILES.items():
            self.write(old, recovery.template(SOURCE, new))
        original = 'worker_processes 1;\nevents {\n worker_connections 1024;\n}\nhttp {\n include /etc/nginx/conf.d/*.conf;\n}\n'
        self.write('/var/lib/laravel-installer/nginx.conf.original', original)
        self.write('/etc/nginx/nginx.conf','worker_rlimit_nofile 65536;\n'+original.replace('worker_processes 1;', 'worker_processes auto;').replace('worker_connections 1024;', 'worker_connections 8192;'))
        env = {'APP_ENV':'production','APP_DEBUG':'false','APP_URL':'https://example.com','APP_KEY':'base64:'+base64.b64encode(b'0'*32).decode(), 'DB_CONNECTION':'mysql','DB_HOST':'127.0.0.1','DB_DATABASE':'laravel','DB_USERNAME':'laravel','REDIS_HOST':'127.0.0.1','REDIS_PORT':'6379','REDIS_CACHE_PORT':'6380','SESSION_SECURE_COOKIE':'true'}
        self.write('/var/www/laravel/.env', ''.join(f'{k}={v}\n' for k,v in env.items()))
        app = self.root/'var/www/laravel'
        for name in ['vendor/autoload.php','artisan','public/build/manifest.json','bootstrap/cache/config.php']:
            self.write('/var/www/laravel/'+name, 'fixture\n')
        (app/'storage/app/public').mkdir(parents=True)
        (app/'public/storage').symlink_to(app/'storage/app/public')

    def write(self, name, text):
        p = self.root/name.lstrip('/')
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text)
        p.chmod(0o640)
        return p

    def validate(self, default_name="00-laravel-default.conf"):
        original = Path.lstat
        def root_fixture(path):
            fields = list(original(path)); fields[4] = 0
            return os.stat_result(fields)
        with patch.object(Path, 'lstat', root_fixture):
            recovery.validate(self.root, 'example.com', os.getgid(), SOURCE, default_name)

    def test_exact_checkpoint(self):
        self.validate()

    def test_exact_startup_checkpoint(self):
        (self.root/'etc/nginx/conf.d/00-laravel-default.conf').rename(self.root/'etc/nginx/conf.d/10-laravel-default.conf')
        self.validate('10-laravel-default.conf')

    def test_refuse_modified_config(self):
        self.write('/etc/nginx/snippets/laravel-traffic.conf', 'access_log off;\n')
        with self.assertRaisesRegex(ValueError, 'Unexpected generated configuration'):
            self.validate()

    def test_refuse_extra_server(self):
        self.write('/etc/nginx/conf.d/extra.conf', 'server {}\n')
        with self.assertRaisesRegex(ValueError, 'Unexpected Nginx conf.d'):
            self.validate()

    def test_refuse_wrong_domain(self):
        p = self.root/'var/www/laravel/.env'
        p.write_text(p.read_text().replace('example.com', 'example.net'))
        with self.assertRaisesRegex(ValueError, 'APP_URL'):
            self.validate()

    def test_refuse_missing_app_key(self):
        p = self.root/'var/www/laravel/.env'
        p.write_text(re.sub(r'(?m)^APP_KEY=.*$', 'APP_KEY=', p.read_text()))
        with self.assertRaisesRegex(ValueError, 'Laravel key'):
            self.validate()

    def test_refuse_modified_main_config(self):
        p = self.root/'etc/nginx/nginx.conf'
        p.write_text(p.read_text().replace('8192','1024'))
        with self.assertRaisesRegex(ValueError, 'Nginx main configuration'):
            self.validate()

    def test_recovery_does_not_repeat_migrations(self):
        self.assertIn('if (( RECOVERY < 3 )); then\nstep', SOURCE)
        self.assertLess(SOURCE.index('if (( RECOVERY < 3 )); then\nstep'), SOURCE.index('app php artisan key:generate'))
        self.assertLess(SOURCE.index('app php artisan migrate'), SOURCE.index('fi # nginx recovery resumes below'))
        self.assertLess(SOURCE.index('fi # nginx recovery resumes below'), SOURCE.index('mv -- /etc/nginx/conf.d/00-laravel-default.conf'))
        self.assertLess(SOURCE.index('mysql_config_permissions\nrunuser -u mysql -- mysqld --validate-config'), SOURCE.index('start_checked mysqld.service'))
        self.assertLess(SOURCE.index('verify_mysql_runtime\n'), SOURCE.index("step 'Creating a Laravel 13 application"))

    @unittest.skipUnless(shutil.which('nginx'), 'requires Nginx binary; no service started')
    def test_real_nginx_load_order(self):
        # Copy the exact generated snippets/server blocks with only path substitutions.
        # nginx -t parses/binds no active service and opens only temp log paths.
        root = self.root
        (root/'var/log/laravel-traffic').mkdir(parents=True)
        (root/'var/lib/letsencrypt').mkdir(parents=True)
        for p in (root/'etc/nginx').rglob('*.conf'):
            if p.name == 'nginx.conf':
                continue
            p.write_text(p.read_text().replace('/etc/nginx/snippets/', str(root/'etc/nginx/snippets')+'/').replace('/var/log/laravel-traffic/', str(root/'var/log/laravel-traffic')+'/').replace('/var/lib/letsencrypt', str(root/'var/lib/letsencrypt')))
        for name in ('client_body_temp','proxy_temp','fastcgi_temp','uwsgi_temp','scgi_temp'):
            (root/name).mkdir()
        config = root/'nginx-test.conf'
        config.write_text(f'pid {root}/nginx.pid;\nerror_log {root}/error.log;\nevents {{ worker_connections 32; }}\nhttp {{\n access_log off;\n'+''.join(f' {n}_path {root}/{n};\n' for n in ('client_body_temp','proxy_temp','fastcgi_temp','uwsgi_temp','scgi_temp'))+f' include {root}/etc/nginx/conf.d/*.conf;\n}}\n')
        cmd = ['nginx','-t','-p',str(root)+'/', '-c',str(config)]
        before = subprocess.run(cmd,capture_output=True,text=True)
        self.assertNotEqual(before.returncode,0)
        self.assertIn('unknown log format "laravel_combined"', before.stderr)
        (root/'etc/nginx/conf.d/00-laravel-default.conf').rename(root/'etc/nginx/conf.d/10-laravel-default.conf')
        after = subprocess.run(cmd,capture_output=True,text=True)
        self.assertEqual(after.returncode,0,after.stderr)

    def test_private_listener_guard(self):
        script = ROOT/'tools/service-config.sh'
        command = 'set -e; fail(){ echo "$*" >&2; exit 1; }; ss(){ printf "%s\\n" "$FIXTURE"; }; source "$1"; verify_private_listener 3306'
        for addr, code in [('127.0.0.1:3306',0),('[::1]:3306',0),('*:3306',1),('0.0.0.0:3306',1),('[::]:3306',1),('',1)]:
            with self.subTest(addr=addr):
                value = f'LISTEN 0 100 {addr} *:*' if addr else ''
                if not addr:
                    # Stub ss outputs a newline; command substitution strips it.
                    value = ''
                result = subprocess.run(['bash','-c',command,'fixture',str(script)],env={**os.environ,'FIXTURE':value},capture_output=True,text=True)
                self.assertEqual(result.returncode,code,result.stderr)


if __name__ == '__main__':
    unittest.main()
