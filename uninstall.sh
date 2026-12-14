#!/usr/bin/env bash
# Matching uninstaller for install.sh (dedicated AlmaLinux 10 host).
# Default is a read-only plan. --uninstall stops services and removes the stack.
# --purge-data additionally removes local data, after a checked cold archive.
# --clean-reset is an explicit disposable-host reset WITHOUT a new archive.
# No arbitrary paths, database SQL drops, firewall flush, or OS rollback.
set -Eeuo pipefail
umask 077
export LC_ALL=C

if [[ ${1:-} == --version && $# -eq 1 ]]; then
    printf 'Laravel Production Stack v1.2.7\n'
    exit 0
fi

STATE=/var/lib/laravel-installer
APP=/var/www/laravel
ROOT_CNF=/root/.laravel-mysql-root.cnf
BACKUP_PARENT=/backup
apply=0 purge=0 tools=0 partial=0 yes=0 purge_cert=0 clean_reset=0
expected_uuid= backup_dir_given=0
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
usage() {
    cat <<'EOF'
Uninstall Laravel Production Stack v1.2.7 (AlmaLinux 10, dedicated server only)

  sudo bash uninstall.sh [options]

  --dry-run             Show the removal plan only (default).
  --uninstall           Stop/disable the stack, create a cold backup, remove it.
                        Preserve website, MySQL/Valkey data, reports and state.
  --purge-data          With --uninstall: also delete local application, database,
                        Valkey, traffic/monitoring data and dedicated accounts.
                        Keep the verified backup. This is destructive.
  --remove-shared-tools With --uninstall: also remove Node.js, npm, Composer,
                        GoAccess, Certbot and its Cloudflare DNS plugin.
                        Only use if no other applications depend on them.
  --purge-certificate   With --uninstall --purge-data: use Certbot to delete the
                        exact installed domain's local certificate lineage and
                        remove the copied DNS credentials. Does not revoke it.
  --clean-reset         Dedicated disposable server only: implies --purge-data,
                        --remove-shared-tools, --purge-certificate, --allow-partial.
                        No new cold archive; deletes known old Laravel backups
                        and their local password, plus the dedicated Restic RPM.
                        Requires exact typed confirmation even with --yes.
                        /backup must be the verified separate filesystem.
  --backup-uuid UUID    For --clean-reset when installer has no recorded UUID;
                        must match mounted /backup. Never overrides a mismatch.
  --allow-partial       Allow a failed/unfinished v1 installation with its
                        installer state directory but no completion marker.
  --backup-dir DIR      Existing root-owned, non-group/world-writable directory
                        outside the removal targets (default /backup, must be mounted).
  --yes                 Skip the DNF transaction prompt (review dry-run first).
  -h, --help            Show help.

Examples:
  sudo bash uninstall.sh
  sudo bash uninstall.sh --uninstall
  sudo bash uninstall.sh --uninstall --purge-data --remove-shared-tools
  sudo bash uninstall.sh --dry-run --clean-reset
  sudo bash uninstall.sh --uninstall --clean-reset

Run only on a dedicated v1 server. Uninstallation causes downtime. Take a VPS
snapshot first. The installer records a V1 marker but not a complete pre-install inventory;
confirm that this is your V1 server, not a shared host. This does not restore the pre-installation OS, remove external
Cloudflare/DNS/provider settings, or undo existing SSH/firewalld rules.
If a backup or removal step fails, the site may remain stopped; inspect the error.
EOF
}
fail() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
warn() { printf 'WARNING: %s\n' "$*" >&2; }
step() { printf '\n[%s] %s\n' "$(date -Is)" "$*"; }
seen_dry=0
while (( $# )); do
    case $1 in
        --dry-run) seen_dry=1;;
        --uninstall) apply=1;;
        --purge-data) purge=1;;
        --remove-shared-tools) tools=1;;
        --purge-certificate) purge_cert=1;;
        --clean-reset) clean_reset=1;;
        --backup-uuid) shift; (( $# )) || fail '--backup-uuid needs a UUID'; expected_uuid=$1;;
        --allow-partial) partial=1;;
        --yes) yes=1;;
        --backup-dir) shift; (( $# )) || fail '--backup-dir needs a directory'; BACKUP_PARENT=$1; backup_dir_given=1;;
        -h|--help) usage; exit 0;;
        *) fail "Unknown option: $1 (use --help)";;
    esac
    shift
done
(( !(seen_dry && apply) )) || fail 'Choose --dry-run or --uninstall, not both.'
if (( clean_reset )); then
    (( !backup_dir_given )) || fail '--clean-reset cannot be combined with --backup-dir.'
    purge=1; tools=1; purge_cert=1; partial=1
else
    [[ -z $expected_uuid ]] || fail '--backup-uuid requires --clean-reset.'
