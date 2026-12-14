#!/usr/bin/env bash
# Safe, no-root syntax and command-line contract checks. No provisioning.
set -Eeuo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
version=$(<VERSION)
for script in install.sh uninstall.sh backup.sh restore.sh check-updates.sh preflight.sh tests/smoke.sh tests/vm-integration.sh tools/prepare-host.sh tools/retry-rpm-conflict.sh tools/app-security-files.sh tools/recover-security.sh tools/service-config.sh tools/recover-nginx.sh tools/nginx-service.sh tools/node-runtime.sh tools/doctor.sh; do
    bash -n "$script"
done
for script in install.sh uninstall.sh backup.sh restore.sh preflight.sh; do
    bash "$script" --help >/dev/null
    [[ $(bash "$script" --version) == "Laravel Production Stack v$version" ]]
done
bash tests/vm-integration.sh --help >/dev/null
bash tools/retry-rpm-conflict.sh --help >/dev/null
bash tools/doctor.sh --help >/dev/null
printf 'Bash syntax, help and release version checks passed.\n'
