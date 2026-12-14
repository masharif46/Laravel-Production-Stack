#!/usr/bin/env bash
# Laravel Production Stack v1.2.7 - fresh-host installer for AlmaLinux 10.3 / Laravel 13.
# Traffic-first public-IP deployment; optional standard Cloudflare CDN/WAF.
# No Zero Trust/Tunnel. Optional monitoring has cgroup v2 resource ceilings.
# Review before running. Installs services, updates packages and changes firewall/SELinux policy.
# Usage: sudo env DOMAIN=example.com TLS_EMAIL=admin@example.com bash install.sh
# HTTP without TLS requires explicit ALLOW_HTTP_TEST=1; never serve real customers.
set -Eeuo pipefail
umask 027
export LC_ALL=C

if [[ ${1:-} == --version && $# -eq 1 ]]; then
    printf 'Laravel Production Stack v1.2.7\n'
    exit 0
fi

# Read-only repository utility; do not run provisioning for this option.
if [[ ${1:-} == --check-updates && $# -eq 1 ]]; then
    script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
    exec bash "$script_dir/check-updates.sh"
fi

NGINX_VERSION=1.30.9
VALKEY_VERSION=9.2.2
NODE_VERSION=26.15.0
NPM_VERSION=11.21.3
VALKEY_SHA256=3f9c5968701a17f16497f77396e2d1ea658c65533a455a0584d7d93fb6c072c8
MYSQL_REPO_RPM=mysql84-community-release-el10-3.noarch.rpm
APP_DIR=/var/www/laravel
APP_USER=laravel
DB_NAME=laravel
DB_USER=laravel
ROOT_CNF=/root/.laravel-mysql-root.cnf
STATE=/var/lib/laravel-installer
LOG=/var/log/laravel-install.log
# Capture explicit admin overrides before defaults are assigned, for --resume.
declare -A resume_admin=()
for key in FIREWALL_ZONE SSH_PORT SSH_ALLOW_CIDR TIMEZONE DISABLE_ZONE_FORWARD; do
    if [[ -v $key ]]; then resume_admin[$key]=${!key}; fi
done
DOMAIN=${DOMAIN:-}
TLS_EMAIL=${TLS_EMAIL:-}
FIREWALL_ZONE=${FIREWALL_ZONE:-auto}
SSH_PORT=${SSH_PORT:-}
RUN_VALKEY_TESTS=${RUN_VALKEY_TESTS:-0}
RATE_LIMIT_DRY_RUN=${RATE_LIMIT_DRY_RUN:-on}
INSTALL_CROWDSEC=${INSTALL_CROWDSEC:-0}
CROWDSEC_SHARE=${CROWDSEC_SHARE:-0}
INSTALL_MONITORING=${INSTALL_MONITORING:-0}
CLOUDFLARE_AOP_CA=${CLOUDFLARE_AOP_CA:-}
CF_DNS_CREDENTIALS=${CF_DNS_CREDENTIALS:-}
CLOUDFLARE_ONLY=${CLOUDFLARE_ONLY:-auto}
CLOUDFLARE_PROXY=${CLOUDFLARE_PROXY:-auto}
REPORT_INTERVAL_MIN=${REPORT_INTERVAL_MIN:-5}
SSH_ALLOW_CIDR=${SSH_ALLOW_CIDR:-}
BACKUP_ENABLED=${BACKUP_ENABLED:-1}
FAST_STORAGE=${FAST_STORAGE:-1}
ALLOW_HTTP_TEST=${ALLOW_HTTP_TEST:-0}
AUTO_SECURITY_UPDATES=${AUTO_SECURITY_UPDATES:-0}
DB_RUNTIME_LEAST_PRIVILEGE=${DB_RUNTIME_LEAST_PRIVILEGE:-1}
TIMEZONE=${TIMEZONE:-}
AUTO_REBOOT=${AUTO_REBOOT:-0}
SELINUX_AVC_REVIEWED=${SELINUX_AVC_REVIEWED:-0}
DISABLE_ZONE_FORWARD=${DISABLE_ZONE_FORWARD:-1}
PREP_STATE=/var/lib/laravel-preflight
BACKUP_UUID=''
BACKUP_KEY=/root/.laravel-restic-password
# The credential file is supplied by root, not a token passed on the command line.
# No automatic changes to Cloudflare's account, DNS records or provider firewall.

usage() {
    cat <<'EOF'
Laravel Production Stack v1.2.7 - fresh AlmaLinux 10.3 server installer (x86_64 or aarch64, 8 GB RAM minimum; tuned for 8 vCPU / 16 GB RAM).
  sudo bash install.sh  # prompts for domain and email; direct HTTPS, no Cloudflare
  sudo env DOMAIN=example.com TLS_EMAIL=admin@example.com bash install.sh
  sudo bash install.sh --resume  # resume preparation or continue after standalone preflight
  sudo bash install.sh --check-security-recovery  # inspect the specific v1.2.1 lint failure
  sudo bash install.sh --recover-security-files  # one-time recovery after a snapshot
  sudo bash install.sh --check-nginx-recovery  # inspect v1.2.2 log-format or v1.2.3 startup failure
  sudo bash install.sh --recover-nginx-config  # continue after a snapshot, preserving key/data
  bash preflight.sh --check  # read-only fresh-host readiness report
  sudo bash tools/doctor.sh  # read-only partial/completed-stack diagnostics
  sudo bash preflight.sh --prepare  # prepare host only, save settings
  bash install.sh --check-updates  # report upstream tags without installing
Optional environment variables:
  TLS_EMAIL          Required for production. For isolated HTTP testing only,
                    set ALLOW_HTTP_TEST=1 explicitly.
  BACKUP_ENABLED    1 (default) requires separate /backup mount, initializes
                    encrypted Restic and schedules nightly backups; 0 skips it.
  FAST_STORAGE      1 (default) SSD-class measured I/O tuning; 0 for slow storage.
  DB_RUNTIME_LEAST_PRIVILEGE 1 (default) restricts app to SELECT/INSERT/UPDATE/DELETE
                    after setup; grant schema privileges only in maintenance.
  AUTO_SECURITY_UPDATES 1 enables automatic distro security-advisory updates
                    daily (no automatic reboot); 0 (default) leaves manual.
                    Vendor packages may not publish security advisory metadata.
  FIREWALL_ZONE      Active web/SSH firewall zone (default: auto, existing default).
  SSH_PORT           Detected from current SSH session or sshd; set if ambiguous.
  TIMEZONE           Optional IANA timezone; empty preserves the server setting.
  AUTO_REBOOT        1 allows automatic preparation reboots; default 0 prompts or pauses.
                    Reconnect and use --resume after each required reboot.
  DISABLE_ZONE_FORWARD 1 (default) disables forwarding in the selected zone.
                    Set 0 for hosts that intentionally forward packets.
  SELINUX_AVC_REVIEWED 1 only after reviewing/resolving relabel-related audit denials.
  RUN_VALKEY_TESTS   1 to run the upstream Valkey integration tests before installation.
  RATE_LIMIT_DRY_RUN on (default) records would-be rejections; off enforces limits.
  INSTALL_CROWDSEC  1 installs local CrowdSec detection (no blocking bouncer).
  CROWDSEC_SHARE    1 allows CrowdSec Central API signal sharing; default 0.
  INSTALL_MONITORING 1 installs private Grafana, Loki, Alloy and Prometheus.
                    Requires >=16 GB nominal RAM, >=4 vCPU, >=30 GiB free /var.
                    Hard aggregate budget 6 GiB RAM / 2.5 CPU cores.
  CF_DNS_CREDENTIALS  Absolute root-owned 0600 Certbot Cloudflare token INI.
                    Uses DNS-01 and copies credentials into /etc/letsencrypt.
  CLOUDFLARE_ONLY    auto (default): restrict web ports to Cloudflare if DNS-01
                    credentials are provided. 1 forces restriction; 0 opts out.
  CLOUDFLARE_PROXY   auto: restore client IPs if restriction or AOP is enabled.
                    1 explicitly trusts official Cloudflare ranges; 0 disables.
  SSH_ALLOW_CIDR     Optional single trusted IPv4/IPv6 management CIDR. Adds a
                    source-specific SSH rule instead of a broad new SSH rule;
                    existing SSH permissions are intentionally NOT removed.
  REPORT_INTERVAL_MIN 5 (default), 5-60 minutes between completed traffic jobs.
  CLOUDFLARE_AOP_CA Absolute path to a DEDICATED zone/hostname AOP CA PEM.
                    Requires TLS_EMAIL, proxied DNS, matching AOP configured
                    in Cloudflare; never use the shared/global Cloudflare CA.
Host prep installs/updates SELinux tools, Firewalld/nftables and Chrony, disables Cockpit,
checks/mounts an existing /backup fstab entry, and enforces SELinux before app installation.
Cloudflare is optional; HTTP-01 uses public ports 80/443 and working DNS.
GoAccess, private reports and Laravel security scaffolding are always installed.
This is not an upgrade or repair script. Take a VM snapshot first.
EOF
}
if [[ ${1:-} == --help || ${1:-} == -h ]]; then usage; exit 0; fi
PREPARE_ONLY=0
RESUME=0
RECOVERY=0
case ${1:-} in
    --check-security-recovery) RECOVERY=1; shift;;
    --recover-security-files) RECOVERY=2; shift;;
    --check-nginx-recovery) RECOVERY=3; shift;;
    --recover-nginx-config) RECOVERY=4; shift;;
