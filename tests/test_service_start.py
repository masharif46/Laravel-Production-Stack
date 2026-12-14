"""Isolated unit-contract, recovery-state and foreground HTTP regression checks."""
import os
import shutil
import socket
import subprocess
import tempfile
import time
import unittest
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
HELPER = ROOT/'tools/nginx-service.sh'

class ServiceTests(unittest.TestCase):
    def unit(self):
        return subprocess.check_output(['bash','-c','source "$1"; nginx_unit_template','fixture',str(HELPER)],text=True)

    def test_foreground_unit_contract(self):
        unit = self.unit()
        for line in ('Type=exec','PIDFile=','ExecStart=','ExecStop=',"ExecStart=/usr/sbin/nginx -c /etc/nginx/nginx.conf -g 'daemon off;'",'ExecReload=/usr/bin/kill -s HUP $MAINPID','KillSignal=SIGQUIT'):
            self.assertIn(line,unit.splitlines())
        self.assertNotIn('Type=forking',unit)

    @unittest.skipUnless(shutil.which('systemd-analyze') and Path('/usr/sbin/nginx').exists(), 'requires systemd-analyze and nginx')
    def test_offline_systemd_unit(self):
        with tempfile.TemporaryDirectory() as tmp:
            path=Path(tmp)/'nginx.service'
            path.write_text('[Unit]\nDescription=Fixture\n[Service]\nType=forking\nPIDFile=/run/nginx.pid\nExecStart=/usr/sbin/nginx\nExecReload=/usr/bin/kill -HUP $MAINPID\nExecStop=/usr/bin/kill -TERM $MAINPID\n')
            d=Path(tmp)/'nginx.service.d';d.mkdir();(d/'laravel-runtime.conf').write_text(self.unit())
            r=subprocess.run(['systemd-analyze','verify',str(path)],capture_output=True,text=True)
            self.assertEqual(r.returncode,0,r.stderr)

    @unittest.skipUnless(shutil.which('nginx'), 'requires nginx')
    def test_real_foreground_http(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            # Loopback only, ephemeral high port, no system service or host config changed.
            with socket.socket() as sock:
                sock.bind(('127.0.0.1',0));port=sock.getsockname()[1]
            for n in ('client_body_temp','proxy_temp','fastcgi_temp','uwsgi_temp','scgi_temp'):(root/n).mkdir()
            conf=root/'nginx.conf'
            conf.write_text(f'pid {root}/nginx.pid;\nerror_log {root}/error.log;\nworker_processes 1;\nevents {{worker_connections 32;}}\nhttp {{ access_log off;\n'+''.join(f'{n}_path {root}/{n};\n' for n in ('client_body_temp','proxy_temp','fastcgi_temp','uwsgi_temp','scgi_temp'))+f'server {{ listen 127.0.0.1:{port}; location / {{return 503;}} }}\n}}\n')
            args=['nginx','-p',str(root)+'/', '-c',str(conf),'-g','daemon off;']
            subprocess.run(args+['-t'],check=True,capture_output=True)
            p=subprocess.Popen(args,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE)
            try:
                for _ in range(50):
                    if p.poll() is not None:self.fail(p.stderr.read().decode())
                    try:
                        urllib.request.urlopen(f'http://127.0.0.1:{port}/up',timeout=.2)
                    except urllib.error.HTTPError as exc:
                        self.assertEqual(exc.code,503);break
                    except (OSError,urllib.error.URLError):time.sleep(.05)
                else:self.fail('No HTTP response')
                self.assertEqual(int((root/'nginx.pid').read_text()),p.pid)
            finally:
                if p.poll() is None:p.terminate()
                try:p.communicate(timeout=5)
                except subprocess.TimeoutExpired:p.kill();p.communicate()

    def test_recovery_state_signatures(self):
        if os.getuid()!=0:self.skipTest('root-owned fixture required')
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp);state=root/'state';state.mkdir(mode=0o700);log=root/'log'
            for name,value in {'version':'1','release':'1.2.3','domain':'example.com','backup-uuid':'fixture'}.items():
                f=state/name;f.write_text(value+'\n');f.chmod(0o600)
            common='MySQL and both Valkey connections OK\nConfiguring privacy-conscious traffic logs and Nginx rate limiting\n'
            old='nginx: [emerg] unknown log format "laravel_combined" in /etc/nginx/snippets/laravel-traffic.conf:1\nInstallation stopped (exit 1, line 1213). Inspect /var/log/laravel-install.log; do not blindly rerun.\n'
            new='nginx: configuration file /etc/nginx/nginx.conf test is successful\nJob for nginx.service failed because the service did not take the steps required by its unit configuration.\nInstallation stopped (exit 1, line 1246). Inspect /var/log/laravel-install.log; do not blindly rerun.\n'
            cmd='set -euo pipefail; STATE="$1/state"; LOG="$1/log"; PREP_STATE="$1/prep"; DOMAIN=; fail(){ echo "$*" >&2; exit 1; }; source "$2/tools/recover-security.sh"; source "$2/tools/recover-nginx.sh"; nginx_recovery_state; echo "$NGINX_RECOVERY_DEFAULT"'
            for release,signature,filename in [('1.2.2',old,'00-laravel-default.conf'),('1.2.3',new,'10-laravel-default.conf')]:
                (state/'release').write_text(release+'\n');log.write_text(common+signature);log.chmod(0o600)
                r=subprocess.run(['bash','-c',cmd,'fixture',tmp,str(ROOT)],capture_output=True,text=True)
                self.assertEqual(r.returncode,0,r.stderr);self.assertEqual(r.stdout.strip(),filename)
            log.write_text(common+new+'Unexpected later step\n')
            r=subprocess.run(['bash','-c',cmd,'fixture',tmp,str(ROOT)],capture_output=True,text=True)
            self.assertNotEqual(r.returncode,0)

    def test_traffic_guard_only_fresh_or_security(self):
        src=(ROOT/'install.sh').read_text()
        guard=src.index('if (( RECOVERY < 3 )); then\n    for path in /var/log/laravel-traffic')
        self.assertLess(guard,src.index('nginx_recovery_check\n'))
        self.assertLess(src.index('start_nginx_checked\n'),src.index('firewall-cmd --zone="$FIREWALL_ZONE" --add-service=http'))

if __name__ == '__main__':unittest.main()
