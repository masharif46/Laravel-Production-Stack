#!/usr/bin/env python3
"""Check exact installer-generated configuration at the v1.2.2 Nginx checkpoint.

No config or dotenv contents are printed; no application code is executed.
"""
import base64
import grp
import re
import stat
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

# The first HTTP-only TLS bootstrap server must return 503, not expose PHP.
FILES = {
    '/etc/nginx/conf.d/00-laravel-default.conf': '/etc/nginx/conf.d/10-laravel-default.conf',
    '/etc/nginx/conf.d/01-laravel-traffic.conf': '/etc/nginx/conf.d/01-laravel-traffic.conf',
    '/etc/nginx/conf.d/laravel.conf': '/etc/nginx/conf.d/laravel.conf',
    '/etc/nginx/snippets/laravel-traffic.conf': '/etc/nginx/snippets/laravel-traffic.conf',
    '/etc/nginx/snippets/laravel-rate-limit.conf': '/etc/nginx/snippets/laravel-rate-limit.conf',
    '/etc/nginx/snippets/laravel-app.conf': '/etc/nginx/snippets/laravel-app.conf',
    '/etc/nginx/snippets/laravel-acme.conf': '/etc/nginx/snippets/laravel-acme.conf',
    '/etc/php.d/99-laravel.ini': '/etc/php.d/99-laravel.ini',
    '/etc/logrotate.d/laravel-traffic': '/etc/logrotate.d/laravel-traffic',
}


def template(source, path, domain='example.com'):
    pattern = r"(?m)^\s*cat > " + re.escape(path) + r" <<(?P<quote>'?)EOF(?P=quote)\n(?P<body>[\s\S]*?)^EOF$"
    m = re.search(pattern, source)
    if not m:
        raise ValueError(f'Missing generated template: {path}')
    body = m['body']
    if not m['quote']:
        body = body.replace('$DOMAIN', domain).replace('$RATE_LIMIT_DRY_RUN', 'on')
    return body


def safe_file(path, gid=None, mode=None):
    meta = path.lstat()
    if (not stat.S_ISREG(meta.st_mode) or meta.st_uid != 0 or meta.st_mode & 0o022
            or path.resolve() != path or (gid is not None and meta.st_gid != gid)
            or (mode is not None and stat.S_IMODE(meta.st_mode) != mode)):
        raise ValueError(f'Unsafe file: {path.name}')


def validate(root, domain, gid, source, default_name="00-laravel-default.conf"):
    if default_name not in {"00-laravel-default.conf", "10-laravel-default.conf"}:
        raise ValueError("Unexpected default server filename")
    for old, new in FILES.items():
        p = root / old.replace("00-laravel-default.conf", default_name).lstrip('/')
        safe_file(p)
        if p.read_text() != template(source, new, domain):
            raise ValueError(f'Unexpected generated configuration: {old}')
    conf = root / 'etc/nginx/conf.d'
    if set(p.name for p in conf.glob('*.conf')) != {default_name,'01-laravel-traffic.conf','laravel.conf'}:
        raise ValueError('Unexpected Nginx conf.d contents')
    main = root / 'etc/nginx/nginx.conf'
    safe_file(main)
    # Reconstruct the exact main config edit from the retained vendor original.
    original = root / 'var/lib/laravel-installer/nginx.conf.original'
    safe_file(original)
    expected = original.read_text()
    for key, value in [('worker_processes','auto'),('worker_connections','8192')]:
        expected, n = re.subn(r'(?m)^(\s*)'+key+r'\s+[^;\n]+;',lambda m:m[1]+key+' '+value+';',expected)
        if n != 1:
            raise ValueError('Unexpected Nginx vendor config')
    if re.search(r'(?m)^\s*worker_rlimit_nofile\s+',expected):
        expected = re.sub(r'(?m)^\s*worker_rlimit_nofile\s+[^;\n]+;', 'worker_rlimit_nofile 65536;',expected)
    else:
        expected = 'worker_rlimit_nofile 65536;\n'+expected
    if main.read_text() != expected or not re.search(r'(?m)^\s*include\s+/etc/nginx/conf\.d/\*\.conf\s*;', expected):
        raise ValueError('Nginx main configuration differs from expected checkpoint')
    env = root / 'var/www/laravel/.env'
    safe_file(env, gid, 0o640)
    values = {}
    for line in env.read_text().splitlines():
        if not line or line.startswith('#'):
            continue
        k, sep, v = line.partition('=')
        if not sep or k in values:
            raise ValueError('Unexpected dotenv structure')
        values[k] = v
    for k, v in {'APP_ENV':'production','APP_DEBUG':'false','APP_URL':f'https://{domain}',
                 'DB_CONNECTION':'mysql','DB_HOST':'127.0.0.1','DB_DATABASE':'laravel','DB_USERNAME':'laravel',
                 'REDIS_HOST':'127.0.0.1','REDIS_PORT':'6379','REDIS_CACHE_PORT':'6380','SESSION_SECURE_COOKIE':'true'}.items():
        if values.get(k) != v:
            raise ValueError(f'Unexpected existing setting: {k}')
    key = values.get('APP_KEY', '')
    if not key.startswith('base64:') or len(base64.b64decode(key[7:], validate=True)) != 32:
        raise ValueError('Expected existing Laravel key')
    app = root / 'var/www/laravel'
    for p in (app / 'vendor/autoload.php', app / 'artisan', app / 'public/build/manifest.json', app / 'bootstrap/cache/config.php'):
        if p.is_symlink() or not p.is_file() or p.resolve() != p:
            raise ValueError(f'Missing completed Laravel artifact: {p.name}')
    link = app / 'public/storage'
    if not link.is_symlink() or link.resolve() != app / 'storage/app/public':
        raise ValueError('Unexpected Laravel storage link')


if __name__ == '__main__':
    try:
        validate(Path('/'), sys.argv[1], grp.getgrnam('laravel').gr_gid, (ROOT/'install.sh').read_text(), sys.argv[2] if len(sys.argv) > 2 else '00-laravel-default.conf')
    except (ValueError, OSError, KeyError) as exc:
        # Never print input config contents, including .env secrets.
        sys.exit(f'Nginx checkpoint validation failed: {exc}')
    print('Nginx templates, PHP ini and completed Laravel environment verified.')
