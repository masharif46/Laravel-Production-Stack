#!/usr/bin/env bash
# Recovery only for the observed v1.2.0 early MySQL RPM transaction-test failure.
# No application packages may have been installed. No automatic deletion or install.
set -Eeuo pipefail
umask 077
export LC_ALL=C
usage(){ printf '%s\n' 'Usage: bash tools/retry-rpm-conflict.sh [--check|--archive-state]' 'Checks the specific v1.2.0 early RPM conflict. --archive-state moves only the incomplete installer marker and copies its log; then run install.sh normally. Take a provider snapshot first.'; }
fail(){ printf 'ERROR: %s\n' "$*" >&2; exit 1; }
mode=${1:---check}
[[ $# -le 1 ]] || { usage; exit 2; }
case "$mode" in --help|-h) usage; exit 0;; --check|--archive-state) ;; *) usage; exit 2;; esac
[[ $EUID == 0 ]] || fail 'Run as root.'
STATE=/var/lib/laravel-installer
LOG=/var/log/laravel-install.log
private_file(){ [[ -f $1 && ! -L $1 && $(stat -c '%u:%a' "$1") == 0:600 ]]; }
# Use the same lock as provisioning for the mutating operation.
if [[ $mode == --archive-state ]]; then
    install -d -m 0700 /run/laravel-provision
    [[ ! -L /run/laravel-provision && $(stat -c '%u:%a' /run/laravel-provision) == 0:700 ]] || fail 'Untrusted installer lock directory.'
    exec 7>/run/laravel-provision/install.lock
    flock -n 7 || fail 'Another installer is running.'
fi
[[ -d $STATE && ! -L $STATE && $(stat -c '%u:%a' "$STATE") == 0:700 ]] || fail 'Expected private incomplete installer state not found.'
for f in version release domain; do private_file "$STATE/$f" || fail "Missing/unsafe state file: $f"; done
[[ $(<"$STATE/version") == 1 && $(<"$STATE/release") == 1.2.0 ]] || fail 'Only the specific failed v1.2.0 installation is supported.'
# A later stage or unknown state means the failure is not safe to retry here.
shopt -s nullglob dotglob
for f in "$STATE"/*; do
    case ${f##*/} in version|release|domain|backup-uuid|selinux.config.original) ;; *) fail "Unexpected or later-stage state: $f";; esac
    [[ -f $f && ! -L $f && $(stat -c %u "$f") == 0 ]] || fail "Unsafe state entry: $f"
done
private_file "$LOG" || fail 'Expected private installer log not found.'
grep -Fq 'Error: Transaction test error:' "$LOG" || fail 'No RPM transaction-test failure in log.'
grep -Eq 'conflicts between attempted installs of mysql8\.4[^ ]* and mysql-community-' "$LOG" || fail 'No matching AppStream/Community MySQL conflict in log.'
last=$(awk 'NF{line=$0}END{print line}' "$LOG")
[[ $last == 'Installation stopped (exit 1, line 375). Inspect /var/log/laravel-install.log; do not blindly rerun.' ]] || fail 'Log does not end with the known v1.2.0 transaction failure; review manually.'
for path in /var/lib/laravel-preflight /var/www/laravel /root/.laravel-mysql-root.cnf /var/lib/mysql /var/lib/mysql-keyring /var/lib/valkey /etc/valkey /etc/nginx /etc/php-fpm.d /usr/local/bin/valkey-server /backup/laravel-restic /backup/.laravel-v1-stage /root/.laravel-restic-password /var/lib/classifieds-installer /var/www/classifieds; do
    [[ ! -e $path && ! -L $path ]] || fail "Existing application/service path: $path; do not retry automatically."
done
names=$(rpm -qa --qf '%{NAME}\n') || fail 'Unable to inspect installed RPMs.'
while IFS= read -r pkg; do
    case "$pkg" in nginx|nginx-*|php|php-*|mysql8.4*|mysql-community-*|mysql-server|mariadb-server|valkey|redis) fail "Application RPM already present: $pkg";; esac
done <<< "$names"
for account in laravel laravel-build valkey; do
    if getent passwd "$account" >/dev/null; then fail "Existing application account: $account"; fi
done
for port in 80 443 3306 33060 6379 6380; do
    listeners=$(ss -H -ltn "sport = :$port") || fail 'Cannot inspect listening ports.'
    [[ -z $listeners ]] || fail "Application port $port is already occupied."
done
printf '%s\n' 'PASS: matching early RPM conflict, no application RPMs/data paths detected.'
if [[ $mode == --check ]]; then
    printf '%s\n' 'Nothing changed. After taking a snapshot, use --archive-state if ready to retry.'
    exit 0
fi
archive=$(mktemp -d /var/lib/laravel-rpm-failure.XXXXXXXX)
cp -p -- "$LOG" "$archive/laravel-install.log"
mv -- "$STATE" "$archive/state"
printf 'Incomplete marker and log preserved in %s\n' "$archive"
printf '%s\n' 'No packages or database files removed. Review the current release manifest and run bash install.sh (not --resume); supply the domain and TLS email again.'
