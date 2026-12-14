#!/usr/bin/env bash
# Sourced by installer; only manages the installer-owned Nginx drop-in.
# shellcheck disable=SC2154
service_diagnostics() {
    local unit=$1
    printf '\nService failure: %s. Private install log may contain diagnostic details; redact before sharing.\n' "$unit" >&2
    systemctl show "$unit" -p Type -p Result -p ActiveState -p SubState -p MainPID -p ExecMainStatus -p PIDFile >&2 || true
    printf 'Inspect locally: journalctl -u %s -b -n 80 --no-pager; ausearch -m AVC,USER_AVC -ts recent -i\n' "$unit" >&2
}
start_checked() {
    local unit
    for unit in "$@"; do
        if ! systemctl enable --now "$unit" || ! systemctl is-active --quiet "$unit"; then
            service_diagnostics "$unit"
            fail "Could not start $unit; inspect diagnostics, do not blindly rerun."
        fi
    done
}
nginx_unit_template() {
    cat <<'UNIT'
[Service]
# Track the actual foreground master instead of waiting for a daemon PID file.
Type=exec
PIDFile=
ExecStartPre=
ExecStartPre=/usr/sbin/nginx -t -q -c /etc/nginx/nginx.conf -g 'daemon off;'
ExecStart=
ExecStart=/usr/sbin/nginx -c /etc/nginx/nginx.conf -g 'daemon off;'
ExecReload=
ExecReload=/usr/sbin/nginx -t -q -c /etc/nginx/nginx.conf -g 'daemon off;'
ExecReload=/usr/bin/kill -s HUP $MAINPID
ExecStop=
KillSignal=SIGQUIT
KillMode=mixed
TimeoutStopSec=60s
LimitNOFILE=65536
Restart=on-failure
RestartSec=3s
UNIT
}
configure_nginx_service() {
    local dir=/etc/systemd/system/nginx.service.d f tmp
    [[ $(systemctl show nginx.service -p FragmentPath --value) == /usr/lib/systemd/system/nginx.service ]] || fail 'Unexpected Nginx vendor unit; review manually.'
    install -d -m 0755 "$dir"
    [[ ! -L $dir && $(realpath -e "$dir") == "$dir" && $(stat -c %u "$dir") == 0 ]] || fail 'Unsafe Nginx drop-in directory.'
    for f in "$dir"/*.conf; do
        [[ -e $f || -L $f ]] || continue
        case ${f##*/} in laravel-performance.conf|laravel-origin.conf|laravel-runtime.conf) ;; *) fail "Unexpected Nginx override: $f";; esac
        [[ -f $f && ! -L $f && $(stat -c %u "$f") == 0 ]] || fail 'Unsafe Nginx override.'
    done
    # Preserve the vendor RPM unit and any installer-owned origin dependency.
    tmp=$(mktemp "$dir/.laravel-runtime.XXXXXXXX")
    nginx_unit_template > "$tmp"
    chmod 0644 "$tmp"
    mv -fT -- "$tmp" "$dir/laravel-runtime.conf"
    restorecon -RF /etc/nginx "$dir" /var/log/nginx /var/log/laravel-traffic /var/lib/letsencrypt
    # Validate with the same options as systemd, not just the vendor defaults.
    /usr/sbin/nginx -t -c /etc/nginx/nginx.conf -g 'daemon off;'
    # nginx -t may create the vendor PID file in the calling SELinux domain.
    # Relabel only the known runtime file if present; never remove an unknown PID.
    if [[ -e /run/nginx.pid || -L /run/nginx.pid ]]; then
        [[ -f /run/nginx.pid && ! -L /run/nginx.pid && $(stat -c %u /run/nginx.pid) == 0 ]] || fail 'Unsafe Nginx PID file; inspect manually.'
        restorecon -F /run/nginx.pid
    fi
    systemctl daemon-reload
    [[ $(systemctl show nginx.service -p Type --value) == exec && -z $(systemctl show nginx.service -p PIDFile --value) ]] || fail 'Nginx foreground unit not loaded.'
}
start_nginx_checked() {
    local i code pid expected probe response dir
    configure_nginx_service
    if systemctl is-failed --quiet nginx.service; then systemctl reset-failed nginx.service; fi
    if ! systemctl enable --now nginx.service; then service_diagnostics nginx.service; fail 'Nginx startup failed.'; fi
    # Type=exec confirms execve, not readiness. Check a real local HTTP response
    # and confirm the master remains in the unit before opening public web ingress.
    expected=503
    [[ -n $TLS_EMAIL ]] || expected=200
    for ((i=0;i<30;i++)); do
        pid=$(systemctl show nginx.service -p MainPID --value)
        code=$(curl --noproxy '*' --silent --max-time 2 --resolve "$DOMAIN:80:127.0.0.1" -o /dev/null -w '%{http_code}' "http://$DOMAIN/up" || true)
        if [[ $pid =~ ^[1-9][0-9]*$ && $code == "$expected" ]] && systemctl is-active --quiet nginx.service; then
            printf 'Nginx foreground master and local HTTP readiness verified (%s).\n' "$code"
            if [[ -n $TLS_EMAIL && -z ${CF_DNS_CREDENTIALS:-} ]]; then
                dir=/var/lib/letsencrypt/.well-known/acme-challenge
                [[ -d $dir && ! -L $dir && $(realpath -e "$dir") == "$dir" && $(stat -c %u "$dir") == 0 ]] || fail 'Unsafe ACME webroot.'
                probe=$(mktemp "$dir/lps-probe.XXXXXXXX")
                printf '%s' 'lps-acme-readiness' > "$probe"
                chmod 0644 "$probe"
                restorecon -F "$probe"
                response=$(curl --noproxy '*' --fail --silent --max-time 5 --resolve "$DOMAIN:80:127.0.0.1" "http://$DOMAIN/.well-known/acme-challenge/${probe##*/}" || true)
                rm -f -- "$probe"
                [[ $response == lps-acme-readiness ]] || fail 'Local ACME webroot probe failed; verify Nginx access and SELinux.'
                printf '%s\n' 'Local HTTP-01 webroot verified; public DNS and ingress still require external verification.'
            fi
            return 0
        fi
        sleep 1
    done
    service_diagnostics nginx.service
    fail 'Nginx HTTP readiness check failed; public web ingress not changed by this stage.'
}
