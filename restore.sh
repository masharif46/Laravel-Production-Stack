#!/usr/bin/env bash
# Restore to a private staging tree only. Never overwrite a live site or DB.
set -Eeuo pipefail
umask 077
export LC_ALL=C GOMAXPROCS=2 GOMEMLIMIT=512MiB

if [[ ${1:-} == --version && $# -eq 1 ]]; then
    printf 'Laravel Production Stack v1.2.0\n'
    exit 0
fi
repo=/backup/laravel-restic
key=/root/.laravel-restic-password
parent=/root
fail(){ printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage(){ cat <<'HELP'
Usage: sudo laravel-restore [--repo REPO] [--password-file FILE]
          [--target-parent DIR] [--list|--check|--check-all|--stage ID]
Default: --list of completed backups. --check-all reads all repository data.
--stage ID restores an explicit completed snapshot ID to a NEW private directory
          and checks the SQL gzip and SHA-256 manifests. Does NOT change live data.
Use the README for offline MySQL/application/Valkey recovery. Restic must be installed.
Repository defaults to /backup/laravel-restic. Never share password file.
HELP
}
mode=--list; id=''
while (( $# )); do
 case "$1" in
 --help|-h) usage; exit 0;;
 --repo|--password-file|--target-parent|--stage) opt=$1; shift; (( $# )) || fail "Missing value for $opt"; case $opt in --repo) repo=$1;; --password-file) key=$1;; --target-parent) parent=$1;; --stage) mode=--stage; id=$1;; esac;;
 --list|--check|--check-all) mode=$1;; *) fail 'Unknown option; see --help.';; esac; shift
done
[[ $EUID == 0 ]] || fail 'Run as root.'
[[ $key == /* && -f $key && ! -L $key && $(stat -c '%u:%a' "$key") =~ ^0:(400|600)$ ]] || fail 'Password file must be root-owned, 0400/0600, absolute and non-symlink.'
if [[ $repo == /backup/* ]]; then
 mountpoint -q /backup || fail '/backup is not mounted.'
 [[ $(stat -c %d /backup) != $(stat -c %d /) ]] || fail 'Backup is on root filesystem.'
 if [[ -f /var/lib/laravel-installer/backup-uuid ]]; then
   [[ $(findmnt -n -o UUID --mountpoint /backup) == $(</var/lib/laravel-installer/backup-uuid) ]] || fail 'Backup mount UUID mismatch.'
 fi
fi
exec 9>/run/laravel-maintenance.lock
flock -n 9 || fail 'Another maintenance operation is running.'
unset RESTIC_PASSWORD RESTIC_PASSWORD_COMMAND RESTIC_REPOSITORY RESTIC_REPOSITORY_FILE RESTIC_PASSWORD_FILE
r(){ restic --repo "$repo" --password-file "$key" "$@"; }
case "$mode" in
 --list) r snapshots --tag laravel-stack-v1; exit;;
 --check) r check; exit;;
 --check-all) r check --read-data; exit;;
esac
[[ $id =~ ^[0-9a-f]{8,64}$ ]] || fail 'Supply an explicit hex snapshot ID from --list (not latest).'
[[ $parent == /* && -d $parent && ! -L $parent && $(stat -c %u "$parent") == 0 ]] || fail 'Staging parent must be an existing root-owned absolute directory.'
(( (8#$(stat -c %a "$parent") & 0022) == 0 )) || fail 'Staging parent is writable by other users.'
parent=$(realpath -e "$parent")
[[ $parent != / && $parent != /var/www/laravel && $parent != /var/www/laravel/* && $parent != /var/lib/mysql && $parent != /var/lib/mysql/* && $parent != /var/lib/valkey && $parent != /var/lib/valkey/* ]] || fail 'Choose a separate staging directory.'
if [[ $repo == /* ]]; then [[ $parent != "$repo" && $parent != "$repo/"* ]] || fail 'Do not stage into a repository.'; fi
# Reject pending/incomplete snapshots and ambiguous prefixes.
full=$(r snapshots --tag laravel-stack-v1 --json | python3 -c 'import json,sys; p=sys.argv[1]; ids=[s["id"] for s in json.load(sys.stdin) if s["id"].startswith(p)]; assert len(ids)==1, "ID must match exactly one completed snapshot"; print(ids[0])' "$id")
[[ $full =~ ^[0-9a-f]{64}$ ]] || fail 'Invalid resolved snapshot ID.'
dest=$(mktemp -d "$parent/laravel-restore.XXXXXXXX")
trap 'rc=$?; if ((rc)); then printf "Staging failed; partial private tree: %s\n" "$dest" >&2; fi' EXIT
printf 'Restoring snapshot %s to %s (no live overwrite)\n' "$full" "$dest"
r restore "$full" --target "$dest" --verify
# restic may restore parent metadata; ensure the staging boundary remains private.
chmod 0700 "$dest"
stage="$dest/backup/.laravel-v1-stage"
for f in database.sql.gz db-account.sql durable.rdb inventory.txt SHA256SUMS; do [[ -f $stage/$f && ! -L $stage/$f ]] || fail "Missing backup component: $f"; done
( cd "$stage"; sha256sum -c SHA256SUMS; gzip -t database.sql.gz )
if command -v valkey-check-rdb >/dev/null; then valkey-check-rdb "$stage/durable.rdb" >/dev/null; fi
printf 'Verified staging tree: %s\nDatabase dump: %s/database.sql.gz\nApp files: %s/var/www/laravel\nFollow recovery README; no live services or data changed.\n' "$dest" "$stage" "$dest"
