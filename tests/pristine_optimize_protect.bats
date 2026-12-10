#!/usr/bin/env bats
# Pristine fork: under --json, Optimize keeps what Never touch covers in the
# tasks upstream doesn't check (database rows, preferences, caches), and its
# shared-file-list repair leaves a list it can't read alone
# (lib/pristine/optimize.sh, lib/pristine/paths.sh). See CHANGES-FORK.md,
# 2026-12-10.

load helpers/common

bats_require_minimum_version 1.5.0

setup_file() {
    mole_test_setup_home pristine-optimize-protect
}

teardown_file() {
    mole_test_teardown_home
}

setup() {
    if [[ "$HOME" != "${BATS_TEST_DIRNAME}/tmp-"* ]]; then
        printf 'FATAL: HOME is not a test temp dir: %s\n' "$HOME" >&2
        return 1
    fi
    rm -rf "${HOME:?}"/* "$HOME/Library"
    # Reads only; never the real preferences.
    mole_test_fake_command defaults 'exit 1'
    mole_test_fake_command qlmanage 'exit 0'
}

# Every task id but the ones given, one a line, for --skip-from.
skip_all_but() {
    (
        # shellcheck source=lib/optimize/catalog.sh
        source "$PROJECT_ROOT/lib/optimize/catalog.sh"
        local id keep
        for id in "${MOLE_OPTIMIZE_ACTIONS[@]}"; do
            for keep in "$@"; do
                [[ "$id" == "$keep" ]] && continue 2
            done
            printf '%s\n' "$id"
        done
    )
}

task_event() {
    grep "\"type\":\"task\",\"id\":\"$1\"" <<< "$output"
}

@test "tasks that change a Never touch file are skipped and say so" {
    local knowledge="$HOME/Library/Application Support/Knowledge"
    mkdir -p "$knowledge"
    printf 'db' > "$knowledge/knowledgeC.db"
    skip_all_but coreduet_cleanup prevent_network_dsstore cache_refresh > "$HOME/skip.txt"

    # Never touch holds the Knowledge folder, the Finder preferences file and
    # a folder inside the QuickLook cache.
    local protect="$knowledge:$HOME/Library/Preferences/com.apple.desktopservices.plist"
    protect+=":$HOME/Library/Caches/com.apple.QuickLook.thumbnailcache/keep"
    run --separate-stderr env HOME="$HOME" MOLE_TEST_NO_AUTH=1 PRISTINE_PROTECT_PATHS="$protect" \
        "$PROJECT_ROOT/pristine" optimize --json --dry-run --skip-from "$HOME/skip.txt"
    [ "$status" -eq 0 ] || return 1

    local id
    for id in coreduet_cleanup prevent_network_dsstore cache_refresh; do
        task_event "$id" | grep -q '"status":"skipped"' || return 1
        task_event "$id" | grep -q 'Skipped (on your whitelist)' || return 1
    done
}

@test "the same tasks run when Never touch doesn't cover them" {
    skip_all_but prevent_network_dsstore cache_refresh > "$HOME/skip.txt"
    run --separate-stderr env HOME="$HOME" MOLE_TEST_NO_AUTH=1 PRISTINE_PROTECT_PATHS="$HOME/Documents" \
        "$PROJECT_ROOT/pristine" optimize --json --dry-run --skip-from "$HOME/skip.txt"
    [ "$status" -eq 0 ] || return 1
    ! task_event prevent_network_dsstore | grep -q 'on your whitelist' || return 1
    ! task_event cache_refresh | grep -q 'on your whitelist' || return 1
}

@test "a saved app state that holds a Never touch path is kept" {
    local states="$HOME/Library/Saved Application State"
    local state="$states/com.example.Editor.savedState"
    mkdir -p "$state/keep"
    printf 'w' > "$state/keep/window.data"
    # Older than the task's 30-day cutoff.
    touch -t 202001010000 "$state" "$state/keep" "$state/keep/window.data"
    skip_all_but saved_state_cleanup > "$HOME/skip.txt"

    run --separate-stderr env HOME="$HOME" MOLE_TEST_NO_AUTH=1 PRISTINE_PROTECT_PATHS="$state/keep" \
        "$PROJECT_ROOT/pristine" optimize --json --skip-from "$HOME/skip.txt"
    [ "$status" -eq 0 ] || return 1
    [[ -f "$state/keep/window.data" ]] || return 1
}

@test "a shared file list that can't be read is left alone under --json" {
    run env HOME="$HOME" PROJECT_ROOT="$PROJECT_ROOT" /bin/bash --noprofile --norc << 'EOF'
set -euo pipefail
source "$PROJECT_ROOT/lib/core/common.sh"
source "$PROJECT_ROOT/lib/pristine/paths.sh"
source "$PROJECT_ROOT/lib/optimize/tasks.sh"
dir="$HOME/Library/Application Support/com.apple.sharedfilelist"
mkdir -p "$dir"
printf '<?xml version="1.0"?><plist><dict><key>' > "$dir/Favorites.sfl3"
chmod 000 "$dir/Favorites.sfl3"
printf '<?xml version="1.0"?><plist><dict><key>' > "$dir/Damaged.sfl3"
# Record what the repair would remove; the removal itself is upstream's.
# Its output goes to /dev/null, so the record is a file.
safe_remove() {
    printf 'REMOVE:%s\n' "${1##*/}" >> "$HOME/removed.log"
    return 0
}
rm -f "$HOME/removed.log"
PRISTINE_JSON=true
optimize_task_start
opt_shared_file_list_repair 2>&1 || true
optimize_task_finish shared_file_list_repair > /dev/null 2>&1 || true
chmod 600 "$dir/Favorites.sfl3"
cat "$HOME/removed.log" 2> /dev/null || true
EOF
    [ "$status" -eq 0 ] || {
        printf '%s\n' "$output"
        return 1
    }
    [[ "$output" != *"REMOVE:Favorites.sfl3"* ]] || return 1
    [[ "$output" == *"REMOVE:Damaged.sfl3"* ]] || return 1
}
