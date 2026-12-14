#!/usr/bin/env bash
# Sourced by install.sh. Narrow one-time recovery from the v1.2.2 pre-Nginx-start failure.
# shellcheck disable=SC2154
nginx_recovery_state() {
    local f
    [[ -d $STATE && ! -L $STATE && $(stat -c '%u:%a' "$STATE") == 0:700 ]] || fail 'Expected private installer state missing.'
    for f in version release domain backup-uuid; do recovery_private "$STATE/$f" || fail "Missing/unsafe state entry: $f"; done
    [[ $(<"$STATE/version") == 1 && $(<"$STATE/release") == 1.2.2 ]] || fail 'Nginx recovery is only for the v1.2.2 checkpoint.'
    [[ ! -e $STATE/complete && ! -L $STATE/complete && ! -e $PREP_STATE && ! -L $PREP_STATE ]] || fail 'Unexpected completed or preparation state.'
    while IFS= read -r -d '' f; do
        case ${f##*/} in version|release|domain|backup-uuid|selinux.config.original|security-recovery-started|php-fpm-www.conf|nginx.conf.original|nginx-default.conf) ;; *) fail "Unexpected installer state: ${f##*/}";; esac
        [[ -f $f && ! -L $f && $(stat -c %u "$f") == 0 ]] || fail 'Unsafe state entry.'
        (( (8#$(stat -c %a "$f") & 0022) == 0 )) || fail 'Writable installer state entry.'
    done < <(find "$STATE" -mindepth 1 -maxdepth 1 -print0)
    recovery_private "$LOG" || fail 'Expected private installation log missing.'
    grep -Fq 'MySQL and both Valkey connections OK' "$LOG" || fail 'Missing application connection check.'
    grep -Fq 'Configuring privacy-conscious traffic logs and Nginx rate limiting' "$LOG" || fail 'Missing traffic configuration stage.'
    grep -Fxq 'nginx: [emerg] unknown log format "laravel_combined" in /etc/nginx/snippets/laravel-traffic.conf:1' "$LOG" || fail 'Log does not contain expected Nginx error.'
    [[ $(awk 'NF{last=$0}END{print last}' "$LOG") == 'Installation stopped (exit 1, line 1213). Inspect /var/log/laravel-install.log; do not blindly rerun.' ]] || fail 'Unexpected last log line; review manually.'
    [[ -z $DOMAIN || $DOMAIN == "$(<"$STATE/domain")" ]] || fail 'Domain does not match existing installation.'
    DOMAIN=$(<"$STATE/domain")
}
nginx_recovery_check() {
    local f svc port zone names actual
    nginx_recovery_state
    [[ -n $TLS_EMAIL && -z $CF_DNS_CREDENTIALS && -z $CLOUDFLARE_AOP_CA && $CLOUDFLARE_ONLY == 0 && $CLOUDFLARE_PROXY == 0 && $BACKUP_ENABLED == 1 && $INSTALL_MONITORING == 0 && $INSTALL_CROWDSEC == 0 && $FAST_STORAGE == 1 && $DB_RUNTIME_LEAST_PRIVILEGE == 1 && $RATE_LIMIT_DRY_RUN == on && $REPORT_INTERVAL_MIN == 5 && $ALLOW_HTTP_TEST == 0 ]] || fail 'Recovery supports the observed default direct-HTTPS/backup profile only.'
    [[ $(getenforce) == Enforcing ]] || fail 'SELinux must remain enforcing.'
    for svc in firewalld chronyd mysqld valkey@durable valkey@cache php-fpm; do systemctl is-active --quiet "$svc" || fail "Required service inactive: $svc"; done
    for svc in nginx laravel-queue laravel-queue-secondary laravel-scheduler.timer laravel-backup.timer laravel-certbot.timer laravel-traffic-report.timer; do if systemctl is-active --quiet "$svc"; then fail "Unexpected later-stage service: $svc"; fi; done
    for f in /etc/nginx/conf.d/10-laravel-default.conf /etc/nginx/conf.d/00-laravel-tls-default.conf "/etc/letsencrypt/live/$DOMAIN" "/etc/letsencrypt/renewal/$DOMAIN.conf" /etc/systemd/system/laravel-queue.service /etc/systemd/system/laravel-scheduler.timer /etc/systemd/system/laravel-certbot.timer /etc/systemd/system/laravel-backup.service /etc/systemd/system/laravel-traffic-report.timer /var/lib/laravel-reports /var/lib/laravel-crawler-ips /backup/laravel-restic /backup/.laravel-v1-stage "$BACKUP_KEY" /var/cache/laravel-restic; do
        [[ ! -e $f && ! -L $f ]] || fail "Unexpected later-stage path: $f"
    done
    for port in 80 443 33060; do [[ -z $(ss -H -ltn "sport = :$port") ]] || fail "Unexpected listener: $port"; done
    for port in 3306 6379 6380; do verify_private_listener "$port"; done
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
    runuser -u mysql -- test -r /etc/my.cnf.d/90-laravel.cnf || fail 'MySQL config unreadable; correct separately.'
    verify_mysql_runtime
    grep -Fxq "maxmemory ${VALKEY_DURABLE_MB}mb" /etc/valkey/durable.conf || fail 'Durable Valkey memory profile changed.'
    grep -Fxq "maxmemory ${VALKEY_CACHE_MB}mb" /etc/valkey/cache.conf || fail 'Cache Valkey memory profile changed.'
    [[ -S /run/php-fpm/laravel.sock && ! -L /run/php-fpm/laravel.sock ]] || fail 'Expected PHP-FPM socket missing.'
    runuser -u nginx -- test -w /run/php-fpm/laravel.sock || fail 'Nginx cannot access PHP-FPM socket.'
    [[ -d /var/log/laravel-traffic && ! -L /var/log/laravel-traffic ]] || fail 'Expected traffic directory missing.'
    for f in access.log events.jsonl; do [[ -f /var/log/laravel-traffic/$f && ! -L /var/log/laravel-traffic/$f && ! -s /var/log/laravel-traffic/$f ]] || fail 'Expected empty traffic logs.'; done
    runuser -u nginx -- test -r "$APP_DIR/public/index.php" || fail 'Nginx cannot read Laravel index.'
    if runuser -u nginx -- test -r "$APP_DIR/.env"; then fail 'Nginx can read .env.'; fi
    python3 -B "$SCRIPT_DIR/tools/validate-nginx-recovery.py" "$DOMAIN"
    actual=$(mysql --defaults-extra-file="$ROOT_CNF" --batch --skip-column-names -e 'SELECT migration FROM laravel.migrations ORDER BY migration;')
    [[ $actual == $'0001_01_01_000000_create_users_table\n0001_01_01_000001_create_cache_table\n0001_01_01_000002_create_jobs_table' ]] || fail 'Unexpected migration history.'
    actual=$(mysql --defaults-extra-file="$ROOT_CNF" --batch --skip-column-names -e 'SELECT (SELECT COUNT(*) FROM laravel.users) + (SELECT COUNT(*) FROM laravel.jobs);')
    [[ $actual == 0 ]] || fail 'Existing users or jobs; manual recovery required.'
    printf '%s\n' 'PASS: exact v1.2.2 Nginx log-format checkpoint; existing application, migrations, private services and backup mount verified.'
}
nginx_recovery_begin() {
    local answer='' archive
    if [[ ${LPS_RECOVERY_APPROVED:-} != YES ]]; then
        [[ -t 0 ]] || fail 'Take a provider snapshot, then explicitly authorize this one-time recovery with LPS_RECOVERY_APPROVED=YES.'
        read -r -p 'Snapshot taken, original direct-HTTPS profile confirmed; continue from Nginx checkpoint? Type YES: ' answer
        [[ $answer == YES ]] || fail 'Recovery not authorized.'
    fi
    archive=$(mktemp -d /var/lib/laravel-nginx-failure.XXXXXXXX)
    cp -a -- "$STATE" "$archive/state"
    cp -p -- "$LOG" "$archive/laravel-install.log"
    cp -p -- /etc/nginx/conf.d/00-laravel-default.conf /etc/php.d/99-laravel.ini "$archive/"
    (umask 077; printf '1.2.3\n' > "$STATE/release"; printf '%s\n' "$archive" > "$STATE/nginx-recovery-started")
    printf 'Original state, log and modified configurations preserved at %s\n' "$archive"
}
