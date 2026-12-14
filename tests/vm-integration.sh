#!/usr/bin/env bash
# Explicit opt-in for a fresh disposable VM ONLY. Does not run in GitHub PR jobs.
set -Eeuo pipefail
umask 077
usage() {
    cat <<'HELP'
Full integration test: installs the stack on a NEW isolated disposable AlmaLinux 10.3 VM.
Requires root, SELinux Enforcing, systemd, >=8 GB nominal RAM, separate mounted /backup,
and no production data or credentials. Provider firewall must prevent public ingress.
Take a VM snapshot first. HTTP-only testing; do not expose the test server.
  sudo env LPS_DISPOSABLE_VM=YES bash tests/vm-integration.sh --run
Runs the installer, verifies local HTTP and services, executes another encrypted
backup, checks the repository, stages a verified snapshot, and previews uninstall.
Leaves the installation and private staging tree in place for inspection; destroy
or revert the VM afterward. Never restores over live MySQL or runs a purge.
HELP
}
fail() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
case ${1:-} in --help|-h|'') usage; exit 0;; --run) [[ $# == 1 ]] || fail 'Use --run only';; *) fail 'Unknown argument';; esac
[[ ${LPS_DISPOSABLE_VM:-} == YES && $EUID == 0 ]] || fail 'Explicit disposable VM opt-in and root required.'
[[ -d /run/systemd/system ]] && systemd-detect-virt --vm --quiet || fail 'Requires a booted VM; not a container or bare-metal host.'
# shellcheck disable=SC1091
source /etc/os-release
[[ ${ID:-} == almalinux && ${VERSION_ID:-} == 10.3 ]] || fail 'AlmaLinux 10.3 required.'
[[ $(getenforce) == Enforcing ]] || fail 'SELinux must be Enforcing.'
[[ ! -e /var/lib/laravel-installer && ! -e /var/www/laravel && ! -e /var/lib/mysql ]] || fail 'Existing stack/data detected.'
mountpoint -q /backup || fail 'Prepare a separate disposable /backup filesystem first.'
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
sha256sum -c SHA256SUMS
# Do not inherit production CF, TLS, or optional-module settings.
env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin HOME=/root LC_ALL=C \
    DOMAIN=lps-integration.test ALLOW_HTTP_TEST=1 CLOUDFLARE_ONLY=0 CLOUDFLARE_PROXY=0 \
    BACKUP_ENABLED=1 INSTALL_MONITORING=0 INSTALL_CROWDSEC=0 AUTO_SECURITY_UPDATES=0 \
    bash install.sh
# Verify the installed upstream runtime and its shared libraries on the target VM.
source tools/node-runtime.sh
verify_node_runtime /opt/laravel-node 26.15.0 11.21.3
rpm -q libatomic libgcc libstdc++
for unit in nginx php-fpm mysqld valkey@durable valkey@cache laravel-queue laravel-scheduler.timer laravel-backup.timer laravel-traffic-report.timer; do
    systemctl is-active --quiet "$unit" || fail "Inactive $unit"
done
[[ $(systemctl show nginx -p Type --value) == exec && -z $(systemctl show nginx -p PIDFile --value) ]] || fail 'Unexpected Nginx systemd contract.'
nginx -t
php-fpm -t
# Exercise real systemd stop/start/reload in the isolated VM, not in static CI.
systemctl restart nginx
systemctl reload nginx
systemctl is-active --quiet nginx || fail 'Nginx did not survive restart/reload.' 
curl --noproxy '*' --fail --silent --show-error --max-time 15 --resolve lps-integration.test:80:127.0.0.1 http://lps-integration.test/up >/dev/null
status=$(curl --noproxy '*' --silent --show-error --max-time 15 --resolve lps-integration.test:80:127.0.0.1 -o /dev/null -w '%{http_code}' http://lps-integration.test/.env)
[[ $status == 403 || $status == 404 ]] || fail 'Unexpected sensitive-file HTTP status.'
systemctl start laravel-backup.service
/usr/local/sbin/laravel-backup --check
/usr/local/sbin/laravel-restore --check-all
id=$(restic --repo /backup/laravel-restic --password-file /root/.laravel-restic-password snapshots --tag laravel-stack-v1 --json | python3 -c 'import json,sys; a=json.load(sys.stdin); assert a; print(max(a,key=lambda s:s["time"])["id"])')
[[ $id =~ ^[0-9a-f]{64}$ ]] || fail 'Invalid snapshot ID.'
/usr/local/sbin/laravel-restore --stage "$id" --target-parent /backup
bash uninstall.sh --dry-run
printf '\nIntegration checks finished. Revert/destroy the disposable VM. No live database restore or uninstall executed.\n'
