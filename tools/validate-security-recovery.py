#!/usr/bin/env python3
"""Validate the exact early v1.2.1 checkpoint without displaying credentials."""
import pwd
import re
import stat
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FILES = ('config/laravel_security.php', 'app/Providers/LaravelSecurityServiceProvider.php',
         'app/Http/Middleware/VerifyTurnstile.php', 'resources/views/components/turnstile.blade.php')


def validate(app, domain, uid):
    source = (ROOT / 'install.sh').read_text()
    for name in FILES:
        p = app / name
        meta = p.lstat()
        if not stat.S_ISREG(meta.st_mode) or meta.st_uid != 0 or meta.st_mode & 0o022 or p.resolve() != p:
            raise ValueError(f'Unsafe generated file: {name}')
        pattern = r'(?m)^cat > "\$APP_DIR/' + re.escape(name) + r'" <<\'(?P<label>PHP|BLADE)\'\n(?P<body>[\s\S]*?)^(?P=label)$'
        m = re.search(pattern, source)
        if not m or p.read_text() != m['body']:
            raise ValueError(f'Generated file differs from the expected template: {name}')
    env = app / '.env'
    meta = env.lstat()
    if not stat.S_ISREG(meta.st_mode) or meta.st_uid != uid or stat.S_IMODE(meta.st_mode) != 0o600 or env.resolve() != env:
        raise ValueError('Unexpected .env ownership/mode')
    values = {}
    for line in env.read_text().splitlines():
        if not line or line.startswith('#'):
            continue
        key, sep, value = line.partition('=')
        if not sep or key in values:
            raise ValueError('Unexpected dotenv format')
        values[key] = value
    expected = {'APP_ENV':'production','APP_KEY':'','APP_DEBUG':'false','APP_URL':f'https://{domain}',
                'DB_CONNECTION':'mysql','DB_HOST':'127.0.0.1','DB_DATABASE':'laravel','DB_USERNAME':'laravel',
                'REDIS_HOST':'127.0.0.1','REDIS_PORT':'6379','REDIS_CACHE_PORT':'6380','SESSION_SECURE_COOKIE':'true'}
    for key, val in expected.items():
        if values.get(key) != val:
            raise ValueError(f'Unexpected existing setting: {key}')
    for name, tokens in {'config/database.php':['REDIS_CACHE_PORT','REDIS_CACHE_PASSWORD','REDIS_RATE_LIMIT_DB'],
                         'config/cache.php':["'limiter' => 'ratelimits'", "'ratelimits' => ["],
                         'bootstrap/app.php':['VerifyTurnstile::class'],
                         'bootstrap/providers.php':['LaravelSecurityServiceProvider::class']}.items():
        p = app / name
        if p.is_symlink() or p.resolve() != p or not p.is_file():
            raise ValueError(f'Unsafe patched file: {name}')
        body = p.read_text()
        if any(body.count(t) != 1 for t in tokens):
            raise ValueError(f'Unexpected prior patch: {name}')


if __name__ == '__main__':
    try:
        validate(Path(sys.argv[1]), sys.argv[2], pwd.getpwnam(sys.argv[3]).pw_uid)
    except (ValueError, OSError, KeyError) as exc:
        # No dotenv contents or credentials in the error output.
        sys.exit(f'Checkpoint validation failed: {exc}')
    print('Generated security templates and pre-migration environment verified.')
