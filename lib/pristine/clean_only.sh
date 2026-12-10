#!/bin/bash
# Pristine fork: `clean --only-from FILE`, an allow-list for a real clean.
# Fork-only file (not in upstream Mole); lib/pristine/clean.sh sources it. See
# CHANGES-FORK.md.
#
# The caller previews with `clean --dry-run --json`, a person unticks rows, and
# the real run gets the rows left ticked in --only-from (the unticked ones may
# also go in --exclude-from). Mole has no way to remove a list it was given, so
# the real run still scans again; under --only-from it removes nothing that
# isn't a listed row or inside one, whatever the rescan finds:
#
#  1. Sinks. safe_remove, safe_sudo_remove, safe_remove_symlink and the stub
#     container carve-out (_remove_verified_container_stub) refuse a path that
#     isn't listed or inside a listed row. Every file removal in clean goes
#     through one of them, except safe_sudo_find_delete's batch, which asks
#     is_path_whitelisted for each match (rule 2) before it batches.
#  2. is_path_whitelisted reports an unlisted path as kept, so the per-item
#     checks skip it before it reaches a sink, as they skip a whitelisted one.
#     A folder that holds a listed row is not kept by this rule: a step that
#     walks that folder reaches the row through the per-item checks and sinks.
#  3. Steps that run a tool's own cleanup can't be limited to paths: brew
#     cleanup, npm/pip/uv/pnpm/bun/mise/conda/micromamba/corepack/Nix cache
#     commands (clean_tool_cache), gh, go clean, docker prune, tart prune,
#     simctl delete unavailable and tmutil delete. Each runs only when its own
#     preview row (the folder or path it is keyed by) is listed exactly; inside
#     their functions is_path_whitelisted is strict (exact rows only).
#
# A path the rescan finds and skips for not being listed is reported once, as
# an operation event SKIPPED with detail "not in preview" (Mole's own
# whitelist skip line, relabelled), and counted in the summary's not_listed.

# Path sets without associative arrays (bash 3.2): one string per path
# length, holding that length's paths between separators, so a lookup is one
# pattern match over a few dozen paths. A real preview lists ~2,500 rows; one
# string for all of them made each lookup take 25 ms. Paths can't hold the
# separator: the list reader refuses control bytes, and a candidate that
# holds one is never matched.
_PRISTINE_ONLY_SEP=$'\x1f'
PRISTINE_ONLY_ACTIVE=false
PRISTINE_ONLY_COUNT=0
# Listed rows, and every folder above one ("holders").
declare -a _PRISTINE_ONLY_ROWS=()
declare -a _PRISTINE_ONLY_HOLDERS=()
# Paths already reported as not in the preview.
declare -a _PRISTINE_ONLY_REPORTED=()
PRISTINE_CLEAN_NOT_LISTED=0
# The last path is_path_whitelisted kept only because it wasn't listed, so the
# SKIPPED line the caller writes next can say why.
_PRISTINE_ONLY_LAST_KEPT=""
_PRISTINE_ONLY_NORM=""

