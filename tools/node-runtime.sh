#!/usr/bin/env bash
# Called only for the trusted, checksum-verified official Node distribution.
# Caller supplies fail() and enables strict Bash mode.
verify_node_runtime() {
    local prefix=$1 expected_node=$2 expected_npm=$3 links actual
    [[ -x $prefix/bin/node && -x $prefix/bin/npm ]] || fail 'Node.js archive is missing executable node/npm.'
    if ! links=$(LC_ALL=C ldd "$prefix/bin/node" 2>&1); then
        printf '%s\n' "$links" >&2
        fail 'Unable to inspect Node.js runtime dependencies.'
    fi
    if grep -Eq '=>[[:space:]]+not found([[:space:]]|$)' <<< "$links"; then
        printf '%s\n' "$links" >&2
        fail 'Node.js runtime dependencies missing; inspect the shared libraries above.'
    fi
    if ! actual=$("$prefix/bin/node" --version); then
        fail 'Node.js executable failed to start; inspect the loader/runtime error above.'
    fi
    [[ $actual == "v$expected_node" ]] || fail "Wrong Node.js release: expected v$expected_node; got $actual"
    # npm uses an env node shebang, so check the new runtime before linking it globally.
    if ! actual=$(env PATH="$prefix/bin:/usr/bin:/bin" "$prefix/bin/npm" --version); then
        fail 'Bundled npm failed to start; inspect the runtime error above.'
    fi
    [[ $actual == "$expected_npm" ]] || fail "Wrong bundled npm release: expected $expected_npm; got $actual"
    printf 'Node.js v%s and npm %s runtime verified.\n' "$expected_node" "$expected_npm"
}
