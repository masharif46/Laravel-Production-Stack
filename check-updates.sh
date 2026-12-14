#!/usr/bin/env bash
# Report-only. No root, installation, source builds, or service changes.
set -Eeuo pipefail
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
exec python3 -B "$here/tools/check_updates.py" "$@"
