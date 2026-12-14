#!/usr/bin/env bash
# V1 online encrypted backups. Only installer-owned paths; no filesystem formatting.
set -Eeuo pipefail
umask 077
export LC_ALL=C GOMAXPROCS=2 GOMEMLIMIT=512MiB

if [[ ${1:-} == --version && $# -eq 1 ]]; then
    printf 'Laravel Production Stack v1.2.6\n'
    exit 0
fi
STATE=/var/lib/laravel-installer
MOUNT=/backup
KEY=/root/.laravel-restic-password
REPO=./laravel-restic
STAGE=./.laravel-v1-stage
ROOT_CNF=/root/.laravel-mysql-root.cnf
APP=/var/www/laravel
fail(){ printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage(){ cat <<'HELP'
Usage: sudo laravel-backup [--backup|--maintenance|--list|--check]
Default: online backup to the dedicated /backup Restic repository.
--maintenance  Verify, retain 14 daily/4 weekly/2 monthly (at least 2), prune,
               and verify a random 10% of repository data. Only completed tags.
--list         List completed snapshots. --check checks repository metadata.
Run outside peak traffic. Online SQL/RDB/files are NOT an atomic site snapshot.
Keep the password file separately off-server. No remote backup is automatic.
HELP
}
mode=${1:---backup}
[[ $# -le 1 ]] || fail 'Too many arguments.'
case "$mode" in --help|-h) usage; exit 0;; --backup|--maintenance|--list|--check) ;; *) fail 'Invalid option; see --help.';; esac
[[ $EUID == 0 ]] || fail 'Run as root.'
private_file(){ [[ -f $1 && ! -L $1 && $(stat -c '%u:%a' "$1") =~ ^0:(400|600)$ ]]; }
private_dir(){ [[ -d $1 && ! -L $1 && $(stat -c %u "$1") == 0 ]] && (( (8#$(stat -c %a "$1") & 0022) == 0 )); }
for f in "$STATE/version" "$STATE/backup-uuid" "$KEY"; do private_file "$f" || fail "Missing or unsafe file: $f"; done
[[ $(<"$STATE/version") == 1 ]] || fail 'Not a compatible v1 installation.'
expected=$(<"$STATE/backup-uuid")
[[ $expected =~ ^[A-Za-z0-9-]+$ ]] || fail 'Invalid stored backup UUID.'
private_dir "$MOUNT" && mountpoint -q "$MOUNT" || fail '/backup is not a secure mounted filesystem; refusing to write to root disk.'
[[ $(findmnt -n -o UUID --mountpoint "$MOUNT") == "$expected" ]] || fail '/backup UUID changed; review the mount before continuing.'
cd "$MOUNT"
[[ $(stat -c %d .) != $(stat -c %d /) ]] || fail '/backup is on the root filesystem.'
private_dir "$REPO" && [[ -f $REPO/config && ! -L $REPO/config ]] || fail 'Restic repository missing or unsafe.'
exec 9>/run/laravel-maintenance.lock
flock -n 9 || fail 'Another backup, restore or uninstall operation is running.'
export RESTIC_CACHE_DIR=/var/cache/laravel-restic
unset RESTIC_PASSWORD RESTIC_PASSWORD_COMMAND RESTIC_REPOSITORY RESTIC_REPOSITORY_FILE RESTIC_PASSWORD_FILE
r(){ restic --repo "$REPO" --password-file "$KEY" "$@"; }
case "$mode" in
 --list) r snapshots --tag laravel-stack-v1; exit;;
 --check) r check; exit;;
 --maintenance)
   r snapshots --tag laravel-stack-v1 --json | python3 -c 'import json,sys; a=json.load(sys.stdin); assert a, "No completed snapshots; refusing retention"'
   r check
   r forget --tag laravel-stack-v1 --group-by host --keep-last 2 --keep-daily 14 --keep-weekly 4 --keep-monthly 2
   r prune --max-repack-size 4G
   r check --read-data-subset=10%
   exit;;
esac
private_file "$ROOT_CNF" || fail 'MySQL credentials missing or unsafe.'
[[ -d $APP && ! -L $APP && -f $APP/.env ]] || fail 'Application missing.'
for svc in mysqld.service valkey@durable.service; do systemctl is-active --quiet "$svc" || fail "$svc is not running"; done
# Do not overwrite or silently delete leftover staging after an interrupted job.
[[ ! -e $STAGE && ! -L $STAGE ]] || fail "Previous staging directory remains; inspect /backup/${STAGE#./} with no job running."
free_kb=$(df -Pk . | awk 'END{print $4}')
(( free_kb >= 10485760 )) || fail 'Less than 10 GiB free on backup volume; extend storage or review retention.'
mkdir -m 0700 -- "$STAGE"
cleanup(){ local rc=$?; trap - EXIT; rm -f -- "$STAGE"/{database.sql.gz,db-account.sql,durable.rdb,inventory.txt,SHA256SUMS,restic.json}; rmdir -- "$STAGE" || true; if ((rc)); then printf 'Backup failed (exit %s); prior completed snapshots retained. Inspect journalctl -u laravel-backup.\n' "$rc" >&2; fi; exit "$rc"; }
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
m(){ mysql --defaults-extra-file="$ROOT_CNF" --batch --raw --skip-column-names "$@"; }
# Only transactional tables can be consistently exported online. Avoid DDL while dumping.
[[ $(m -e "SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA='laravel' AND TABLE_TYPE='BASE TABLE' AND ENGINE <> 'InnoDB';") == 0 ]] || fail 'Non-InnoDB tables found: use a maintenance-window export.'
# A single root-only compressed staging file; pipefail catches SQL or gzip failure.
mysqldump --defaults-extra-file="$ROOT_CNF" --single-transaction --quick --skip-lock-tables \
 --no-tablespaces --set-gtid-purged=OFF --routines --events --triggers --hex-blob \
 --skip-add-drop-table laravel | gzip -1 > "$STAGE/database.sql.gz"
gzip -t "$STAGE/database.sql.gz"
[[ -s $STAGE/database.sql.gz ]] || fail 'Empty database backup.'
# Preserve application account definition/grants for review on recovery, not auto-execution.
{ m -e "SHOW CREATE USER 'laravel'@'127.0.0.1';" | cut -f2- | sed 's/$/;/';
  m -e "SHOW GRANTS FOR 'laravel'@'127.0.0.1';" | sed 's/$/;/'; } > "$STAGE/db-account.sql"
# Read the root/Valkey-group config, pass auth in the environment (never argv).
pass=$(awk '$1=="requirepass" {print $2}' /etc/valkey/durable.conf)
[[ $pass =~ ^[0-9a-f]{64}$ ]] || fail 'Unexpected Valkey credential format; review backup integration.'
VALKEYCLI_AUTH="$pass" timeout 900 /usr/local/bin/valkey-cli -h 127.0.0.1 -p 6379 --rdb "$STAGE/durable.rdb"
unset pass
[[ -s $STAGE/durable.rdb ]] || fail 'Empty durable RDB.'
/usr/local/bin/valkey-check-rdb "$STAGE/durable.rdb" >/dev/null
{
 printf 'Backup format: V1\nUTC: %s\nHost: %s\nDatabase: laravel\n' "$(date -u -Is)" "$(hostname)"
 m -e 'SELECT VERSION();'
 /usr/local/bin/valkey-server --version
 rpm -qa | sort
 printf '\nFilesystem mounts:\n'; findmnt -rn -o TARGET,SOURCE,FSTYPE
 printf '\nSELinux local contexts:\n'; semanage fcontext -l -C || true
} > "$STAGE/inventory.txt"
( cd "$STAGE"; sha256sum database.sql.gz db-account.sql durable.rdb inventory.txt > SHA256SUMS; sha256sum -c SHA256SUMS )
# Never back up the password that unlocks this repository into the same repository.
# Local uploads and code are included; volatile framework cache/log files excluded.
paths=(/backup/.laravel-v1-stage/database.sql.gz /backup/.laravel-v1-stage/db-account.sql /backup/.laravel-v1-stage/durable.rdb /backup/.laravel-v1-stage/inventory.txt /backup/.laravel-v1-stage/SHA256SUMS "$APP" "$STATE" "$ROOT_CNF" /etc/nginx /etc/php.ini /etc/php.d /etc/php-fpm.conf /etc/php-fpm.d /etc/my.cnf /etc/my.cnf.d /etc/valkey /etc/firewalld /etc/sysctl.d/99-laravel-valkey.conf /etc/systemd/system /etc/logrotate.d/laravel-traffic)
for p in /etc/letsencrypt /var/lib/laravel-reports/daily /etc/laravel-monitoring /etc/grafana/provisioning /etc/crowdsec /usr/local/sbin/laravel-backup /usr/local/sbin/laravel-restore; do [[ ! -e $p ]] || paths+=("$p"); done
# A failed/incomplete restic snapshot is marked pending, never promoted or selected by default.
r backup --host laravel-prod-v1 --tag pending-v1 --json \
 --exclude "$APP/storage/logs/**" --exclude "$APP/storage/framework/cache/**" \
 --exclude "$APP/storage/framework/views/**" --exclude "$APP/bootstrap/cache/**" \
 --exclude "$APP/node_modules/**" --exclude "$APP/.git/**" \
 --exclude /etc/systemd/system/multi-user.target.wants --exclude /etc/systemd/system/timers.target.wants \
 "${paths[@]}" > "$STAGE/restic.json"
id=$(python3 - "$STAGE/restic.json" <<'PY'
import json,sys
items=[json.loads(l) for l in open(sys.argv[1]) if l.strip()]
ids=[x['snapshot_id'] for x in items if x.get('message_type')=='summary' and x.get('snapshot_id')]
assert len(ids)==1, 'Missing/ambiguous restic snapshot ID'
print(ids[0])
PY
)
[[ $id =~ ^[0-9a-f]{8,64}$ ]] || fail 'Unexpected snapshot ID.'
r check
r tag --add laravel-stack-v1 --remove pending-v1 "$id"
printf 'Completed encrypted snapshot; list with laravel-backup --list.\n'
