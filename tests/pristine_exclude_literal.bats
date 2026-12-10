#!/usr/bin/env bats
# Pristine fork: paths the app excludes (--exclude-from) match as plain text,
# never as glob patterns (lib/pristine/common.sh). See CHANGES-FORK.md,
# 2026-12-10.

load helpers/common

bats_require_minimum_version 1.5.0

setup_file() {
    mole_test_setup_home pristine-exclude-literal
}

teardown_file() {
    mole_test_teardown_home
}

@test "an excluded path with glob characters keeps its contents and nothing else" {
    if [[ "$HOME" != "${BATS_TEST_DIRNAME}/tmp-"* ]]; then
        printf 'FATAL: HOME is not a test temp dir: %s\n' "$HOME" >&2
        return 1
    fi
    run env HOME="$HOME" PROJECT_ROOT="$PROJECT_ROOT" /bin/bash --noprofile --norc << 'EOF'
set -euo pipefail
source "$PROJECT_ROOT/lib/core/common.sh"
source "$PROJECT_ROOT/lib/pristine/common.sh"
root="$HOME/Library/Caches/fixture"
rm -rf "$root"
mkdir -p "$root/Foo [1]/inner" "$root/a*b" "$root/aZZZb" "$root/Foo 1"
printf 'x' > "$root/Foo [1]/inner/file"
printf 'x' > "$root/aZZZb/file"
printf 'x' > "$root/Foo 1/file"
PRISTINE_EXCLUDE_PATHS=("$root/Foo [1]" "$root/a*b")
pristine_exclude_via_whitelist
for target in "$root/Foo [1]/inner" "$root/aZZZb" "$root/Foo 1" "$root/a*b"; do
    safe_remove "$target" true > /dev/null 2>&1 || true
done
for target in "$root/Foo [1]/inner" "$root/aZZZb" "$root/Foo 1" "$root/a*b"; do
    if [[ -e "$target" ]]; then echo "kept:${target##*/}"; else echo "removed:${target##*/}"; fi
done
EOF
    [ "$status" -eq 0 ] || {
        printf '%s\n' "$output"
        return 1
    }
    [[ "$output" == *"kept:inner"* ]] || return 1
    [[ "$output" == *"kept:a*b"* ]] || return 1
    [[ "$output" == *"removed:aZZZb"* ]] || return 1
    [[ "$output" == *"removed:Foo 1"* ]] || return 1
}

@test "the user's own glob whitelist entries still match as patterns" {
    run env HOME="$HOME" PROJECT_ROOT="$PROJECT_ROOT" /bin/bash --noprofile --norc << 'EOF'
set -euo pipefail
source "$PROJECT_ROOT/lib/core/common.sh"
source "$PROJECT_ROOT/lib/pristine/common.sh"
WHITELIST_PATTERNS=("$HOME/Library/Caches/tool-*")
PRISTINE_EXCLUDE_PATHS=("$HOME/Library/Caches/other")
pristine_exclude_via_whitelist
is_path_whitelisted "$HOME/Library/Caches/tool-x" && echo "glob=kept"
is_path_whitelisted "$HOME/Library/Caches/other/deep" && echo "excluded-child=kept"
is_path_whitelisted "$HOME/Library/Caches/unrelated" || echo "unrelated=not-kept"
EOF
    [ "$status" -eq 0 ] || {
        printf '%s\n' "$output"
        return 1
    }
    [[ "$output" == *"glob=kept"* ]] || return 1
    [[ "$output" == *"excluded-child=kept"* ]] || return 1
    [[ "$output" == *"unrelated=not-kept"* ]] || return 1
}
