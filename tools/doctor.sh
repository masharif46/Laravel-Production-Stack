#!/usr/bin/env bash
# Read-only status for a partial or completed installation. No secrets printed.
set -uo pipefail
export LC_ALL=C
if [[ ${1:-} == --help ]]; then
    echo 'Usage: sudo bash tools/doctor.sh [--check] (read-only; no service starts or repairs)'
    exit 0
fi
[[ $# -le 1 && ${1:---check} == --check ]] || exit 2
[[ $EUID == 0 ]] || { echo 'Run as root.' >&2; exit 2; }
state=/var/lib/laravel-installer
if [[ -d $state && ! -L $state && $(stat -c %u "$state") == 0 ]]; then
    for name in release phase; do
        p="$state/$name"
        if [[ -f $p && ! -L $p && $(stat -c %u "$p") == 0 ]]; then
            # Printable characters only; do not read the environment or credentials.
            printf '%s: ' "$name"; head -c 240 "$p" | tr -cd '[:print:]\n'; printf '\n'
        fi
    done
    [[ ! -f $state/complete ]] || echo 'Completion marker present (not a live health guarantee).'
fi
failed=0
for svc in firewalld chronyd mysqld valkey@durable valkey@cache php-fpm nginx laravel-queue laravel-scheduler.timer laravel-certbot.timer laravel-backup.timer laravel-traffic-report.timer; do
    printf '\n%s\n' "$svc"
    systemctl show "$svc" -p LoadState -p ActiveState -p SubState -p Result -p MainPID --no-pager || failed=1
    if ! systemctl is-active --quiet "$svc"; then failed=1; fi
done
printf '\nFrontend runtime:\n'
if command -v node >/dev/null; then node --version; else echo 'Node.js not installed'; fi
if command -v npm >/dev/null; then npm --version; else echo 'npm not installed'; fi
printf '\nSELinux: '; getenforce || failed=1
printf '\nTCP listeners (local addresses only):\n'
ss -H -ltn | awk '{print $4}'
printf '\nBackup mount:\n'; findmnt --mountpoint /backup || failed=1
printf '\nNginx service contract:\n'; systemctl show nginx -p Type -p PIDFile -p MainPID
printf '\nService-user access checks:\n'
for pair in mysql:/etc/my.cnf.d/90-laravel.cnf valkey:/etc/valkey/durable.conf valkey:/etc/valkey/cache.conf laravel:/etc/php.d/99-laravel.ini nginx:/var/www/laravel/public/index.php; do
    if runuser -u "${pair%%:*}" -- test -r "${pair#*:}"; then printf 'PASS %s\n' "$pair"; else printf 'REVIEW %s\n' "$pair"; failed=1; fi
done
if runuser -u nginx -- test -r /var/www/laravel/.env; then echo 'FAIL nginx can read .env'; failed=1; fi
printf '\nInspect failed unit locally: journalctl -u nginx -b -n 80 --no-pager\n'
printf 'Do not share credentials, dotenv, MySQL log passwords or unredacted journal entries.\n'
exit "$failed"
