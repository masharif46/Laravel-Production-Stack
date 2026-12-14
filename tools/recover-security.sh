#!/usr/bin/env bash
# Sourced by install.sh; narrow recovery for the v1.2.1 pre-migration lint failure.
# shellcheck disable=SC2154
recovery_private() { [[ -f $1 && ! -L $1 && $(stat -c '%u:%a' "$1") == 0:600 ]]; }
recovery_state() {
    local f
    [[ -d $STATE && ! -L $STATE && $(stat -c '%u:%a' "$STATE") == 0:700 ]] || fail 'Expected private installer state missing.'
    for f in version release domain backup-uuid; do recovery_private "$STATE/$f" || fail "Missing/unsafe state entry: $f"; done
    [[ $(<"$STATE/version") == 1 && $(<"$STATE/release") == 1.2.1 ]] || fail 'Recovery is only for the specific v1.2.1 failure.'
    [[ ! -e $STATE/complete && ! -L $STATE/complete ]] || fail 'Installation is already complete.'
    [[ ! -e $PREP_STATE && ! -L $PREP_STATE ]] || fail 'Unexpected preparation state.'
    while IFS= read -r -d '' f; do
        case ${f##*/} in version|release|domain|backup-uuid|selinux.config.original) ;; *) fail "Unexpected installer state: ${f##*/}";; esac
        [[ -f $f && ! -L $f && $(stat -c %u "$f") == 0 ]] || fail 'Unsafe state entry.'
    done < <(find "$STATE" -mindepth 1 -maxdepth 1 -print0)
    recovery_private "$LOG" || fail 'Expected private installation log missing.'
    grep -Fq 'Installing Laravel security integration and named rate limits' "$LOG" || fail 'Missing security integration stage.'
    grep -Fxq 'Could not open input file: config/laravel_security.php' "$LOG" || fail 'Log does not contain the expected PHP read failure.'
    [[ $(awk 'NF{last=$0}END{print last}' "$LOG") == 'Installation stopped (exit 1, line 323). Inspect /var/log/laravel-install.log; do not blindly rerun.' ]] || fail 'Unexpected last log line; review manually.'
    [[ -z $DOMAIN || $DOMAIN == "$(<"$STATE/domain")" ]] || fail 'Domain does not match existing installation.'
    DOMAIN=$(<"$STATE/domain")
}
recovery_check() {
    local f svc port names listeners count zone
    recovery_state
    # The earlier release discarded preparation options at the first application stage.
    # Only recover the observed default direct-HTTPS profile; other profiles require review.
    [[ -n $TLS_EMAIL && -z $CF_DNS_CREDENTIALS && -z $CLOUDFLARE_AOP_CA && $CLOUDFLARE_ONLY == 0 && $CLOUDFLARE_PROXY == 0 && $BACKUP_ENABLED == 1 && $INSTALL_MONITORING == 0 && $INSTALL_CROWDSEC == 0 && $FAST_STORAGE == 1 && $DB_RUNTIME_LEAST_PRIVILEGE == 1 && $RATE_LIMIT_DRY_RUN == on && $REPORT_INTERVAL_MIN == 5 && $ALLOW_HTTP_TEST == 0 ]] || fail 'Recovery supports the default direct-HTTPS/backup profile only.'
    [[ $(getenforce) == Enforcing ]] || fail 'SELinux must remain enforcing.'
    for svc in firewalld chronyd mysqld valkey@durable valkey@cache; do systemctl is-active --quiet "$svc" || fail "Required service inactive: $svc"; done
    for svc in nginx php-fpm laravel-queue laravel-scheduler.timer laravel-backup.timer; do if systemctl is-active --quiet "$svc"; then fail "Unexpected later-stage active service: $svc"; fi; done
    for f in /etc/php-fpm.d/laravel.conf /etc/nginx/conf.d/laravel.conf /etc/my.cnf.d/90-laravel.cnf; do
        if [[ $f == /etc/my.cnf.d/90-laravel.cnf ]]; then [[ -f $f && ! -L $f ]] || fail 'Missing MySQL tuning file.'
        else [[ ! -e $f && ! -L $f ]] || fail "Unexpected later-stage file: $f"; fi
    done
    for f in /var/log/laravel-traffic /var/lib/laravel-reports /var/lib/laravel-crawler-ips /etc/systemd/system/laravel-queue.service /etc/systemd/system/laravel-backup.service /etc/systemd/system/laravel-certbot.timer /backup/laravel-restic /backup/.laravel-v1-stage "$BACKUP_KEY" /var/cache/laravel-restic; do
        [[ ! -e $f && ! -L $f ]] || fail "Unexpected later-stage path: $f"
    done
    for port in 80 443; do listeners=$(ss -H -ltn "sport = :$port"); [[ -z $listeners ]] || fail "Web port already in use: $port"; done
    for port in 3306 6379 6380; do
        listeners=$(ss -H -ltn "sport = :$port")
        [[ -n $listeners ]] && awk -v p="$port" '$4 != "127.0.0.1:" p && $4 != "[::1]:" p {bad=1} END{exit bad}' <<< "$listeners" || fail "Missing or non-loopback listener: $port"
    done
    zone=$(firewall-cmd --get-default-zone)
    [[ $FIREWALL_ZONE != auto ]] || FIREWALL_ZONE=$zone
    firewall-cmd --get-active-zones | awk -v z="$FIREWALL_ZONE" '$1==z && $0 !~ /^[[:space:]]/ {found=1} END{exit !found}' || fail 'Selected firewall zone is not active.'
    for port in http https; do if firewall-cmd --zone="$FIREWALL_ZONE" --query-service="$port" >/dev/null; then fail 'Web ingress already opened; review manually.'; fi; done
    mountpoint -q /backup && [[ $BACKUP_UUID == "$(<"$STATE/backup-uuid")" ]] || fail 'Backup mount UUID changed.'
    [[ $(nginx -v 2>&1) == "nginx version: nginx/$NGINX_VERSION" ]] || fail 'Unexpected Nginx version.'
    php -r 'exit(PHP_MAJOR_VERSION===8 && PHP_MINOR_VERSION===5 ? 0 : 1);' || fail 'Unexpected PHP branch.'
    [[ $(rpm -q --qf '%{VERSION}' mysql-community-server) == 8.4.* ]] || fail 'Unexpected MySQL package.'
    names=$(rpm -qa --qf '%{NAME}\n'); if grep -q '^mysql8\.4' <<< "$names"; then fail 'Mixed MySQL packages.'; fi
    /usr/local/bin/valkey-server --version | grep -Eq '(^| )v=9\.2\.2( |$)' || fail 'Unexpected Valkey version.'
    recovery_private "$ROOT_CNF" || fail 'Missing/unsafe MySQL admin credentials.'
    [[ -d $APP_DIR && ! -L $APP_DIR && -f $APP_DIR/vendor/autoload.php && -f $APP_DIR/artisan ]] || fail 'Expected Laravel scaffold missing.'
    getent passwd "$APP_USER" >/dev/null && getent group "$APP_USER" >/dev/null || fail 'Application account missing.'
    # Never print or source dotenv secrets. Check exact generated file contents and the checkpoint.
    python3 -B "$SCRIPT_DIR/tools/validate-security-recovery.py" "$APP_DIR" "$DOMAIN" "$APP_USER"
    for f in "${security_files[@]}"; do php -l "$APP_DIR/$f" >/dev/null; done
    for f in config/cache.php config/database.php bootstrap/app.php bootstrap/providers.php; do runuser -u "$APP_USER" -- php -l "$APP_DIR/$f" >/dev/null; done
    count=$(mysql --defaults-extra-file="$ROOT_CNF" --batch --skip-column-names -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='laravel';")
    [[ $count == 0 ]] || fail 'Database already has tables; do not resume automatically.'
    count=$(mysql --defaults-extra-file="$ROOT_CNF" --batch --skip-column-names -e "SELECT COUNT(*) FROM information_schema.schemata WHERE schema_name='laravel';")
    [[ $count == 1 ]] || fail 'Expected Laravel database missing.'
    grep -Fxq "innodb-buffer-pool-size=${MYSQL_BUFFER_MB}M" /etc/my.cnf.d/90-laravel.cnf || fail 'Resource profile changed; review manually.'
    grep -Fxq "maxmemory ${VALKEY_DURABLE_MB}mb" /etc/valkey/durable.conf || fail 'Durable Valkey memory profile changed.'
    grep -Fxq "maxmemory ${VALKEY_CACHE_MB}mb" /etc/valkey/cache.conf || fail 'Cache Valkey memory profile changed.'
    printf '%s\n' 'PASS: exact v1.2.1 pre-migration security-file checkpoint; existing services and backup mount verified.'
}
recovery_begin() {
    local answer='' archive
    if [[ ${LPS_RECOVERY_APPROVED:-} != YES ]]; then
        [[ -t 0 ]] || fail 'Take a provider snapshot, then explicitly authorize this one-time recovery with LPS_RECOVERY_APPROVED=YES.'
        read -r -p 'Snapshot taken, default direct-HTTPS profile confirmed; continue existing installation? Type YES: ' answer
        [[ $answer == YES ]] || fail 'Recovery not authorized.'
    fi
    archive=$(mktemp -d /var/lib/laravel-security-failure.XXXXXXXX)
    cp -a -- "$STATE" "$archive/state"
    cp -p -- "$LOG" "$archive/laravel-install.log"
    printf 'Original state and log preserved at %s\n' "$archive"
    (umask 077; printf '1.2.4\n' > "$STATE/release"; printf '%s\n' "$archive" > "$STATE/security-recovery-started")
}
