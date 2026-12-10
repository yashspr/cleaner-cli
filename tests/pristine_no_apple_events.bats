#!/usr/bin/env bats
# Pristine fork: runs the app starts send no Apple Event to Finder or System
# Events where another way exists, so macOS shows no "… wants access to
# control Finder" prompt for them. See CHANGES-FORK.md.

load helpers/common

setup_file() {
    mole_test_setup_home pristine-no-apple-events
}

teardown_file() {
    mole_test_teardown_home
}

setup() {
    STUB_DIR="$BATS_TEST_TMPDIR/stub-bin"
    TRACE="$BATS_TEST_TMPDIR/osascript.trace"
    mkdir -p "$STUB_DIR"
    # osascript records each call (arguments, then the script it reads on
    # stdin) and answers like a Finder that did what it was told.
    cat > "$STUB_DIR/osascript" << STUB
#!/bin/bash
printf 'ARGS %s\n' "\$*" >> "$TRACE"
[[ -t 0 ]] || cat >> "$TRACE"
exit 0
STUB
    chmod +x "$STUB_DIR/osascript"
}

# A fixture HOME with the data dirs inside it and one app bundle to scan.
make_scan_home() {
    SCAN_HOME="$HOME/scan-$BATS_TEST_NUMBER"
    rm -rf "$SCAN_HOME"
    mkdir -p "$SCAN_HOME/Applications/ProbeApp.app/Contents" "$SCAN_HOME/config" "$SCAN_HOME/cache" "$SCAN_HOME/logs"
    cat > "$SCAN_HOME/Applications/ProbeApp.app/Contents/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.example.ProbeApp</string>
</dict></plist>
PLIST
    # find lists only the fixture app; lsappinfo reports one running app.
    # shellcheck disable=SC2016  # $HOME belongs to the stub script.
    printf '#!/bin/sh\n[ "${1:-}" = "$HOME/Applications" ] && printf "%%s\\n" "$HOME/Applications/ProbeApp.app"\nexit 0\n' > "$STUB_DIR/find"
    printf '#!/bin/sh\nprintf %s\\n %s\n' "'%s'" "'\"CFBundleIdentifier\"=\"com.example.RunningOnly\"'" > "$STUB_DIR/lsappinfo"
    chmod +x "$STUB_DIR/find" "$STUB_DIR/lsappinfo"
}

# scan_installed_apps outside test mode (test mode skips osascript anyway, so
# a run there would prove nothing). $@: extra env assignments.
run_scan() {
    make_scan_home
    rm -f "$TRACE"
    run env -u MOLE_TEST_MODE -u MOLE_TEST_NO_AUTH HOME="$SCAN_HOME" \
        PRISTINE_CONFIG_DIR="$SCAN_HOME/config" PRISTINE_CACHE_DIR="$SCAN_HOME/cache" \
        PRISTINE_LOG_DIR="$SCAN_HOME/logs" PATH="$STUB_DIR:/usr/bin:/bin" \
        PROJECT_ROOT="$PROJECT_ROOT" "$@" /bin/bash --noprofile --norc << 'EOF'
set -euo pipefail
source "$PROJECT_ROOT/lib/core/common.sh"
source "$PROJECT_ROOT/lib/clean/apps.sh"
debug_log() { :; }
PRISTINE_JSON="${SCAN_JSON:-false}"
scan_installed_apps "$HOME/installed.txt" || exit 1
cat "$HOME/installed.txt"
EOF
}

