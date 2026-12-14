#!/usr/bin/env bash
# Safe, no-root syntax and command-line contract checks. No provisioning.
set -Eeuo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
version=$(<VERSION)
for script in install.sh uninstall.sh backup.sh restore.sh check-updates.sh tests/smoke.sh tests/vm-integration.sh; do
    bash -n "$script"
done
for script in install.sh uninstall.sh backup.sh restore.sh; do
    bash "$script" --help >/dev/null
    [[ $(bash "$script" --version) == "Laravel Production Stack v$version" ]]
done
bash tests/vm-integration.sh --help >/dev/null
printf 'Bash syntax, help and release version checks passed.\n'
