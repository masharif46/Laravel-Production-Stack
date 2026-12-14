#!/usr/bin/env bash
# Sourced by install.sh. Do not make generated application code world-readable.
# shellcheck disable=SC2154
security_files=(config/laravel_security.php app/Providers/LaravelSecurityServiceProvider.php app/Http/Middleware/VerifyTurnstile.php resources/views/components/turnstile.blade.php)
security_files_permissions() {
    local f
    for f in "${security_files[@]}"; do
        [[ -f $APP_DIR/$f && ! -L $APP_DIR/$f && $(stat -c %u "$APP_DIR/$f") == 0 ]] || fail "Unexpected generated security file: $f"
        [[ $(realpath -e -- "$APP_DIR/$f") == "$APP_DIR/$f" ]] || fail "Symlink in generated security file path: $f"
        chgrp -- "$APP_USER" "$APP_DIR/$f"
        chmod 0640 "$APP_DIR/$f"
        runuser -u "$APP_USER" -- test -r "$APP_DIR/$f" || fail "Application user cannot read generated file: $f"
    done
}