@test "the pristine entrypoint turns app mode on for every command, unless set" {
    local bundle="$BATS_TEST_TMPDIR/bundle"
    mkdir -p "$bundle"
    cp "$PROJECT_ROOT/pristine" "$bundle/pristine"
    # shellcheck disable=SC2016  # The stub prints its own environment.
    printf '#!/bin/bash\nprintf "APP_MODE=%%s\\n" "${PRISTINE_APP_MODE:-unset}"\n' > "$bundle/mole"
    chmod +x "$bundle/pristine" "$bundle/mole"

    run env -u PRISTINE_APP_MODE "$bundle/pristine" status --watch
    [ "$status" -eq 0 ] || return 1
    [[ "$output" == *"APP_MODE=1"* ]] || return 1

    run env -u PRISTINE_APP_MODE "$bundle/pristine" clean --dry-run --json
    [[ "$output" == *"APP_MODE=1"* ]] || return 1

    run env PRISTINE_APP_MODE=0 "$bundle/pristine" status --watch
    [[ "$output" == *"APP_MODE=0"* ]] || return 1
}

@test "clean's running-apps check scripts System Events outside app mode (upstream)" {
    run_scan env -u PRISTINE_APP_MODE
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    grep -qF 'System Events' "$TRACE" || return 1
}

@test "clean --json checks running apps with lsappinfo only, never System Events" {
    run_scan env -u PRISTINE_APP_MODE SCAN_JSON=true
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [[ ! -e "$TRACE" ]] || { cat "$TRACE"; return 1; }
    [[ "$output" == *"com.example.RunningOnly"* ]] || return 1
    [[ "$output" == *"com.example.ProbeApp"* ]] || return 1
}

@test "app mode checks running apps with lsappinfo only, without --json" {
    run_scan env PRISTINE_APP_MODE=1
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [[ ! -e "$TRACE" ]] || { cat "$TRACE"; return 1; }
    [[ "$output" == *"com.example.RunningOnly"* ]] || return 1
}

@test "app mode still fails closed when lsappinfo fails too" {
    make_scan_home
    printf '#!/bin/sh\nexit 64\n' > "$STUB_DIR/lsappinfo"
    rm -f "$TRACE"
    run env -u MOLE_TEST_MODE -u MOLE_TEST_NO_AUTH HOME="$SCAN_HOME" \
        PRISTINE_CONFIG_DIR="$SCAN_HOME/config" PRISTINE_CACHE_DIR="$SCAN_HOME/cache" \
        PRISTINE_LOG_DIR="$SCAN_HOME/logs" PATH="$STUB_DIR:/usr/bin:/bin" \
        PROJECT_ROOT="$PROJECT_ROOT" PRISTINE_APP_MODE=1 /bin/bash --noprofile --norc << 'EOF'
set -euo pipefail
source "$PROJECT_ROOT/lib/core/common.sh"
source "$PROJECT_ROOT/lib/clean/apps.sh"
debug_log() { :; }
scan_status=0
scan_installed_apps "$HOME/installed.txt" || scan_status=$?
[[ $scan_status -ne 0 ]] || exit 1
printf 'FAILED_CLOSED\n'
EOF
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [[ "$output" == *"FAILED_CLOSED"* ]] || return 1
    [[ ! -e "$TRACE" ]] || return 1
}