fi
(( !purge_cert || purge )) || fail '--purge-certificate requires --purge-data.'
# Dry run may include purge/tool flags to preview a destructive plan.
[[ $EUID -eq 0 ]] || fail 'Run with sudo (root is required to inspect the install).'
# shellcheck disable=SC1091
source /etc/os-release
[[ ${ID:-} == almalinux && ${VERSION_ID%%.*} == 10 ]] || fail 'This uninstaller targets AlmaLinux 10 only.'
[[ -d /run/systemd/system ]] || fail 'Run on a booted systemd host, not a chroot.'
[[ -d $STATE && ! -L $STATE && $(stat -c %u "$STATE") == 0 ]] || fail 'Trusted installer state directory not found. Refusing to guess ownership.'
private_root_file() {
    [[ -f $1 && ! -L $1 && $(stat -c %u "$1") == 0 ]] || return 1
    (( (8#$(stat -c %a "$1") & 0022) == 0 ))
}
state_mode=$(stat -c %a "$STATE")
(( (8#$state_mode & 0022) == 0 )) || fail 'Installer state directory is writable by non-root.'
private_root_file "$STATE/version" && [[ $(<"$STATE/version") == 1 ]] || fail 'V1 ownership marker missing; use the correct version uninstaller.'
DOMAIN=''
if [[ -f $STATE/complete && ! -L $STATE/complete ]]; then
    private_root_file "$STATE/complete" || fail 'Untrusted completion marker.'
    DOMAIN=$(<"$STATE/complete")
    [[ ${#DOMAIN} -le 253 && $DOMAIN =~ ^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$ ]] || fail 'Invalid domain in installer state.'
else
    [[ ! -e $STATE/complete && ! -L $STATE/complete ]] || fail 'Unsafe completion marker.'
    (( partial )) || fail 'No completion marker. If this is a failed v1 install, use --allow-partial.'
    if (( clean_reset )); then
        private_root_file "$STATE/domain" || fail 'Missing trusted recorded domain for partial clean reset.'
        DOMAIN=$(<"$STATE/domain")
        [[ ${#DOMAIN} -le 253 && $DOMAIN =~ ^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$ ]] || fail 'Invalid recorded domain.'
        warn 'Partial reset: using the trusted recorded domain; only known paths/packages are selected.'
    else
        warn 'Partial installation: only known paths/packages will be considered; certificate deletion is not available.'
    fi
fi
(( !purge_cert )) || [[ -n $DOMAIN ]] || fail 'Cannot identify the certificate lineage safely.'
for cmd in systemctl rpm dnf tar gzip sha256sum realpath stat flock findmnt mountpoint pgrep; do
    command -v "$cmd" >/dev/null || fail "Missing required command: $cmd"
done

exists() { [[ -e $1 || -L $1 ]]; }
any_exists() { local p; for p in "$@"; do if exists "$p"; then return 0; fi; done; return 1; }
monitor=0 crowd=0 origin=0
if any_exists /etc/yum.repos.d/laravel-grafana.repo /etc/laravel-monitoring /var/lib/laravel-monitoring /etc/systemd/system/system-laravelmonitoring.slice /etc/systemd/system/grafana-server.service.d/laravel.conf; then monitor=1; fi
if any_exists /etc/yum.repos.d/laravel-crowdsec.repo /etc/crowdsec/acquis.d/laravel.yaml /etc/systemd/system/crowdsec.service.d/laravel-resources.conf "$STATE/crowdsec-acquisition-backup"; then crowd=1; fi
# If a previous data-preserving uninstall removed the optional package markers,
# retain module ownership evidence for a subsequent explicit purge.
if [[ -f $STATE/uninstall-components && ! -L $STATE/uninstall-components && $(stat -c %u "$STATE/uninstall-components") == 0 ]]; then
    if grep -Fxq 'monitor=1' "$STATE/uninstall-components"; then monitor=1; fi
    if grep -Fxq 'crowd=1' "$STATE/uninstall-components"; then crowd=1; fi
fi
if any_exists /etc/nginx/cloudflare/origin-only /etc/systemd/system/laravel-origin-firewall.service; then origin=1; fi
if command -v nft >/dev/null && nft list table inet laravel_origin >/dev/null 2>&1; then
    (( origin )) || fail 'Origin table exists without installer ownership markers. Inspect manually.'
fi

# Exact service names from v1; stop timers before jobs and web/queue writers.
timers=(laravel-backup.timer laravel-backup-maintenance.timer laravel-security-update.timer laravel-traffic-report.timer laravel-crawler-refresh.timer laravel-cloudflare-refresh.timer laravel-certbot.timer laravel-service-metrics.timer laravel-scheduler.timer)
services=(laravel-backup.service laravel-backup-maintenance.service laravel-security-update.service laravel-traffic-report.service laravel-crawler-refresh.service laravel-cloudflare-refresh.service laravel-certbot.service laravel-service-metrics.service nginx.service laravel-queue.service laravel-queue-secondary.service laravel-scheduler.service php-fpm.service)
if (( monitor )); then services+=(grafana-server.service laravel-alloy.service laravel-loki.service laravel-prometheus.service alloy.service loki.service); fi
if (( crowd )); then services+=(crowdsec.service); fi
services+=(valkey@cache.service valkey@durable.service mysqld.service laravel-origin-firewall.service)
if (( tools )); then timers+=(certbot.timer certbot-renew.timer); fi

# Avoid broad package wildcards and automatic orphan cleanup. DNF may still
# remove dependent packages; its transaction must be reviewed on a shared host.
candidates=(nginx mysql-community-server mysql-community-client mysql-community-client-plugins mysql-community-common mysql-community-libs mysql-community-icu-data-files mysql84-community-release php php-cli php-fpm php-common php-mysqlnd php-mbstring php-xml php-gd php-intl php-bcmath php-process php-soap php-opcache php-pecl-zip php-pecl-redis6 php-pecl-imagick)
if (( monitor )); then candidates+=(grafana loki alloy); fi
if (( crowd )); then candidates+=(crowdsec); fi
if (( tools )); then candidates+=(nodejs npm goaccess certbot python3-certbot python3-certbot-dns-cloudflare); fi
if (( clean_reset )); then candidates+=(restic); fi
packages=()
for p in "${candidates[@]}"; do if rpm -q "$p" >/dev/null 2>&1; then packages+=("$p"); fi; done

# Only known custom files; no glob-based deletion.
unit_files=()
for u in "${timers[@]}" "${services[@]}"; do
    case $u in laravel-* ) unit_files+=("/etc/systemd/system/$u");; esac
done
unit_files+=(/etc/systemd/system/valkey@.service /etc/systemd/system/nginx.service.d/laravel-origin.conf /etc/systemd/system/nginx.service.d/laravel-performance.conf /etc/systemd/system/nginx.service.d/laravel-runtime.conf)
custom=(
    "${unit_files[@]}"
    /etc/nginx/conf.d/00-laravel-default.conf /etc/nginx/conf.d/10-laravel-default.conf /etc/nginx/conf.d/00-laravel-tls-default.conf
    /etc/nginx/conf.d/01-laravel-traffic.conf /etc/nginx/conf.d/laravel.conf
    /etc/nginx/snippets/laravel-app.conf /etc/nginx/snippets/laravel-acme.conf
    /etc/nginx/snippets/laravel-aop.conf /etc/nginx/snippets/laravel-traffic.conf
    /etc/nginx/snippets/laravel-rate-limit.conf /etc/nginx/cloudflare
    /etc/php-fpm.d/laravel.conf /etc/php.d/99-laravel.ini
    /etc/my.cnf.d/90-laravel.cnf /etc/sysctl.d/99-laravel-valkey.conf
    /etc/logrotate.d/laravel-traffic /etc/letsencrypt/renewal-hooks/deploy/reload-nginx-laravel
    /etc/yum.repos.d/nginx-laravel.repo /etc/pki/rpm-gpg/RPM-GPG-KEY-nginx-laravel
    /usr/local/bin/valkey-server /usr/local/bin/valkey-cli /usr/local/bin/valkey-benchmark
    /usr/local/bin/valkey-check-aof /usr/local/bin/valkey-check-rdb
    /usr/local/sbin/laravel-traffic /usr/local/sbin/laravel-traffic-report /usr/local/sbin/laravel-crawler-refresh
    /usr/local/sbin/laravel-origin-firewall /usr/local/sbin/laravel-cloudflare-refresh
    /usr/local/sbin/laravel-backup /usr/local/sbin/laravel-restore
)
if (( monitor )); then custom+=(/etc/systemd/system/system-laravelmonitoring.slice /etc/systemd/system/grafana-server.service.d/laravel.conf /etc/grafana/provisioning/datasources/laravel.yml /etc/grafana/provisioning/dashboards/laravel.yml /etc/yum.repos.d/laravel-grafana.repo /usr/local/bin/prometheus /usr/local/bin/promtool /usr/local/sbin/laravel-service-metrics); fi
if (( crowd )); then custom+=(/etc/systemd/system/crowdsec.service.d/laravel-resources.conf /etc/crowdsec/acquis.d/laravel.yaml /etc/yum.repos.d/laravel-crowdsec.repo); fi
if (( tools )); then
    custom+=(/usr/local/bin/composer)
    # Only remove the dedicated Node distribution and its exact managed links.
    if exists /opt/laravel-node; then
        [[ -d /opt/laravel-node && ! -L /opt/laravel-node && $(stat -c %u /opt/laravel-node) == 0 ]] || fail 'Unsafe dedicated Node.js directory.'
        node_mounts=$(findmnt -rn -o TARGET) || fail 'Cannot inspect Node.js mountpoints.'
        while IFS= read -r m; do [[ $m != /opt/laravel-node && $m != /opt/laravel-node/* ]] || fail "Mounted Node.js directory: $m"; done <<< "$node_mounts"
        custom+=(/opt/laravel-node)
    fi
    for tool in node npm npx; do
        link="/usr/local/bin/$tool"
        if [[ -L $link && $(readlink "$link") == "/opt/laravel-node/bin/$tool" ]]; then custom+=("$link"); fi
    done
fi

# These paths are retained unless --purge-data. Preserve service credentials
# alongside the cold data so a restore does not silently lose encryption keys.
data=("$APP" /var/lib/laravel-app /var/lib/laravel-build /var/lib/mysql /var/lib/valkey /etc/valkey "$ROOT_CNF" /var/log/mysqld.log /var/log/nginx /var/log/php-fpm /var/cache/nginx /var/log/laravel-traffic /var/lib/laravel-reports /var/lib/laravel-crawler-ips /var/log/laravel-install.log /etc/nginx /etc/php-fpm.d /var/cache/laravel-restic)
if (( monitor )); then data+=(/etc/laravel-monitoring /var/lib/laravel-monitoring /var/lib/grafana /var/log/grafana /etc/grafana /etc/alloy /etc/loki /var/lib/alloy /var/lib/loki /root/.laravel-grafana.env); fi
if (( crowd )); then data+=(/etc/crowdsec /var/lib/crowdsec /var/log/crowdsec.log /var/log/crowdsec_api.log); fi
if (( clean_reset )); then data+=(/var/lib/mysql-keyring); fi
# Certificate paths are never removed by raw rm; Certbot manages its lineage.
cert_paths=(/etc/letsencrypt/laravel-secrets)
if [[ -n $DOMAIN ]]; then cert_paths+=("/etc/letsencrypt/live/$DOMAIN" "/etc/letsencrypt/archive/$DOMAIN" "/etc/letsencrypt/renewal/$DOMAIN.conf"); fi
backup_candidates=("${data[@]}" "${custom[@]}" "${cert_paths[@]}" "$STATE" /root/.laravel-restic-password /etc/my.cnf /etc/my.cnf.d /etc/php.ini /etc/php.d /etc/php-fpm.conf /etc/yum.repos.d /etc/firewalld /etc/letsencrypt/accounts /var/lib/letsencrypt/.well-known/acme-challenge)
# Do not silently back up just a symlink instead of an external data directory.
for p in "$APP" /var/lib/mysql /var/lib/valkey /var/lib/laravel-monitoring /var/lib/grafana /var/lib/crowdsec; do
    [[ ! -L $p ]] || fail "Data directory is a symlink: $p. Back it up and handle it manually."
done

# Canonical, secure destination, never inside a path that may be removed.
[[ $BACKUP_PARENT == /* && -d $BACKUP_PARENT && ! -L $BACKUP_PARENT ]] || fail 'Backup directory must be an existing absolute directory, not a symlink.'
BACKUP_PARENT=$(realpath -e -- "$BACKUP_PARENT")
if [[ $BACKUP_PARENT == /backup || $BACKUP_PARENT == /backup/* ]]; then
    mountpoint -q /backup || fail '/backup must be mounted; refusing root filesystem fallback.'
    [[ $(stat -c %d /backup) != $(stat -c %d /) ]] || fail 'Backup filesystem is root disk.'
    if [[ -e $STATE/backup-uuid || -L $STATE/backup-uuid ]]; then private_root_file "$STATE/backup-uuid" || fail 'Untrusted backup UUID marker.'; [[ $(findmnt -n -o UUID --mountpoint /backup) == $(<"$STATE/backup-uuid") ]] || fail 'Backup mount UUID mismatch.'; fi
fi
[[ $BACKUP_PARENT != /backup/laravel-restic && $BACKUP_PARENT != /backup/laravel-restic/* && $BACKUP_PARENT != /backup/.laravel-v1-stage && $BACKUP_PARENT != /backup/.laravel-v1-stage/* ]] || fail 'Cold backup cannot be stored inside the Restic repository/staging directory.' 
[[ $(stat -c %u "$BACKUP_PARENT") == 0 ]] || fail 'Backup directory must be owned by root.'
mode=$(stat -c %a "$BACKUP_PARENT")
(( (8#$mode & 0022) == 0 )) || fail 'Backup directory must not be group/world writable.'
for p in "${backup_candidates[@]}"; do
    [[ $BACKUP_PARENT != "$p" && $BACKUP_PARENT != "$p/"* ]] || fail "Backup directory is inside a removal or archive target: $p"
done
# Clean reset requires a verified disk even on a partial/no-backup install.
# Never sweep /backup or delete any path chosen by an argument.
reset_targets=()
check_reset_disk() {
    local actual recorded=''
    [[ -d /backup && ! -L /backup && $(realpath -e /backup) == /backup ]] || fail 'Unsafe /backup path.'
    [[ $(stat -c %u /backup) == 0 ]] || fail 'Backup mount must be root-owned.'
    (( (8#$(stat -c %a /backup) & 0022) == 0 )) || fail 'Backup mount writable by non-root.'
    mountpoint -q /backup || fail 'Clean reset requires mounted /backup.'
    [[ $(stat -c %d /backup) != $(stat -c %d /) ]] || fail 'Backup is on root filesystem.'
    actual=$(findmnt -n -o UUID --mountpoint /backup) || fail 'Cannot read backup UUID.'
    [[ $actual =~ ^[A-Za-z0-9-]+$ ]] || fail 'Missing or invalid backup UUID.'
    if exists "$STATE/backup-uuid"; then
        private_root_file "$STATE/backup-uuid" || fail 'Untrusted backup UUID marker.'
        recorded=$(<"$STATE/backup-uuid")
        [[ $recorded == "$actual" ]] || fail 'Recorded backup UUID mismatch.'
    fi
    [[ -n $recorded || -n $expected_uuid ]] || fail 'No recorded UUID; verify lsblk/findmnt and supply --backup-uuid UUID.'
    [[ -z $expected_uuid || $expected_uuid == "$actual" ]] || fail 'Supplied backup UUID mismatch.'
    printf 'Verified reset backup UUID: %s\n' "$actual"
}
assert_reset_target() {
    local p=$1 m mounts
    [[ ! -L $p ]] || fail "Reset target is a symlink: $p"
    exists "$p" || return 0
    [[ $(stat -c %u "$p") == 0 ]] || fail "Reset target not root-owned: $p"
    [[ $(realpath -e -- "$p") == "$p" ]] || fail "Noncanonical reset target: $p"
    if [[ $p == /root/.laravel-restic-password ]]; then
        private_root_file "$p" || fail 'Unsafe Restic password file.'
    else
        [[ -d $p ]] || fail "Expected reset directory: $p"
        (( (8#$(stat -c %a "$p") & 0022) == 0 )) || fail "Reset directory writable by non-root: $p"
    fi
    mounts=$(findmnt -rn -o TARGET) || fail 'Cannot inspect mounts.'
    while IFS= read -r m; do
        [[ $m != "$p" && $m != "$p/"* ]] || fail "Mounted reset target: $m"
    done <<< "$mounts"
}
plan_reset_targets() {
    local p name
    reset_targets=()
    check_reset_disk
    # Match only the names produced by this project's mktemp calls.
    for p in /backup/laravel-uninstall-*; do
        exists "$p" || continue
        name=${p##*/}
        [[ $name =~ ^laravel-uninstall-[0-9]{8}T[0-9]{6}Z\.[A-Za-z0-9]{8}$ ]] || fail "Unexpected backup name: $p; review manually."
        reset_targets+=("$p")
    done
    for p in /var/lib/laravel-{rpm,security,nginx}-failure.*; do
        exists "$p" || continue
        name=${p##*/}
        [[ $name =~ ^laravel-(rpm|security|nginx)-failure\.[A-Za-z0-9]{8}$ ]] || fail "Unexpected recovery archive: $p"
        reset_targets+=("$p")
    done
    for p in /backup/laravel-restic /backup/.laravel-v1-stage /root/.laravel-restic-password; do
        if exists "$p"; then reset_targets+=("$p"); fi
    done
    for p in "${reset_targets[@]}"; do assert_reset_target "$p"; done
}
if (( clean_reset )); then
    plan_reset_targets
    # Certbot must manage any existing lineage. Do not guess an orphan lineage.
    if any_exists "/etc/letsencrypt/live/$DOMAIN" "/etc/letsencrypt/archive/$DOMAIN" "/etc/letsencrypt/renewal/$DOMAIN.conf"; then
        [[ -f /etc/letsencrypt/renewal/$DOMAIN.conf && ! -L /etc/letsencrypt/renewal/$DOMAIN.conf ]] || fail 'Orphan certificate files; review manually before clean reset.'
    fi
fi
if (( purge )); then
    # Refuse mounted data/config trees rather than deleting external volumes.
    mounts=$(findmnt -rn -o TARGET) || fail 'Cannot inspect mountpoints.'
    for p in "${data[@]}" "$STATE"; do
        if [[ -d $p ]]; then
            [[ ! -L $p ]] || fail "Purge target is a symlink: $p"
            while IFS= read -r m; do
                [[ $m != "$p" && $m != "$p/"* ]] || fail "Mounted filesystem at/below purge target $p: $m. Handle it manually."
            done <<< "$mounts"
        fi
    done
fi
if (( purge_cert )) && [[ -e /etc/letsencrypt/renewal/$DOMAIN.conf ]]; then command -v certbot >/dev/null || fail 'Certbot is needed to delete the local certificate lineage.'; fi

step 'Removal plan (dedicated v1 host only)'
printf 'Domain: %s\nCrowdSec detected: %s\nMonitoring detected: %s\nOrigin firewall detected: %s\nBackup parent: %s\n' "${DOMAIN:-unknown/partial}" "$crowd" "$monitor" "$origin" "$BACKUP_PARENT"
printf '\nServices/timers considered (missing units skipped):\n'; printf '  %s\n' "${timers[@]}" "${services[@]}"
printf '\nInstalled RPMs explicitly selected for removal:\n'
if (( ${#packages[@]} )); then printf '  %s\n' "${packages[@]}"; else printf '  (none)\n'; fi
printf '\nCustom files/binaries removed if present:\n'; for p in "${custom[@]}"; do if exists "$p"; then printf '  %s\n' "$p"; fi; done
if (( purge )); then
    if (( clean_reset )); then printf '\nPURGE: local data/configuration removed WITHOUT a new backup:\n'; else printf '\nPURGE: local data/configuration removed AFTER backup:\n'; fi; for p in "${data[@]}" "$STATE"; do if exists "$p"; then printf '  %s\n' "$p"; fi; done
else
    printf '\nPreserve website, database, Valkey, reports, credentials and installer state.\n'
fi
if (( purge_cert )); then printf 'Delete local certificate lineage: %s (no revocation).\n' "$DOMAIN"; else printf 'Keep local certificate lineage and copied Cloudflare credentials.\n'; fi
if (( !tools )); then printf 'Keep shared tools: Composer, Node.js/npm, GoAccess, Certbot and DNS plugin.\n'; fi
if (( clean_reset )); then
    printf '\nCLEAN RESET: NO NEW BACKUP. Permanently delete the following existing backup/recovery paths:\n'
    if (( ${#reset_targets[@]} )); then printf '  %s\n' "${reset_targets[@]}"; else printf '  (none)\n'; fi
    printf 'Preserve /backup mount, filesystem and unrelated files. No secure disk erase.\n'
else
    printf 'Always preserve /backup/laravel-restic, /backup mount and /root/.laravel-restic-password; Restic RPM retained.\n'
fi
printf 'Keep SELinux enforcement, SSH, firewalld and its existing zone rules, OS updates, shared dependencies/repositories.\n'
warn 'DNF may remove dependent packages. V1 does not record a complete pre-install package or configuration inventory.'
if (( !apply )); then printf '\nDRY RUN: no changes made. Add --uninstall to execute this plan.\n'; exit 0; fi

# Confirmation comes before stopping any service or creating any archive.
if (( clean_reset )); then
    printf '\nWARNING: This destroys the site, database and selected backups WITHOUT a new backup.\n'
    printf 'Type DELETE LARAVEL DATA AND BACKUPS to continue: '
    IFS= read -r confirmation || fail 'Confirmation not received; nothing changed.'
    [[ $confirmation == 'DELETE LARAVEL DATA AND BACKUPS' ]] || fail 'Confirmation did not match; nothing changed.'
fi
# Lock only on actual execution; dry run does not create files.
install -d -m 0700 /run/laravel-provision
[[ ! -L /run/laravel-provision && $(stat -c '%u:%a' /run/laravel-provision) == 0:700 ]] || fail 'Untrusted installer lock directory.'
exec 7>/run/laravel-provision/install.lock
flock -n 7 || fail 'An installer is running; retry after completion.'
# Recheck the ownership marker after obtaining the provisioning lock.
private_root_file "$STATE/version" && [[ $(<"$STATE/version") == 1 ]] || fail 'Installer state changed; preview again.'
if (( clean_reset )); then
    if private_root_file "$STATE/complete"; then current_domain=$(<"$STATE/complete"); else private_root_file "$STATE/domain" || fail 'Recorded domain changed.'; current_domain=$(<"$STATE/domain"); fi
    [[ $current_domain == "$DOMAIN" ]] || fail 'Recorded domain changed; preview again.'
    check_reset_disk
    for p in "${reset_targets[@]}"; do assert_reset_target "$p"; done
fi
exec 9>/run/laravel-maintenance.lock
flock -n 9 || fail 'A backup, restore, update or uninstall is running; retry after completion.'
BACKUP=''
phase=initialization
trap 'rc=$?; if (( rc != 0 )); then printf "\nUninstall stopped (exit %s, phase %s). Services may remain stopped. Backup directory: %s\n" "$rc" "$phase" "${BACKUP:-not created}" >&2; fi' EXIT
phase=archive-preparation
if (( !clean_reset )); then
step 'Creating private backup directory and recording system state'
BACKUP=$(mktemp -d -- "$BACKUP_PARENT/laravel-uninstall-$(date -u +%Y%m%dT%H%M%SZ).XXXXXXXX")
chmod 0700 "$BACKUP"
printf '%s\n' "${packages[@]}" > "$BACKUP/selected-packages.txt"
rpm -qa | sort > "$BACKUP/installed-rpms-before.txt"
systemctl list-unit-files --no-pager > "$BACKUP/units-before.txt"
if command -v firewall-cmd >/dev/null; then firewall-cmd --list-all-zones > "$BACKUP/firewall-runtime.txt" 2>&1 || true; firewall-cmd --permanent --list-all-zones > "$BACKUP/firewall-permanent.txt" 2>&1 || true; fi
if (( origin )) && command -v nft >/dev/null; then nft list table inet laravel_origin > "$BACKUP/origin-firewall.nft" 2>/dev/null || true; fi
if command -v semanage >/dev/null; then semanage fcontext -l -C > "$BACKUP/selinux-local-contexts.txt" 2>&1 || true; fi
if command -v getsebool >/dev/null; then getsebool httpd_can_network_connect > "$BACKUP/selinux-boolean.txt" 2>&1 || true; fi
if command -v sysctl >/dev/null; then sysctl vm.overcommit_memory net.core.somaxconn vm.swappiness > "$BACKUP/sysctl-before.txt" 2>&1 || true; fi
for u in laravel valkey laravel-monitor laravel-build mysql nginx; do getent passwd "$u" >> "$BACKUP/accounts.txt" || true; done
fi

stop_unit() {
    local unit=$1 loaded enabled state pid
    loaded=$(systemctl show "$unit" -p LoadState --value 2>/dev/null || true)
    [[ -n $loaded && $loaded != not-found ]] || return 0
    printf 'Stopping %s\n' "$unit"
    systemctl stop "$unit"
    state=$(systemctl show "$unit" -p ActiveState --value)
    [[ $state == inactive || $state == failed ]] || fail "$unit did not stop (state: $state)"
    pid=$(systemctl show "$unit" -p MainPID --value)
    [[ -z $pid || $pid == 0 ]] || fail "$unit still has a main process."
    enabled=$(systemctl is-enabled "$unit" 2>/dev/null || true)
    case $enabled in enabled|linked) systemctl disable "$unit";; enabled-runtime|linked-runtime) systemctl disable --runtime "$unit";; esac
}
phase=stop-services
if (( clean_reset )); then step 'Stopping timers, website, workers and databases for clean reset'; else step 'Stopping timers, website, workers and databases for a cold backup'; fi
for u in "${timers[@]}" "${services[@]}"; do stop_unit "$u"; done
if (( monitor )); then stop_unit system-laravelmonitoring.slice; fi
# Catch separately started database processes before archiving their files.
if command -v pgrep >/dev/null; then
    for proc in mysqld valkey-server; do if pgrep -x "$proc" >/dev/null; then fail "Database process still running: $proc. Stop it safely before retrying."; fi; done
fi

phase=cold-archive
if (( !clean_reset )); then
# Deduplicate and omit children of already selected directories (no symlink
# dereference). GNU tar preserves UID/GID, permissions, ACLs and xattrs.
backup_paths=()
for p in "${backup_candidates[@]}"; do
    exists "$p" || continue
    covered=0
    for parent in "${backup_candidates[@]}"; do
        if [[ $parent != "$p" && $p == "$parent/"* && -d $parent && ! -L $parent ]]; then covered=1; break; fi
    done
    (( !covered )) || continue
    duplicate=0
    for parent in "${backup_paths[@]}"; do if [[ $parent == "$p" ]]; then duplicate=1; break; fi; done
    (( duplicate )) || backup_paths+=("$p")
done
(( ${#backup_paths[@]} )) || fail 'No backup targets found.'
printf '%s\n' "${backup_paths[@]}" > "$BACKUP/backup-paths.txt"
step 'Creating and checking cold archive (includes credentials; keep private)'
tar --create --gzip --acls --xattrs --selinux --numeric-owner --file="$BACKUP/laravel.tar.gz.part" -C / -- "${backup_paths[@]#/}"
gzip -t "$BACKUP/laravel.tar.gz.part"
tar --list --gzip --file="$BACKUP/laravel.tar.gz.part" > "$BACKUP/archive-contents.txt"
mv -- "$BACKUP/laravel.tar.gz.part" "$BACKUP/laravel.tar.gz"
( cd "$BACKUP"; sha256sum laravel.tar.gz > SHA256SUMS; sha256sum -c SHA256SUMS )
printf 'Backup archive verified: %s/laravel.tar.gz\n' "$BACKUP"
else
    step 'Explicit clean reset: skipping new cold archive'
fi
# Save only flags, not shell code or secrets; never source this file.
[[ ! -L $STATE/uninstall-components ]] || fail 'Unexpected symlink for module marker.'
printf 'monitor=%s\ncrowd=%s\n' "$monitor" "$crowd" > "$STATE/uninstall-components"

# Remove packages before deleting directories. Do not auto-accept an enlarged
# dependency transaction unless the caller explicitly requested --yes.
phase=certificate
if (( purge_cert )) && [[ -e /etc/letsencrypt/renewal/$DOMAIN.conf ]]; then
    step 'Deleting only the named local Certbot certificate (not revoking it)'
    certbot delete --cert-name "$DOMAIN" --non-interactive
    if any_exists "/etc/letsencrypt/live/$DOMAIN" "/etc/letsencrypt/archive/$DOMAIN" "/etc/letsencrypt/renewal/$DOMAIN.conf"; then fail 'Certificate lineage remains after Certbot deletion.'; fi
fi
phase=packages
if (( ${#packages[@]} )); then
    step 'Removing selected RPM packages (review the DNF transaction)'
    flags=(--setopt=clean_requirements_on_remove=False)
    if (( yes )); then flags+=(-y); fi
    dnf "${flags[@]}" remove "${packages[@]}"
    for p in "${packages[@]}"; do if rpm -q "$p" >/dev/null 2>&1; then fail "RPM remains installed: $p. No explicit data purge performed."; fi; done
fi

phase=configuration
step 'Removing installer-owned units, configuration files and source-built binaries'
# Some optional packages may leave files behind after rpm removal.
# No rm -rf glob. Only the explicitly managed Cloudflare and Node directories
# may be recursively removed after mount checks.
for p in "${custom[@]}"; do
    if [[ $p == /etc/nginx/cloudflare || $p == /opt/laravel-node ]]; then
        if [[ -d $p && ! -L $p ]]; then
            if findmnt -rn -o TARGET | awk -v p="$p" '$0==p || index($0,p"/")==1 {found=1} END {exit !found}'; then fail "Mounted managed directory: $p"; fi
        fi
        [[ ! -L $p ]] || fail "Managed directory became a symlink: $p"
        rm -rf --one-file-system -- "$p"
    else
        case "$p" in
            /usr/local/bin/node|/usr/local/bin/npm|/usr/local/bin/npx)
                if exists "$p"; then [[ -L $p && $(readlink "$p") == "/opt/laravel-node/bin/${p##*/}" ]] || fail "Managed Node link changed: $p"; fi;;
        esac
        rm -f -- "$p"
    fi
done
systemctl daemon-reload
# Remove only the table that v1 created, never flush nftables/firewalld.
# Nginx has already stopped and its package removal was checked above.
if (( origin )); then
    command -v nft >/dev/null || fail 'nft is missing; inspect origin firewall cleanup manually.'
    if nft list table inet laravel_origin >/dev/null 2>&1; then nft delete table inet laravel_origin; fi
fi

if (( purge )); then
    phase=local-data
    if (( clean_reset )); then step 'Purging explicitly selected local data (no new backup requested)'; else step 'Purging explicitly selected local data (backup already verified)'; fi
    # Recheck before data deletion; mounts can change since the initial plan.
    mounts=$(findmnt -rn -o TARGET) || fail 'Cannot inspect mountpoints.'
    for p in "${data[@]}" "$STATE"; do
        [[ ! -L $p ]] || fail "Purge target is a symlink: $p"
        while IFS= read -r m; do [[ $m != "$p" && $m != "$p/"* ]] || fail "Mounted purge target: $m"; done <<< "$mounts"
    done
    for p in "${data[@]}"; do rm -rf --one-file-system -- "$p"; done
    if (( purge_cert )); then rm -f -- /etc/letsencrypt/laravel-secrets/cloudflare.ini; rmdir /etc/letsencrypt/laravel-secrets 2>/dev/null || true; fi
    # Delete only the exact local SELinux path mappings created by the installer.
    # Do not change the broad httpd network boolean; its original value is unknown.
    if command -v semanage >/dev/null; then
        patterns=('/var/www/laravel/bootstrap/cache(/.*)?' '/var/www/laravel/storage(/.*)?' '/var/www/laravel(/.*)?' '/var/log/laravel-traffic(/.*)?')
        if (( purge_cert )); then patterns+=('/var/lib/letsencrypt(/.*)?'); fi
        for pattern in "${patterns[@]}"; do
            contexts=$(semanage fcontext -l -C)
            if awk -v p="$pattern" '$1==p {found=1} END {exit !found}' <<< "$contexts"; then semanage fcontext -d "$pattern"; fi
        done
        if (( purge_cert )) && [[ -d /var/lib/letsencrypt ]] && command -v restorecon >/dev/null; then restorecon -RF /var/lib/letsencrypt; fi
    else
        warn 'semanage missing; installer SELinux path mappings may remain.'
    fi
    # Keep vendor service accounts (nginx/mysql/grafana etc.) and never force
    # user deletion. Accounts that own live processes require manual review.
    for u in laravel laravel-build valkey; do if getent passwd "$u" >/dev/null; then userdel "$u"; fi; done
    if (( monitor )) && getent passwd laravel-monitor >/dev/null; then userdel laravel-monitor; fi
    for g in laravel laravel-build valkey laravel-logs; do if getent group "$g" >/dev/null; then groupdel "$g"; fi; done
    if (( monitor )) && getent group laravel-monitor >/dev/null; then groupdel laravel-monitor; fi
    if (( clean_reset )); then
        phase=backup-deletion
        # Revalidate the disk and the originally approved targets; do not
        # discover new deletion targets after confirmation.
        check_reset_disk
        for p in "${reset_targets[@]}"; do assert_reset_target "$p"; done
        step 'Deleting approved old backup and recovery paths'
        for p in "${reset_targets[@]}"; do
            assert_reset_target "$p"
            rm -rf --one-file-system -- "$p"
            if exists "$p"; then fail "Reset target remains: $p"; fi
        done
        for p in "${data[@]}"; do if exists "$p"; then fail "Local purge target remains: $p"; fi; done
        for u in laravel laravel-build valkey; do if getent passwd "$u" >/dev/null; then fail "Service account remains: $u"; fi; done
    fi
    # Remove state last, so a failed run retains its ownership evidence.
    rm -rf --one-file-system -- "$STATE"
fi

step 'Uninstallation finished'
if (( clean_reset )); then
    printf 'Explicit clean reset completed. No new archive was created. Selected backups removed.\n'
else
    printf 'Verified cold backup: %s/laravel.tar.gz\n' "$BACKUP"
    printf 'Verify again: (cd %q && sha256sum -c SHA256SUMS)\n' "$BACKUP"
fi
if (( purge && !clean_reset )); then printf 'Explicit local data purge completed. Backup remains; deletion is not a secure disk erase.\n'; elif (( !purge )); then printf 'Data-preserving mode: no explicit data deletion. RPM uninstall scripts can change package-owned paths; restore from the archive if needed. Retained state prevents rerunning the fresh-host installer.\n'; fi
warn 'No original OS rollback: firewalld rules (including HTTP/HTTPS), SSH, SELinux boolean, repo/module changes, OS upgrades and live sysctl values are not automatically reverted. Review them manually. Reboot may reset the removed sysctl override.'
warn 'No external changes: remove or repoint Cloudflare DNS/proxy records, revoke unused scoped tokens, and review provider firewall rules yourself.'
if (( !purge_cert )); then warn 'Local TLS certificate and copied Cloudflare DNS credentials retained; v1 renewal timer removed. Configure another renewal method or clean them up manually.'; fi
if (( !clean_reset )); then
    printf 'Restic repository and password file were intentionally retained. See README for staged recovery.\n'
else
    phase=post-reset-preflight
    step 'Checking readiness for a fresh application-stack installation'
    if BACKUP_ENABLED=1 bash "$SCRIPT_DIR/preflight.sh" --check; then
        printf 'Clean reset: preflight passed. Ready for a new application-stack installation after external checks.\n'
    else
        fail 'Reset completed, but preflight found remaining blockers/review items. Inspect output; do not reinstall yet.'
    fi
fi
printf 'A snapshot restore or fresh OS image is the reliable way to return to a completely clean pre-install state.\n'
