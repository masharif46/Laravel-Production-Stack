#!/usr/bin/env bash
# Read-only readiness report or explicit host preparation, without app provisioning.
set -Eeuo pipefail
export LC_ALL=C
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
usage() {
    cat <<'HELP'
Laravel Production Stack v1.2.7 - host preflight
  bash preflight.sh [--check]   Read-only readiness report; no packages or services changed.
  sudo bash preflight.sh --prepare   Prepare host only; prompts for domain and TLS email.
  sudo bash preflight.sh --resume    Continue host preparation after a required reboot.
  sudo bash install.sh --resume      Install the stack after successful preparation.
  sudo bash install.sh               One-command alternative: prepare and install.
  bash preflight.sh --version        Print release version.
Check-mode exit codes: 0 = no local blockers or preparation items detected;
10 = preparation/review required; 1 = local blocker; 2 = invalid arguments.
Preparation may exit 75 for a required reboot; re-run --resume after reboot.
Use a fresh AlmaLinux 10.3 host, provider console access and a snapshot.
Set BACKUP_ENABLED=0 only if deliberately providing your own backup solution.
For an existing or partial stack, use sudo bash tools/doctor.sh instead of fresh-host preflight.
DOMAIN is optional for --check. Prepare mode uses the same options as install.sh.
Cloudflare is optional. No DNS token is required for direct HTTPS.
Neither mode formats disks, creates partitions or edits provider DNS/firewall.
A local readiness report does not certify public ingress, CI, or live deployment.
HELP
}
case ${1:---check} in
    --help|-h) [[ $# == 1 ]] || exit 2; usage; exit 0;;
    --version) [[ $# == 1 ]] || exit 2; printf 'Laravel Production Stack v1.2.7\n'; exit 0;;
    --prepare) [[ $# == 1 ]] || exit 2; exec bash "$ROOT/install.sh" --prepare-only;;
    --resume) [[ $# == 1 ]] || exit 2; exec bash "$ROOT/install.sh" --prepare-only --resume;;
    --check) [[ $# -le 1 ]] || exit 2;;
    *) usage >&2; exit 2;;
esac
# Check mode has no write commands. Avoid exposing credentials, IP addresses or DNS answers.
blockers=0
pending=0
ok() { printf '[PASS]    %s\n' "$*"; }
info() { printf '[INFO]    %s\n' "$*"; }
review() { printf '[PREPARE] %s\n' "$*"; pending=$((pending+1)); }
block() { printf '[BLOCK]   %s\n' "$*"; blockers=$((blockers+1)); }
setting=${BACKUP_ENABLED:-1}
case $setting in 0|1) ;; *) block 'BACKUP_ENABLED must be 0 or 1.';; esac
printf 'Laravel Production Stack v1.2.7 - read-only preflight\n\n'
if [[ $EUID == 0 ]]; then ok 'Root access'; else review 'Run as root for complete service and disk inspection.'; fi
if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    source /etc/os-release
    if [[ ${ID:-} == almalinux && ${VERSION_ID:-} == 10.3 ]]; then ok 'AlmaLinux 10.3'; else block "Unsupported OS: ${ID:-unknown} ${VERSION_ID:-unknown}"; fi
else block 'Missing OS release information'; fi
case $(uname -m) in x86_64|aarch64) ok "Supported architecture: $(uname -m)";; *) block 'Unsupported CPU architecture';; esac
if [[ -d /run/systemd/system ]]; then ok 'Booted systemd host'; else block 'Booted systemd host required'; fi
for ctl in cpu memory; do
    if grep -qw "$ctl" /sys/fs/cgroup/cgroup.controllers 2>/dev/null; then ok "cgroup v2 $ctl controller"; else block "Missing cgroup v2 $ctl controller"; fi
done
for cmd in rpm dnf python3 flock ip ss findmnt mountpoint stat sha256sum; do
    command -v "$cmd" >/dev/null || block "Missing base utility: $cmd (install before preparation)"
done
cpu=$(nproc)
ram=$(awk '/^MemTotal:/ {printf "%d",$2/1024}' /proc/meminfo)
space=$(df -Pm /var | awk 'END{print $4}')
if (( cpu >= 2 )); then ok "$cpu vCPU"; else block 'At least two vCPU required'; fi
if (( ram >= 7000 )); then ok "$ram MiB total RAM"; else block 'At least 7000 MiB visible RAM required'; fi
if (( space >= 20480 )); then ok "$space MiB free in /var"; else block 'At least 20 GiB free in /var required'; fi
if [[ ${INSTALL_MONITORING:-0} == 1 ]] && (( cpu < 4 || ram < 14000 || space < 30720 )); then block 'Optional monitoring requires 4 vCPU, 14000 MiB RAM and 30 GiB free /var'; fi
for path in /var/lib/laravel-installer /var/www/laravel /root/.laravel-mysql-root.cnf /var/lib/classifieds-installer /var/www/classifieds /root/.classifieds-mysql-root.cnf /var/log/laravel-traffic /var/lib/laravel-reports /var/lib/laravel-crawler-ips /var/lib/mysql /var/lib/valkey /etc/valkey /etc/nginx /etc/php-fpm.d /opt/laravel-node /usr/local/bin/node /usr/local/bin/npm /usr/local/bin/npx; do
    if [[ -e $path || -L $path ]]; then block "Existing application/service path: $path"; fi
done
if command -v rpm >/dev/null; then
    for pkg in nginx php-fpm mysql-server mysql8.4 mysql8.4-server mysql8.4-common mysql8.4-errmsg mysql-community-server mysql-community-client mariadb-server valkey redis nodejs nodejs-npm npm; do
        if rpm -q "$pkg" >/dev/null 2>&1; then block "Existing package: $pkg"; fi
    done
fi
for account in laravel laravel-build valkey; do
    if getent passwd "$account" >/dev/null; then block "Existing system account: $account"; fi
done
if command -v ss >/dev/null; then
    for port in 80 443 3306 33060 6379 6380; do
        if [[ -n $(ss -H -ltn "sport = :$port") ]]; then block "TCP port $port is occupied"; fi
    done
fi
if [[ -e /var/lib/laravel-preflight || -L /var/lib/laravel-preflight ]]; then info 'Saved preparation exists: use preflight.sh --resume or install.sh --resume; do not discard it.'; fi
if command -v getenforce >/dev/null; then
    mode=$(getenforce)
    if [[ $mode == Enforcing ]]; then
        ok 'SELinux enforcing'
        if ! grep -qx 'SELINUX=enforcing' /etc/selinux/config 2>/dev/null || ! grep -qx 'SELINUXTYPE=targeted' /etc/selinux/config 2>/dev/null; then review 'Check persistent targeted enforcing policy'; fi
        if command -v sestatus >/dev/null && ! sestatus | grep -Eq '^Loaded policy name:[[:space:]]+targeted$'; then block 'Non-targeted SELinux policy loaded'; fi
    else review "SELinux $mode; preparation can enable and relabel with reboot/resume"; fi
else review 'SELinux tools need installation'; fi
if [[ -e /.autorelabel || -L /.autorelabel ]]; then review 'Pending SELinux relabel; complete it before provisioning'; fi
if command -v systemctl >/dev/null && [[ -d /run/systemd/system ]]; then
    if systemctl is-active --quiet nftables.service || systemctl is-enabled --quiet nftables.service; then block 'Independent nftables.service conflicts with Firewalld; manual review required'; fi
    if systemctl is-active --quiet firewalld; then
        ok 'Firewalld active'
        if ! systemctl is-enabled --quiet firewalld; then review 'Enable Firewalld at boot'; fi
        if command -v firewall-cmd >/dev/null; then
            zone=${FIREWALL_ZONE:-auto}; if [[ $zone == auto ]]; then zone=$(firewall-cmd --get-default-zone); fi
            if ! firewall-cmd --zone="$zone" --list-all >/dev/null 2>&1; then block 'Selected firewall zone does not exist'; else
                for scope in runtime permanent; do
                    opts=(); if [[ $scope == permanent ]]; then opts+=(--permanent); fi
                    if firewall-cmd "${opts[@]}" --zone="$zone" --query-service=cockpit >/dev/null 2>&1; then review "Remove Cockpit firewall service ($scope)"; fi
                    if [[ ${DISABLE_ZONE_FORWARD:-1} == 1 ]] && firewall-cmd "${opts[@]}" --zone="$zone" --query-forward >/dev/null 2>&1; then review "Disable unnecessary intra-zone forwarding ($scope)"; fi
                done
                if [[ $(firewall-cmd --permanent --zone="$zone" --get-target) == ACCEPT ]]; then block 'Selected firewall zone accepts all traffic'; fi
            fi
        fi
    else review 'Install/enable Firewalld, preserving SSH access'; fi
    if systemctl is-active --quiet cockpit.socket || systemctl is-active --quiet cockpit.service || systemctl is-enabled --quiet cockpit.socket; then review 'Disable Cockpit'; else ok 'Cockpit not active or enabled'; fi
    if systemctl is-active --quiet chronyd && [[ $(timedatectl show -p NTPSynchronized --value 2>/dev/null) == yes ]]; then ok 'Time synchronized'; else review 'Install/enable Chrony and synchronize time'; fi
    if failed_units=$(systemctl --failed --no-legend --plain 2>/dev/null); then
        if [[ -n $failed_units ]]; then review 'Failed systemd units require review'; else ok 'No failed systemd units reported'; fi
    else review 'Unable to read failed unit state'; fi
fi
if [[ $setting == 1 ]] && command -v findmnt >/dev/null && command -v mountpoint >/dev/null; then
    if [[ ! -d /backup || -L /backup ]]; then block 'Missing or unsafe /backup directory; supply an existing backup filesystem'; else
        if [[ $(stat -c %u /backup) != 0 ]] || (( (8#$(stat -c %a /backup) & 0022) != 0 )); then block '/backup must be root-owned and not group/world writable'; fi
        source_dev=$(findmnt --fstab --evaluate --mountpoint /backup -n -o SOURCE 2>/dev/null || true)
        if [[ $source_dev != /dev/* || $source_dev == *$'\n'* || ! -b $source_dev ]]; then block 'Missing or invalid persistent local /backup fstab entry'; else
            ok 'Persistent backup filesystem configured'
            if mountpoint -q /backup; then
                mounted_dev=$(findmnt --mountpoint /backup -n -o SOURCE)
                if [[ $(readlink -f -- "$source_dev") != "$(readlink -f -- "$mounted_dev")" || $(stat -c %d /backup) == $(stat -c %d /) ]]; then block 'Backup mount is not the expected separate filesystem'; else
                    free_mb=$(df -Pm /backup | awk 'END{print $4}')
                    uuid=$(findmnt --mountpoint /backup -n -o UUID)
                    if [[ $uuid =~ ^[A-Za-z0-9-]+$ ]] && (( free_mb >= 20480 )); then ok "Separate /backup mount, $free_mb MiB available"; else block 'Backup needs filesystem UUID and 20 GiB free'; fi
                    mount_opts=$(findmnt --mountpoint /backup -n -o OPTIONS)
                    if [[ ,$mount_opts, == *,ro,* ]]; then block '/backup is read-only'; fi
                fi
            elif [[ -n $(find /backup -mindepth 1 -maxdepth 1 -print -quit) ]]; then block 'Unmounted /backup contains files; refusing to hide them'; else review 'Configured /backup not mounted; prepare mode can mount it'; fi
        fi
    fi
    for path in /backup/laravel-restic /backup/.laravel-v1-stage /root/.laravel-restic-password /var/cache/laravel-restic; do
        if [[ -e $path || -L $path ]]; then block "Existing backup component: $path"; fi
    done
elif [[ $setting == 0 ]]; then info 'Built-in backups explicitly disabled; arrange independent backups'; fi
if [[ -n ${DOMAIN:-} ]]; then
    if getent ahosts "$DOMAIN" >/dev/null; then ok 'Requested hostname resolves (public routing still unverified)'; else review 'Requested hostname does not resolve locally; configure public DNS'; fi
else info 'DOMAIN not supplied; DNS/TLS checks deferred to installation'; fi
if command -v php >/dev/null; then info 'PHP CLI detected; full embedded lint is available'; else info 'PHP absent (normal fresh host); strict PHP lint deferred until install'; fi
if command -v python3 >/dev/null; then
    if python3 -B "$ROOT/tools/checksums.py" --check && bash "$ROOT/tests/smoke.sh" && python3 -B "$ROOT/tests/validate_embedded.py" --allow-missing-php; then ok 'Release integrity and available static checks'; else block 'Release integrity or static validation failed'; fi
fi
printf '\nSummary: %d local blockers; %d preparation/review items.\n' "$blockers" "$pending"
if [[ -d /var/lib/laravel-installer ]]; then info 'Existing installation: use tools/doctor.sh and the documented checkpoint recovery; do not start fresh.'; fi
info 'Verify snapshot, second SSH connection, CI/Gitleaks, provider firewall and public DNS independently.'
if (( blockers > 0 )); then exit 1; fi
if (( pending > 0 )); then exit 10; fi
printf 'No local blockers detected. Full installation and recovery still require staging tests.\n'