# Normalize like is_path_whitelisted: collapse "//", drop trailing "/".
_pristine_only_norm() {
    local p="$1" single="/" double="//"
    while [[ "$p" == *"$double"* ]]; do
        p="${p//$double/$single}"
    done
    while [[ ${#p} -gt 1 && "$p" == */ ]]; do
        p="${p%/}"
    done
    _PRISTINE_ONLY_NORM="$p"
}

# _pristine_only_has SET PATH → 0 when the normalized PATH is in SET (the name
# of one of the arrays above).
_pristine_only_has() {
    local set="$1" p="$2" bucket
    [[ -n "$p" && "$p" != *"$_PRISTINE_ONLY_SEP"* ]] || return 1
    eval "bucket=\"\${${set}[${#p}]:-}\""
    [[ "$bucket" == *"$_PRISTINE_ONLY_SEP$p$_PRISTINE_ONLY_SEP"* ]]
}

# _pristine_only_add SET PATH → adds the normalized PATH; 1 if it was there.
_pristine_only_add() {
    local set="$1" p="$2" bucket
    _pristine_only_has "$set" "$p" && return 1
    eval "bucket=\"\${${set}[${#p}]:-}\""
    [[ -n "$bucket" ]] || bucket="$_PRISTINE_ONLY_SEP"
    bucket+="$p$_PRISTINE_ONLY_SEP"
    eval "${set}[${#p}]=\"\$bucket\""
    return 0
}

# 0 when PATH is a listed row (exact match after normalization).
pristine_only_listed() {
    _pristine_only_norm "${1:-}"
    _pristine_only_has _PRISTINE_ONLY_ROWS "$_PRISTINE_ONLY_NORM"
}

# 0 when PATH is a listed row or inside one.
pristine_only_allows() {
    _pristine_only_norm "${1:-}"
    local p="$_PRISTINE_ONLY_NORM"
    [[ "$p" == /* ]] || return 1
    while [[ -n "$p" ]]; do
        _pristine_only_has _PRISTINE_ONLY_ROWS "$p" && return 0
        [[ "$p" == */* ]] || break
        p="${p%/*}"
    done
    return 1
}

# 0 when a listed row is inside PATH (PATH is a folder above a listed row).
pristine_only_holds_listed() {
    _pristine_only_norm "${1:-}"
    [[ "$_PRISTINE_ONLY_NORM" == /* ]] || return 1
    _pristine_only_has _PRISTINE_ONLY_HOLDERS "$_PRISTINE_ONLY_NORM"
}

# Count PATH as skipped for not being listed; 1 when it was counted before.
_pristine_only_count() {
    _pristine_only_norm "${1:-}"
    _pristine_only_add _PRISTINE_ONLY_REPORTED "$_PRISTINE_ONLY_NORM" || return 1
    PRISTINE_CLEAN_NOT_LISTED=$((PRISTINE_CLEAN_NOT_LISTED + 1))
    return 0
}

# Record PATH as skipped for not being listed: one operation event per path
# (through log_operation, so operations.log has it too) and the count.
pristine_only_report() {
    local path="${1:-}"
    _PRISTINE_ONLY_LAST_KEPT=""
    _pristine_only_count "$path" || return 0
    log_operation "${MOLE_CURRENT_COMMAND:-clean}" "SKIPPED" "$path" "not in preview"
}

# Hook for the operation-event wrapper (lib/pristine/common.sh): Mole writes
# "SKIPPED <path> whitelist" after is_path_whitelisted said kept. When the
# path was kept only for not being listed, say so instead, and count the path
# once. Sets _PRISTINE_OPERATION_DETAIL.
pristine_operation_detail_hook() {
    local action="$1" path="$2" detail="$3"
    _PRISTINE_OPERATION_DETAIL="$detail"
    [[ "$PRISTINE_ONLY_ACTIVE" == "true" && "$action" == "SKIPPED" && "$detail" == "whitelist" ]] || return 0
    [[ -n "$_PRISTINE_ONLY_LAST_KEPT" && "$path" == "$_PRISTINE_ONLY_LAST_KEPT" ]] || return 0
    _PRISTINE_ONLY_LAST_KEPT=""
    _PRISTINE_OPERATION_DETAIL="not in preview"
    _pristine_only_count "$path" || true
}

# A list entry that would allow a whole tree no preview row stands for is
# refused before anything is scanned: the root, a top-level folder, the home
# folder or a folder above it, and the Trash itself (the preview lists the
# items in it, never the folder, so listing it would let items trashed after
# the scan go).
pristine_clean_only_check_entries() {
    local home="${MOLE_USER_HOME:-$HOME}" entry h
    _pristine_only_norm "$home"
    h="$_PRISTINE_ONLY_NORM"
    for entry in ${PRISTINE_ONLY_PATHS[@]+"${PRISTINE_ONLY_PATHS[@]}"}; do
        _pristine_only_norm "$entry"
        entry="$_PRISTINE_ONLY_NORM"
        if [[ "$entry" == "/" || "$entry" != /*/* || "$entry" == "$h" || "$h" == "$entry"/* ||
            "$entry" == "$h/.Trash" ]]; then
            echo "Refusing --only-from entry that is not a preview row: $entry" >&2
            return 1
        fi
    done
    return 0
}

# Sink guard: 0 (refuse) when only-from is active and PATH isn't a listed row
# or inside one.
pristine_only_sink_refuses() {
    [[ "$PRISTINE_ONLY_ACTIVE" == "true" ]] || return 1
    local path="${1:-}"
    [[ -n "$path" ]] || return 1
    pristine_only_allows "$path" && return 1
    pristine_only_report "$path"
    return 0
}

# Run a tool's own cleanup step with is_path_whitelisted strict: its key must
# be a listed row itself, not only a folder holding one.
_pristine_only_strict() {
    local _PRISTINE_ONLY_STRICT=true
    "$@"
}

pristine_clean_only_install() {
    [[ -n "${PRISTINE_ONLY_FILE:-}" ]] || return 0
    pristine_clean_only_check_entries || exit 1

    local entry parent
    for entry in ${PRISTINE_ONLY_PATHS[@]+"${PRISTINE_ONLY_PATHS[@]}"}; do
        _pristine_only_norm "$entry"
        entry="$_PRISTINE_ONLY_NORM"
        _pristine_only_add _PRISTINE_ONLY_ROWS "$entry" || continue
        PRISTINE_ONLY_COUNT=$((PRISTINE_ONLY_COUNT + 1))
        parent="$entry"
        while [[ "$parent" == /*/* ]]; do
            parent="${parent%/*}"
            # Its own parents are in already.
            _pristine_only_add _PRISTINE_ONLY_HOLDERS "$parent" || break
        done
        _pristine_only_add _PRISTINE_ONLY_HOLDERS "/" || true
    done
    PRISTINE_ONLY_ACTIVE=true

    # shellcheck disable=SC2329  # Called by upstream code under its original name.
    pristine_wrap_function is_path_whitelisted && is_path_whitelisted() {
        _pristine_orig_is_path_whitelisted "$@" && return 0
        local path="${1:-}"
        [[ -n "$path" ]] || return 1
        if [[ "${_PRISTINE_ONLY_STRICT:-false}" == "true" ]]; then
            pristine_only_listed "$path" && return 1
        elif [[ -n "${_PRISTINE_ONLY_GATE_OK:-}" && "$path" == "$_PRISTINE_ONLY_GATE_OK" ]]; then
            return 1
        else
            pristine_only_allows "$path" && return 1
            pristine_only_holds_listed "$path" && return 1
        fi
        _PRISTINE_ONLY_LAST_KEPT="$path"
        return 0
    }

    local sink
    for sink in safe_remove safe_sudo_remove safe_remove_symlink _remove_verified_container_stub; do
        declare -F "$sink" > /dev/null 2>&1 || continue
        pristine_wrap_function "$sink" || continue
        eval "$sink() {
            pristine_only_sink_refuses \"\${1:-}\" && return 1
            _pristine_orig_$sink \"\$@\"
        }"
    done

    # Tool cleanups keyed by a folder: strict inside. clean_homebrew is not
    # here: its gate is the Homebrew cache folder, which holds the download
    # rows; brew cleanup itself waits for its Cellar row (pristine_homebrew_kept).
    local step
    for step in clean_github_cli_cache clean_go_cache_root \
        clean_docker_unused_data clean_tart_caches; do
        declare -F "$step" > /dev/null 2>&1 || continue
        pristine_wrap_function "$step" || continue
        eval "$step() { _pristine_only_strict _pristine_orig_$step \"\$@\"; }"
    done

    # clean_tool_cache skips its whitelist check when it gets no key folder.
    # With an allow-list there is no row to match, so it doesn't run.
    # shellcheck disable=SC2329  # Called by upstream code under its original name.
    pristine_wrap_function clean_tool_cache && clean_tool_cache() {
        if [[ -z "${2:-}" && "${3:-}" != ":" ]]; then
            log_operation "${MOLE_CURRENT_COMMAND:-clean}" "SKIPPED" "${1:-tool cache}" "not in preview"
            return 0
        fi
        _pristine_only_strict _pristine_orig_clean_tool_cache "$@"
    }

    # clean_homebrew stops when its cache folder is kept. With the Homebrew
    # cleanup row (the Cellar) listed, that folder is no reason to stop: the
    # ticked row is brew cleanup, its old downloads included.
    # shellcheck disable=SC2329  # Called by upstream code under its original name.
    pristine_wrap_function clean_homebrew && clean_homebrew() {
        local _PRISTINE_ONLY_GATE_OK="" cellar=""
        if cellar=$(pristine_homebrew_cellar 2> /dev/null) && pristine_only_listed "$cellar"; then
            _PRISTINE_ONLY_GATE_OK="$HOME/Library/Caches/Homebrew"
        fi
        _pristine_orig_clean_homebrew "$@"
    }

    # `simctl delete unavailable` removes every unavailable simulator at once.
    # The preview listed each one's folder; run it only when every unavailable
    # device's folder is a listed row. Reads the caller's unavailable_udids.
    if declare -F _run_simctl > /dev/null 2>&1; then
        pristine_wrap_function _run_simctl
        # shellcheck disable=SC2329  # Called by upstream code under its original name.
        _run_simctl() {
            if [[ "${2:-}" == "delete" && "${3:-}" == "unavailable" ]]; then
                local udid device kept=false
                if [[ -z "${unavailable_udids+set}" || ${#unavailable_udids[@]} -eq 0 ]]; then
                    kept=true
                else
                    for udid in "${unavailable_udids[@]}"; do
                        device="$HOME/Library/Developer/CoreSimulator/Devices/$udid"
                        if ! pristine_only_listed "$device" ||
                            _pristine_orig_is_path_whitelisted "$device" 2> /dev/null; then
                            kept=true
                            [[ -e "$device" ]] && pristine_only_report "$device"
                        fi
                    done
                fi
                if [[ "$kept" == "true" ]]; then
                    log_operation "${MOLE_CURRENT_COMMAND:-clean}" "SKIPPED" "simctl delete unavailable" "not in preview"
                    return 1
                fi
            fi
            _pristine_orig__run_simctl "$@"
        }
    fi
}