# _mole_move_to_trash with no `trash` command on PATH (macOS 12–14 without
# Homebrew's), where upstream asks Finder to delete the file. The PATH holds
# every /usr/bin and /bin tool except trash (macOS 15 ships /usr/bin/trash).
# The Foundation move is replaced by a recorder, so nothing reaches the real
# Trash. $@: extra env assignments.
run_trash_move() {
    local tools="$BATS_TEST_TMPDIR/tools" tool
    mkdir -p "$tools"
    for tool in /usr/bin/* /bin/*; do
        [[ "${tool##*/}" == "trash" || -e "$tools/${tool##*/}" ]] && continue
        ln -s "$tool" "$tools/${tool##*/}"
    done
    local trash_home="$HOME/trash-$BATS_TEST_NUMBER"
    rm -rf "$trash_home"
    mkdir -p "$trash_home/Downloads" "$trash_home/config" "$trash_home/cache" "$trash_home/logs"
    printf 'dmg' > "$trash_home/Downloads/Setup.dmg"
    rm -f "$TRACE"
    run env -u MOLE_TEST_MODE -u MOLE_TEST_NO_AUTH -u MOLE_TEST_TRASH_DIR HOME="$trash_home" \
        PRISTINE_CONFIG_DIR="$trash_home/config" PRISTINE_CACHE_DIR="$trash_home/cache" \
        PRISTINE_LOG_DIR="$trash_home/logs" PATH="$STUB_DIR:$tools" \
        PROJECT_ROOT="$PROJECT_ROOT" "$@" /bin/bash --noprofile --norc << 'EOF'
set -euo pipefail
source "$PROJECT_ROOT/lib/core/common.sh"
command -v trash > /dev/null 2>&1 && { echo "trash still on PATH"; exit 1; }
pristine_trash_with_foundation() { printf 'FOUNDATION %s\n' "$1"; }
PRISTINE_JSON="${TRASH_JSON:-false}"
move_rc=0
_mole_move_to_trash "$HOME/Downloads/Setup.dmg" false || move_rc=$?
printf 'MOVE_RC=%s\n' "$move_rc"
EOF
}

@test "a Trash move without a trash command asks Finder outside app mode (upstream)" {
    run_trash_move env -u PRISTINE_APP_MODE
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [[ "$output" == *"MOVE_RC=0"* ]] || return 1
    [[ "$output" != *"FOUNDATION"* ]] || return 1
    grep -qF 'tell application "Finder"' "$TRACE" || return 1
}

@test "installer and uninstall Trash moves under --json use Foundation, never Finder" {
    run_trash_move env -u PRISTINE_APP_MODE TRASH_JSON=true
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [[ "$output" == *"FOUNDATION $HOME/trash-$BATS_TEST_NUMBER/Downloads/Setup.dmg"* ]] || return 1
    [[ "$output" == *"MOVE_RC=0"* ]] || return 1
    [[ ! -e "$TRACE" ]] || { cat "$TRACE"; return 1; }
}

@test "app mode Trash moves use Foundation, never Finder" {
    run_trash_move env PRISTINE_APP_MODE=1
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [[ "$output" == *"FOUNDATION "*"/Downloads/Setup.dmg"* ]] || return 1
    [[ ! -e "$TRACE" ]] || { cat "$TRACE"; return 1; }
}

@test "pristine_trash_with_foundation passes the path as argv to JXA, with no Apple Event" {
    run env -u MOLE_TEST_MODE -u MOLE_TEST_NO_AUTH PROJECT_ROOT="$PROJECT_ROOT" CALLS="$BATS_TEST_TMPDIR/calls" /bin/bash --noprofile --norc << 'EOF'
set -euo pipefail
source "$PROJECT_ROOT/lib/core/common.sh"
# The helper discards the command's output, so the recorder writes to a file.
run_with_timeout() { shift; printf '<%s>\n' "$@" >> "$CALLS"; }
pristine_trash_with_foundation '/Users/x/Downloads/a "b".dmg'
pristine_trash_with_foundation 'relative/path' && exit 1
# Test runs never move anything to the real Trash.
MOLE_TEST_MODE=1 pristine_trash_with_foundation '/Users/x/Downloads/c.dmg' && exit 1
MOLE_TEST_NO_AUTH=1 pristine_trash_with_foundation '/Users/x/Downloads/c.dmg' && exit 1
grep -qF 'c.dmg' "$CALLS" && exit 1
cat "$CALLS"
printf 'DONE\n'
EOF
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [[ "$output" == *"</usr/bin/osascript>"*"<-l>"*"<JavaScript>"*"<-e>"* ]] || return 1
    [[ "$output" == *"trashItemAtURLResultingItemURLError"* ]] || return 1
    [[ "$output" == *'</Users/x/Downloads/a "b".dmg>'* ]] || return 1
    [[ "$output" != *"tell application"* ]] || return 1
    [[ "$output" == *"DONE"* ]] || return 1
}
