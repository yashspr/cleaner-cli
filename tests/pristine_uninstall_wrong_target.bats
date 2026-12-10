#!/usr/bin/env bats
# Pristine fork: under --json, uninstall never takes another app's files and
# never touches what its review can't show (lib/pristine/uninstall.sh,
# lib/pristine/paths.sh). Every fixture lives in the test HOME; apps are
# selected by exact path, as the GUI does. See CHANGES-FORK.md, 2026-12-10.

load helpers/common

bats_require_minimum_version 1.5.0

readonly FIXTURE_BUNDLE_ID="io.pristine.fixture.TestApp"

setup_file() {
    mole_test_setup_home pristine-uninstall-wrong-target
}

teardown_file() {
    mole_test_teardown_home
}

# make_app PATH BUNDLE_ID EXECUTABLE [BINARY]: a minimal app bundle. BINARY,
# when given, is copied in as the executable; otherwise a shell stub.
make_app() {
    local app="$1" id="$2" exe="$3" binary="${4:-}"
    mkdir -p "$app/Contents/MacOS"
    cat > "$app/Contents/Info.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$id</string>
  <key>CFBundleName</key><string>${app##*/}</string>
  <key>CFBundleExecutable</key><string>$exe</string>
</dict>
</plist>
PLIST
    if [[ -n "$binary" ]]; then
        cp "$binary" "$app/Contents/MacOS/$exe"
    else
        printf '#!/bin/sh\n' > "$app/Contents/MacOS/$exe"
    fi
    chmod +x "$app/Contents/MacOS/$exe"
}

setup() {
    if [[ "$HOME" != "${BATS_TEST_DIRNAME}/tmp-"* ]]; then
        printf 'FATAL: HOME is not a test temp dir: %s\n' "$HOME" >&2
        return 1
    fi
    rm -rf "${HOME:?}"/* "$HOME/Library" "$HOME/.config" "$HOME/.cache"
    APP="$HOME/Applications/PristineFixture.app"
    make_app "$APP" "$FIXTURE_BUNDLE_ID" PristineFixture
    mkdir -p "$HOME/Library/Caches/$FIXTURE_BUNDLE_ID"
    printf 'cache' > "$HOME/Library/Caches/$FIXTURE_BUNDLE_ID/data"

    mole_test_fake_command mdfind 'exit 0'
    mole_test_fake_command osascript 'exit 0'
    mole_test_fake_command launchctl 'exit 0'
    mole_test_fake_command brew 'exit 0'
    mole_test_fake_command sudo 'exit 1'
}

run_uninstall() {
    run --separate-stderr env HOME="$HOME" MOLE_TEST_NO_AUTH=1 "$PROJECT_ROOT/pristine" uninstall "$@"
    printf '%s\n' "$stderr" | tail -15 >&2
}

# The plan event's "files" list holds PATH.
plan_lists() {
    local plan
    plan=$(grep '"type":"plan"' <<< "$output") || return 1
    [[ "$plan" == *"\"$1\""* ]]
}

# The dry run would remove PATH.
dry_run_removes() {
    grep '"type":"delete"' <<< "$output" | grep -F "\"status\":\"dry-run\"" | grep -Fq "\"path\":\"$1\""
}

@test "with a channel build installed, its bundle-id files stay (upstream's sibling guard, locked)" {
    make_app "$HOME/Applications/PristineFixture Canary.app" "$FIXTURE_BUNDLE_ID.canary" PristineFixtureCanary
    local library="$HOME/Library"
    local canary_container="$library/Containers/$FIXTURE_BUNDLE_ID.canary"
    local canary_byhost="$library/Preferences/ByHost/$FIXTURE_BUNDLE_ID.canary.0F0F0F0F.plist"
    mkdir -p "$canary_container/Data" "$library/Preferences/ByHost"
    printf 'x' > "$canary_byhost"

    run_uninstall --json --dry-run --with-data "$APP"
    [ "$status" -eq 0 ] || return 1
    ! plan_lists "$canary_container" || return 1
    ! plan_lists "$canary_byhost" || return 1

    run_uninstall --json --yes --permanent --with-data "$APP"
    [ "$status" -eq 0 ] || return 1
    [[ ! -e "$APP" ]] || return 1
    [[ -d "$canary_container" && -f "$canary_byhost" ]] || return 1
    [[ -d "$HOME/Applications/PristineFixture Canary.app" ]] || return 1
}

@test "a vendor folder's child goes only when it carries the app's whole name" {
    # io.pristine.fixture.TestApp: vendor "fixture", product "TestApp".
    local own="$HOME/Library/Caches/fixture/PristineFixture"
    local channel="$HOME/Library/Caches/fixture/PristineFixture Canary"
    local product="$HOME/Library/Caches/fixture/TestApp"
    mkdir -p "$own" "$channel" "$product"
    printf 'x' > "$channel/data"

    run_uninstall --json --dry-run "$APP"
    [ "$status" -eq 0 ] || return 1
    dry_run_removes "$own" || return 1
    dry_run_removes "$product" || return 1
    ! plan_lists "$channel" || return 1

    run_uninstall --json --yes --permanent "$APP"
    [ "$status" -eq 0 ] || return 1
    [[ ! -e "$own" && -f "$channel/data" ]] || return 1
}

@test "a folder in ~/.config named like the app is listed but kept, even with --with-data" {
    local xdg="$HOME/.config/PristineFixture"
    local support="$HOME/Library/Application Support/$FIXTURE_BUNDLE_ID"
    mkdir -p "$xdg" "$support"
    printf 'settings' > "$xdg/config.toml"
    printf 'state' > "$support/state"

    run_uninstall --json --dry-run --with-data "$APP"
    [ "$status" -eq 0 ] || return 1
    plan_lists "$xdg" || return 1
    ! dry_run_removes "$xdg" || return 1
    dry_run_removes "$support" || return 1

    run_uninstall --json --yes --permanent --with-data "$APP"
    [ "$status" -eq 0 ] || return 1
    [[ -f "$xdg/config.toml" && ! -e "$support" ]] || return 1
}

@test "an app whose name merely contains Xcode doesn't take Xcode's caches" {
    local xcodes="$HOME/Applications/Xcodes.app"
    make_app "$xcodes" "io.pristine.fixture.XcodesApp" Xcodes
    local derived="$HOME/Library/Developer/Xcode/DerivedData"
    mkdir -p "$derived/Project-abc"
    printf 'x' > "$derived/Project-abc/info.plist"

    run_uninstall --json --dry-run --with-data "$xcodes"
    [ "$status" -eq 0 ] || return 1
    [[ "$output" == *'"type":"plan"'* ]] || return 1
    ! plan_lists "$derived" || return 1

    run_uninstall --json --yes --permanent --with-data "$xcodes"
    [ "$status" -eq 0 ] || return 1
    [[ ! -e "$xcodes" && -f "$derived/Project-abc/info.plist" ]] || return 1
}

@test "a leftover folder that holds a Never touch path stays whole" {
    local support="$HOME/Library/Application Support/$FIXTURE_BUNDLE_ID"
    mkdir -p "$support/keep"
    printf 'mine' > "$support/keep/notes.txt"
    printf 'state' > "$support/state"

    run --separate-stderr env HOME="$HOME" MOLE_TEST_NO_AUTH=1 PRISTINE_PROTECT_PATHS="$support/keep" \
        "$PROJECT_ROOT/pristine" uninstall --json --yes --permanent --with-data "$APP"
    [ "$status" -eq 0 ] || return 1
    [[ ! -e "$APP" ]] || return 1
    [[ -f "$support/keep/notes.txt" && -f "$support/state" ]] || return 1
}

@test "quitting the app signals only processes running from its bundle" {
    command -v cc > /dev/null 2>&1 || skip "needs a C compiler for a stand-in executable"
    # A name no real process has: without the fix, upstream's pkill -x would
    # signal every process of that name on the Mac.
    local exe="pristine-test-applet-$$-$RANDOM"
    local src="$BATS_TEST_TMPDIR/sleeper.c" bin="$BATS_TEST_TMPDIR/sleeper"
    printf '#include <unistd.h>\nint main(void){sleep(60);return 0;}\n' > "$src"
    cc -o "$bin" "$src" || skip "C compiler failed"
    local applet="$HOME/Applications/My Applet.app"
    make_app "$applet" "io.pristine.fixture.applet" "$exe" "$bin"
    mkdir -p "$BATS_TEST_TMPDIR/elsewhere"
    cp "$bin" "$BATS_TEST_TMPDIR/elsewhere/$exe"

    "$BATS_TEST_TMPDIR/elsewhere/$exe" &
    local other=$!
    "$applet/Contents/MacOS/$exe" &
    local inside=$!
    sleep 0.3

    run_uninstall --json --yes --permanent "$applet"
    local outcome="$status"
    local other_alive=0 inside_alive=0
    kill -0 "$other" 2> /dev/null && other_alive=1
    kill -0 "$inside" 2> /dev/null && inside_alive=1
    kill "$other" "$inside" 2> /dev/null || true
    wait "$other" "$inside" 2> /dev/null || true

    [ "$outcome" -eq 0 ] || return 1
    [ "$other_alive" -eq 1 ] || return 1
    [ "$inside_alive" -eq 0 ] || return 1
    [[ ! -e "$applet" ]] || return 1
}

@test "a Homebrew cask uninstall under --json doesn't run brew autoremove" {
    local fixture_home
    fixture_home=$(mktemp -d "$HOME/inventory-fixture.XXXXXX")
    mkdir -p "$fixture_home/Applications/BrewApp.app"

    run env HOME="$fixture_home" PROJECT_ROOT="$PROJECT_ROOT" /bin/bash --noprofile --norc << 'EOF'
set -euo pipefail
source "$PROJECT_ROOT/lib/core/common.sh"
source "$PROJECT_ROOT/lib/uninstall/batch.sh"
source "$PROJECT_ROOT/tests/helpers/uninstall.bash"
mole_test_isolate_uninstall_inventory

request_sudo_access() { return 0; }
start_inline_spinner() { :; }
stop_inline_spinner() { :; }
get_file_owner() { whoami; }
get_path_size_kb() { echo "100"; }
bytes_to_human() { echo "$1"; }
drain_pending_input() { :; }
print_summary_block() { :; }
force_kill_app() { return 0; }
remove_apps_from_dock() { :; }
refresh_launch_services_after_uninstall() { :; }
ensure_sudo_session() { return 0; }
get_brew_cask_name() { echo "brew-app-cask"; return 0; }
brew_uninstall_cask() { return 0; }
brew() { echo "BREW_CALL:$*" >> "$HOME/calls.log"; return 0; }
run_with_timeout() { shift; echo "CALL:$*" >> "$HOME/calls.log"; "$@"; }

selected_apps=("0|$HOME/Applications/BrewApp.app|BrewApp|com.example.brewapp|0|Never")
files_cleaned=0
total_items=0
total_size_cleaned=0

PRISTINE_JSON=true PRISTINE_UNINSTALL_CONFIRMED=true MOLE_TEST_MODE=1 batch_uninstall_applications < /dev/null
sleep 0.3
cat "$HOME/calls.log" 2> /dev/null || echo "NO_CALLS"
EOF

    [ "$status" -eq 0 ] || {
        printf '%s\n' "$output"
        return 1
    }
    [[ "$output" != *"autoremove"* ]] || return 1
}
