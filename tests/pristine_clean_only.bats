#!/usr/bin/env bats
# Pristine fork: `clean --only-from`, the allow-list for a real clean
# (lib/pristine/clean_only.sh). A real clean removes only rows the preview
# listed and the caller left ticked, whatever the rescan finds. See
# CHANGES-FORK.md.

load helpers/common

bats_require_minimum_version 1.5.0

setup_file() {
    mole_test_setup_home pristine-clean-only
}

teardown_file() {
    mole_test_teardown_home
}

setup() {
    if [[ "$HOME" != "${BATS_TEST_DIRNAME}/tmp-"* ]]; then
        printf 'FATAL: HOME is not a test temp dir: %s\n' "$HOME" >&2
        return 1
    fi
    rm -rf "${HOME:?}"/* "${HOME:?}"/.[!.]*
    ROOT="$(cd "$HOME" && pwd -P)"
    FAKE_HOME="$ROOT/home"
    mkdir -p "$FAKE_HOME" "$ROOT/cfg" "$ROOT/cache" "$ROOT/log" "$ROOT/tmp" "$ROOT/bin"
}

# Every tool a clean could hand work to fails, so nothing outside the fake
# home is asked to clean. lsof and ps answer "nothing open, nothing running".
make_stub_bin() {
    local tool
    for tool in brew docker xcrun tmutil osascript launchctl mdfind sudo nix-store conda \
        micromamba tart gh go npm pip3 uv mise bun pnpm corepack killall qlmanage; do
        printf '#!/bin/sh\nexit 1\n' > "$ROOT/bin/$tool"
    done
    cat > "$ROOT/bin/lsof" << 'MOCK'
#!/bin/bash
case " $* " in
    *" -p 1 "*) printf 'p1\nu0\n'; exit 0 ;;
    *) exit 1 ;;
esac
MOCK
    printf '#!/bin/bash\nprintf "  PID  PPID COMM ARGS\\n"\n' > "$ROOT/bin/ps"
    chmod +x "$ROOT/bin"/*
}

make_file() {
    mkdir -p "$(dirname "$1")"
    head -c "${2:-4096}" /dev/zero > "$1"
}

# Runs the pristine entrypoint against the fake home. Writes outside the test
# root are refused by the macOS sandbox, so even a broken guard could not
# touch the real Mac.
run_engine() {
    [[ "$FAKE_HOME" == "$ROOT"/home && "$ROOT" == "$(cd "$BATS_TEST_DIRNAME" && pwd -P)"/tmp-* ]] || {
        echo "FATAL: fake home is not under the test root" >&2
        return 1
    }
    cat > "$ROOT/sandbox.sb" << EOF
(version 1)
(allow default)
(deny file-write*)
(allow file-write* (subpath "$ROOT") (subpath "/dev") (subpath "/private/var/tmp"))
EOF
    env -i HOME="$FAKE_HOME" USER="$(id -un)" LOGNAME="$(id -un)" \
        PATH="$ROOT/bin:/usr/bin:/bin:/usr/sbin:/sbin" TMPDIR="$ROOT/tmp" NO_COLOR=1 \
        MOLE_TEST_NO_AUTH=1 PRISTINE_CONFIG_DIR="$ROOT/cfg" PRISTINE_CACHE_DIR="$ROOT/cache" \
        PRISTINE_LOG_DIR="$ROOT/log" \
        /usr/bin/sandbox-exec -f "$ROOT/sandbox.sb" "$PROJECT_ROOT/pristine" "$@"
}

# Removed = in before, not in after (relative paths under the fake home).
snapshot() {
    (cd "$FAKE_HOME" && find . -print | LC_ALL=C sort) > "$1"
}

@test "a real clean with --only-from removes only the ticked preview rows" {
    [[ -x /usr/bin/sandbox-exec ]] || skip "needs macOS sandbox-exec"
    make_stub_bin
    local caches="$FAKE_HOME/Library/Caches"
    make_file "$caches/com.example.ticked/blob.bin" 65536
    make_file "$caches/com.example.unticked/cache.db" 65536
    make_file "$caches/com.example.also/data" 65536
    make_file "$FAKE_HOME/Library/Logs/ExampleApp/old.log" 8192
    make_file "$FAKE_HOME/.Trash/old-file.txt" 2048
    make_file "$FAKE_HOME/Documents/report.txt" 100

    run_engine clean --dry-run --json > "$ROOT/scan.ndjson" 2> "$ROOT/scan.err" || true
    grep -q '"type":"summary","dry_run":true,"status":"complete"' "$ROOT/scan.ndjson" ||
        { cat "$ROOT/scan.err"; return 1; }
    sed -n 's/^{"type":"item","path":"\([^"]*\)".*/\1/p' "$ROOT/scan.ndjson" > "$ROOT/rows.txt"
    grep -qx "$caches/com.example.ticked" "$ROOT/rows.txt" || { cat "$ROOT/rows.txt"; return 1; }
    grep -qx "$caches/com.example.unticked" "$ROOT/rows.txt" || return 1
    grep -qx "$FAKE_HOME/.Trash/old-file.txt" "$ROOT/rows.txt" || return 1

    # Tick every row inside the fake home except one; never a row outside it
    # (the Mac's own clang cache, /nix/store, a Cellar key).
    : > "$ROOT/only.txt"
    : > "$ROOT/exclude.txt"
    local row
    while IFS= read -r row; do
        [[ "$row" == "$FAKE_HOME"/* ]] || continue
        if [[ "$row" == "$caches/com.example.unticked" ]]; then
            printf '%s\n' "$row" >> "$ROOT/exclude.txt"
        else
            printf '%s\n' "$row" >> "$ROOT/only.txt"
        fi
    done < "$ROOT/rows.txt"

    # Junk that appears after the scan: an app quit since (its cache was in
    # use), something moved to the Trash, a new log folder, a file inside a
    # ticked row (part of that row).
    make_file "$caches/com.example.appeared/Cache/data_1" 65536
    make_file "$FAKE_HOME/.Trash/trashed-after-scan.txt" 2048
    make_file "$FAKE_HOME/Library/Logs/NewApp/new.log" 4096
    make_file "$caches/com.example.ticked/later.bin" 4096

    snapshot "$ROOT/before.txt"
    run_engine clean --json --only-from "$ROOT/only.txt" --exclude-from "$ROOT/exclude.txt" \
        > "$ROOT/clean.ndjson" 2> "$ROOT/clean.err" || true
    snapshot "$ROOT/after.txt"

    grep -q '"type":"start".*"dry_run":false.*"only_paths":' "$ROOT/clean.ndjson" ||
        { cat "$ROOT/clean.err"; return 1; }
    LC_ALL=C comm -23 "$ROOT/before.txt" "$ROOT/after.txt" > "$ROOT/removed.txt"

    # Everything removed is a ticked row or inside one.
    local removed abs ok listed
    while IFS= read -r removed; do
        abs="$FAKE_HOME/${removed#./}"
        ok=false
        while IFS= read -r listed; do
            [[ "$abs" == "$listed" || "$abs" == "$listed"/* ]] && ok=true && break
        done < "$ROOT/only.txt"
        [[ "$ok" == "true" ]] || { echo "removed without being ticked: $abs"; return 1; }
    done < "$ROOT/removed.txt"

    # The ticked rows went; the unticked one, the new junk and the documents stayed.
    [[ ! -e "$caches/com.example.ticked" && ! -e "$caches/com.example.also" ]] || return 1
    [[ ! -e "$FAKE_HOME/.Trash/old-file.txt" ]] || return 1
    [[ -f "$caches/com.example.unticked/cache.db" ]] || return 1
    [[ -f "$caches/com.example.appeared/Cache/data_1" ]] || return 1
    [[ -f "$FAKE_HOME/.Trash/trashed-after-scan.txt" ]] || return 1
    [[ -f "$FAKE_HOME/Library/Logs/NewApp/new.log" ]] || return 1
    [[ -f "$FAKE_HOME/Documents/report.txt" ]] || return 1

    # What the rescan found and left is reported, not removed.
    grep -q "\"action\":\"SKIPPED\",\"path\":\"$FAKE_HOME/.Trash/trashed-after-scan.txt\",\"detail\":\"not in preview\"" \
        "$ROOT/clean.ndjson" || { grep operation "$ROOT/clean.ndjson"; return 1; }
    grep -q "\"action\":\"SKIPPED\",\"path\":\"$FAKE_HOME/Library/Logs/NewApp\",\"detail\":\"not in preview\"" \
        "$ROOT/clean.ndjson" || return 1
    ! grep -q '"action":"REMOVED","path":"'"$caches"'/com.example.appeared' "$ROOT/clean.ndjson" || return 1
    grep -q '"type":"summary","dry_run":false,"status":"complete".*"not_listed":[1-9]' "$ROOT/clean.ndjson" ||
        { grep summary "$ROOT/clean.ndjson"; return 1; }
    # Nothing outside the fake home was even tried.
    ! grep '"action":"FAILED"' "$ROOT/clean.ndjson" | grep -v "\"path\":\"$FAKE_HOME" || return 1
}

@test "--only-from refuses entries no preview row stands for" {
    local entry
    for entry in / /Users "$HOME" "$HOME/.Trash" "$(dirname "$HOME")"; do
        printf '%s\n' "$entry" > "$ROOT/only.txt"
        run env HOME="$HOME" MOLE_TEST_MODE=1 MOLE_TEST_NO_AUTH=1 \
            "$PROJECT_ROOT/mole" clean --json --only-from "$ROOT/only.txt"
        [ "$status" -eq 1 ] || { echo "accepted $entry: $output"; return 1; }
        [[ "$output" == *"Refusing --only-from entry"* ]] || return 1
    done
}

@test "clean takes --only-from with --exclude-from; purge still refuses the pair" {
    printf '%s\n' "$HOME/Library/Caches/x" > "$ROOT/only.txt"
    printf '%s\n' "$HOME/Library/Caches/y" > "$ROOT/exclude.txt"
    run --separate-stderr env HOME="$HOME" MOLE_TEST_MODE=1 MOLE_TEST_NO_AUTH=1 \
        "$PROJECT_ROOT/pristine" clean --json --dry-run --only-from "$ROOT/only.txt" --exclude-from "$ROOT/exclude.txt"
    [ "$status" -eq 0 ] || { echo "$output$stderr"; return 1; }
    [[ "${lines[0]}" == *'"excluded_paths":1,"only_paths":1}' ]] || { echo "${lines[0]}"; return 1; }

    run env HOME="$HOME" MOLE_TEST_MODE=1 MOLE_TEST_NO_AUTH=1 \
        "$PROJECT_ROOT/mole" purge --json --dry-run --only-from "$ROOT/only.txt" --exclude-from "$ROOT/exclude.txt"
    [ "$status" -eq 1 ] || return 1
    [[ "$output" == *"not both"* ]] || return 1
}

# Sources clean.sh with the hook, as a real run would, then runs $1. In JSON
# mode stdout carries the events; plain output goes to stderr.
run_hooked() {
    local only="$ROOT/only.txt" body="$1"
    # shellcheck disable=SC2016  # Expanded by the child bash.
    local script='
set -euo pipefail
source "$PROJECT_ROOT/bin/clean.sh"
pristine_clean_main_hook --json --only-from "$ONLY"
DRY_RUN=false
files_cleaned=0
total_size_cleaned=0
total_items=0
CURRENT_SECTION="Test"
start_section_spinner() { :; }
stop_section_spinner() { :; }
start_inline_spinner() { :; }
stop_inline_spinner() { :; }
note_activity() { :; }
'"$body"
    run --separate-stderr env HOME="$HOME" PROJECT_ROOT="$PROJECT_ROOT" ONLY="$only" PATH="$ROOT/bin:$PATH" \
        MOLE_TEST_MODE=1 MOLE_TEST_NO_AUTH=1 /bin/bash --noprofile --norc -c "$script"
}

@test "sinks refuse a path that isn't a ticked row or inside one" {
    local base="$HOME/Library/Caches/pristine-only"
    mkdir -p "$base/listed/sub" "$base/other"
    printf 'x' > "$base/listed/sub/f"
    printf 'x' > "$base/other/f"
    printf '%s\n' "$base/listed" > "$ROOT/only.txt"

    run_hooked "
safe_remove '$base/other' true || true
safe_remove '$base/listed/sub' true
safe_clean '$base/other' 'Test cache'
"
    [ "$status" -eq 0 ] || { echo "$output$stderr"; return 1; }
    [[ -f "$base/other/f" ]] || return 1
    [[ ! -e "$base/listed/sub" ]] || return 1
    [[ "$output" == *"\"action\":\"SKIPPED\",\"path\":\"$base/other\",\"detail\":\"not in preview\""* ]] ||
        { echo "$output"; return 1; }
    [[ "$output" == *"\"action\":\"REMOVED\",\"path\":\"$base/listed/sub\""* ]] || return 1
}

@test "is_path_whitelisted: a folder holding a ticked row isn't kept, a tool step's key must be ticked itself" {
    local base="$HOME/Library/Caches/pristine-only"
    printf '%s\n' "$base/a/row" > "$ROOT/only.txt"
    run_hooked "
is_path_whitelisted '$base/a/row' && echo row-kept || echo row-free
is_path_whitelisted '$base/a/row/inside' && echo inside-kept || echo inside-free
is_path_whitelisted '$base/a' && echo holder-kept || echo holder-free
is_path_whitelisted '$base/b' && echo other-kept || echo other-free
_PRISTINE_ONLY_STRICT=true
is_path_whitelisted '$base/a' && echo strict-holder-kept || echo strict-holder-free
is_path_whitelisted '$base/a/row' && echo strict-row-kept || echo strict-row-free
"
    [ "$status" -eq 0 ] || { echo "$output$stderr"; return 1; }
    [[ "$stderr" == *row-free*inside-free*holder-free*other-kept*strict-holder-kept*strict-row-free* ]] ||
        { echo "$stderr"; return 1; }
}

@test "a tool's own cleanup runs only when its row was ticked" {
    mkdir -p "$HOME/.npm" "$HOME/.npm/_logs"
    cat > "$ROOT/bin/npm" << 'MOCK'
#!/bin/bash
printf '%s\n' "$*" >> "$HOME/npm-calls"
exit 0
MOCK
    chmod +x "$ROOT/bin/npm"

    # A row inside ~/.npm is ticked, the npm cleanup row (~/.npm) is not.
    printf '%s\n' "$HOME/.npm/_logs" > "$ROOT/only.txt"
    run_hooked "clean_tool_cache 'npm cache' '$HOME/.npm' npm cache clean --force"
    [ "$status" -eq 0 ] || { echo "$output$stderr"; return 1; }
    [[ ! -f "$HOME/npm-calls" ]] || { cat "$HOME/npm-calls"; return 1; }
    [[ "$output" == *"\"action\":\"SKIPPED\",\"path\":\"$HOME/.npm\",\"detail\":\"not in preview\""* ]] ||
        { echo "$output"; return 1; }

    # No key folder at all: never runs under an allow-list.
    run_hooked "clean_tool_cache 'mystery cache' '' npm cache clean --force"
    [ "$status" -eq 0 ] || return 1
    [[ ! -f "$HOME/npm-calls" ]] || return 1

    printf '%s\n' "$HOME/.npm" > "$ROOT/only.txt"
    run_hooked "clean_tool_cache 'npm cache' '$HOME/.npm' npm cache clean --force"
    [ "$status" -eq 0 ] || { echo "$output$stderr"; return 1; }
    grep -qx "cache clean --force" "$HOME/npm-calls" || return 1
}

@test "simctl delete unavailable runs only when every unavailable simulator was ticked" {
    local devices="$HOME/Library/Developer/CoreSimulator/Devices"
    mkdir -p "$devices/AAAA" "$devices/BBBB"
    printf '%s\n' "$devices/AAAA" > "$ROOT/only.txt"
    # shellcheck disable=SC2016  # Expanded by the child bash.
    local body='
_MOLE_SIMCTL_RESOLUTION_STATUS=ready
_MOLE_SIMCTL_DEVELOPER_DIR=/nowhere
run_with_timeout() { shift; printf "%s\n" "$*" >> "$HOME/simctl-calls"; }
unavailable_udids=(AAAA BBBB)
_run_simctl 10 delete unavailable && echo ran || echo kept
unavailable_udids=(AAAA)
_run_simctl 10 delete unavailable && echo ran || echo kept
unavailable_udids=()
_run_simctl 10 delete unavailable && echo ran || echo kept
_run_simctl 10 list devices unavailable && echo listed
'
    run_hooked "$body"
    [ "$status" -eq 0 ] || { echo "$output$stderr"; return 1; }
    [[ "$stderr" == *kept*ran*kept*listed* ]] || { echo "$stderr"; return 1; }
    [[ "$(grep -c 'delete unavailable' "$HOME/simctl-calls")" == 1 ]] || { cat "$HOME/simctl-calls"; return 1; }
}

@test "every removal outside the shared sinks is one the allow-list covers" {
    # Functions in lib/clean that log REMOVED themselves (a tool's own cleanup
    # or a carve-out from the sinks) or run tmutil delete. A merge that adds
    # one must cover it in lib/pristine/clean_only.sh, then update this list.
    run awk '
        /^[A-Za-z_][A-Za-z0-9_]*\(\) \{/ { fn = $1; sub(/\(\)/, "", fn) }
        /log_operation .*"REMOVED"/ { print fn }
        /tmutil delete/ && !/printf|echo|#/ { print fn }
    ' "$PROJECT_ROOT"/lib/clean/*.sh
    [ "$status" -eq 0 ] || return 1
    local found
    found=$(printf '%s\n' "$output" | LC_ALL=C sort -u | tr '\n' ' ')
    [[ "$found" == "clean_deep_system clean_dev_mobile clean_docker_unused_data clean_github_cli_cache clean_go_cache_root clean_homebrew clean_orphaned_container_stubs clean_tart_caches clean_time_machine_failed_backups clean_tool_cache " ]] ||
        { echo "$found"; return 1; }

    # Each tmutil delete has the pristine_clean_keeps hook a few lines before it.
    run awk '
        /pristine_clean_keeps "\$inprogress_file" && continue # pristine-fork/ { hook = NR }
        /tmutil delete "\$inprogress_file"/ { deletes++; if (hook && NR - hook <= 8) guarded++ }
        END { print deletes "/" guarded }
    ' "$PROJECT_ROOT/lib/clean/system.sh"
    [[ "$output" == "2/2" ]] || { echo "tmutil deletes/guarded: $output"; return 1; }

    # The names clean_only.sh wraps still exist, and the simctl call it guards
    # still reads unavailable_udids.
    local fn
    for fn in is_path_whitelisted safe_remove safe_sudo_remove safe_remove_symlink \
        _remove_verified_container_stub clean_tool_cache clean_github_cli_cache clean_go_cache_root \
        clean_docker_unused_data clean_tart_caches clean_homebrew _run_simctl _mole_clean_section_budget_spent; do
        grep -q "^$fn() {" "$PROJECT_ROOT"/lib/*/*.sh "$PROJECT_ROOT"/bin/clean.sh || { echo "missing $fn"; return 1; }
    done
    # shellcheck disable=SC2016  # A literal pattern.
    grep -q '_run_simctl "\$MOLE_TIMEOUT_PKG_CLEANUP_SEC" delete unavailable' "$PROJECT_ROOT/lib/clean/dev.sh" || return 1
    grep -q 'local -a unavailable_udids=()' "$PROJECT_ROOT/lib/clean/dev.sh" || return 1
}

@test "an excluded Time Machine backup is kept, and one not ticked under --only-from" {
    local backup="/Volumes/TM/Backups.backupdb/Mac/2026-01-01-000000.inProgress"
    printf '%s\n' "$HOME/Library/Caches/other" > "$ROOT/only.txt"
    run_hooked "pristine_clean_keeps '$backup' && echo kept >&2 || echo deleted >&2"
    [ "$status" -eq 0 ] || { echo "$output$stderr"; return 1; }
    [[ "$stderr" == *kept* && "$stderr" != *deleted* ]] || { echo "$stderr"; return 1; }

    printf '%s\n' "$backup" > "$ROOT/only.txt"
    run_hooked "pristine_clean_keeps '$backup' && echo kept >&2 || echo deleted >&2"
    [[ "$stderr" == *deleted* ]] || { echo "$output$stderr"; return 1; }

    # Without an allow-list, an exclusion keeps it too (upstream checks none).
    # shellcheck disable=SC2016  # Expanded by the child bash.
    run env HOME="$HOME" PROJECT_ROOT="$PROJECT_ROOT" MOLE_TEST_MODE=1 MOLE_TEST_NO_AUTH=1 BACKUP="$backup" \
        /bin/bash --noprofile --norc -c 'set -euo pipefail
source "$PROJECT_ROOT/bin/clean.sh"
printf "%s\n" "$BACKUP" > "$HOME/exclude.txt"
pristine_clean_main_hook --json --exclude-from "$HOME/exclude.txt"
pristine_clean_keeps "$BACKUP" && echo kept >&2 || echo deleted >&2'
    [[ "$output" == *kept* && "$output" != *deleted* ]] || { echo "$output"; return 1; }
}
