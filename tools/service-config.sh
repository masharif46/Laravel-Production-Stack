#!/usr/bin/env bash
# Sourced by install.sh. Explicit ownership for configurations read by non-root services.
# shellcheck disable=SC2154
mysql_config_permissions() {
    local f=/etc/my.cnf.d/90-laravel.cnf
    [[ -f $f && ! -L $f && $(stat -c %u "$f") == 0 && $(realpath -e "$f") == "$f" ]] || fail 'Unsafe MySQL tuning file.'
    chown root:mysql "$f"
    chmod 0640 "$f"
    restorecon -F "$f"
    runuser -u mysql -- test -r "$f" || fail 'MySQL account cannot read tuning file.'
}
php_config_permissions() {
    local f=/etc/php.d/99-laravel.ini
    [[ -f $f && ! -L $f && $(stat -c %u "$f") == 0 && $(realpath -e "$f") == "$f" ]] || fail 'Unsafe PHP tuning file.'
    # This generated file contains only nonsecret tuning/security settings.
    chown root:root "$f"
    chmod 0644 "$f"
    restorecon -F "$f"
    runuser -u "$APP_USER" -- test -r "$f" || fail 'Application CLI cannot read PHP tuning file.'
    runuser -u "$APP_USER" -- php -r 'exit(ini_get("memory_limit")==="256M" && !ini_get("display_errors") ? 0 : 1);' || fail 'PHP CLI tuning was not loaded.'
}
verify_private_listener() {
    local port=$1 listeners
    listeners=$(ss -H -ltn "sport = :$port")
    [[ -n $listeners ]] && awk -v p="$port" '$4 != "127.0.0.1:" p && $4 != "[::1]:" p {bad=1} END{exit bad}' <<< "$listeners" || fail "Missing or non-loopback listener: $port"
}
verify_mysql_runtime() {
    local expected actual
    expected=$(printf '127.0.0.1\t3306\t0\t%s\t%s\t%s\t%s\t%s\t1\t1' "$((MYSQL_BUFFER_MB*1048576))" "$((REDO_MB*1048576))" "$MYSQL_CONNECTIONS" "$IO_CAP" "$IO_MAX")
    actual=$(mysql --defaults-extra-file="$ROOT_CNF" --batch --skip-column-names -e 'SELECT @@GLOBAL.bind_address, @@GLOBAL.port, @@GLOBAL.skip_networking, @@GLOBAL.innodb_buffer_pool_size, @@GLOBAL.innodb_redo_log_capacity, @@GLOBAL.max_connections, @@GLOBAL.innodb_io_capacity, @@GLOBAL.innodb_io_capacity_max, @@GLOBAL.innodb_flush_log_at_trx_commit, @@GLOBAL.sync_binlog;')
    [[ $actual == "$expected" ]] || fail 'MySQL runtime tuning differs from intended configuration; inspect server variables.'
    verify_private_listener 3306
    [[ -z $(ss -H -ltn 'sport = :33060') ]] || fail 'Unexpected MySQL X Protocol listener.'
    printf '%s\n' 'MySQL private listener and runtime tuning verified.'
}