esac
if [[ ${1:-} == --prepare-only ]]; then PREPARE_ONLY=1; shift; fi
if [[ ${1:-} == --resume && $# -eq 1 ]]; then RESUME=1; shift; fi
[[ $# -eq 0 ]] || { usage; exit 2; }
if (( RECOVERY != 0 && (RESUME != 0 || PREPARE_ONLY != 0) )); then usage; exit 2; fi
fail() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
step() {
    printf '\n[%s] %s\n' "$(date -Is)" "$*"
    if [[ ${RECORD_PHASE:-0} == 1 ]]; then
        # Diagnostics only, not an authorization to repeat an incomplete stage.
        (umask 077; printf '%s\n' "$*" > "$STATE/.phase.tmp"; mv -fT -- "$STATE/.phase.tmp" "$STATE/phase")
    fi
}
[[ $EUID -eq 0 ]] || fail 'Run as root via sudo.'
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=tools/prepare-host.sh
source "$SCRIPT_DIR/tools/prepare-host.sh"
# shellcheck source=tools/app-security-files.sh
source "$SCRIPT_DIR/tools/app-security-files.sh"
# shellcheck source=tools/recover-security.sh
source "$SCRIPT_DIR/tools/recover-security.sh"
# shellcheck source=tools/service-config.sh
source "$SCRIPT_DIR/tools/service-config.sh"
# shellcheck source=tools/nginx-service.sh
source "$SCRIPT_DIR/tools/nginx-service.sh"
# shellcheck source=tools/recover-nginx.sh
source "$SCRIPT_DIR/tools/recover-nginx.sh"
# shellcheck source=tools/node-runtime.sh
source "$SCRIPT_DIR/tools/node-runtime.sh"
# Validate the OS before any host changes or interactive questions.
# shellcheck disable=SC1091
source /etc/os-release
[[ ${ID:-} == almalinux && ${VERSION_ID:-} == 10.3 ]] || fail 'This script targets AlmaLinux 10.3 only.'
[[ -d /run/systemd/system ]] || fail 'A booted systemd host is required.'
if [[ $RESUME == 1 ]]; then
    prep_load
    for key in "${!resume_admin[@]}"; do printf -v "$key" '%s' "${resume_admin[$key]}"; done
elif (( RECOVERY != 0 )); then
    if (( RECOVERY >= 3 )); then nginx_recovery_state; else recovery_state; fi
    if [[ -t 0 && -z $TLS_EMAIL ]]; then read -r -p 'Email for TLS certificate renewal notices: ' TLS_EMAIL; fi
elif [[ -e $PREP_STATE || -L $PREP_STATE ]]; then
    fail 'Preparation state exists. Use bash install.sh --resume; do not start over.'
else
    if [[ -t 0 && -z $DOMAIN ]]; then read -r -p 'Website hostname (e.g. example.com): ' DOMAIN; fi
    if [[ -t 0 && -z $TLS_EMAIL && $ALLOW_HTTP_TEST != 1 ]]; then read -r -p 'Email for TLS certificate renewal notices: ' TLS_EMAIL; fi
fi
if [[ -z $SSH_PORT ]]; then
    if [[ -n ${SSH_CONNECTION:-} ]]; then
        read -r _ _ _ SSH_PORT <<< "$SSH_CONNECTION"
    else
        mapfile -t ssh_ports < <(sshd -T 2>/dev/null | awk '$1=="port"{print $2}' | sort -u)
        if (( ${#ssh_ports[@]} == 1 )); then SSH_PORT=${ssh_ports[0]}; else fail 'Could not determine a single SSH port; set SSH_PORT explicitly (usually 22).'; fi
    fi
fi
[[ -n $DOMAIN && ${#DOMAIN} -le 253 && $DOMAIN =~ ^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$ ]] || fail 'Set DOMAIN to a valid fully qualified hostname, without scheme, path, wildcard or port.'
DOMAIN=${DOMAIN,,}
[[ -z $TLS_EMAIL || $TLS_EMAIL =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]] || fail 'TLS_EMAIL is invalid.'
[[ $FIREWALL_ZONE =~ ^[a-zA-Z0-9_-]+$ ]] || fail 'Invalid FIREWALL_ZONE.'
[[ $SSH_PORT =~ ^[1-9][0-9]{0,4}$ ]] && (( SSH_PORT <= 65535 )) || fail 'Invalid SSH_PORT.'
[[ $SSH_PORT != 80 && $SSH_PORT != 443 ]] || fail 'SSH cannot share the web listener ports.'
for setting in INSTALL_CROWDSEC CROWDSEC_SHARE INSTALL_MONITORING BACKUP_ENABLED FAST_STORAGE ALLOW_HTTP_TEST AUTO_SECURITY_UPDATES DB_RUNTIME_LEAST_PRIVILEGE AUTO_REBOOT SELINUX_AVC_REVIEWED DISABLE_ZONE_FORWARD; do
    [[ ${!setting} == 0 || ${!setting} == 1 ]] || fail "$setting must be 0 or 1."
done
[[ -n $TLS_EMAIL || $ALLOW_HTTP_TEST == 1 ]] || fail 'TLS_EMAIL required unless ALLOW_HTTP_TEST=1 (isolated test only).'
[[ $RATE_LIMIT_DRY_RUN == on || $RATE_LIMIT_DRY_RUN == off ]] || fail 'RATE_LIMIT_DRY_RUN must be on or off.'
[[ $REPORT_INTERVAL_MIN =~ ^([5-9]|[1-5][0-9]|60)$ ]] || fail 'REPORT_INTERVAL_MIN must be 5-60.'
for setting in CLOUDFLARE_ONLY CLOUDFLARE_PROXY; do
    case ${!setting} in auto|0|1) ;; *) fail "$setting must be auto, 0 or 1.";; esac
done
if [[ -n $CF_DNS_CREDENTIALS ]]; then
    [[ -n $TLS_EMAIL && $CF_DNS_CREDENTIALS == /* && -f $CF_DNS_CREDENTIALS && ! -L $CF_DNS_CREDENTIALS ]] || fail 'DNS-01 needs TLS_EMAIL and a root-owned absolute regular credentials file.'
    [[ $(stat -c '%u:%a' "$CF_DNS_CREDENTIALS") == 0:600 || $(stat -c '%u:%a' "$CF_DNS_CREDENTIALS") == 0:400 ]] || fail 'Cloudflare credentials must be owned by root, mode 0600 or 0400.'
    [[ $(grep -Ec '^[[:space:]]*dns_cloudflare_api_token[[:space:]]*=[[:space:]]*[^[:space:]]+' "$CF_DNS_CREDENTIALS") == 1 ]] || fail 'Provide exactly one dns_cloudflare_api_token entry.'
    if grep -Eq '^[[:space:]]*dns_cloudflare_(email|api_key)[[:space:]]*=' "$CF_DNS_CREDENTIALS"; then fail 'Use a scoped API token, not a global API key.'; fi
fi
if [[ $CLOUDFLARE_ONLY == auto ]]; then
    CLOUDFLARE_ONLY=0; [[ -z $CF_DNS_CREDENTIALS ]] || CLOUDFLARE_ONLY=1
fi
if [[ $CLOUDFLARE_PROXY == auto ]]; then
    CLOUDFLARE_PROXY=0; [[ $CLOUDFLARE_ONLY == 0 && -z $CLOUDFLARE_AOP_CA ]] || CLOUDFLARE_PROXY=1
fi
if [[ $CLOUDFLARE_ONLY == 1 ]]; then
    [[ -n $CF_DNS_CREDENTIALS && $CLOUDFLARE_PROXY == 1 ]] || fail 'Cloudflare-only ingress requires DNS-01 credentials and Cloudflare proxy IP handling.'
    [[ $SSH_PORT != 80 && $SSH_PORT != 443 ]] || fail 'SSH cannot use an origin-filtered web port.'
fi
if [[ -n $CLOUDFLARE_AOP_CA && $CLOUDFLARE_PROXY != 1 ]]; then fail 'AOP requires Cloudflare proxy IP handling.'; fi
if [[ -n $SSH_ALLOW_CIDR ]]; then
    command -v python3 >/dev/null || fail 'Install python3 first to validate SSH_ALLOW_CIDR.'
    ssh_family=$(python3 -c 'import ipaddress,sys; n=ipaddress.ip_network(sys.argv[1],strict=True); assert n.prefixlen>0; print("ipv"+str(n.version))' "$SSH_ALLOW_CIDR") || fail 'Invalid SSH_ALLOW_CIDR; use an exact CIDR such as 192.0.2.10/32.'
    if [[ -n ${SSH_CONNECTION:-} ]]; then
        python3 -c 'import ipaddress,sys; assert ipaddress.ip_address(sys.argv[1]) in ipaddress.ip_network(sys.argv[2])' "${SSH_CONNECTION%% *}" "$SSH_ALLOW_CIDR" || fail 'Current SSH source is outside SSH_ALLOW_CIDR.'
    fi
fi
if [[ -n $CLOUDFLARE_AOP_CA ]]; then
    [[ -n $TLS_EMAIL && $CLOUDFLARE_AOP_CA == /* && -f $CLOUDFLARE_AOP_CA && -r $CLOUDFLARE_AOP_CA ]] || fail 'Cloudflare AOP requires TLS_EMAIL and a readable absolute dedicated CA PEM path.'
    command -v openssl >/dev/null || fail 'Install openssl before supplying CLOUDFLARE_AOP_CA.'
    openssl x509 -in "$CLOUDFLARE_AOP_CA" -noout >/dev/null || fail 'Invalid AOP CA certificate.'
    openssl x509 -in "$CLOUDFLARE_AOP_CA" -noout -ext basicConstraints | grep -q 'CA:TRUE' || fail 'AOP PEM must contain a dedicated CA certificate.'
    if openssl x509 -in "$CLOUDFLARE_AOP_CA" -noout -subject -issuer | grep -Eqi 'Cloudflare Inc|CloudFlare, Inc|Cloudflare Origin Pull'; then
        fail 'Use a privately generated dedicated CA, not a Cloudflare-issued/shared CA.'
    fi
fi
[[ $RUN_VALKEY_TESTS == 0 || $RUN_VALKEY_TESTS == 1 ]] || fail 'RUN_VALKEY_TESTS must be 0 or 1.'
[[ $(uname -m) == x86_64 || $(uname -m) == aarch64 ]] || fail 'Vendor repositories are targeted at x86_64/aarch64.'
[[ -f /sys/fs/cgroup/cgroup.controllers ]] || fail 'A unified cgroup v2 hierarchy is required for resource limits.'
for controller in cpu memory; do
    grep -qw "$controller" /sys/fs/cgroup/cgroup.controllers || fail "Missing cgroup controller: $controller"
done
if (( RECOVERY == 0 )); then
[[ ! -e $STATE && ! -e $APP_DIR && ! -e $ROOT_CNF ]] || fail 'Previous installation or app detected. Do not rerun; inspect state/log or restore the snapshot.'
# Prevent a renamed installer from treating a previous private-bundle host as fresh.
for legacy in /var/lib/classifieds-installer /var/www/classifieds /root/.classifieds-mysql-root.cnf; do
    [[ ! -e $legacy && ! -L $legacy ]] || fail 'Legacy installation detected. Use its original tools and migrate on a fresh host.'
done
for path in /var/lib/mysql /var/lib/valkey /etc/valkey /etc/nginx /etc/php-fpm.d /opt/laravel-node /usr/local/bin/node /usr/local/bin/npm /usr/local/bin/npx; do
    [[ ! -e $path && ! -L $path ]] || fail "Existing service path: $path. Use a fresh host."
done
for pkg in nginx php-fpm mysql-server mysql8.4 mysql8.4-server mysql8.4-common mysql8.4-errmsg mysql-community-server mysql-community-client mariadb-server valkey redis nodejs nodejs-npm npm; do
    if rpm -q "$pkg" >/dev/null 2>&1; then fail "Already installed: $pkg"; fi
done
for account in "$APP_USER" laravel-build valkey; do
    if getent passwd "$account" >/dev/null; then fail "Existing system account: $account"; fi
done
ports=(80 443 3306 33060 6379 6380)
if [[ $INSTALL_CROWDSEC == 1 ]]; then ports+=(8080 6060); fi
if [[ $INSTALL_MONITORING == 1 ]]; then ports+=(3000 3100 9096 12345); fi
for port in "${ports[@]}"; do
    if ss -H -ltn "sport = :$port" | grep -q .; then fail "TCP port $port is in use."; fi
done
fi # fresh-host conflict checks
RAM_MB=$(awk '/^MemTotal:/ {printf "%d", $2/1024}' /proc/meminfo)
(( RAM_MB >= 7000 )) || fail 'V1 production profile requires at least 8 GB nominal RAM.'
FREE_MB=$(df -Pm /var | awk 'END {print $4}')
if [[ $INSTALL_MONITORING == 1 ]]; then
    (( RAM_MB >= 14000 && FREE_MB >= 30720 && $(nproc) >= 4 )) || fail 'Optional full monitoring requires 16 GB nominal RAM, 4 vCPU and at least 30 GiB free in /var.'
    for path in /etc/grafana /etc/alloy /etc/loki /etc/laravel-monitoring /var/lib/laravel-monitoring /root/.laravel-grafana.env; do
        [[ ! -e $path ]] || fail "Existing monitoring path: $path"
    done
    for pkg in grafana grafana-enterprise alloy loki prometheus; do
        if rpm -q "$pkg" >/dev/null 2>&1; then fail "Existing monitoring package: $pkg"; fi
    done
fi
if [[ $INSTALL_CROWDSEC == 1 && -e /etc/crowdsec ]]; then fail 'Existing CrowdSec configuration'; fi
if (( RECOVERY < 3 )); then
    for path in /var/log/laravel-traffic /var/lib/laravel-reports /var/lib/laravel-crawler-ips; do
        [[ ! -e $path && ! -L $path ]] || fail "Existing traffic data: $path"
    done
fi # Nginx recovery validates its expected traffic directory separately
(( FREE_MB >= 20480 )) || fail 'At least 20 GiB free in /var is required; more for actual listings/uploads.'
CPU_COUNT=$(nproc)
(( CPU_COUNT >= 2 )) || fail 'At least two vCPUs required.'
# Leave budget for OS, report and backup bursts, plus optional monitoring.
APP_RAM_MB=$((RAM_MB - 2560))
if [[ $INSTALL_CROWDSEC == 1 ]]; then APP_RAM_MB=$((APP_RAM_MB - 512)); fi
if [[ $INSTALL_MONITORING == 1 ]]; then APP_RAM_MB=$((APP_RAM_MB - 6144)); fi
(( APP_RAM_MB >= 3500 )) || fail 'Insufficient application RAM after optional services; disable monitoring or increase RAM.'
MYSQL_BUFFER_MB=$(( APP_RAM_MB * 32 / 100 / 256 * 256 ))
(( MYSQL_BUFFER_MB >= 512 )) || MYSQL_BUFFER_MB=512
(( MYSQL_BUFFER_MB <= 16384 )) || MYSQL_BUFFER_MB=16384
VALKEY_DURABLE_MB=$(( APP_RAM_MB / 12 / 128 * 128 ))
VALKEY_CACHE_MB=$VALKEY_DURABLE_MB
(( VALKEY_DURABLE_MB >= 256 )) || VALKEY_DURABLE_MB=256
(( VALKEY_CACHE_MB >= 256 )) || VALKEY_CACHE_MB=256
PHP_CHILDREN=$(( APP_RAM_MB / 640 ))
(( PHP_CHILDREN <= CPU_COUNT * 3 )) || PHP_CHILDREN=$(( CPU_COUNT * 3 ))
(( PHP_CHILDREN >= 4 )) || PHP_CHILDREN=4
(( PHP_CHILDREN <= 48 )) || PHP_CHILDREN=48
PHP_START=2; PHP_SPARE_MAX=4; QUEUE_WORKERS=1; REDO_MB=512; MYSQL_CONNECTIONS=80
if (( PHP_CHILDREN >= 12 )); then PHP_START=4; PHP_SPARE_MAX=8; fi
if (( APP_RAM_MB >= 10000 && CPU_COUNT >= 8 )); then QUEUE_WORKERS=2; REDO_MB=2048; MYSQL_CONNECTIONS=100; fi
IO_CAP=200; IO_MAX=400
if [[ $FAST_STORAGE == 1 ]]; then IO_CAP=2000; IO_MAX=4000; fi
# Lock root provisioning against concurrent invocations before any mount or OS changes.
install -d -m 0700 /run/laravel-provision
[[ ! -L /run/laravel-provision && $(stat -c '%u:%a' /run/laravel-provision) == 0:700 ]] || fail 'Untrusted installer lock directory.'
exec 7>/run/laravel-provision/install.lock
flock -n 7 || fail 'Another installer is running.'
step 'Checking release files and embedded code (PHP lint repeats after PHP installation)'
python3 -B "$SCRIPT_DIR/tools/checksums.py" --check
bash "$SCRIPT_DIR/tests/smoke.sh"
python3 -B "$SCRIPT_DIR/tests/validate_embedded.py" --allow-missing-php
if [[ -n $TLS_EMAIL && -z $CF_DNS_CREDENTIALS ]]; then
    getent ahosts "$DOMAIN" >/dev/null || fail 'Hostname does not resolve. Point public DNS at this server before using HTTP-01.'
    printf 'Direct HTTP-01: DNS resolves; verify public A/AAAA and provider ingress TCP 80/443 before continuing.\n'
fi
if [[ $BACKUP_ENABLED == 1 ]]; then
    if (( RECOVERY == 0 )); then prepare_backup_mount; fi
    [[ -d /backup && ! -L /backup && $(stat -c %u /backup) == 0 ]] || fail 'Prepare a root-owned /backup mount; no formatting is performed.'
    (( (8#$(stat -c %a /backup) & 0022) == 0 )) || fail '/backup is group/world writable.'
    mountpoint -q /backup || fail '/backup is not mounted. Refusing to use the root disk.'
    [[ $(stat -c %d /backup) != $(stat -c %d /) ]] || fail '/backup must be a separate filesystem.'
    BACKUP_UUID=$(findmnt -n -o UUID --mountpoint /backup)
    [[ $BACKUP_UUID =~ ^[A-Za-z0-9-]+$ ]] || fail 'Cannot establish backup filesystem UUID.'
    (( $(df -Pm /backup | awk 'END{print $4}') >= 20480 )) || fail 'At least 20 GiB free on /backup required.'
    for p in /backup/laravel-restic /backup/.laravel-v1-stage "$BACKUP_KEY" /var/cache/laravel-restic; do
        [[ ! -e $p && ! -L $p ]] || fail "Existing backup component: $p. Preserve it and review before reinstalling."
    done
fi
BUILD_JOBS=$(nproc)
(( BUILD_JOBS <= RAM_MB / 1400 )) || BUILD_JOBS=$(( RAM_MB / 1400 ))
(( BUILD_JOBS >= 1 )) || BUILD_JOBS=1
(( BUILD_JOBS <= 8 )) || BUILD_JOBS=8

if (( RECOVERY >= 3 )); then
    nginx_recovery_check
    if (( RECOVERY == 3 )); then
        printf '%s\n' 'Check only. No application files or services changed. Take a snapshot before recovery.'
        exit 0
    fi
    nginx_recovery_begin
    APP_SCHEME=https
elif (( RECOVERY != 0 )); then
    recovery_check
    if (( RECOVERY == 1 )); then
        printf '%s\n' 'Check only. No application files or services changed. Take a snapshot before recovery.'
        exit 0
    fi
    recovery_begin
    APP_SCHEME=https
else
prepare_host
[[ $(getenforce) == Enforcing ]] || fail 'Host preparation did not establish SELinux enforcing mode.'
prep_phase ready
if [[ $PREPARE_ONLY == 1 ]]; then
    printf '\nPreflight preparation complete. No application packages or services were installed.\n'
    printf 'Test a second SSH connection. To continue with saved website settings:\n  cd %q && bash install.sh --resume\n' "$SCRIPT_DIR"
    exit 0
fi
# Preserve a partial application marker once the non-resumable provisioning phase starts.
install -d -m 0700 "$STATE"
( umask 077; printf '1\n' > "$STATE/version"; printf '1.2.7\n' > "$STATE/release"; printf '%s\n' "$DOMAIN" > "$STATE/domain" )
prep_finish
if [[ $BACKUP_ENABLED == 1 ]]; then ( umask 077; printf '%s\n' "$BACKUP_UUID" > "$STATE/backup-uuid" ); fi
install -m 0600 /dev/null "$LOG"
fi # preparation versus recovery
RECORD_PHASE=1
exec > >(tee -a "$LOG") 2>&1
WORK=$(mktemp -d /var/tmp/laravel-install.XXXXXXXX)
trap 'rc=$?; if (( rc != 0 )); then printf "\nInstallation stopped (exit %s, line %s). Inspect %s; do not blindly rerun.\n" "$rc" "$LINENO" "$LOG" >&2; fi' ERR
trap 'rm -rf -- "$WORK"' EXIT
fetch() { curl --proto '=https' --proto-redir '=https' -fSL --retry 3 --connect-timeout 20 "$1" -o "$2"; }
new_password() { printf 'Aa1!%s' "$(openssl rand -hex 32)"; }
app() { (cd "$APP_DIR" && runuser -u "$APP_USER" -- env PATH=/usr/local/bin:/usr/bin:/bin "$@"); }

if (( RECOVERY == 0 )); then
step 'Installing application repositories and dependencies'
dnf -y install dnf-plugins-core ca-certificates curl gnupg2 openssl git unzip tar gzip \
    gcc gcc-c++ make openssl-devel systemd-devel tcl python3 acl \
    policycoreutils-python-utils firewalld chrony epel-release
# CRB is required by some Remi/EPEL dependencies.
dnf config-manager --set-enabled crb
dnf -y install https://rpms.remirepo.net/enterprise/remi-release-10.rpm
dnf -y module reset php
dnf -y module enable php:remi-8.5

# Use official stable Nginx RPM repository; verify every primary key in its bundle.
fetch https://nginx.org/keys/nginx_signing.key "$WORK/nginx.key"
mapfile -t nginx_keys < <(gpg --batch --with-colons --show-keys "$WORK/nginx.key" | awk -F: '$1=="pub"{p=1;next} $1=="fpr"&&p{print $10;p=0}')
(( ${#nginx_keys[@]} >= 1 )) || fail 'No primary Nginx signing key found.'
for key in "${nginx_keys[@]}"; do
    case "$key" in
        8540A6F18833A80E9C1653A42FD21310B49F6B46|573BFD6B3D8FBC641079A6ABABF5BD827BD9BF62|9E9BE90EACBCDE69FE9B204CBCDCD8A38D88A2B3) ;;
        *) fail "Unrecognized Nginx key: $key; verify upstream key rotation." ;;
    esac
done
install -m 0644 "$WORK/nginx.key" /etc/pki/rpm-gpg/RPM-GPG-KEY-nginx-laravel
rpm --import /etc/pki/rpm-gpg/RPM-GPG-KEY-nginx-laravel
cat > /etc/yum.repos.d/nginx-laravel.repo <<'EOF'
[nginx-stable]
name=Official Nginx stable packages
baseurl=https://nginx.org/packages/centos/10/$basearch/
enabled=1
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-nginx-laravel
module_hotfixes=true
includepkgs=nginx*
EOF
fetch "https://dev.mysql.com/get/$MYSQL_REPO_RPM" "$WORK/$MYSQL_REPO_RPM"
dnf -y install "$WORK/$MYSQL_REPO_RPM"
# The 8.4 repository setup RPM enables 8.4 by default. Explicitly disable other
# MySQL server/tool tracks while leaving connectors alone.
mapfile -t mysql_repos < <(dnf -q repolist --all | awk '$1 ~ /^mysql/ {print $1}')
for repo in "${mysql_repos[@]}"; do
    case "$repo" in
        mysql-8.4-lts-community|mysql-tools-8.4-lts-community|mysql-connectors-community) ;;
        *) dnf config-manager --set-disabled "$repo" ;;
    esac
done
dnf config-manager --set-enabled mysql-8.4-lts-community
# Force HTTPS for vendor repository URLs; RPM signature validation remains on.
for f in /etc/yum.repos.d/mysql*.repo; do
    [[ -f $f ]] || continue
    sed -i 's|http://repo.mysql.com/|https://repo.mysql.com/|g' "$f"
done

# EL10 AppStream can supply mysql8.4-server via weak dependencies even when
# mysql-community-server was requested explicitly. These families overlap on
# disk. Preserve the targeted exclusion for later DNF upgrades as well.
step 'Selecting official MySQL 8.4 LTS packages (excluding AppStream MySQL RPMs)'
dnf config-manager --save --setopt='appstream.excludepkgs=mysql8.4*' appstream
# Retain mysql-selinux and other legitimate dependencies; do not disable
# AppStream, GPG checking, or RPM transaction conflict checks.
dnf -y --exclude='mysql8.4*' install "nginx-${NGINX_VERSION}" mysql-community-server mysql-selinux \
    php-cli php-fpm php-common php-mysqlnd php-mbstring php-xml php-gd \
    php-intl php-bcmath php-process php-soap php-pecl-zip php-pecl-redis6 \
    php-pecl-imagick xz
[[ $(nginx -v 2>&1) == "nginx version: nginx/$NGINX_VERSION" ]] || fail 'Wrong Nginx release.'
php -r 'exit(PHP_MAJOR_VERSION===8 && PHP_MINOR_VERSION===5 ? 0 : 1);' || fail 'Wrong PHP branch.'
php -r 'foreach (["ctype","curl","dom","fileinfo","filter","hash","mbstring","openssl","pcre","PDO","pdo_mysql","session","tokenizer","xml","zip","intl","bcmath","gd","imagick","redis","Zend OPcache"] as $e) {if(!extension_loaded($e)){fwrite(STDERR,"Missing PHP extension: $e\n");exit(1);}}'
[[ $(rpm -q --qf '%{VERSION}' mysql-community-server) == 8.4.* ]] || fail 'Wrong MySQL branch.'
installed_names=$(rpm -qa --qf '%{NAME}\n')
if grep -q '^mysql8\.4' <<< "$installed_names"; then fail 'Mixed MySQL package families detected; stop and inspect RPM state.'; fi
python3 -B "$SCRIPT_DIR/tests/validate_embedded.py"
if [[ -n $TLS_EMAIL ]]; then dnf -y install certbot; fi
if [[ -n $CF_DNS_CREDENTIALS ]]; then
    dnf -y install python3-certbot-dns-cloudflare
    install -d -m 0700 /etc/letsencrypt/laravel-secrets
    install -m 0600 "$CF_DNS_CREDENTIALS" /etc/letsencrypt/laravel-secrets/cloudflare.ini
fi
if [[ $CLOUDFLARE_ONLY == 1 ]]; then
    dnf -y install nftables
    if systemctl is-active --quiet nftables.service || systemctl is-enabled --quiet nftables.service; then fail 'Existing nftables service may overwrite rules. Use a fresh host.'; fi
    if nft list table inet laravel_origin >/dev/null 2>&1; then fail 'Existing laravel_origin firewall table.'; fi
fi
systemctl enable --now chronyd

step 'Installing Node.js runtime libraries from AlmaLinux repositories'
# Upstream Node binaries are not RPMs and do not declare RPM dependencies.
# Keep these shared libraries installed during stack removal.
dnf -y install libatomic libgcc libstdc++

step 'Installing official checksum-pinned Node.js 26 LTS and bundled npm'
# Published in the upstream v26.15.0 signed SHASUMS (2026-12-09).
case $(uname -m) in
    x86_64) node_arch=x64; node_sha=8cca2e7a67e8e7d21ba7929638b18c5ad1c77a3229c1105b687dd1522b7c3fc6;;
    aarch64) node_arch=arm64; node_sha=9e5b85bcf94d014fa1790a3215f9d72974ad5832fa9f9b9459fa01d415fd30af;;
    *) fail 'Unsupported Node.js architecture.';;
esac
node_file="node-v${NODE_VERSION}-linux-${node_arch}.tar.xz"
for path in /opt/laravel-node /usr/local/bin/node /usr/local/bin/npm /usr/local/bin/npx; do
    [[ ! -e $path && ! -L $path ]] || fail "Existing Node.js path: $path"
done
fetch "https://nodejs.org/dist/v${NODE_VERSION}/$node_file" "$WORK/$node_file"
printf '%s  %s\n' "$node_sha" "$WORK/$node_file" | sha256sum --check --strict
install -d -m 0755 /opt/laravel-node
( umask 022; tar --extract --xz --file="$WORK/$node_file" --directory=/opt/laravel-node --strip-components=1 --no-same-owner --no-same-permissions )
restorecon -RF /opt/laravel-node
# Validate the checksum-verified executable before publishing managed links.
verify_node_runtime /opt/laravel-node "$NODE_VERSION" "$NPM_VERSION"
for tool in node npm npx; do ln -s "/opt/laravel-node/bin/$tool" "/usr/local/bin/$tool"; done
restorecon -RF /usr/local/bin/node /usr/local/bin/npm /usr/local/bin/npx

step 'Installing checksum-verified Composer 2 and compiling Valkey 9.2.2'
fetch https://getcomposer.org/installer "$WORK/composer-setup.php"
fetch https://composer.github.io/installer.sig "$WORK/composer.sig"
composer_sha=$(tr -d '\r\n' < "$WORK/composer.sig")
[[ $composer_sha =~ ^[0-9a-fA-F]{96}$ ]] || fail 'Invalid Composer installer checksum.'
printf '%s  %s\n' "$composer_sha" "$WORK/composer-setup.php" | sha384sum --check --strict
php "$WORK/composer-setup.php" --2 --install-dir=/usr/local/bin --filename=composer
chmod 0755 /usr/local/bin/composer

fetch "https://github.com/valkey-io/valkey/archive/refs/tags/${VALKEY_VERSION}.tar.gz" "$WORK/valkey.tar.gz"
printf '%s  %s\n' "$VALKEY_SHA256" "$WORK/valkey.tar.gz" | sha256sum --check --strict
useradd --system --user-group --create-home --home-dir /var/lib/laravel-build --shell /sbin/nologin laravel-build
# Build as an unprivileged account rather than executing upstream build scripts as root.
chmod 0711 "$WORK"
install -d -o laravel-build -g laravel-build -m 0700 "$WORK/build"
chmod 0644 "$WORK/valkey.tar.gz"
runuser -u laravel-build -- tar -xzf "$WORK/valkey.tar.gz" -C "$WORK/build"
VALKEY_SRC="$WORK/build/valkey-$VALKEY_VERSION"
runuser -u laravel-build -- make -C "$VALKEY_SRC" -j"$BUILD_JOBS" BUILD_TLS=yes USE_SYSTEMD=yes
if [[ $RUN_VALKEY_TESTS == 1 ]]; then
    runuser -u laravel-build -- make -C "$VALKEY_SRC" test
fi
for bin in valkey-server valkey-cli valkey-benchmark valkey-check-aof valkey-check-rdb; do
    install -m 0755 "$VALKEY_SRC/src/$bin" "/usr/local/bin/$bin"
done
/usr/local/bin/valkey-server --version | grep -Eq '(^| )v=9\.2\.2( |$)' || fail 'Wrong Valkey release.'
# Remove the temporary build identity, not the application/service users.
userdel -r laravel-build
chmod 0700 "$WORK"

step 'Configuring Valkey: durable sessions/queues plus an evictable cache'
useradd --system --user-group --no-create-home --home-dir /var/lib/valkey --shell /sbin/nologin valkey
install -d -o root -g valkey -m 0750 /etc/valkey
install -d -o root -g valkey -m 0750 /var/lib/valkey
# Hex secrets avoid quoting ambiguities in Valkey and dotenv.
DURABLE_PASS=$(openssl rand -hex 32)
CACHE_PASS=$(openssl rand -hex 32)
write_valkey() {
    local name=$1 port=$2 pass=$3 memory=$4 policy=$5 aof=$6
    install -d -o valkey -g valkey -m 0750 "/var/lib/valkey/$name"
    install -o root -g valkey -m 0640 /dev/null "/etc/valkey/$name.conf"
    cat > "/etc/valkey/$name.conf" <<EOF
bind 127.0.0.1
protected-mode yes
port $port
daemonize no
supervised systemd
logfile ""
dir /var/lib/valkey/$name
requirepass $pass
maxmemory ${memory}mb
maxmemory-policy $policy
appendonly $aof
appendfsync everysec
EOF
    if [[ $aof == yes ]]; then
        printf 'save 900 1\nsave 300 10\nsave 60 10000\n' >> "/etc/valkey/$name.conf"
    else
        printf 'save ""\n' >> "/etc/valkey/$name.conf"
    fi
}
write_valkey durable 6379 "$DURABLE_PASS" "$VALKEY_DURABLE_MB" noeviction yes
write_valkey cache 6380 "$CACHE_PASS" "$VALKEY_CACHE_MB" allkeys-lfu no
cat > /etc/systemd/system/valkey@.service <<'EOF'
[Unit]
Description=Valkey key-value service (%i)
After=network.target

[Service]
Type=notify
User=valkey
Group=valkey
ExecStart=/usr/local/bin/valkey-server /etc/valkey/%i.conf
Restart=on-failure
RestartSec=3
TimeoutStartSec=120
TimeoutStopSec=120
LimitNOFILE=65536
UMask=0027
NoNewPrivileges=yes
PrivateTmp=yes
ProtectSystem=strict
ProtectHome=yes
ReadWritePaths=/var/lib/valkey/%i

[Install]
WantedBy=multi-user.target
EOF
cat > /etc/sysctl.d/99-laravel-valkey.conf <<'EOF'
vm.overcommit_memory = 1
net.core.somaxconn = 4096
vm.swappiness = 10
EOF
sysctl -p /etc/sysctl.d/99-laravel-valkey.conf
restorecon -F /usr/local/bin/valkey-{server,cli,benchmark,check-aof,check-rdb}
restorecon -RF /etc/valkey /var/lib/valkey
systemctl daemon-reload
for name in durable cache; do
    runuser -u valkey -- test -r "/etc/valkey/$name.conf" || fail "Unreadable Valkey config: $name"
    runuser -u valkey -- test -w "/var/lib/valkey/$name" || fail "Unwritable Valkey data: $name"
done
start_checked valkey@durable.service valkey@cache.service
verify_private_listener 6379
verify_private_listener 6380
[[ $(VALKEYCLI_AUTH="$DURABLE_PASS" /usr/local/bin/valkey-cli -h 127.0.0.1 -p 6379 ping) == PONG ]] || fail 'Durable Valkey check failed.'
[[ $(VALKEYCLI_AUTH="$CACHE_PASS" /usr/local/bin/valkey-cli -h 127.0.0.1 -p 6380 ping) == PONG ]] || fail 'Cache Valkey check failed.'

step 'Configuring and securing MySQL Community 8.4 LTS'
# Vendor RPM default /etc/my.cnf includes /etc/my.cnf.d on EL10.
install -d -m 0755 /etc/my.cnf.d
if ! grep -Eq '^[[:space:]]*!includedir[[:space:]]+/etc/my\.cnf\.d/?([[:space:]]|$)' /etc/my.cnf; then
    printf '\n!includedir /etc/my.cnf.d\n' >> /etc/my.cnf
fi
cat > /etc/my.cnf.d/90-laravel.cnf <<EOF
[mysqld]
bind-address=127.0.0.1
mysqlx-bind-address=127.0.0.1
skip-name-resolve=ON
local-infile=OFF
character-set-server=utf8mb4
collation-server=utf8mb4_0900_ai_ci
innodb-buffer-pool-size=${MYSQL_BUFFER_MB}M
max-connections=$MYSQL_CONNECTIONS
mysqlx=OFF
innodb-redo-log-capacity=${REDO_MB}M
innodb-io-capacity=$IO_CAP
innodb-io-capacity-max=$IO_MAX
innodb-flush-neighbors=0
innodb-flush-log-at-trx-commit=1
sync-binlog=1
innodb-doublewrite=ON
binlog-expire-logs-seconds=604800
max-binlog-size=256M
tmp-table-size=32M
max-heap-table-size=32M
temptable-max-ram=256M
performance-schema=ON
EOF
mysql_config_permissions
runuser -u mysql -- mysqld --validate-config
start_checked mysqld.service
verify_private_listener 3306
[[ -z $(ss -H -ltn 'sport = :33060') ]] || fail 'Unexpected MySQL X Protocol listener.'
TEMP_PASS=$(awk '/temporary password is generated for root@localhost:/ {p=$NF} END{print p}' /var/log/mysqld.log)
[[ -n $TEMP_PASS ]] || fail 'MySQL temporary password not found in /var/log/mysqld.log.'
MYSQL_ROOT_PASS=$(new_password)
DB_PASS=$(new_password)
install -m 0600 /dev/null "$ROOT_CNF"
cat > "$ROOT_CNF" <<EOF
[client]
user=root
password="$MYSQL_ROOT_PASS"
protocol=socket
EOF
# Keep secrets out of argv and logs; SQL is passed on stdin.
MYSQL_PWD="$TEMP_PASS" mysql --user=root --protocol=socket --connect-expired-password <<SQL
ALTER USER 'root'@'localhost' IDENTIFIED BY '$MYSQL_ROOT_PASS';
SQL
unset TEMP_PASS MYSQL_ROOT_PASS
mysql --defaults-extra-file="$ROOT_CNF" <<SQL
DROP USER IF EXISTS ''@'localhost';
DROP USER IF EXISTS ''@'%';
DROP DATABASE IF EXISTS test;
CREATE DATABASE \`$DB_NAME\` CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
CREATE USER '$DB_USER'@'127.0.0.1' IDENTIFIED BY '$DB_PASS';
GRANT ALL PRIVILEGES ON \`$DB_NAME\`.* TO '$DB_USER'@'127.0.0.1';
SQL
mysql --defaults-extra-file="$ROOT_CNF" --batch --skip-column-names -e 'SELECT VERSION();'
verify_mysql_runtime

step 'Creating a Laravel 13 application and compiling frontend assets'
useradd --system --user-group --create-home --home-dir /var/lib/laravel-app --shell /sbin/nologin "$APP_USER"
install -d -o "$APP_USER" -g "$APP_USER" -m 0750 "$APP_DIR"
# No Composer root execution, no skeleton post-create scripts (which might run SQLite migrations).
app /usr/local/bin/composer create-project laravel/laravel . '^13.0' --prefer-dist --no-interaction --no-dev --no-scripts
# Explicitly run production autoload generation after .env is configured.
[[ -f $APP_DIR/artisan && -f $APP_DIR/config/database.php ]] || fail 'Laravel skeleton missing.'
APP_SCHEME=http
SESSION_SECURE=false
if [[ -n $TLS_EMAIL ]]; then APP_SCHEME=https; SESSION_SECURE=true; fi
# Remove the skeleton .env if generated, and write a private environment file.
install -o "$APP_USER" -g "$APP_USER" -m 0600 /dev/null "$APP_DIR/.env"
cat > "$APP_DIR/.env" <<EOF
APP_NAME=Laravel
APP_ENV=production
APP_KEY=
APP_DEBUG=false
APP_URL=$APP_SCHEME://$DOMAIN
APP_LOCALE=en
APP_FALLBACK_LOCALE=en
LOG_CHANNEL=daily
LOG_LEVEL=warning
LOG_DAILY_DAYS=14
DB_CONNECTION=mysql
DB_HOST=127.0.0.1
DB_PORT=3306
DB_DATABASE=$DB_NAME
DB_USERNAME=$DB_USER
DB_PASSWORD="$DB_PASS"
DB_CHARSET=utf8mb4
DB_COLLATION=utf8mb4_0900_ai_ci
SESSION_DRIVER=redis
SESSION_CONNECTION=default
SESSION_LIFETIME=120
SESSION_ENCRYPT=true
SESSION_SECURE_COOKIE=$SESSION_SECURE
SESSION_HTTP_ONLY=true
SESSION_SAME_SITE=lax
CACHE_STORE=redis
REDIS_CACHE_CONNECTION=cache
REDIS_CACHE_LOCK_CONNECTION=default
QUEUE_CONNECTION=redis
REDIS_QUEUE_CONNECTION=default
REDIS_QUEUE_RETRY_AFTER=180
REDIS_CLIENT=phpredis
REDIS_HOST=127.0.0.1
REDIS_PORT=6379
REDIS_PASSWORD=$DURABLE_PASS
REDIS_DB=0
REDIS_CACHE_PORT=6380
REDIS_CACHE_PASSWORD=$CACHE_PASS
REDIS_CACHE_DB=1
REDIS_RATE_LIMIT_DB=2
TURNSTILE_SITE_KEY=
TURNSTILE_SECRET_KEY=
FILESYSTEM_DISK=local
MAIL_MAILER=log
BROADCAST_CONNECTION=log
EOF
# Laravel's default Redis cache block shares REDIS_PORT and REDIS_PASSWORD.
# Patch only that block; abort if the upstream skeleton changes unexpectedly.
python3 - "$APP_DIR/config/database.php" <<'PY'
from pathlib import Path
import re, sys
p = Path(sys.argv[1])
s = p.read_text()
match = re.search(r"(?m)^([ \t]*)'cache'\s*=>\s*\[\s*\n(.*?)^\1\],", s, re.S | re.M)
if not match or "REDIS_CACHE_DB" not in match.group(2):
    raise SystemExit("Unexpected Laravel Redis cache configuration; inspect config/database.php")
block = match.group(0)
for old, new in {"REDIS_URL": "REDIS_CACHE_URL", "REDIS_PORT": "REDIS_CACHE_PORT", "REDIS_PASSWORD": "REDIS_CACHE_PASSWORD"}.items():
    token = "'" + old + "'"
    if block.count(token) != 1:
        raise SystemExit(f"Expected exactly one {old} in the Redis cache block")
    block = block.replace(token, "'" + new + "'")
s = s[:match.start()] + block + s[match.end():]
p.write_text(s)
PY
app php -l config/database.php
step 'Installing Laravel security integration and named rate limits'
# A separate logical database on the non-evicting instance protects counters
# from the general cache's LFU eviction. Never FLUSHDB/FLUSHALL this instance.
python3 - "$APP_DIR/config/database.php" "$APP_DIR/config/cache.php" "$APP_DIR/bootstrap/app.php" "$APP_DIR/bootstrap/providers.php" <<'PY'
from pathlib import Path
import re, sys
p, c, b, providers = map(Path, sys.argv[1:])
s = p.read_text()
m = re.search(r"(?m)^([ \t]*)'default'\s*=>\s*\[\s*\n(.*?)^\1\],", s, re.S | re.M)
if not m or 'REDIS_DB' not in m.group(2):
    raise SystemExit('Unexpected Laravel default Redis connection')
block = m.group(0).replace("'default'", "'ratelimits'", 1).replace("env('REDIS_DB', '0')", "env('REDIS_RATE_LIMIT_DB', '2')")
if 'REDIS_RATE_LIMIT_DB' not in block:
    # Accept numeric defaults as well as string defaults.
    block = re.sub(r"env\('REDIS_DB',\s*['\"]?0['\"]?\)", "env('REDIS_RATE_LIMIT_DB', '2')", block)
if 'REDIS_RATE_LIMIT_DB' not in block:
    raise SystemExit('Unexpected Redis database default')
p.write_text(s[:m.end()]+'\n\n'+block+s[m.end():])
s = c.read_text()
if re.search(r"(?m)^\s*'limiter'\s*=>", s):
    s, n = re.subn(r"(?m)^(\s*'limiter'\s*=>)[^\n]+", r"\1 'ratelimits',", s, count=1)
else:
    s, n = re.subn(r"(?m)^(\s*'default'\s*=>[^\n]+\n)", r"\1\n    'limiter' => 'ratelimits',\n", s, count=1)
if n != 1:
    raise SystemExit('Unexpected cache configuration')
s, n = re.subn(r"(?m)^(\s*'stores'\s*=>\s*\[\s*\n)", r"\1        'ratelimits' => [\n            'driver' => 'redis',\n            'connection' => 'ratelimits',\n            'lock_connection' => 'ratelimits',\n        ],\n\n", s, count=1)
if n != 1:
    raise SystemExit('Unexpected cache stores')
c.write_text(s)
s = b.read_text()
# Do not call throttleWithRedis(): that middleware uses its own default Redis
# connection, bypassing our dedicated Laravel cache limiter configuration.
s, n = re.subn(r'(->withMiddleware\(function\s*\(Middleware\s+\$middleware\)\s*(?::\s*void\s*)?\{)', lambda m: m[0]+"\n        $middleware->alias(['turnstile' => \\App\\Http\\Middleware\\VerifyTurnstile::class]);", s, count=1)
if n != 1:
    raise SystemExit('Unexpected Laravel middleware bootstrap')
b.write_text(s)
s = providers.read_text()
s, n = re.subn(r'return\s*\[', lambda m: m[0]+"\n    App\\Providers\\LaravelSecurityServiceProvider::class,", s, count=1)
if n != 1:
    raise SystemExit('Unexpected Laravel provider bootstrap')
providers.write_text(s)
PY
install -d -o "$APP_USER" -g "$APP_USER" -m 0750 "$APP_DIR/app/Http/Middleware" "$APP_DIR/app/Providers" "$APP_DIR/resources/views/components"
cat > "$APP_DIR/app/Providers/LaravelSecurityServiceProvider.php" <<'PHP'
<?php
namespace App\Providers;

use Illuminate\Cache\RateLimiting\Limit;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\RateLimiter;
use Illuminate\Support\ServiceProvider;

class LaravelSecurityServiceProvider extends ServiceProvider
{
    public function boot(): void
    {
        // Different named limiters have separate keys. Authenticated users are
        // limited by user ID, guests by the trusted server-derived client IP.
        $actor = static fn (Request $request): string => $request->user()
            ? 'user:'.$request->user()->getAuthIdentifier()
            : 'ip:'.$request->ip();
        foreach (['browse'=>[120,1], 'search'=>[30,1], 'login'=>[5,1],
            'register'=>[3,60], 'password-reset'=>[3,60], 'post-ad'=>[10,60],
            'reveal-contact'=>[10,60], 'send-message'=>[20,60],
            'report-ad'=>[10,60], 'upload'=>[30,60], 'api'=>[60,1]] as $name => [$count,$minutes]) {
            RateLimiter::for($name, static function (Request $request) use ($actor,$count,$minutes,$name) {
                $key = in_array($name, ['login','register','password-reset'], true)
                    ? 'ip:'.$request->ip() : $actor($request);
                return Limit::perMinutes($minutes, $count)->by($key);
            });
        }
    }
}
PHP
cat > "$APP_DIR/config/laravel_security.php" <<'PHP'
<?php
return [
    'turnstile_site_key' => env('TURNSTILE_SITE_KEY', ''),
    'turnstile_secret_key' => env('TURNSTILE_SECRET_KEY', ''),
    'turnstile_hostname' => parse_url(env('APP_URL', ''), PHP_URL_HOST),
];
PHP
cat > "$APP_DIR/app/Http/Middleware/VerifyTurnstile.php" <<'PHP'
<?php
namespace App\Http\Middleware;

use Closure;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Http;
use Illuminate\Support\Facades\Cache;
use Symfony\Component\HttpFoundation\Response;

class VerifyTurnstile
{
    public function handle(Request $request, Closure $next, string $action = ''): Response
    {
        $secret = config('laravel_security.turnstile_secret_key');
        $hostname = config('laravel_security.turnstile_hostname');
        if (!$secret || !$hostname || !$action) {
            abort(503, 'Verification is not configured.');
        }
        $token = $request->input('cf-turnstile-response');
        if (!is_string($token) || $token === '' || strlen($token) > 2048) {
            abort(422, 'Verification is required.');
        }
        // Fail closed and reserve the token atomically in the durable store,
        // protecting against concurrent replay on this installation.
        try {
            if (!Cache::store('ratelimits')->add('turnstile:'.hash('sha256', $token), 1, 310)) {
                abort(422, 'Please complete a new verification.');
            }
        } catch (\Symfony\Component\HttpKernel\Exception\HttpExceptionInterface $e) {
            throw $e;
        } catch (\Throwable $e) {
            abort(503, 'Verification temporarily unavailable.');
        }
        try {
            $reply = Http::asForm()->connectTimeout(3)->timeout(6)->post(
                'https://challenges.cloudflare.com/turnstile/v0/siteverify',
                ['secret'=>$secret, 'response'=>$token, 'remoteip'=>$request->ip()]
            );
        } catch (\Throwable $e) {
            abort(503, 'Verification temporarily unavailable.');
        }
        if (!$reply->successful()) {
            abort(503, 'Verification temporarily unavailable.');
        }
        if ($reply->json('success') !== true || $reply->json('hostname') !== $hostname || $reply->json('action') !== $action) {
            abort(422, 'Verification failed. Please try again.');
        }
        return $next($request);
    }
}
PHP
cat > "$APP_DIR/resources/views/components/turnstile.blade.php" <<'BLADE'
@props(['action'])
<div class="cf-turnstile" data-sitekey="{{ config('laravel_security.turnstile_site_key') }}" data-action="{{ $action }}"></div>
@once
<script src="https://challenges.cloudflare.com/turnstile/v0/api.js" async defer></script>
@endonce
BLADE
fi # initial provisioning; a validated recovery resumes immediately below
if (( RECOVERY < 3 )); then
step 'Verifying generated application security-file ownership and readability'
security_files_permissions
# Do not invent application endpoints: the fresh Laravel skeleton has no login,
# search, listing, or contact routes. Apply named middleware when implementing them.
for f in config/cache.php config/database.php config/laravel_security.php bootstrap/app.php bootstrap/providers.php app/Providers/LaravelSecurityServiceProvider.php app/Http/Middleware/VerifyTurnstile.php; do
    app php -l "$f"
done

app /usr/local/bin/composer dump-autoload --optimize --no-dev --no-interaction
app php artisan key:generate --force --no-interaction
app php artisan migrate --force --no-interaction
app php artisan storage:link --no-interaction
if [[ -f $APP_DIR/package.json ]]; then
    if [[ -f $APP_DIR/package-lock.json ]]; then
        app npm ci --no-fund --no-audit
    else
        app npm install --no-fund --no-audit
    fi
    app npm run build
    # Runtime does not need frontend build dependencies.
    rm -rf -- "$APP_DIR/node_modules"
fi
app /usr/local/bin/composer check-platform-reqs --no-dev
app /usr/local/bin/composer audit --no-dev --no-interaction
app php artisan optimize
# Verify the named limiter store is separate and that registered callbacks boot.
app php -r 'require "vendor/autoload.php"; $a=require "bootstrap/app.php"; $a->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap(); if(config("cache.limiter")!=="ratelimits" || (int)config("database.redis.ratelimits.port")!==6379 || (int)config("database.redis.ratelimits.database")!==2) throw new RuntimeException("Unexpected limiter backend"); $key="installer-limit:".bin2hex(random_bytes(8)); $c=$a["cache"]->store("ratelimits"); if(!$c->add($key,1,30) || $c->add($key,1,30)) throw new RuntimeException("Atomic rate limit cache check failed"); $c->forget($key); if(!($limiter=Illuminate\Support\Facades\RateLimiter::limiter("register"))) throw new RuntimeException("Named limiter missing"); $limit=$limiter(Illuminate\Http\Request::create("/register","POST",[],[],[],["REMOTE_ADDR"=>"192.0.2.1"])); if($limit->maxAttempts!==3 || $limit->decaySeconds!==3600) throw new RuntimeException("Named limit mismatch"); echo "Durable Valkey rate limiter and named rules OK\n";'
app php artisan --version | grep -Eq '^Laravel Framework 13\.' || fail 'Wrong Laravel framework branch.'
# Exercise Laravel DB plus both Valkey connections, without printing secrets.
app php -r 'require "vendor/autoload.php"; $a=require "bootstrap/app.php"; $a->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap(); $a["db"]->select("SELECT 1"); foreach (["default"=>6379,"cache"=>6380] as $n=>$p) {if ((int)config("database.redis.$n.port") !== $p) throw new RuntimeException("Wrong Redis port: $n"); $r=$a["redis"]->connection($n); $k="installer:".bin2hex(random_bytes(8)); $r->setex($k,30,"ok"); if($r->get($k)!=="ok")throw new RuntimeException("Redis check failed: $n"); $r->del($k);} $c=$a["cache"]->store("redis");$k="installer:".bin2hex(random_bytes(8));$c->put($k,"ok",30);if($c->get($k)!=="ok")throw new RuntimeException("Cache check failed");$c->forget($k);echo "MySQL and both Valkey connections OK\n";'

step 'Restricting Laravel filesystem access and configuring SELinux'
# Root owns immutable application code. Only the application account owns runtime directories.
chown -hR root:"$APP_USER" "$APP_DIR"
chmod -R u=rwX,g=rX,o= "$APP_DIR"
chmod 0640 "$APP_DIR/.env"
chown -hR "$APP_USER:$APP_USER" "$APP_DIR/storage" "$APP_DIR/bootstrap/cache"
chmod -R u=rwX,g=rX,o= "$APP_DIR/storage" "$APP_DIR/bootstrap/cache"
# Nginx gets traversal and public content access, not .env or private storage.
setfacl -m u:nginx:--x "$APP_DIR" "$APP_DIR/storage" "$APP_DIR/storage/app"
setfacl -R -m u:nginx:rX "$APP_DIR/public" "$APP_DIR/storage/app/public"
find "$APP_DIR/storage/app/public" -type d -exec setfacl -m d:u:nginx:r-x {} +
# Label only Laravel's writable directories as writable to web processes.
semanage fcontext -a -t httpd_sys_content_t "$APP_DIR(/.*)?"
semanage fcontext -a -t httpd_sys_rw_content_t "$APP_DIR/storage(/.*)?"
semanage fcontext -a -t httpd_sys_rw_content_t "$APP_DIR/bootstrap/cache(/.*)?"
restorecon -RF "$APP_DIR"
# Required for PHP-FPM network connections to loopback MySQL and Valkey.
# This boolean is wider than localhost; consider a custom SELinux policy if needed.
if [[ $(getenforce) != Disabled ]]; then
    setsebool -P httpd_can_network_connect on
else
    printf 'WARNING: SELinux is disabled on the host; installer does not disable it.\n' >&2
fi
# Check permissions from the Nginx account as well as the app account.
runuser -u nginx -- test -r "$APP_DIR/public/index.php"
if runuser -u nginx -- test -r "$APP_DIR/.env"; then fail 'Nginx must not be able to read .env.'; fi

step 'Configuring PHP-FPM and OPcache'
# Keep the original configuration, but disable the stock pool.
if [[ -f /etc/php-fpm.d/www.conf ]]; then mv /etc/php-fpm.d/www.conf "$STATE/php-fpm-www.conf"; fi
cat > /etc/php-fpm.d/laravel.conf <<EOF
[laravel]
user = $APP_USER
group = $APP_USER
listen = /run/php-fpm/laravel.sock
listen.owner = nginx
listen.group = nginx
listen.mode = 0660
pm = dynamic
pm.max_children = $PHP_CHILDREN
pm.start_servers = $PHP_START
pm.min_spare_servers = $PHP_START
pm.max_spare_servers = $PHP_SPARE_MAX
pm.max_requests = 500
request_terminate_timeout = 120s
clear_env = yes
catch_workers_output = yes
security.limit_extensions = .php
EOF
cat > /etc/php.d/99-laravel.ini <<'EOF'
expose_php = Off
display_errors = Off
log_errors = On
memory_limit = 256M
max_execution_time = 90
max_input_time = 90
max_file_uploads = 20
upload_max_filesize = 32M
post_max_size = 64M
cgi.fix_pathinfo = 0
session.cookie_httponly = 1
opcache.enable = 1
opcache.memory_consumption = 256
opcache.interned_strings_buffer = 32
opcache.max_accelerated_files = 40000
opcache.validate_timestamps = 1
opcache.revalidate_freq = 2
opcache.jit = disable
EOF
php_config_permissions
php-fpm -t
start_checked php-fpm.service
[[ -S /run/php-fpm/laravel.sock ]] || fail 'PHP-FPM socket missing.'
runuser -u nginx -- test -w /run/php-fpm/laravel.sock || fail 'Nginx cannot access PHP-FPM socket.'

step 'Configuring Nginx and the host firewall'
# Edit only the known top-level worker directives in the vendor configuration.
cp -a /etc/nginx/nginx.conf "$STATE/nginx.conf.original"
python3 - <<'PYNG'
from pathlib import Path
import re
p=Path('/etc/nginx/nginx.conf'); s=p.read_text()
for key,value in [('worker_processes','auto'),('worker_connections','8192')]:
    s,n=re.subn(r'(?m)^(\s*)'+key+r'\s+[^;\n]+;',lambda m:m[1]+key+' '+value+';',s)
    if n!=1: raise SystemExit('Unexpected Nginx vendor configuration: '+key)
if re.search(r'(?m)^\s*worker_rlimit_nofile\s+',s):
    s=re.sub(r'(?m)^\s*worker_rlimit_nofile\s+[^;\n]+;', 'worker_rlimit_nofile 65536;',s)
else: s='worker_rlimit_nofile 65536;\n'+s
p.write_text(s)
PYNG
install -d -m 0755 /etc/systemd/system/nginx.service.d
cat > /etc/systemd/system/nginx.service.d/laravel-performance.conf <<'EOF'
[Service]
LimitNOFILE=65536
EOF
systemctl daemon-reload
if [[ -f /etc/nginx/conf.d/default.conf ]]; then mv /etc/nginx/conf.d/default.conf "$STATE/nginx-default.conf"; fi
# Remi ships an unused default upstream pointing at the disabled www pool.
if [[ -e /etc/nginx/conf.d/php-fpm.conf || -L /etc/nginx/conf.d/php-fpm.conf ]]; then
    [[ -f /etc/nginx/conf.d/php-fpm.conf && ! -L /etc/nginx/conf.d/php-fpm.conf ]] || fail 'Unsafe vendor PHP-FPM Nginx configuration.'
    [[ $(rpm -qf --qf '%{NAME}' /etc/nginx/conf.d/php-fpm.conf) == php-fpm ]] || fail 'Unexpected PHP-FPM Nginx configuration owner.'
    python3 -c 'import re,sys; s=open(sys.argv[1]).read(); sys.exit(0 if re.sub(r"\s+", "", re.sub(r"(?m)#.*$", "", s)) == "upstreamphp-fpm{serverunix:/run/php-fpm/www.sock;}" else 1)' /etc/nginx/conf.d/php-fpm.conf || fail 'Modified vendor PHP-FPM upstream; review manually.'
    mv /etc/nginx/conf.d/php-fpm.conf "$STATE/nginx-php-fpm.conf"
fi
install -d -m 0755 /var/lib/letsencrypt/.well-known/acme-challenge
semanage fcontext -a -t httpd_sys_content_t '/var/lib/letsencrypt(/.*)?'
restorecon -RF /var/lib/letsencrypt /etc/nginx /etc/php-fpm.d
install -d -m 0755 /etc/nginx/snippets
step 'Configuring privacy-conscious traffic logs and Nginx rate limiting'
# Use a separate directory to avoid overlapping the vendor Nginx logrotate glob.
groupadd --system laravel-logs
install -d -o root -g laravel-logs -m 0750 /var/log/laravel-traffic
# Workers must traverse the directory to reopen logs after USR1/logrotate.
setfacl -m u:nginx:--x /var/log/laravel-traffic
for f in access.log events.jsonl; do
    install -o root -g laravel-logs -m 0640 /dev/null "/var/log/laravel-traffic/$f"
done
semanage fcontext -a -t httpd_log_t '/var/log/laravel-traffic(/.*)?'
restorecon -RF /var/log/laravel-traffic
cat > /etc/nginx/conf.d/01-laravel-traffic.conf <<'EOF'
# Log the original path, not the rewritten /index.php, and omit query strings,
# cookies, request bodies, Authorization headers and referrers.
map $request_uri $laravel_path {
    ~*^/(?:password/reset|reset-password|email/verify|verify-email|oauth|auth/callback)(?:/|\?|$) /redacted-sensitive-route;
    ~^([^?]*) $1;
    default /;
}
log_format laravel_combined '$remote_addr - - [$time_local] "$request_method $laravel_path $server_protocol" $status $body_bytes_sent "-" "$http_user_agent"';
log_format laravel_json escape=json '{"time":"$time_iso8601","ip":"$remote_addr","peer":"$realip_remote_addr","method":"$request_method","path":"$laravel_path","status":$status,"bytes":$body_bytes_sent,"seconds":$request_time,"limit":"$limit_req_status","ua":"$http_user_agent"}';
limit_req_zone $binary_remote_addr zone=laravel_general:20m rate=20r/s;
limit_req_status 429;
limit_req_log_level warn;
limit_conn_zone $binary_remote_addr zone=laravel_connections:10m;
limit_conn_status 429;
EOF
cat > /etc/nginx/snippets/laravel-traffic.conf <<'EOF'
    access_log /var/log/laravel-traffic/access.log laravel_combined buffer=64k flush=5s;
    access_log /var/log/laravel-traffic/events.jsonl laravel_json buffer=64k flush=5s;
EOF
cat > /etc/nginx/snippets/laravel-rate-limit.conf <<EOF
    limit_req zone=laravel_general burst=40 nodelay;
    limit_req_dry_run $RATE_LIMIT_DRY_RUN;
    limit_conn laravel_connections 50;
    limit_conn_dry_run $RATE_LIMIT_DRY_RUN;
EOF
# Log rotation: retain up to fourteen rotations, not a guaranteed fourteen days.
# maxsize is checked on each run of the distro logrotate timer, not continuously.
cat > /etc/logrotate.d/laravel-traffic <<'EOF'
/var/log/laravel-traffic/access.log /var/log/laravel-traffic/events.jsonl {
    daily
    maxsize 128M
    rotate 14
    missingok
    notifempty
    compress
    delaycompress
    nodateext
    create 0640 root laravel-logs
    sharedscripts
    postrotate
        /usr/bin/systemctl kill -s USR1 --kill-who=main nginx.service >/dev/null 2>&1 || true
    endscript
}
EOF
# Nginx may chown log files to its worker user on reopen; preserve group access.
# The log directory itself is not writable by the web user.

# The log formats and rate-limit zones in 01-laravel-traffic.conf must be parsed first.
cat > /etc/nginx/conf.d/10-laravel-default.conf <<'EOF'
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _;
    include /etc/nginx/snippets/laravel-traffic.conf;
    return 444;
}
EOF
install -d -m 0755 /etc/nginx/snippets
cat > /etc/nginx/snippets/laravel-app.conf <<'EOF'
    root /var/www/laravel/public;
    index index.php;
    server_tokens off;
    client_max_body_size 64m;
    client_header_timeout 15s;
    client_body_timeout 30s;
    send_timeout 30s;
    keepalive_timeout 30s;
    keepalive_requests 1000;
    sendfile on;
    tcp_nopush on;
    add_header X-Content-Type-Options nosniff always;
    add_header X-Frame-Options SAMEORIGIN always;
    add_header Referrer-Policy strict-origin-when-cross-origin always;

    location / {
        include /etc/nginx/snippets/laravel-rate-limit.conf;
        try_files $uri $uri/ /index.php?$query_string;
    }
    location = /index.php {
        internal;
        include fastcgi_params;
        fastcgi_param SCRIPT_FILENAME $realpath_root/index.php;
        fastcgi_param DOCUMENT_ROOT $realpath_root;
        fastcgi_param HTTPS $https if_not_empty;
        fastcgi_param HTTP_PROXY "";
        fastcgi_pass unix:/run/php-fpm/laravel.sock;
        fastcgi_read_timeout 120s;
        fastcgi_hide_header X-Powered-By;
    }
    location ~ /\. { return 404; }
    location ~* \.(?:php[0-9]*|phtml|phar)(?:/|$) { return 404; }
    # Only raster image extensions are allowed in public upload storage.
    # The application must decode/re-encode and validate actual media bytes.
    location ~* ^/storage/.*\.(?:jpe?g|png|webp|avif|gif)$ { try_files $uri =404; expires 7d; }
    location /storage/ { return 404; }
    # Cache versioned Vite assets only; never cache authenticated PHP responses.
    location ~* ^/build/assets/[^/]+\.(?:css|js|woff2?|png|webp|avif|jpe?g|svg)$ {
        try_files $uri =404;
        expires 365d;
        gzip on;
        gzip_types text/css application/javascript image/svg+xml;
        gzip_min_length 1024;
    }
EOF
cat > /etc/nginx/snippets/laravel-acme.conf <<'EOF'
    location ^~ /.well-known/acme-challenge/ {
        root /var/lib/letsencrypt;
        default_type text/plain;
        try_files $uri =404;
    }
EOF
# For TLS deployments, do not serve the app over the network until certbot succeeds.
if [[ -n $TLS_EMAIL ]]; then
    cat > /etc/nginx/conf.d/laravel.conf <<EOF
server {
    listen 80;
    listen [::]:80;
    server_name $DOMAIN;
    include /etc/nginx/snippets/laravel-traffic.conf;
    include /etc/nginx/snippets/laravel-acme.conf;
    location / { return 503; }
}
EOF
else
    cat > /etc/nginx/conf.d/laravel.conf <<EOF
server {
    listen 80;
    listen [::]:80;
    server_name $DOMAIN;
    include /etc/nginx/snippets/laravel-traffic.conf;
    include /etc/nginx/snippets/laravel-acme.conf;
    include /etc/nginx/snippets/laravel-app.conf;
}
EOF
fi
fi # nginx recovery resumes below; no repeated migrations, key generation, or log creation
if (( RECOVERY >= 3 )); then
    step 'Correcting Nginx configuration order and PHP CLI ini readability'
    if [[ $NGINX_RECOVERY_RELEASE == 1.2.2 ]]; then
        mv -- /etc/nginx/conf.d/00-laravel-default.conf /etc/nginx/conf.d/10-laravel-default.conf
    fi
    restorecon -F /etc/nginx/conf.d/10-laravel-default.conf
    php_config_permissions
fi
# Install origin filtering before the first Nginx listener is activated.
if [[ $CLOUDFLARE_PROXY == 1 ]]; then
    step 'Configuring standard Cloudflare proxy IP trust and optional origin filtering'
    install -d -m 0755 /etc/nginx/cloudflare
    if [[ $CLOUDFLARE_ONLY == 1 ]]; then
        touch /etc/nginx/cloudflare/origin-only
        cat > /usr/local/sbin/laravel-origin-firewall <<'SH'
#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
F=${1:-/etc/nginx/cloudflare/origin.nft}
[[ -s $F ]]
T=$(mktemp /run/laravel-nft.XXXXXXXX)
trap 'rm -f "$T"' EXIT
exec 8>/run/laravel-origin-firewall.lock
flock -x 8
# Replace ONLY our own table in a single nftables transaction; never flush ruleset.
if nft list table inet laravel_origin >/dev/null 2>&1; then
    printf 'delete table inet laravel_origin\n' > "$T"
fi
cat "$F" >> "$T"
nft -c -f "$T"
nft -f "$T"
SH
        chmod 0750 /usr/local/sbin/laravel-origin-firewall
        cat > /etc/systemd/system/laravel-origin-firewall.service <<'EOF'
[Unit]
Description=Allow only Cloudflare sources on public HTTP/HTTPS ports
After=firewalld.service
Before=nginx.service
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/laravel-origin-firewall
[Install]
WantedBy=multi-user.target
EOF
        install -d -m 0755 /etc/systemd/system/nginx.service.d
        cat > /etc/systemd/system/nginx.service.d/laravel-origin.conf <<'EOF'
[Unit]
Requires=laravel-origin-firewall.service
After=laravel-origin-firewall.service
EOF
    fi
    cat > /usr/local/sbin/laravel-cloudflare-refresh <<'SH'
#!/usr/bin/env bash
set -Eeuo pipefail
umask 027
D=/etc/nginx/cloudflare
T=$(mktemp -d "$D/.refresh.XXXXXXXX")
trap 'rm -rf -- "$T"' EXIT
exec 9>/run/laravel-cloudflare-refresh.lock
flock -x 9
for version in v4 v6; do
    curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 --connect-timeout 10 --max-time 30 --max-filesize 65536 "https://www.cloudflare.com/ips-$version" -o "$T/$version"
done
python3 - "$T" <<'PYCODE'
import ipaddress, pathlib,sys
p=pathlib.Path(sys.argv[1]); nets={}
for version in (4,6):
    found=[ipaddress.ip_network(line.strip(),strict=True) for line in (p/f'v{version}').read_text().splitlines() if line.strip()]
    if not 1<=len(found)<=512 or any(n.version!=version or not n.is_global or n.prefixlen < (8 if version==4 else 16) for n in found):
        raise SystemExit('Invalid Cloudflare network list')
    nets[version]=list(ipaddress.collapse_addresses(found))
(p/'realip.conf').write_text(''.join(f'set_real_ip_from {n};\n' for v in (4,6) for n in nets[v])+'real_ip_header CF-Connecting-IP;\nreal_ip_recursive off;\n')
a=', '.join(map(str,nets[4])); b=', '.join(map(str,nets[6]))
(p/'origin.nft').write_text(f"""table inet laravel_origin {{
    set cf4 {{ type ipv4_addr; flags interval; elements = {{ {a} }}; }}
    set cf6 {{ type ipv6_addr; flags interval; elements = {{ {b} }}; }}
    chain input {{
        type filter hook input priority -10; policy accept;
        iifname "lo" accept
        tcp dport {{ 80, 443 }} ip saddr @cf4 accept
        tcp dport {{ 80, 443 }} ip6 saddr @cf6 accept
        tcp dport {{ 80, 443 }} counter drop
    }}
}}
""")
PYCODE
if [[ -e $D/realip.conf ]]; then cp -p "$D/realip.conf" "$T/previous"; fi
restore_previous() {
    if [[ -f $T/previous ]]; then cp -p "$T/previous" "$D/realip.conf"; else rm -f "$D/realip.conf"; fi
    if systemctl is-active --quiet nginx; then nginx -t && systemctl reload nginx || true; fi
}
install -m 0644 "$T/realip.conf" "$D/.realip.new"
mv -f "$D/.realip.new" "$D/realip.conf"
restorecon -F "$D/realip.conf"
if ! nginx -t; then restore_previous; exit 1; fi
if systemctl is-active --quiet nginx && ! systemctl reload nginx; then restore_previous; exit 1; fi
if [[ -f $D/origin-only ]]; then
    if ! /usr/local/sbin/laravel-origin-firewall "$T/origin.nft"; then restore_previous; exit 1; fi
    install -m 0600 "$T/origin.nft" "$D/.origin.new"
    mv -f "$D/.origin.new" "$D/origin.nft"
fi
SH
    chmod 0750 /usr/local/sbin/laravel-cloudflare-refresh
    # First run writes the trust list and applies the restrictive firewall.
    /usr/local/sbin/laravel-cloudflare-refresh
    printf 'include /etc/nginx/cloudflare/realip.conf;\n' > /etc/nginx/conf.d/02-laravel-realip.conf
    restorecon -RF /etc/nginx/cloudflare /etc/nginx/conf.d
    cat > /etc/systemd/system/laravel-cloudflare-refresh.service <<'EOF'
[Unit]
Description=Refresh official Cloudflare proxy ranges
After=network-online.target nginx.service
Wants=network-online.target
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/laravel-cloudflare-refresh
UMask=0027
EOF
    cat > /etc/systemd/system/laravel-cloudflare-refresh.timer <<'EOF'
[Unit]
Description=Refresh Cloudflare proxy ranges daily
[Timer]
OnCalendar=daily
Persistent=true
RandomizedDelaySec=30m
[Install]
WantedBy=timers.target
EOF
    systemctl daemon-reload
    if [[ $CLOUDFLARE_ONLY == 1 ]]; then systemctl enable --now laravel-origin-firewall.service; fi
fi
step 'Starting Nginx and checking local HTTP readiness'
start_nginx_checked
# Host preparation has already preserved SSH and enabled Firewalld. Only open
# web services here; no database/Valkey/monitoring ports and no global reload.
systemctl is-active --quiet firewalld || fail 'Firewalld is no longer active.'
if [[ -n $TLS_EMAIL ]]; then
    firewall-cmd --zone="$FIREWALL_ZONE" --add-service=http
    firewall-cmd --zone="$FIREWALL_ZONE" --add-service=https
    firewall-cmd --permanent --zone="$FIREWALL_ZONE" --add-service=http
    firewall-cmd --permanent --zone="$FIREWALL_ZONE" --add-service=https
else
    printf 'HTTP-only test mode: not opening public web ports. Keep provider ingress blocked.\n'
fi
firewall-cmd --check-config
# Confirm the separate origin guard remains active; reapply if not.
if [[ $CLOUDFLARE_ONLY == 1 ]]; then
    nft list table inet laravel_origin >/dev/null 2>&1 || /usr/local/sbin/laravel-origin-firewall
    nft list table inet laravel_origin >/dev/null || fail 'Missing origin firewall table.'
fi
firewall-cmd --get-active-zones
if ! firewall-cmd --get-active-zones | awk -v z="$FIREWALL_ZONE" '$1==z && $0 !~ /^[[:space:]]/ {found=1} END{exit !found}'; then
    [[ $(firewall-cmd --get-default-zone) == "$FIREWALL_ZONE" ]] || fail 'Selected zone is not active or default; check the public interface/firewall settings.'
fi

if [[ -n $TLS_EMAIL ]]; then
    step "Issuing a Let's Encrypt certificate and enabling HTTPS"
    if [[ -n $CF_DNS_CREDENTIALS ]]; then
        certbot certonly --dns-cloudflare --dns-cloudflare-credentials /etc/letsencrypt/laravel-secrets/cloudflare.ini \
            --dns-cloudflare-propagation-seconds 60 --cert-name "$DOMAIN" \
            -d "$DOMAIN" --email "$TLS_EMAIL" --agree-tos --non-interactive
    else
        certbot certonly --webroot -w /var/lib/letsencrypt --cert-name "$DOMAIN" \
            -d "$DOMAIN" --email "$TLS_EMAIL" --agree-tos --non-interactive
    fi
    cat > /etc/nginx/conf.d/laravel.conf <<EOF
server {
    listen 80;
    listen [::]:80;
    server_name $DOMAIN;
    include /etc/nginx/snippets/laravel-traffic.conf;
    include /etc/nginx/snippets/laravel-acme.conf;
    location / { return 301 https://$DOMAIN\$request_uri; }
}
server {
    listen 443 ssl;
    listen [::]:443 ssl;
    http2 on;
    server_name $DOMAIN;
    include /etc/nginx/snippets/laravel-traffic.conf;
    ssl_certificate /etc/letsencrypt/live/$DOMAIN/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/$DOMAIN/privkey.pem;
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_session_cache shared:LaravelTLS:10m;
    ssl_session_timeout 1d;
    ssl_session_tickets off;
    add_header Strict-Transport-Security "max-age=31536000" always;
    include /etc/nginx/snippets/laravel-app.conf;
}
EOF
    cat > /etc/nginx/conf.d/00-laravel-tls-default.conf <<'EOF'
server {
    listen 443 ssl default_server;
    listen [::]:443 ssl default_server;
    server_name _;
    ssl_reject_handshake on;
}
EOF
    install -d -m 0755 /etc/letsencrypt/renewal-hooks/deploy
    cat > /etc/letsencrypt/renewal-hooks/deploy/reload-nginx-laravel <<'EOF'
#!/bin/sh
/usr/sbin/nginx -t && /usr/bin/systemctl reload nginx
EOF
    chmod 0755 /etc/letsencrypt/renewal-hooks/deploy/reload-nginx-laravel
    nginx -t
    systemctl reload nginx
    # Use our own renewal timer, independent of the distro's timer name.
    # Disable any packaged renewal timers so the job is not duplicated.
    for timer in certbot-renew.timer certbot.timer; do
        if systemctl cat "$timer" >/dev/null 2>&1; then systemctl disable --now "$timer"; fi
    done
    cat > /etc/systemd/system/laravel-certbot.service <<'EOF'
[Unit]
Description=Renew Laravel site TLS certificate
[Service]
Type=oneshot
ExecStart=/usr/bin/certbot renew --quiet
EOF
    cat > /etc/systemd/system/laravel-certbot.timer <<'EOF'
[Unit]
Description=Check TLS certificate renewal twice daily
[Timer]
OnCalendar=*-*-* 03,15:00:00
RandomizedDelaySec=3600
Persistent=true
[Install]
WantedBy=timers.target
EOF
    systemctl daemon-reload
    systemctl enable --now laravel-certbot.timer
fi

step 'Installing Laravel queue worker and scheduler under systemd'
cat > /etc/systemd/system/laravel-queue.service <<EOF
[Unit]
Description=Laravel application queue worker
After=mysqld.service valkey@durable.service valkey@cache.service
Requires=mysqld.service valkey@durable.service valkey@cache.service
[Service]
Type=simple
User=$APP_USER
Group=$APP_USER
WorkingDirectory=$APP_DIR
ExecStart=/usr/bin/php $APP_DIR/artisan queue:work redis --queue=default --sleep=3 --tries=3 --timeout=120 --max-time=3600 --memory=192
CPUWeight=50
IOWeight=50
MemoryHigh=384M
MemoryMax=768M
Restart=always
RestartSec=5
TimeoutStopSec=150
UMask=0027
NoNewPrivileges=yes
PrivateTmp=yes
ProtectSystem=strict
ProtectHome=yes
ReadWritePaths=$APP_DIR/storage $APP_DIR/bootstrap/cache
[Install]
WantedBy=multi-user.target
EOF
cat > /etc/systemd/system/laravel-scheduler.service <<EOF
[Unit]
Description=Run Laravel application scheduled tasks
After=mysqld.service valkey@durable.service valkey@cache.service
Requires=mysqld.service valkey@durable.service valkey@cache.service
[Service]
Type=oneshot
User=$APP_USER
Group=$APP_USER
WorkingDirectory=$APP_DIR
ExecStart=/usr/bin/php $APP_DIR/artisan schedule:run --no-interaction
UMask=0027
NoNewPrivileges=yes
PrivateTmp=yes
ProtectSystem=strict
ProtectHome=yes
ReadWritePaths=$APP_DIR/storage $APP_DIR/bootstrap/cache
EOF
cat > /etc/systemd/system/laravel-scheduler.timer <<'EOF'
[Unit]
Description=Run Laravel scheduler every minute
[Timer]
OnCalendar=*-*-* *:*:00
AccuracySec=1s
[Install]
WantedBy=timers.target
EOF
systemctl daemon-reload
start_checked laravel-queue.service laravel-scheduler.timer
if (( QUEUE_WORKERS == 2 )); then
    cp /etc/systemd/system/laravel-queue.service /etc/systemd/system/laravel-queue-secondary.service
    systemctl daemon-reload
    start_checked laravel-queue-secondary.service
fi

step 'Final service, version, web and network checks'
[[ $(getenforce) == Enforcing ]] || fail 'SELinux is no longer enforcing.'
systemctl is-active --quiet firewalld || fail 'Firewalld is inactive.'
systemctl is-active --quiet chronyd || fail 'Chrony is inactive.'
for svc in nginx php-fpm mysqld valkey@durable valkey@cache laravel-queue laravel-scheduler.timer; do
    systemctl is-active --quiet "$svc" || fail "Inactive: $svc"
done
if [[ -n $TLS_EMAIL ]]; then
    systemctl is-active --quiet laravel-certbot.timer
    curl --noproxy '*' --fail --silent --show-error --retry 3 --max-time 20 --resolve "$DOMAIN:443:127.0.0.1" "https://$DOMAIN/up" >/dev/null
    bad_status=$(curl --noproxy '*' --silent --show-error --max-time 20 --resolve "$DOMAIN:443:127.0.0.1" -o /dev/null -w '%{http_code}' "https://$DOMAIN/.env")
else
    curl --noproxy '*' --fail --silent --show-error --retry 3 --max-time 20 --resolve "$DOMAIN:80:127.0.0.1" "http://$DOMAIN/up" >/dev/null
    bad_status=$(curl --noproxy '*' --silent --show-error --max-time 20 --resolve "$DOMAIN:80:127.0.0.1" -o /dev/null -w '%{http_code}' "http://$DOMAIN/.env")
fi
[[ $bad_status == 403 || $bad_status == 404 ]] || fail 'Sensitive-file HTTP check failed.'
# Assert MySQL and Valkey listener addresses are loopback-only.
for port in 3306 33060 6379 6380; do
    listeners=$(ss -H -ltn "sport = :$port")
    if [[ -z $listeners && $port != 33060 ]]; then fail "Missing listener on $port"; fi
    if [[ -n $listeners ]] && ! awk -v port="$port" '$4 != "127.0.0.1:" port && $4 != "[::1]:" port {bad=1} END{exit bad}' <<< "$listeners"; then
        fail "Non-loopback listener detected on $port"
    fi
done
# Dedicated AOP authenticates this zone, not merely Cloudflare's shared IP space.
if [[ -n $CLOUDFLARE_AOP_CA ]]; then
    step 'Enabling dedicated zone/hostname authenticated origin pulls'
    install -m 0644 "$CLOUDFLARE_AOP_CA" /etc/nginx/cloudflare/zone-ca.pem
    cat > /etc/nginx/snippets/laravel-aop.conf <<'EOF'
    ssl_client_certificate /etc/nginx/cloudflare/zone-ca.pem;
    ssl_verify_client on;
    ssl_verify_depth 2;
EOF
    sed -i '/ssl_protocols TLSv1.2 TLSv1.3;/a\    include /etc/nginx/snippets/laravel-aop.conf;' /etc/nginx/conf.d/laravel.conf
    restorecon -RF /etc/nginx/cloudflare /etc/nginx/snippets
    nginx -t && systemctl reload nginx
    direct_status=$(curl --silent --show-error --max-time 15 --resolve "$DOMAIN:443:127.0.0.1" -o /dev/null -w '%{http_code}' "https://$DOMAIN/up" || true)
    case "$direct_status" in 400|403|496|000) ;; *) fail "Authenticated origin direct-request test failed: $direct_status";; esac
fi
if [[ $CLOUDFLARE_PROXY == 1 ]]; then
    systemctl enable --now laravel-cloudflare-refresh.timer
    if [[ -z $CLOUDFLARE_AOP_CA ]]; then
        printf 'WARNING: Cloudflare IP trust is not dedicated zone authentication. Configure AOP for stronger origin identity. Do not use IP alone for authorization.\n'
    fi
    if [[ -n $TLS_EMAIL ]]; then
        curl --fail --silent --show-error --retry 2 --max-time 20 -H 'Cache-Control: no-cache' "https://$DOMAIN/up?origin-check=$(openssl rand -hex 8)" >/dev/null || fail 'Public HTTPS check failed. Verify orange-cloud DNS, Full (strict), firewall and any AOP/WAF settings.'
    fi
fi

step 'Installing traffic reporting tools (local only)'
# EPEL maintains an EL10.3 build; do not install a random unsigned binary.
dnf -y install goaccess logrotate
if systemctl cat logrotate.timer >/dev/null 2>&1; then systemctl enable --now logrotate.timer; fi
install -d -m 0700 /var/lib/laravel-reports /var/lib/laravel-crawler-ips
cat > /usr/local/sbin/laravel-crawler-refresh <<'PY'
#!/usr/bin/python3
import ipaddress, json, os, pathlib, tempfile, urllib.request
base=pathlib.Path('/var/lib/laravel-crawler-ips')
urls={'google':'https://developers.google.com/static/crawling/ipranges/common-crawlers.json',
      'bing':'https://www.bing.com/toolbox/bingbot.json'}
failed=False
for name,url in urls.items():
    try:
        with urllib.request.urlopen(url, timeout=20) as response:
            if not response.geturl().startswith('https://'):
                raise ValueError('HTTPS required')
            data=json.loads(response.read(2_000_000))
        networks=[]
        for prefix in data['prefixes']:
            for key in ('ipv4Prefix','ipv6Prefix'):
                if key in prefix:
                    n=ipaddress.ip_network(prefix[key], strict=True)
                    if not n.is_global or n.prefixlen < (8 if n.version==4 else 16):
                        raise ValueError('Unexpected crawler network')
                    networks.append(str(n))
        if not networks:
            raise ValueError('Empty crawler network list')
        with tempfile.NamedTemporaryFile(mode='w', dir=base, delete=False) as output:
            json.dump(networks, output); temp=output.name
        os.replace(temp, base/(name+'.json'))
        print(name, len(networks), 'prefixes')
    except Exception as error:
        failed=True
        print(name, 'refresh failed; keeping previous list:',error)
raise SystemExit(int(failed))
PY
cat > /usr/local/sbin/laravel-traffic <<'PY'
#!/usr/bin/python3
"""Bounded, read-only analysis of Nginx JSON traffic; never auto-ban IPs."""
import argparse, collections, datetime, functools, gzip, ipaddress, json, pathlib, re, sys, time
p=argparse.ArgumentParser(description=__doc__)
p.add_argument('--hours',type=int,default=24,choices=range(1,169),metavar='1-168')
p.add_argument('--max-lines',type=int,default=100000,metavar='N')
p.add_argument('--top',type=int,default=20,metavar='N')
p.add_argument('--log-dir',type=pathlib.Path,default=pathlib.Path('/var/log/laravel-traffic'))
p.add_argument('--crawler-dir',type=pathlib.Path,default=pathlib.Path('/var/lib/laravel-crawler-ips'))
p.add_argument('--json',action='store_true',help='Machine-readable summary')
p.add_argument('--day',type=datetime.date.fromisoformat,help='UTC calendar date instead of rolling hours (YYYY-MM-DD)')
p.add_argument('--text-output',type=pathlib.Path,help='With --json, also write the human-readable report to this local path')
a=p.parse_args()
if not 1<=a.max_lines<=1000000 or not 1<=a.top<=100: p.error('max-lines must be 1-1000000; top 1-100')
now=datetime.datetime.now(datetime.timezone.utc)
if a.day:
    if a.day>=now.date(): p.error('--day must be a completed UTC day')
    cutoff=datetime.datetime.combine(a.day,datetime.time.min,datetime.timezone.utc)
    now=cutoff+datetime.timedelta(days=1)
    a.hours=24
else:
    cutoff=now-datetime.timedelta(hours=a.hours)
networks={}
for name in ('google','bing'):
    f=a.crawler_dir/(name+'.json')
    try:
        if time.time()-f.stat().st_mtime>3*86400: raise ValueError('stale')
        nets=[ipaddress.ip_network(x) for x in json.loads(f.read_text())]
        networks[name]={v:tuple(x for x in nets if x.version==v) for v in (4,6)}
    except (OSError,ValueError,TypeError): networks[name]={4:(),6:()}
@functools.lru_cache(maxsize=32768)
def known_ip(name, ip):
    try: addr=ipaddress.ip_address(ip)
    except ValueError: return False
    return any(addr in net for net in networks[name][addr.version])
bot=re.compile(r'bot|crawler|spider|slurp|headless|scrapy|curl/|wget/|python-requests|go-http-client|libwww|httpclient|playwright|puppeteer',re.I)
ai=re.compile(r'gptbot|oai-searchbot|chatgpt-user|claudebot|claude-searchbot|claude-user|perplexitybot|ccbot|bytespider|google-extended',re.I)
scan=re.compile(r'(^|/)(?:\.env(?:\.|$)|\.git(?:/|$)|wp-admin(?:/|$)|wp-login\.php|xmlrpc\.php|phpmyadmin(?:/|$)|vendor/phpunit|actuator(?:/|$))',re.I)
# Read newest files first, taking bounded trailing records from each. The
# active log may change while reading; a rotating log can make a snapshot incomplete.
files=[]
for f in a.log_dir.glob('events.jsonl*'):
    m=re.fullmatch(r'events\.jsonl(?:\.(\d+)(?:\.gz)?)?',f.name)
    if m and f.is_file(): files.append((int(m[1] or 0),f))
files.sort()
rows=[]; invalid=0; sampled=False
# Limit uncompressed read bytes per file and total records to keep resource usage bounded.
# Gzip uses a sequential scan; plain logs seek near the end.
remaining=a.max_lines
for _,f in files:
    if remaining<=0: sampled=True; break
    try:
        if f.stat().st_mtime<cutoff.timestamp(): continue
        openfn=gzip.open if f.suffix=='.gz' else open
        with openfn(f,'rb') as src:
            if f.suffix!='.gz':
                size=f.stat().st_size
                if size>64*1024*1024:
                    src.seek(size-64*1024*1024); src.readline(); sampled=True
            tail=collections.deque(maxlen=remaining)
            read_bytes=0
            for line in src:
                read_bytes+=len(line)
                if read_bytes>128*1024*1024:
                    sampled=True; break
                if len(line)>65536: invalid+=1; continue
                try:
                    x=json.loads(line)
                    dt=datetime.datetime.fromisoformat(x['time'])
                    if cutoff<=dt<now:
                        if len(tail)==remaining: sampled=True
                        # Store only bounded fields; discard attacker-controlled extras.
                        tail.append({'time':x['time'][:40],'ip':str(x.get('ip',''))[:64],
                            'ua':str(x.get('ua',''))[:256],'path':str(x.get('path',''))[:512],
                            'status':x.get('status'), 'seconds':x.get('seconds'), 'bytes':x.get('bytes'),
                            'limit':str(x.get('limit','-'))[:32]})
                except (ValueError,TypeError,KeyError): invalid+=1
            rows.extend(tail); remaining-=len(tail)
    except (OSError,EOFError) as e:
        sampled=True
        print('Skipped log:',f.name,str(e),file=sys.stderr)
classes=collections.Counter(); statuses=collections.Counter(); paths=collections.Counter(); ips=collections.Counter(); agents=collections.Counter(); limits=collections.Counter(); per_ip=collections.defaultdict(collections.Counter); minutes=collections.Counter(); slow=0; bytes_sent=0
for x in rows:
    try:
        ip=str(ipaddress.ip_address(x['ip'])); ua=str(x['ua'])[:512]; path=str(x['path'])[:1024]; status=int(x['status']); seconds=float(x['seconds']); sent=int(x['bytes'])
        minute=str(x['time'])[:16]; limit=str(x.get('limit','-'))
    except (KeyError,ValueError,TypeError): invalid+=1; continue
    if ipaddress.ip_address(ip).is_loopback: continue
    if 'googlebot' in ua.lower() and known_ip('google',ip): label='Googlebot IP match'
    elif 'bingbot' in ua.lower() and known_ip('bing',ip): label='Bingbot IP match'
    elif re.search(r'googlebot|bingbot',ua,re.I): label='unverified search crawler claim'
    elif ai.search(ua): label='AI crawler claim (unverified)'
    elif bot.search(ua): label='automation user-agent claim'
    else: label='unclassified (may be human or bot)'
    classes[label]+=1; statuses[str(status)]+=1; paths[path]+=1; ips[ip]+=1; agents[ua]+=1; limits[limit]+=1
    bytes_sent+=sent; slow+=int(seconds>=2)
    stats=per_ip[ip]; stats['requests']+=1; stats['errors_4xx']+=int(400<=status<500); stats['limited']+=int(status==429 or limit in ('REJECTED','REJECTED_DRY_RUN')); stats['scanner_paths']+=int(bool(scan.search(path))); stats['unverified_search_claim']+=int(label=='unverified search crawler claim'); minutes[(ip,minute)]+=1
for (ip,_),n in minutes.items(): per_ip[ip]['peak_minute']=max(per_ip[ip]['peak_minute'],n)
suspicious=[]
for ip,s in per_ip.items():
    reasons=[]
    if s['scanner_paths']>=3: reasons.append('scanner-like paths')
    if s['limited']>=5: reasons.append('rate-limit hits')
    if s['requests']>=30 and s['errors_4xx']/s['requests']>=.5: reasons.append('high 4xx ratio')
    if s['peak_minute']>=120: reasons.append('120+ requests/min')
    if s['unverified_search_claim']>=5: reasons.append('unverified crawler claim (check list freshness)')
    if reasons: suspicious.append(dict(ip=ip,reasons=reasons,**s))
suspicious.sort(key=lambda x:(len(x['reasons']),x['requests']),reverse=True)
report=dict(hours=a.hours,window_start=cutoff.isoformat(),window_end=now.isoformat(),requests=sum(classes.values()),unique_ips=len(ips),bytes=bytes_sent,slow_2s=slow,invalid=invalid,sampled=sampled,log_files_seen=len(files),crawler_lists={k:bool(v[4] or v[6]) for k,v in networks.items()},classification=classes,status=statuses,rate_limit=limits,top_ips=ips.most_common(a.top),top_paths=paths.most_common(a.top),top_agents=agents.most_common(a.top),review=suspicious[:a.top])
if a.json:
    print(json.dumps(report,indent=2))
    if not a.text_output: raise SystemExit(0)
    sys.stdout=a.text_output.open('w',encoding='utf-8')
# Escape untrusted values for terminal display (user agents/paths may contain controls).
def safe(x): return str(x).encode('unicode_escape').decode('ascii')
print(f'{cutoff.isoformat()} to {now.isoformat()} | {report["requests"]:,} requests | {len(ips):,} unique IPs (not people) | {bytes_sent:,} bytes | {slow} slow requests (>=2s)')
print('Crawler IP lists:',report['crawler_lists'],'| Invalid records:',invalid,'| Sample/truncation:',sampled)
for title,items in [('Traffic classification',classes.most_common()),('HTTP status',statuses.most_common()),('Nginx rate limits',limits.most_common()),('Top IP addresses',report['top_ips']),('Top paths',report['top_paths']),('Top user agents',report['top_agents'])]:
    print('\n'+title)
    for key,n in items: print(f'{n:8,}  {safe(key)}')
print('\nIP addresses to review (heuristics, not proof; do not blindly block shared IPs)')
for item in report['review']:
    print(item['ip'],item['requests'],'requests:',', '.join(item['reasons']))
PY
cat > /usr/local/sbin/laravel-traffic-report <<'SH'
#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
D=/var/lib/laravel-reports
# Generate privately, publish by atomic rename; old snapshot survives failures.
T=$(mktemp -d "$D/.build.XXXXXXXX")
trap 'rm -rf -- "$T"' EXIT
/usr/local/sbin/laravel-traffic --json --text-output "$T/bots.txt" > "$T/bots.json"
for f in bots.json bots.txt; do mv -f "$T/$f" "$D/$f"; done
# GoAccess report covers the most recent 200,000 combined log lines (active log).
if [[ -s /var/log/laravel-traffic/access.log ]]; then
    # Skip a possibly partial first line when seeking into a large log.
    if (( $(stat -c %s /var/log/laravel-traffic/access.log) > 67108864 )); then
        tail -c 67108864 /var/log/laravel-traffic/access.log | tail -n +2 | tail -n 200000 > "$T/access.log"
    else
        tail -n 200000 /var/log/laravel-traffic/access.log > "$T/access.log"
    fi
    goaccess "$T/access.log" --no-global-config --log-format=COMBINED --html-report-title='Laravel traffic - active log snapshot' -o "$T/traffic.html" >/dev/null
    chmod 0600 "$T/traffic.html"
    mv -f "$T/traffic.html" "$D/traffic.html"
fi
# Keep bounded, IP-free daily summaries for up to 365 UTC days. A day is
# calculated once, from the retained logs, with sample/coverage warnings.
mkdir -p -m 0700 "$D/daily"
day=$(date -u -d yesterday +%F)
if [[ ! -e $D/daily/$day.json ]]; then
    /usr/local/sbin/laravel-traffic --day "$day" --json > "$T/day.json"
    python3 - "$T/day.json" "$T/daily.json" <<'PYCODE'
import json,sys,pathlib
r=json.loads(pathlib.Path(sys.argv[1]).read_text())
keys=('window_start','window_end','requests','unique_ips','bytes','slow_2s','invalid','sampled','log_files_seen','crawler_lists','classification','status','rate_limit')
s={k:r[k] for k in keys}
s['coverage_note']='Bounded origin-log snapshot; missing/rotated logs may undercount, and a zero count may mean no retained data. Unique IPs are not people. Crawler ranges reflect report time.'
pathlib.Path(sys.argv[2]).write_text(json.dumps(s,indent=2)+'\n')
PYCODE
    mv -f "$T/daily.json" "$D/daily/$day.json"
fi
find "$D/daily" -maxdepth 1 -type f -name '????-??-??.json' -mtime +364 -delete
SH
chmod 0755 /usr/local/sbin/laravel-{traffic,traffic-report,crawler-refresh}
cat > /etc/systemd/system/laravel-crawler-refresh.service <<'EOF'
[Unit]
Description=Refresh published Google and Bing crawler IP ranges
After=network-online.target
Wants=network-online.target
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/laravel-crawler-refresh
UMask=0077
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
ReadWritePaths=/var/lib/laravel-crawler-ips
EOF
cat > /etc/systemd/system/laravel-crawler-refresh.timer <<'EOF'
[Unit]
Description=Refresh crawler IP ranges daily
[Timer]
OnCalendar=daily
Persistent=true
RandomizedDelaySec=30m
[Install]
WantedBy=timers.target
EOF
cat > /etc/systemd/system/laravel-traffic-report.service <<'EOF'
[Unit]
Description=Generate private Nginx traffic reports
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/laravel-traffic-report
UMask=0077
NoNewPrivileges=yes
PrivateTmp=yes
ProtectSystem=strict
ProtectHome=yes
ReadWritePaths=/var/lib/laravel-reports
Nice=10
TimeoutStartSec=600
CPUAccounting=yes
MemoryAccounting=yes
IOAccounting=yes
CPUQuota=25%
CPUWeight=10
IOWeight=10
MemoryHigh=384M
MemoryMax=768M
EOF
cat > /etc/systemd/system/laravel-traffic-report.timer <<EOF
[Unit]
Description=Refresh private traffic reports at low priority
[Timer]
OnBootSec=2min
OnUnitInactiveSec=${REPORT_INTERVAL_MIN}min
AccuracySec=30s
[Install]
WantedBy=timers.target
EOF
systemctl daemon-reload
systemctl enable --now laravel-crawler-refresh.timer laravel-traffic-report.timer
# Public list outages must not break the site; stale lists are not trusted.
if ! systemctl start laravel-crawler-refresh.service; then
    printf 'WARNING: crawler IP list refresh incomplete; see journalctl -u laravel-crawler-refresh\n' >&2
fi
if ! systemctl start laravel-traffic-report.service; then
    printf "WARNING: Initial traffic report failed; inspect journalctl -u laravel-traffic-report\n" >&2
fi

if [[ $INSTALL_CROWDSEC == 1 ]]; then
    step 'Installing CrowdSec Security Engine (detection only, no bouncer)'
    dnf -y install python3-pyyaml
    cat > /etc/yum.repos.d/laravel-crowdsec.repo <<'EOF'
[crowdsec_crowdsec]
name=CrowdSec official RPM repository
baseurl=https://packagecloud.io/crowdsec/crowdsec/rpm_any/rpm_any/$basearch
repo_gpgcheck=1
gpgcheck=1
enabled=1
gpgkey=https://packagecloud.io/crowdsec/crowdsec/gpgkey
       https://packagecloud.io/crowdsec/crowdsec/gpgkey/crowdsec-crowdsec-C822EDD6B39954A1.pub.gpg
sslverify=1
includepkgs=crowdsec*
EOF
    dnf -y install crowdsec
    systemctl stop crowdsec.service
    # The vendor package may perform its initial registration on installation.
    # Disable the online API for ongoing operation by default (no alert sharing).
    python3 - "$CROWDSEC_SHARE" <<'PY'
from pathlib import Path
import sys,yaml
p=Path('/etc/crowdsec/config.yaml'); conf=yaml.safe_load(p.read_text())
if sys.argv[1]=='0': conf.get('api',{}).pop('online_client',None)
server=conf['api']['server']; server['listen_uri']='127.0.0.1:8080'
server['use_forwarded_for_headers']=False
conf.setdefault('prometheus',{})['listen_addr']='127.0.0.1'
p.write_text(yaml.safe_dump(conf,sort_keys=False))
PY
    chmod 0600 /etc/crowdsec/config.yaml
    cscli hub update
    cscli collections install crowdsecurity/nginx crowdsecurity/linux
    # Replace autogenerated file acquisitions to avoid parsing the same logs
    # twice and avoid feeding the JSON log into the combined-log parser.
    install -d -m 0700 "$STATE/crowdsec-acquisition-backup"
    if [[ -f /etc/crowdsec/acquis.yaml ]]; then mv /etc/crowdsec/acquis.yaml "$STATE/crowdsec-acquisition-backup/"; fi
    install -d -m 0755 /etc/crowdsec/acquis.d
    find /etc/crowdsec/acquis.d -maxdepth 1 -type f \( -name '*.yaml' -o -name '*.yml' \) -exec mv -t "$STATE/crowdsec-acquisition-backup" {} +
    cat > /etc/crowdsec/acquis.d/laravel.yaml <<'EOF'
filenames:
  - /var/log/laravel-traffic/access.log
labels:
  type: nginx
---
source: journalctl
journalctl_filter:
  - "_SYSTEMD_UNIT=sshd.service"
labels:
  type: syslog
EOF
    install -d -m 0755 /etc/systemd/system/crowdsec.service.d
    cat > /etc/systemd/system/crowdsec.service.d/laravel-resources.conf <<'EOF'
[Service]
MemoryHigh=384M
MemoryMax=512M
CPUQuota=25%
CPUWeight=20
IOWeight=20
EOF
    systemctl daemon-reload
    crowdsec -t
    systemctl enable --now crowdsec.service
    cscli lapi status
    for port in 8080 6060; do
        listeners=$(ss -H -ltn "sport = :$port")
        if [[ -n $listeners ]]; then awk -v p="$port" '$4 != "127.0.0.1:" p && $4 != "[::1]:" p {bad=1} END{exit bad}' <<< "$listeners" || fail "Public CrowdSec listener $port"; fi
    done
    cscli collections list
    # No firewall bouncer: with Cloudflare, block at the authenticated edge.
    # Review detections before configuring any remediation component.
fi

if [[ $INSTALL_MONITORING == 1 ]]; then
    step 'Installing optional resource-limited loopback-only Prometheus, Grafana, Loki and Alloy'
    cat > /etc/systemd/system/system-laravelmonitoring.slice <<'EOF'
[Unit]
Description=Shared budget for optional laravel monitoring services
[Slice]
CPUAccounting=yes
MemoryAccounting=yes
IOAccounting=yes
CPUQuota=250%
CPUWeight=20
IOWeight=20
MemoryHigh=4224M
MemoryMax=6G
EOF
    # Service budgets below additionally constrain each component.
    cat > /etc/yum.repos.d/laravel-grafana.repo <<'EOF'
[grafana]
name=Grafana official RPM repository
baseurl=https://rpm.grafana.com
repo_gpgcheck=1
enabled=1
gpgcheck=1
gpgkey=https://rpm.grafana.com/gpg.key
sslverify=1
includepkgs=grafana grafana-* loki alloy
EOF
    dnf -y install grafana loki alloy
    # Use our own units with explicit local bind addresses and storage paths.
    for svc in loki alloy; do
        if systemctl cat "$svc.service" >/dev/null 2>&1; then systemctl disable --now "$svc.service"; fi
    done
    # Pin the Prometheus 3.13 LTS patch verified at script creation, verify the
    # published upstream checksum before extracting. Upgrade manually later.
    PROM_VERSION=3.13.7
    case $(uname -m) in x86_64) prom_arch=amd64;; aarch64) prom_arch=arm64;; esac
    archive="prometheus-${PROM_VERSION}.linux-${prom_arch}.tar.gz"
    prom_url="https://github.com/prometheus/prometheus/releases/download/v${PROM_VERSION}"
    fetch "$prom_url/$archive" "$WORK/$archive"
    fetch "$prom_url/sha256sums.txt" "$WORK/prometheus-sha256sums.txt"
    (cd "$WORK"; awk -v a="$archive" '$2==a || $2=="*"a {print; n++} END{if(n!=1)exit 1}' prometheus-sha256sums.txt | sha256sum -c --strict)
    tar -xzf "$WORK/$archive" -C "$WORK" --no-same-owner --no-same-permissions
    for binary in prometheus promtool; do install -m 0755 "$WORK/prometheus-${PROM_VERSION}.linux-${prom_arch}/$binary" "/usr/local/bin/$binary"; done
    useradd --system --user-group --no-create-home --shell /sbin/nologin laravel-monitor
    usermod -a -G laravel-logs laravel-monitor
    for dir in prometheus loki alloy; do install -d -o laravel-monitor -g laravel-monitor -m 0750 "/var/lib/laravel-monitoring/$dir"; done
    install -d -o root -g laravel-monitor -m 0750 /etc/laravel-monitoring
    cat > /etc/laravel-monitoring/prometheus.yml <<'EOF'
global:
  scrape_interval: 60s
scrape_configs:
  - job_name: prometheus
    static_configs:
      - targets: ['127.0.0.1:9090']
  - job_name: loki
    static_configs:
      - targets: ['127.0.0.1:3100']
  - job_name: alloy
    static_configs:
      - targets: ['127.0.0.1:12345']
EOF
    cat > /etc/laravel-monitoring/loki.yml <<'EOF'
auth_enabled: false
server:
  http_listen_address: 127.0.0.1
  http_listen_port: 3100
  grpc_listen_address: 127.0.0.1
  grpc_listen_port: 9096
common:
  instance_addr: 127.0.0.1
  path_prefix: /var/lib/laravel-monitoring/loki
  storage:
    filesystem:
      chunks_directory: /var/lib/laravel-monitoring/loki/chunks
      rules_directory: /var/lib/laravel-monitoring/loki/rules
  replication_factor: 1
  ring:
    kvstore:
      store: inmemory
schema_config:
  configs:
    - from: '2024-01-01'
      store: tsdb
      object_store: filesystem
      schema: v13
      index:
        prefix: index_
        period: 24h
compactor:
  working_directory: /var/lib/laravel-monitoring/loki/compactor
  retention_enabled: true
  delete_request_store: filesystem
querier:
  max_concurrent: 2
limits_config:
  retention_period: 168h
  query_timeout: 30s
  max_query_length: 24h
  max_query_parallelism: 2
  tsdb_max_query_parallelism: 2
  max_entries_limit_per_query: 2000
  max_query_series: 200
  ingestion_rate_mb: 4
  ingestion_burst_size_mb: 6
analytics:
  reporting_enabled: false
EOF
    # A dedicated read-only monitor account reads only our traffic log group.
    # No request bodies, headers, raw query strings or application secrets sent.
    install -d -o laravel-monitor -g laravel-monitor -m 0750 /var/lib/laravel-monitoring/textfile
    cat > /etc/laravel-monitoring/config.alloy <<'EOF'
prometheus.exporter.unix "host" {
  textfile {
    directory = "/var/lib/laravel-monitoring/textfile"
  }
}
prometheus.scrape "host" {
  targets = prometheus.exporter.unix.host.targets
  scrape_interval = "60s"
  forward_to = [prometheus.remote_write.local.receiver]
}
prometheus.remote_write "local" {
  endpoint {
    url = "http://127.0.0.1:9090/api/v1/write"
  }
}
loki.source.file "nginx" {
  targets = [{__path__ = "/var/log/laravel-traffic/events.jsonl", job = "laravel-nginx"}]
  forward_to = [loki.process.nginx.receiver]
  tail_from_end = true
}
loki.process "nginx" {
  stage.json {
    expressions = { ts = "time" }
  }
  stage.timestamp {
    source = "ts"
    format = "RFC3339"
  }
  forward_to = [loki.write.local.receiver]
}
loki.write "local" {
  endpoint {
    url = "http://127.0.0.1:3100/loki/api/v1/push"
  }
}
EOF
    chown root:laravel-monitor /etc/laravel-monitoring/*
    chmod 0640 /etc/laravel-monitoring/*
    loki_bin=$(command -v loki) || fail 'Loki binary not found'
    alloy_bin=$(command -v alloy) || fail 'Alloy binary not found'
    /usr/local/bin/promtool check config /etc/laravel-monitoring/prometheus.yml
    runuser -u laravel-monitor -- "$loki_bin" -config.file=/etc/laravel-monitoring/loki.yml -verify-config=true
    runuser -u laravel-monitor -- "$alloy_bin" validate /etc/laravel-monitoring/config.alloy
    runuser -u laravel-monitor -- test -r /var/log/laravel-traffic/events.jsonl
    for svc in prometheus loki alloy; do
        case $svc in
          prometheus) cmd="/usr/local/bin/prometheus --config.file=/etc/laravel-monitoring/prometheus.yml --storage.tsdb.path=/var/lib/laravel-monitoring/prometheus --storage.tsdb.retention.time=15d --storage.tsdb.retention.size=5GB --web.listen-address=127.0.0.1:9090 --web.enable-remote-write-receiver --query.timeout=30s --query.max-concurrency=4 --query.max-samples=5000000";;
          loki) cmd="$loki_bin -config.file=/etc/laravel-monitoring/loki.yml";;
          alloy) cmd="$alloy_bin run --server.http.listen-addr=127.0.0.1:12345 --storage.path=/var/lib/laravel-monitoring/alloy /etc/laravel-monitoring/config.alloy";;
        esac
        case $svc in
          prometheus) high=1G; max=1536M; cpu=75%; go_mem=1100MiB;;
          loki) high=2G; max=3G; cpu=100%; go_mem=1800MiB;;
          alloy) high=384M; max=512M; cpu=25%; go_mem=320MiB;;
        esac
        cat > "/etc/systemd/system/laravel-$svc.service" <<EOF
[Unit]
Description=Laravel private monitoring ($svc)
After=network.target
[Service]
Type=simple
User=laravel-monitor
Group=laravel-monitor
SupplementaryGroups=laravel-logs
Slice=system-laravelmonitoring.slice
MemoryHigh=$high
MemoryMax=$max
CPUQuota=$cpu
CPUWeight=20
IOWeight=20
Environment=GOMEMLIMIT=$go_mem
ExecStart=$cmd
Restart=on-failure
RestartSec=5
UMask=0027
NoNewPrivileges=yes
PrivateTmp=yes
ProtectHome=yes
ProtectSystem=strict
ReadWritePaths=/var/lib/laravel-monitoring/$svc
[Install]
WantedBy=multi-user.target
EOF
    done
    # Export service availability and disk/DB/cache checks without giving Alloy
    # database or Valkey credentials. The monitor can read only numeric metrics.
    cat > /usr/local/sbin/laravel-service-metrics <<'SH'
#!/usr/bin/env bash
set -Eeuo pipefail
umask 027
D=/var/lib/laravel-monitoring/textfile
T=$(mktemp "$D/.metrics.XXXXXXXX")
trap 'rm -f -- "$T"' EXIT
{
  echo '# HELP laravel_service_up Whether systemd reports the service active.'
  echo '# TYPE laravel_service_up gauge'
  for svc in nginx php-fpm mysqld valkey@durable valkey@cache laravel-queue; do
      v=0; systemctl is-active --quiet "$svc" && v=1
      printf 'laravel_service_up{service="%s"} %s\n' "$svc" "$v"
  done
  v=0; mysql --defaults-extra-file=/root/.laravel-mysql-root.cnf --connect-timeout=3 -Nse 'SELECT 1' >/dev/null 2>&1 && v=1
  printf 'laravel_mysql_query_ok %s\n' "$v"
  for svc in durable cache; do
      case $svc in durable) port=6379;; cache) port=6380;; esac
      pass=$(awk '$1=="requirepass" {print $2; exit}' "/etc/valkey/$svc.conf")
      v=0; [[ $(VALKEYCLI_AUTH="$pass" timeout 5 /usr/local/bin/valkey-cli -h 127.0.0.1 -p "$port" ping 2>/dev/null) == PONG ]] && v=1
      printf 'laravel_valkey_ping_ok{instance_name="%s"} %s\n' "$svc" "$v"
  done
} > "$T"
chown root:laravel-monitor "$T"; chmod 0640 "$T"; mv -f "$T" "$D/laravel.prom"
SH
    chmod 0750 /usr/local/sbin/laravel-service-metrics
    cat > /etc/systemd/system/laravel-service-metrics.service <<'EOF'
[Unit]
Description=Collect local laravel service health metrics
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/laravel-service-metrics
Slice=system-laravelmonitoring.slice
CPUQuota=10%
CPUWeight=10
MemoryMax=128M
UMask=0027
TimeoutStartSec=30
EOF
    cat > /etc/systemd/system/laravel-service-metrics.timer <<'EOF'
[Unit]
Description=Collect service health once a minute
[Timer]
OnBootSec=30s
OnUnitActiveSec=60s
[Install]
WantedBy=timers.target
EOF
    install -d -m 0755 /etc/systemd/system/grafana-server.service.d /etc/grafana/provisioning/datasources /etc/grafana/provisioning/dashboards /var/lib/laravel-monitoring/dashboards
    grafana_pass=$(openssl rand -hex 24)
    install -m 0600 /dev/null /root/.laravel-grafana.env
    printf 'GF_SECURITY_ADMIN_PASSWORD=%s\n' "$grafana_pass" > /root/.laravel-grafana.env
    unset grafana_pass
    cat > /etc/systemd/system/grafana-server.service.d/laravel.conf <<'EOF'
[Service]
Slice=system-laravelmonitoring.slice
MemoryHigh=768M
MemoryMax=1G
CPUQuota=50%
CPUWeight=20
IOWeight=20
Environment=GOMEMLIMIT=640MiB
Environment=GF_DASHBOARDS_MIN_REFRESH_INTERVAL=1m
Environment=GF_SERVER_HTTP_ADDR=127.0.0.1
Environment=GF_SERVER_HTTP_PORT=3000
Environment=GF_USERS_ALLOW_SIGN_UP=false
Environment=GF_AUTH_ANONYMOUS_ENABLED=false
Environment=GF_ANALYTICS_REPORTING_ENABLED=false
Environment=GF_ANALYTICS_CHECK_FOR_UPDATES=false
EnvironmentFile=/root/.laravel-grafana.env
EOF
    cat > /etc/grafana/provisioning/datasources/laravel.yml <<'EOF'
apiVersion: 1
datasources:
  - name: Laravel Prometheus
    uid: laravel-prom
    type: prometheus
    access: proxy
    url: http://127.0.0.1:9090
    isDefault: true
    editable: false
  - name: Laravel Loki
    uid: laravel-loki
    type: loki
    access: proxy
    url: http://127.0.0.1:3100
    editable: false
EOF
    cat > /etc/grafana/provisioning/dashboards/laravel.yml <<'EOF'
apiVersion: 1
providers:
  - name: Laravel
    folder: Laravel
    type: file
    options:
      path: /var/lib/laravel-monitoring/dashboards
EOF
    python3 - <<'PY'
import json,pathlib
queries=[('CPU utilization (%)','prometheus','100 * (1 - avg(rate(node_cpu_seconds_total{mode="idle"}[5m])))'),('Memory utilization (%)','prometheus','100 * (1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes)'),('Service health','prometheus','laravel_service_up'),('HTTP requests / second','loki','sum(rate({job="laravel-nginx"}[5m]))'),('HTTP 4xx / 5xx responses per minute','loki','sum by (status) (count_over_time({job="laravel-nginx"} | json | status =~ "[45][0-9][0-9]" [1m]))'),('Rate limit rejects / minute (includes dry run)','loki','sum(count_over_time({job="laravel-nginx"} | json | limit =~ "REJECTED|REJECTED_DRY_RUN" [1m]))')]
panels=[]
for i,(title,typ,expr) in enumerate(queries):
    ds={'type':typ,'uid':'laravel-prom' if typ=='prometheus' else 'laravel-loki'}
    panels.append({'id':i+1,'title':title,'type':'timeseries','datasource':ds,'gridPos':{'x':12*(i%2),'y':8*(i//2),'w':12,'h':8},'targets':[{'refId':'A','expr':expr,'datasource':ds,'queryType':'range'}]})
p=pathlib.Path('/var/lib/laravel-monitoring/dashboards/overview.json')
p.write_text(json.dumps({'uid':'laravel-overview','title':'Laravel traffic and server health','schemaVersion':39,'version':1,'time':{'from':'now-6h','to':'now'},'refresh':'1m','panels':panels},indent=2))
p.chmod(0o644)
PY
    # Grafana's service account must traverse the dashboard parent path.
    chmod 0755 /var/lib/laravel-monitoring /var/lib/laravel-monitoring/dashboards
    restorecon -RF /etc/laravel-monitoring /var/lib/laravel-monitoring /etc/grafana /usr/local/bin/prometheus /usr/local/bin/promtool
    systemctl daemon-reload
    systemctl enable --now laravel-prometheus.service laravel-loki.service
    curl --fail --silent --show-error --retry 20 --retry-delay 2 --retry-connrefused --max-time 5 http://127.0.0.1:9090/-/ready >/dev/null
    curl --fail --silent --show-error --retry 20 --retry-delay 3 --retry-connrefused --max-time 5 http://127.0.0.1:3100/ready >/dev/null
    systemctl enable --now laravel-alloy.service laravel-service-metrics.timer grafana-server.service
    systemctl start laravel-service-metrics.service
    curl --fail --silent --show-error --retry 20 --retry-delay 2 --retry-connrefused --max-time 5 http://127.0.0.1:3000/api/health >/dev/null
    for svc in laravel-prometheus laravel-loki laravel-alloy grafana-server; do systemctl is-active --quiet "$svc" || fail "Inactive monitoring service $svc"; done
    for port in 3000 3100 9090 9096 12345; do
        listeners=$(ss -H -ltn "sport = :$port")
        [[ -n $listeners ]] || fail "Missing monitoring listener $port"
        awk -v p="$port" '$4 != "127.0.0.1:" p && $4 != "[::1]:" p {bad=1} END{exit bad}' <<< "$listeners" || fail "Public monitoring port $port"
    done
fi

step 'Restricting the runtime database account after initial migrations'
if [[ $DB_RUNTIME_LEAST_PRIVILEGE == 1 ]]; then
    mysql --defaults-extra-file="$ROOT_CNF" <<'SQL'
REVOKE ALL PRIVILEGES ON `laravel`.* FROM 'laravel'@'127.0.0.1';
GRANT SELECT, INSERT, UPDATE, DELETE ON `laravel`.* TO 'laravel'@'127.0.0.1';
SQL
    app php -r 'require "vendor/autoload.php"; $a=require "bootstrap/app.php"; $a->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap(); $a["db"]->select("SELECT 1"); echo "Restricted database connection OK\n";'
fi

step 'Installing V1 encrypted backups and staged recovery' 
if [[ $BACKUP_ENABLED == 1 ]]; then
    dnf -y install restic
    mountpoint -q /backup && [[ $(findmnt -n -o UUID --mountpoint /backup) == "$BACKUP_UUID" ]] || fail 'Backup mount changed during installation.'
    [[ ! -e /backup/laravel-restic && ! -L /backup/laravel-restic && ! -e $BACKUP_KEY && ! -L $BACKUP_KEY ]] || fail 'Unexpected existing backup repository/key.'
    install -d -m 0700 /backup/laravel-restic /var/cache/laravel-restic
    ( umask 077; openssl rand -hex 48 > "$BACKUP_KEY" )
    restic --repo /backup/laravel-restic --password-file "$BACKUP_KEY" init
    cat > /usr/local/sbin/laravel-backup <<'BACKUP_V1_SCRIPT'
#!/usr/bin/env bash
# V1 online encrypted backups. Only installer-owned paths; no filesystem formatting.
set -Eeuo pipefail
umask 077
export LC_ALL=C GOMAXPROCS=2 GOMEMLIMIT=512MiB

if [[ ${1:-} == --version && $# -eq 1 ]]; then
    printf 'Laravel Production Stack v1.2.7\n'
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
BACKUP_V1_SCRIPT
    cat > /usr/local/sbin/laravel-restore <<'RESTORE_V1_SCRIPT'
#!/usr/bin/env bash
# Restore to a private staging tree only. Never overwrite a live site or DB.
set -Eeuo pipefail
umask 077
export LC_ALL=C GOMAXPROCS=2 GOMEMLIMIT=512MiB

if [[ ${1:-} == --version && $# -eq 1 ]]; then
    printf 'Laravel Production Stack v1.2.7\n'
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
RESTORE_V1_SCRIPT
    chmod 0750 /usr/local/sbin/laravel-backup /usr/local/sbin/laravel-restore
    cat > /etc/systemd/system/laravel-backup.service <<'EOF'
[Unit]
Description=Encrypted online laravel backup
RequiresMountsFor=/backup
After=mysqld.service valkey@durable.service
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/laravel-backup --backup
TimeoutStartSec=4h
UMask=0077
Nice=15
IOSchedulingClass=idle
CPUQuota=50%
CPUWeight=10
IOWeight=10
MemoryHigh=768M
MemoryMax=1G
NoNewPrivileges=yes
PrivateTmp=yes
ProtectSystem=strict
ProtectHome=read-only
ReadWritePaths=/backup /var/cache/laravel-restic /run
EOF
    cat > /etc/systemd/system/laravel-backup.timer <<'EOF'
[Unit]
Description=Nightly encrypted laravel backup (Bangladesh time)
[Timer]
OnCalendar=*-*-* 03:15:00 Asia/Dhaka
Persistent=true
RandomizedDelaySec=5m
[Install]
WantedBy=timers.target
EOF
    sed 's/Description=Encrypted online laravel backup/Description=Laravel backup repository maintenance/;s/--backup$/--maintenance/' /etc/systemd/system/laravel-backup.service > /etc/systemd/system/laravel-backup-maintenance.service
    cat > /etc/systemd/system/laravel-backup-maintenance.timer <<'EOF'
[Unit]
Description=Weekly backup retention, prune and data check (Bangladesh time)
[Timer]
OnCalendar=Sun *-*-* 05:00:00 Asia/Dhaka
Persistent=true
RandomizedDelaySec=5m
[Install]
WantedBy=timers.target
EOF
    restorecon -F /usr/local/sbin/laravel-backup /usr/local/sbin/laravel-restore
    systemctl daemon-reload
    # First backup is mandatory before declaring success. No live restore is run.
    systemctl start laravel-backup.service
    systemctl enable --now laravel-backup.timer laravel-backup-maintenance.timer
    systemctl is-active --quiet laravel-backup.timer
    printf 'SAVE OFF-SERVER NOW: %s (repository password, never included in Restic itself).\n' "$BACKUP_KEY"
fi
if [[ $AUTO_SECURITY_UPDATES == 1 ]]; then
    cat > /etc/systemd/system/laravel-security-update.service <<'EOF'
[Unit]
Description=Install vendor security-advisory RPM updates (no auto reboot)
After=network-online.target
Wants=network-online.target
[Service]
Type=oneshot
ExecStart=/usr/bin/flock -n /run/laravel-maintenance.lock /usr/bin/dnf -y upgrade --security --refresh
TimeoutStartSec=2h
Nice=10
CPUWeight=20
IOWeight=20
EOF
    cat > /etc/systemd/system/laravel-security-update.timer <<'EOF'
[Unit]
Description=Daily security-advisory RPM update
[Timer]
OnCalendar=*-*-* 06:30:00 Asia/Dhaka
RandomizedDelaySec=10m
Persistent=true
[Install]
WantedBy=timers.target
EOF
    systemctl daemon-reload
    systemctl enable --now laravel-security-update.timer
fi

step 'Checking traffic logging and private report timers'
for timer in laravel-traffic-report.timer laravel-crawler-refresh.timer; do
    systemctl is-active --quiet "$timer" || fail "Inactive traffic timer: $timer"
done
logrotate -d /etc/logrotate.d/laravel-traffic >/dev/null
if [[ $CLOUDFLARE_ONLY == 1 ]]; then
    systemctl is-active --quiet laravel-origin-firewall.service || fail 'Origin guard service is not active.'
    nft list table inet laravel_origin >/dev/null || fail 'Origin firewall table not loaded.'
fi
if [[ $CLOUDFLARE_PROXY == 1 ]]; then systemctl is-active --quiet laravel-cloudflare-refresh.timer || fail 'Cloudflare IP refresh timer is inactive.'; fi
systemctl show laravel-traffic-report.service -p MemoryHigh -p MemoryMax -p CPUQuotaPerSecUSec
if [[ $INSTALL_MONITORING == 1 ]]; then
    systemctl show system-laravelmonitoring.slice -p MemoryHigh -p MemoryMax -p CPUQuotaPerSecUSec
fi
nginx -t
nginx -v
php -v
mysql --defaults-extra-file="$ROOT_CNF" -Nse 'SELECT VERSION();'
/usr/local/bin/valkey-server --version
app php artisan --version
app /usr/local/bin/composer --version
app node --version
app npm --version
unset DB_PASS DURABLE_PASS CACHE_PASS
printf '%s\n' "$DOMAIN" > "$STATE/complete"
chmod 0600 "$STATE/complete"
step 'Installation complete'
cat <<EOF

SUCCESS: $APP_SCHEME://$DOMAIN
Laravel directory: $APP_DIR
App environment and passwords: $APP_DIR/.env (root/application group only)
MySQL administrative login: mysql --defaults-extra-file=$ROOT_CNF
Install log: $LOG
Valkey durable instance: 127.0.0.1:6379 (AOF, noeviction, ${VALKEY_DURABLE_MB} MB)
Valkey cache instance: 127.0.0.1:6380 (allkeys-lfu, ${VALKEY_CACHE_MB} MB)
MySQL InnoDB buffer pool: ${MYSQL_BUFFER_MB} MB; PHP-FPM maximum children: $PHP_CHILDREN
Traffic logs: /var/log/laravel-traffic/{access.log,events.jsonl}
Private GoAccess / bot reports: /var/lib/laravel-reports/
Traffic analysis CLI: sudo laravel-traffic --hours 24
Refresh reports: sudo systemctl start laravel-traffic-report.service
Automatic reports: ${REPORT_INTERVAL_MIN} minutes after previous job completes; CPU 25%, RAM ceiling 768 MiB
Daily aggregate snapshots: /var/lib/laravel-reports/daily/ (up to 365 days; bounded origin logs)
V1 queue workers: $QUEUE_WORKERS; MySQL background IO capacity: $IO_CAP / $IO_MAX
Encrypted local backups: $BACKUP_ENABLED (/backup/laravel-restic; nightly 03:15 Asia/Dhaka)
Backup CLI: sudo laravel-backup --list; recovery: sudo laravel-restore --help
Automatic security advisory updates: $AUTO_SECURITY_UPDATES (no reboot)
Node.js upstream archive, Valkey and Composer: review and apply security updates separately from DNF.
Runtime database least privilege: $DB_RUNTIME_LEAST_PRIVILEGE (migrations need maintenance grants)
External encrypted off-site replication and restore drills are still required.
Cloudflare proxy IP restoration: $CLOUDFLARE_PROXY
Cloudflare-only HTTP/HTTPS firewall: $CLOUDFLARE_ONLY
TLS challenge: $(if [[ -n $CF_DNS_CREDENTIALS ]]; then echo DNS-01; elif [[ -n $TLS_EMAIL ]]; then echo HTTP-01; else echo none; fi)
Optional monitoring hard ceiling: 6 GiB RAM / 2.5 CPU cores when installed
Nginx rate limiting dry run: $RATE_LIMIT_DRY_RUN
CrowdSec detection installed: $INSTALL_CROWDSEC (no automatic bouncer)
Grafana/Prometheus/Loki/Alloy installed: $INSTALL_MONITORING
Cloudflare AOP: $(if [[ -n $CLOUDFLARE_AOP_CA ]]; then echo enabled; else echo not configured; fi)
Laravel named limiters and Turnstile middleware are installed, but must be applied
on actual application routes/forms. See README.md for integration instructions.
Matomo, Google Search Console and Cloudflare dashboard settings are external setup.
No Zero Trust or cloudflared/Tunnel is installed. Verify provider-level firewall,
SSH access and external HTTPS (and Cloudflare-only origin reachability if enabled).

This is a fresh Laravel framework, not a finished business application.
Review actual firewall interface/zone, cloud firewall, SSH access, SELinux state,
backups, monitoring, upload validation/media isolation, and email configuration.
Valkey and optional Prometheus were installed from upstream archives: plan manual security patch updates.
Reboot if the OS upgrade installed a new kernel; then recheck all services.
EOF
if [[ -z $TLS_EMAIL ]]; then
    printf '\nWARNING: HTTP-only testing mode. Do not accept logins or real traffic until HTTPS is configured.\n'
fi
