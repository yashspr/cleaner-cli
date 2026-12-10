# cleaner-cli: changes from Mole

This repository is a **modified version** of [Mole](https://github.com/tw93/mole) by tw93,
licensed under GPL-3.0 (see [LICENSE](LICENSE)). It is a command-line engine meant to be bundled
inside a Mac app and driven as a separate program. It is not affiliated with or endorsed by Mole
or its author.

Upstream base: `tw93/mole` V1.76.0 (`bea2c138`, merged 2026-12-08; the release tag only, none of the
commits after it). Before that, V1.70.0 + 7 (`70e2e3e7`), V1.67.0 + 36 (`f72e97f7`), and v1.56.0 (`50790e8a`).

## Modifications

| Date | Change |
|---|---|
| 2026-09-27 | `clean --json`, `--exclude-from FILE`, `--admin` (machine-readable clean for the GUI) |
| 2026-09-27 | `pristine` entrypoint; `scripts/pristine-dist.sh` bundle builder |
| 2026-09-28 | Rebrand per Mole's TRADEMARK.md: own README, Mole logo images removed, admin dialog title set by the `pristine` entrypoint (`PRISTINE_DIALOG_TITLE`) |
| 2026-09-28 | Fix: `request_sudo_access` now opens `/dev/tty` to detect a terminal. `-r`/`-w` pass without a controlling terminal, so app-spawned runs never got the password dialog (upstream bug; PR candidate) |
| 2026-09-28 | `--json` for `installer`, `purge`, `optimize`, `uninstall`; shared flag/event layer in `lib/pristine/common.sh`; the `pristine` entrypoint writes the final `end` event and forwards cancellation to the whole process tree |
| 2026-09-28 | Repository renamed to `yashspr/cleaner-cli`; bundle `BUILD-INFO` source URL updated; `pristine` entrypoint's default dialog title is now "cleaner-cli" |
| 2026-09-29 | Relocatable data directories: `PRISTINE_CONFIG_DIR`, `PRISTINE_CACHE_DIR`, `PRISTINE_LOG_DIR` replace `~/.config/mole`, `~/.cache/mole`, `~/Library/Logs/mole` (shell and Go); `PRISTINE_PROTECT_PATHS` keeps folders out of cleanup (`lib/pristine/paths.sh`) |
| 2026-11-02 | `purge --only-from`: a recent artifact listed by exact path is removed like a row ticked in upstream's menu (`pristine_purge_picked_recent`); uncertain activity and cloud-synced rows stay refused, and every protection check still runs |
| 2026-11-09 | `analyze --json` overview: the User Library row gets a 3-minute `du` bound instead of 30 s (it came back as 0 when slower), still one traversal, and a Library `du` that finished is stored even when a cloud folder in it can't be read. `analyze --refresh` measures again instead of reusing stored sizes (`cmd/analyze/pristine_analyze.go`) |
| 2026-11-10 | Protected folders (the data dirs and `PRISTINE_PROTECT_PATHS`) are matched without case (`pristine_path_protected`): uninstall builds some paths from the app's name, so on a case-insensitive volume `…/Application Support/Obsidian` is the folder protected as `…/obsidian`, and it was removed |
| 2026-11-10 | Fix: "Edge" is no longer a channel name like "Beta" (`find_app_files`, `_mole_app_family_suffixes`, `_uninstall_strip_version_suffix_into`), so "Microsoft Edge" isn't shortened to "Microsoft" and uninstalling it no longer claims Microsoft's shared folders (Office, Teams, AutoUpdate). A shortened name that is a company's shared folder name is never used either (`pristine_shared_vendor_name`). Upstream bug |
| 2026-11-10 | Fix: Notification Center cleanup (`opt_notification_cleanup`) compared `delivered_date`, seconds from 2001, with a Unix-time cutoff, so every notification counted as older than 30 days and all were deleted. The cutoff now subtracts `strftime('%s','2001-01-01')`, as the CoreDuet task does. Upstream bug |
| 2026-12-08 | Upstream merge to V1.76.0. `installer --json` lists and removes again: upstream now stops without a terminal before its menu, which `--json` replaces (one hook condition), and reports freed space as `estimated_freed_bytes`. `uninstall --json` keeps an app's settings and saved data unless `--with-data` is passed (`--keep-data` is added when neither data flag is): upstream's new default ticks the data keyed by the bundle id, which a caller without a terminal can't untick, so removal without the flag took data the caller meant to keep. The User Library's longer `analyze --json` bound moved to the row's deadline (`pristineOverviewRowTimeout`), since upstream now bounds each JSON row with its own `duTimeout` context and gives the du inside it `overviewDuTimeout` (5 min); `scanner.go` has no fork lines any more |
| 2026-11-10 | `clean --json --dry-run` lists a tool's own cleanup as an `item` row: `brew cleanup` (keyed by `<prefix>/Cellar`, sized from its dry run without the cache files the Homebrew cache row already lists), `npm cache clean`, pip, uv, Corepack, pnpm, bun, mise, conda, Nix, Go, GitHub CLI, Docker prunes and `tart prune` (each keyed by the folder its step already checks against the whitelist). Upstream shows these only as a "would clean" line, so they couldn't be seen or turned off; excluding the row's path skips the step through that same check, and `brew cleanup` gets a check on its Cellar key (`pristine_tool_row`, `pristine_homebrew_row`, `pristine_homebrew_kept`) |
| 2026-12-10 | `clean --only-from FILE`: the real run removes only paths listed in a dry run's `item` rows (and what is inside them), whatever the rescan finds; anything else it would have removed is reported `SKIPPED … "not in preview"` and counted in the summary's `not_listed` (`lib/pristine/clean_only.sh`). A tool's own cleanup (brew, npm, Docker…) and `simctl delete unavailable` run only when their own row is listed. Can be combined with `--exclude-from` for clean. Fix: Time Machine's incomplete-backup delete (`tmutil delete`) now checks the whitelist and the lists like every other removal (`pristine_clean_keeps`; upstream checks nothing there). Summary adds `time_limited` (a section stopped at its time budget) and `failed` (FAILED operations) |
| 2026-12-10 | Wrong-target guards, `--json` only. Uninstall: a vendor folder's child goes only when it carries the app's whole name, not a prefix ("Google/Chrome Canary" isn't Chrome's: `find_vendor_nested_app_paths` wrapped); Xcode, Android Studio, Docker and Godot caches go only with that toolchain by bundle id, not with any app whose name contains "Xcode" (`find_app_files` wrapped, `pristine_uninstall_toolchain_path_owned`); `~/.config`, `~/.cache`, `~/.local/share` and `~/.local/state` folders are listed in the plan but never removed, even with `--with-data` (`_uninstall_data_preselect_holdback` wrapped); a running app is quit by its bundle path, never by executable name (`force_kill_app` wrapped: only processes whose executable is inside the bundle, checked with `lsof`, get quit, TERM, KILL); `brew autoremove` doesn't run (one hook condition). Uninstall and optimize: a folder that holds a protected path is protected too (`PRISTINE_PROTECT_HOLDERS`). Optimize: a task that changes a file Never touch or the whitelist covers (Notification Center and Knowledge databases, Finder, Spotlight and override preferences, the QuickLook and icon caches) is skipped as "Skipped (on your whitelist)"; a shared file list that can't be read is no longer removed as damaged (one hook line, `pristine_sfl_unreadable`). Clean, purge: excluded paths match as plain text, not glob patterns (`is_path_whitelisted` wrapped under the saved name `_pristine_glob_orig_is_path_whitelisted`), so an unticked `…/Foo [1]` keeps its contents and `a*b` no longer keeps `aZZZb`. Upstream's sibling guard already keeps every leftover when another build sharing the bundle id is installed |
| 2026-12-11 | No Automation prompts the app doesn't need. App mode (`PRISTINE_APP_MODE=1`, exported by the `pristine` entrypoint for every command; `--json` counts too in shell code): `status` reads the startup disk's free space and capacity through Foundation (`NSURLVolumeAvailableCapacityForImportantUsageKey`, JXA inside osascript's own process) instead of asking Finder, so opening the app (`status --watch`) no longer shows "… wants access to control Finder" (`cmd/status/pristine_disk.go`, one hook line; same 2-minute cache, test-mode guard and diskutil/statfs fallbacks; within about 0.7 GB of Finder's figure, which upstream's statfs fallback misses by the whole purgeable amount); clean's running-apps check uses `lsappinfo` only, never System Events (one hook condition; it still fails closed when `lsappinfo` fails); a Trash move with no `trash` command on PATH (macOS 12–14 without Homebrew's) uses NSFileManager's `trashItemAtURL` (Put Back works) instead of `tell application "Finder" to delete`: installer's Trash mode and uninstall's launch agents and symlinks reached it (`pristine_trash_with_foundation`, one hook block). Apple Events that stay: asking an app to quit before uninstall, uninstall's login item removal, optimize's `login_items_audit`, and uninstall's Finder retry for an app bundle macOS's App Management refused to move (Machine interface, below) |

## Releases

Fork releases are annotated tags `pristine-vX.Y.Z` (upstream's `V1.x` tags stay untouched and
keep describing Mole). Apps bundle only tagged builds:
`scripts/pristine-dist.sh --release` refuses a dirty tree or an untagged commit, and each tag
must be pushed so its corresponding source is public (GPL-3.0 §6).

| Tag | Upstream base | Notes |
|---|---|---|
| `pristine-v0.1.0` | tw93/mole v1.56.0 (`50790e8a`) | `clean --json`, `--exclude-from`, `--admin`; `pristine` entrypoint; dist script |
| `pristine-v0.2.0` | tw93/mole v1.56.0 (`50790e8a`) | rebrand; admin-dialog fix; `--json` for installer / purge / optimize / uninstall; entrypoint `end` event + cancellation |
| `pristine-v0.2.1` | tw93/mole v1.56.0 (`50790e8a`) | repo renamed to `yashspr/cleaner-cli`: README, source URL in `BUILD-INFO`, neutral default dialog title |
| `pristine-v0.3.0` | tw93/mole v1.56.0 (`50790e8a`) | relocatable data directories (`PRISTINE_CONFIG_DIR`, `PRISTINE_CACHE_DIR`, `PRISTINE_LOG_DIR`) and `PRISTINE_PROTECT_PATHS` |
| `pristine-v0.4.0` | tw93/mole V1.67.0 + 36 (`f72e97f7`) | upstream merge; EOF no longer confirms, so installer reads an empty stdin and uninstall uses `PRISTINE_UNINSTALL_CONFIRMED` |
| `pristine-v0.4.1` | tw93/mole V1.67.0 + 36 (`f72e97f7`) | `purge --only-from` removes a listed recent artifact |
| `pristine-v0.5.0` | tw93/mole V1.70.0 + 7 (`70e2e3e7`) | upstream merge; `analyze --json`: the User Library row's 3-minute bound and storage, `--refresh` |
| `pristine-v0.5.1` | tw93/mole V1.70.0 + 7 (`70e2e3e7`) | protected folders match without case; uninstalling Edge keeps to Edge's folders; notification cleanup keeps the last 30 days; `clean --json` lists each tool's own cleanup as a row that can be excluded |
| `pristine-v0.6.0` | tw93/mole V1.76.0 (`bea2c138`) | upstream merge; under `--json`, uninstall keeps an app's settings and data unless `--with-data` is passed, and installer cleanup runs without a terminal |
| `pristine-v0.7.0` | tw93/mole V1.76.0 (`bea2c138`) | `clean --only-from`: a real clean removes only the previewed, ticked rows; under `--json`, uninstall matches whole names, keeps XDG folders, skips `brew autoremove` and quits only the app's own processes; Never touch protects folders that hold a protected path (uninstall, optimize); `--exclude-from` paths match literally |
| `pristine-v0.7.1` | tw93/mole V1.76.0 (`bea2c138`) | app mode (`PRISTINE_APP_MODE`, set by the `pristine` entrypoint): `status` reads disk space through Foundation, not Finder; clean checks running apps with `lsappinfo`, not System Events; a Trash move without a `trash` command uses Foundation, not Finder. No Automation prompt at launch or on the first scan |

Cutting a release:

```bash
git tag -a pristine-vX.Y.Z -m "pristine-vX.Y.Z: <summary> (upstream vA.B.C)"
./scripts/pristine-dist.sh --release   # → dist/pristine-cli-vX.Y.Z.tar.gz
git push origin pristine-vX.Y.Z
```

Versioning: minor for new machine interfaces or upstream merges, patch for fixes, major if the
JSON `schema_version` changes.

## Keeping upstream merges cheap

Rule: **fork logic lives in fork-only files; shared files only get hook lines.**

- Fork-only files (upstream never touches them, so they never conflict):
  `lib/pristine/*`, `pristine`, `scripts/pristine-dist.sh`, `tests/pristine_*.bats`,
  `cmd/*/pristine_*.go`, `CHANGES-FORK.md`, `.gitattributes`.
- `README.md` is the fork's own. `.gitattributes` marks it `merge=ours`, so upstream README
  edits are dropped automatically. Each clone needs `git config merge.ours.driver true` once.
- `docs/img/*` (Mole logo/screenshots) were deleted. If upstream changes or adds images there,
  the merge stops with a modify/delete conflict: resolve it with `git rm docs/img/<file>`.
- Behaviour is added by **wrapping upstream functions at runtime**
  (`pristine_wrap_function` in `lib/pristine/json.sh`): the upstream function is renamed to
  `_pristine_orig_<name>` and a fork wrapper takes its name. Upstream can rewrite those function
  bodies freely; a merge only breaks if a wrapped function is **renamed or removed** (or, where
  noted, a local variable a wrapper reads is renamed), and the fork tests catch that.
- Every edited line in a shared file ends with `# pristine-fork` (`// pristine-fork` in Go), so
  `git grep -n 'pristine-fork'` is the complete list of hook points. Where a trailing comment
  would make shfmt re-align untouched upstream lines, a `# pristine-fork: ...` line sits above
  the edited block instead.

### Hook inventory

| Shared file | Lines | Purpose |
|---|---|---|
| `bin/clean.sh`, `bin/installer.sh`, `bin/purge.sh`, `bin/optimize.sh`, `bin/uninstall.sh` | 1 `source .../lib/pristine/<cmd>.sh` line each | load fork code |
| same five files | 2 lines at the top of `main()` each | strip fork flags, install wrappers |
| `lib/core/sudo.sh` | 2 lines at the `/dev/tty` check in `request_sudo_access` | real open test, so app-spawned runs reach the native dialog |
| `lib/core/sudo.sh` | 3 lines at the `osascript` dialog | title from `PRISTINE_DIALOG_TITLE` (sanitized; default "Mole", `pristine` sets "cleaner-cli") |
| `lib/core/base.sh` | 1 `source .../lib/pristine/paths.sh` line | load the data-dir overrides for every command |
| `lib/core/app_protection.sh` | 1 line in `should_protect_path` | data dirs and `PRISTINE_PROTECT_PATHS` are never cleaned |
| `lib/core/app_protection.sh`, `lib/uninstall/batch.sh` | "Edge" left out of the three channel-suffix lists (`_mole_app_family_suffixes` has a `# pristine-fork:` line above it; the `version_suffixes` lists in `find_app_files` and `_uninstall_strip_version_suffix_into` are untagged) | "Microsoft Edge" isn't shortened to "Microsoft"; `tests/pristine_uninstall_vendor.bats` fails if a merge restores it |
| `lib/core/app_protection.sh` | 1 condition in `find_app_files`'s base-name block | a shortened name that is a company's shared folder name claims nothing (`pristine_shared_vendor_name`) |
| `lib/clean/dev.sh` | 1 line in each dry-run branch of `clean_tool_cache`, `clean_github_cli_cache`, `clean_go_cache_root`, `clean_dev_mise`, `clean_docker_unused_data` | the step is a preview row (`pristine_tool_row`) |
| `lib/clean/brew.sh` | 1 line after the dry-run cleanup preview, 1 line after `brew_cleanup_ran_recently` in the real run | `brew cleanup` is a preview row keyed by the Cellar (`pristine_homebrew_row`) and doesn't run when that row is excluded (`pristine_homebrew_kept`) |
| `lib/clean/user.sh` | 1 line in `clean_tart_caches`'s dry-run branch | `tart prune` is a preview row |
| `lib/clean/project.sh` | 1 line in the non-interactive selection of `clean_project_artifacts` | a recent row listed in `--only-from` is selected (`pristine_purge_picked_recent`) |
| `lib/clean/system.sh` | 1 line before each of the two `tmutil delete "$inprogress_file"` calls in `clean_time_machine_failed_backups` | an excluded or (under `--only-from`) unlisted incomplete backup is kept (`pristine_clean_keeps`); `tests/pristine_clean_only.bats` fails if a merge adds a removal it doesn't cover |
| `bin/installer.sh` | 1 condition in `perform_installers`'s "without a terminal, list and stop" check | `--json` replaces the menu, so it goes on to the fork's selection instead of stopping (upstream since V1.71) |
| `lib/uninstall/batch.sh` | 1 line in `_batch_preview_and_confirm` | `--json` with `--yes` or `--dry-run` confirms the batch; upstream otherwise needs a terminal |
| `lib/uninstall/batch.sh` | 1 condition on the `brew autoremove` block in `batch_uninstall_applications` | not under `--json`: it removes formulae the review never showed |
| `lib/optimize/tasks.sh` | 1 line in `opt_shared_file_list_repair`'s loop | a list that can't be read isn't removed as damaged (`pristine_sfl_unreadable`; no-op outside `--json`) |
| `lib/clean/apps.sh` | 1 condition (`! pristine_no_apple_events &&`) on the System Events probe in `scan_installed_apps`, with a `# pristine-fork:` line above | app runs and `--json` check running apps with `lsappinfo` only; the debug perf line then reads "running-apps osascript failed after 0s" |
| `lib/core/file_ops.sh` | 4-line `if` block before the Finder `delete` fallback at the end of `_mole_move_to_trash`, with a `# pristine-fork:` line above | app runs and `--json` move the file through Foundation (`pristine_trash_with_foundation`) after upstream's identity checks, never through Finder |
| `cmd/status/metrics_disk.go` | 1 line: tier 1 of `correctAPFSDiskUsageWithProbe` calls `pristineStartupDiskFreeBytes` | in app mode the startup disk's free space comes from Foundation, not Finder; otherwise it is upstream's `getFinderStartupDiskFreeBytes` unchanged |
| `mole`, `bin/*.sh`, `lib/*/*.sh`, `cmd/analyze/cache.go`, `cmd/analyze/oplog.go`, `cmd/status/prefs.go` | each hard-coded `~/.config/mole`, `~/.cache/mole`, `~/Library/Logs/mole` | `${PRISTINE_<KIND>_DIR:-<upstream path>}`; `tests/pristine_data_dirs.bats` fails if a merge adds an unrouted one |
| `cmd/analyze/json.go` | 4 lines: the JSON directory scan, the overview's stored-size lookup, its row deadline and its row measurement call `pristineScanDirectoryForJSON`, `pristineCachedOverviewMeasurement`, `pristineOverviewRowTimeout`, `pristineMeasureOverviewSize` | `--refresh`; the User Library row's longer bound and storage; `TestPristineOverviewRowDeadlineIsHooked` fails if a merge moves the row deadline |
| `cmd/analyze/overview_timeout_test.go` | 1 line in `TestJSONOverviewKeepsThePerFolderDuTimeout`: a fresh `HOME`, so its fixture isn't the User Library | upstream's test of the 30 s row limit, which the fork lengthens for that one row |
| `lib/clean/caches.sh`, `lib/clean/hints.sh`, `lib/clean/purge_shared.sh` | the `purge_paths` path in `discover_project_cache_roots`, the artifact hint and `mole_purge_read_paths_config` | `${PRISTINE_CONFIG_DIR:-…}` (data dirs, below) |
| `.gitignore` | `/dist/` | ignore bundle output |

`bin/uninstall.sh` sources its fork file from `_MOLE_CORE_DIR` (`lib/core`, set by
`common.sh`), not `SCRIPT_DIR`: the upstream libraries it loads first reassign `SCRIPT_DIR`, and
upstream's tests run a copy of `bin/uninstall.sh` from a temporary folder, where a path relative
to the script itself doesn't exist (16 upstream uninstall tests failed that way before
2026-12-08).

### Upstream names the fork depends on

| Command | Wrapped functions | Also reads |
|---|---|---|
| all | `log_operation`, `ensure_sudo_session` (only under `--json` without `--admin`), `show_*_help`, `is_path_whitelisted` (clean and purge with `--exclude-from`; saved as `_pristine_glob_orig_is_path_whitelisted`, which reads `WHITELIST_PATTERNS` by dynamic scope) | `WHITELIST_PATTERNS`, `adopt_sudo_session` |
| clean | `start_cleanup`, `perform_cleanup`, `start_section`, `_mole_clean_section_budget_spent`; with `--only-from`: `is_path_whitelisted`, `safe_remove`, `safe_sudo_remove`, `safe_remove_symlink`, `_remove_verified_container_stub`, `clean_tool_cache`, `clean_github_cli_cache`, `clean_go_cache_root`, `clean_docker_unused_data`, `clean_tart_caches`, `clean_homebrew`, `_run_simctl` | `emit_deduplicated_dry_run_ledger`, `CLEAN_PREVIEW_LEDGER_FILE`, `CURRENT_SECTION`, `DRY_RUN`, `SYSTEM_CLEAN`, `total_size_cleaned`, `files_cleaned`, `total_items`, `DRY_RUN_TOTAL_PARTIAL`, `MOLE_CLEAN_SIZING_TIMEOUTS`; `unavailable_udids` (local of `clean_dev_mobile`, read when `simctl delete unavailable` runs). Every removal in `lib/clean` must reach one of the wrapped sinks or steps: `tests/pristine_clean_only.bats` lists the functions that remove on their own and fails when a merge adds one |
| installer | `perform_installers`, `show_installer_menu` (replaced), `record_installer_delete_failure` | `INSTALLER_PATHS`, `INSTALLER_SIZES`, `INSTALLER_SOURCES`, `MOLE_SELECTION_RESULT`, `total_deleted`, `estimated_freed_bytes` (allocated blocks of files with one link; was `total_size_freed_kb` before V1.76), `total_delete_failed`, `INSTALLER_EXIT_*`; `--json` feeds one newline on stdin as the final confirmation's Enter (upstream now reads EOF there as cancel) |
| purge | `start_purge`, `perform_purge`, `mole_purge_is_cloud_synced_path`, `log_operation_session_end`, `is_path_whitelisted` (`--only-from`) | per-item locals of `clean_project_artifacts`: `item`, `size_kb`, `size_unknown`, `is_recent`, `activity_state`, `project_root`, `artifact_type`; `PURGE_SEARCH_PATHS`, `PURGE_RUN_OUTCOME`, `PURGE_UNKNOWN_SIZE_COUNT` |
| optimize | `execute_optimization`, `optimize_outcomes_reset`, `show_system_health`, `show_optimization_summary` | `resolve_notification_center_db` and the paths each guarded task changes (`pristine_optimize_task_files`), `MOLE_OPTIMIZE_ACTIONS`, `MOLE_OPTIMIZE_HEALTH_NAMES`, `MOLE_OPTIMIZE_RESULT_*`, `MOLE_OPTIMIZE_OUTCOME_*`, `MOLE_OPTIMIZE_SUDO_AVAILABLE`, `OPTIMIZE_*` stats |
| status (Go) | none wrapped; calls `getFinderStartupDiskFreeBytes` (outside app mode), `authPromptsDisabled`, `runCmd` | `finderDiskCacheMu`, `finderDiskCachedAt`, `finderDiskFree`, `finderDiskTotal`, `diskCacheTTL`; the compiler catches a rename, and `TestPristineAppModeNeverScriptsFinder` fails if the tier-1 hook is lost |
| clean, installer, uninstall (app mode) | none wrapped; hook lines in `scan_installed_apps` and `_mole_move_to_trash` | `_mole_move_to_trash`'s `path` local; `tests/pristine_no_apple_events.bats` fails if either hook is lost |
| analyze (Go) | none wrapped; calls `measureOverviewSize`, `loadOverviewCachedMeasurement`, `storeOverviewMeasurement`, `overviewMeasurementStorable`, `scanPathConcurrentAllEntries`, `scanPathConcurrentWithLimiter`, `scanCacheBypass`, `newScanPublication` | `duTimeout`, `overviewDuTimeout` (must stay at least the Library row's 3 minutes; a fork test checks), `scanState` values; the compiler catches a rename |
| uninstall | `uninstall_list_apps` and `match_apps_by_name` (replaced), `_batch_scan_app_details`, `_batch_render_summary`, `_mole_delete_log`, `find_app_files` (args `bundle_id app_name app_path`, one path a line), `find_vendor_nested_app_paths` (args `bundle_id app_name roots…`), `_uninstall_data_preselect_holdback`, `force_kill_app` (replaced; args `app_name app_path`) | `_mole_uninstall_vendor_product_tokens`, the toolchain cache paths in `find_app_files`, `apps_data`, `selected_apps`, `scan_applications`, `load_applications`; batch locals `app_details` (field order), `blocked_apps`, `manual_removal_apps`, `success_count`, `failed_count`, `total_size_freed`, `failed_items`, `running_at_uninstall_apps`; the batch confirmation in `_batch_preview_and_confirm` accepts only a terminal, so one hook line skips it when `PRISTINE_UNINSTALL_CONFIRMED` is set (`--json` with `--yes` or `--dry-run`); upstream's `--with-data` / `--keep-data` flags (`MOLE_UNINSTALL_WITH_DATA`) |

### Branches

- `pristine/main` is the fork's mainline and the default branch: every fork change, and the
  `pristine-v*` release tags. Topic branches (`pristine/<topic>`) start from it and merge back.
- `main` mirrors upstream `main` exactly and gets no commits of its own, so GitHub's "Sync
  fork" always fast-forwards it. `git diff main pristine/main` is everything the fork changes.

### Merging upstream

```bash
git config merge.ours.driver true   # once per clone (keeps our README.md)
# Sync `main` first: GitHub's "Sync fork", or
#   git fetch upstream && git switch main && git merge --ff-only upstream/main && git push
git switch -c pristine/upstream-X.Y pristine/main
git merge --no-ff VX.Y.Z         # a release tag, not main: commits after the release stay out
                                 # merge, not rebase: keeps fork history and tags intact
                                 # docs/img conflict? → git rm docs/img/<file>
git grep -n 'pristine-fork'      # hook lines still in place?
MOLE_TEST_NO_AUTH=1 bats tests/pristine_*.bats   # pristine_data_dirs.bats lists new state paths to route
./scripts/check.sh --no-format
```

Then update "Upstream base" above.

## Machine interface

Always run through the **`pristine`** entrypoint. It is the same CLI as `mo`/`mole`, plus:

- For `clean`, `installer`, `purge`, `optimize` and `uninstall` with `--json`, it runs the
  command as a child and writes `{"type":"end","exit_code":N}` as the **last line** once the
  command has exited, whatever happened (success, error, cancel).
- **Cancel** by sending SIGTERM (or SIGINT) to the `pristine` process. It signals the command's
  whole process tree, deepest first, as a terminal Ctrl-C would. Expect `end` with exit code
  143; a `summary` may be missing on cancel.
- Treat the `end` event or process exit as completion, not stdout EOF: background helpers (sudo
  keepalive, brew autoremove) can hold the pipe open.
- `PRISTINE_DIALOG_TITLE` sets the title of the native admin-password dialog (default "cleaner-cli"; a GUI should set its own name).
- `PRISTINE_APP_MODE` (the entrypoint exports `1` unless it is set; `0` turns it off for `status`
  and for runs without `--json`):
  no Apple Event to Finder or System Events where another way exists, so macOS shows no
  "… wants access to control Finder / System Events" prompt for them. `status` reads the startup
  disk's free space through Foundation (the figure Finder shows, free plus purgeable; a
  disk's `used` and `purgeable` keep their meaning), clean's running-apps check uses
  `lsappinfo`, and a Trash move without a `trash` command uses Foundation. A `--json` run of clean,
  installer, purge, optimize or uninstall behaves the same even without it.
- Data directories (all commands, shell and Go). Unset, upstream's folders are used. Each value
  must be an absolute path; anything else is ignored with a warning on stderr.

  | Variable | Replaces | Holds |
  |---|---|---|
  | `PRISTINE_CONFIG_DIR` | `~/.config/mole` | `whitelist`, `whitelist_optimize`, `purge_paths`, `clean-list.txt`, `status_prefs` |
  | `PRISTINE_CACHE_DIR` | `~/.cache/mole` | scan, app and analyze caches; fallback temp dir when `TMPDIR` is unusable |
  | `PRISTINE_LOG_DIR` | `~/Library/Logs/mole` | `mole.log`, `operations.log` and `deletions.log` (what `history` reads) |

  Cleanup never removes these directories or anything in them. `PRISTINE_PROTECT_PATHS`
  (colon-separated absolute paths) protects more folders the same way; list the parent too when
  a data dir sits in a folder cleanup sweeps (`~/Library/Caches/<app>/…`, `~/Library/Logs/<app>/…`).
  Paths are matched without case; Unicode forms (NFC/NFD) are compared as given, so a caller
  that can't be sure of the form lists both.
  Mole's own install management (`update`, `remove`) still uses the upstream folders.
- `status --json`, `analyze --json`, `history --json` are upstream's own formats and get no `end`.
- `analyze --json --refresh [PATH]` measures again instead of reusing stored sizes: the overview
  skips its stored row sizes (kept up to 7 days with no change check), a directory scan skips the
  per-folder cache. New results are stored as usual. In the overview, the User Library row's
  `du` may take up to 3 minutes (upstream: 30 s, then size 0 and `"scan_status":"unavailable"`).

### Common flags

| Flag | Meaning |
|---|---|
| `--json` | stdout carries **only** NDJSON events (one object per line); human output moves to stderr. stdin is detached, so a run never waits for a keypress. |
| `--admin` | Allow an admin prompt (native macOS dialog when there is no terminal). **Without it a `--json` run never prompts**: it only adopts an already-cached sudo session. |
| `--exclude-from FILE` | Never touch the listed paths. |
| `--only-from FILE` | Touch only the listed paths. |

Path-list files: newline-separated absolute paths, `~/` allowed, `#` comments, trailing `/`
ignored. An unreadable file or an invalid line aborts with exit 1 before anything is scanned.
`--exclude-from` and `--only-from` cannot be combined, except for `clean`, where an excluded
path is kept even inside a listed one.

### Per command

| Command | Flags | Selection model |
|---|---|---|
| `clean [--dry-run]` | `--json --admin --exclude-from --only-from` | Everything Mole would clean, minus excluded paths (joined to the whitelist in memory, so excluding a child also keeps its parents). The real run rescans, so **pass the preview's ticked rows as `--only-from`**: then it removes only a listed path or something inside one, and skips anything else the rescan finds (`SKIPPED`, detail `not in preview`, counted in `summary.not_listed`), such as a cache whose app was open during the preview, files moved to the Trash since, or folders that Full Disk Access now opens. A tool's own cleanup (`brew cleanup`, `npm cache clean`, Docker prunes…) runs only when its own row is listed exactly; with no key folder it doesn't run. `simctl delete unavailable` runs only when every unavailable simulator's folder is listed. Entries that no row stands for are refused (exit 1): `/`, a top-level folder, `$HOME` or a folder above it, `~/.Trash` (list the Trash's items). |
| `installer [--dry-run]` | `--json --exclude-from --only-from` (lists need `--json`) | The menu is replaced: all candidates minus excluded, or only listed ones. Upstream's identity + size re-check runs before each delete. Deletes are permanent unless `MOLE_DELETE_MODE=trash`. |
| `purge (--dry-run \| --yes) [--include-empty]` | `--json --exclude-from --only-from` | Upstream's unattended rule stays for everything not listed: artifacts modified within 7 days (or with uncertain activity) and cloud-synced ones are **never** removed unattended. A recent artifact listed by exact path in `--only-from` counts as picked, as in upstream's menu; uncertain and cloud-synced ones stay refused even if listed. Every protection/identity/activity check still runs. |
| `optimize [--dry-run]` | `--json --admin --skip-from FILE` | All tasks, minus task ids listed in `--skip-from` (recorded as `skipped`). Task ids are in the `start` event. |
| `uninstall --list` / `uninstall (--dry-run \| --yes) [--permanent] [--with-data] APP…` | `--json --admin --yes` | Under `--json`, `APP` is an exact bundle path or bundle id; any unmatched/ambiguous `APP` selects nothing (`error` event, exit 1). Removal needs `--yes`. Default is Trash. The app's settings and saved data are kept unless `--with-data` is given (upstream's `own` default, data keyed by the bundle id, doesn't apply under `--json`). |

Recommended flow: preview with `--dry-run --json`, let the user deselect, then run for real
passing the deselection (`--exclude-from`, `--only-from`, `--skip-from`, or the chosen apps).

### Events (`schema_version` 1)

Every stream starts with `start` (`schema_version`, `command`, …) and ends with `end`.

| Command | `type` | Fields |
|---|---|---|
| all | `end` | `exit_code` |
| clean, installer, purge, optimize, uninstall | `operation` | `action` (`REMOVED` / `TRASHED` / `SKIPPED` / `FAILED` / `TASK_FAILED` / …), `path`, `detail` (human size or reason), `section` (clean, optimize) |
| clean | `start` | `dry_run`, `system_clean`, `external_volume`, `excluded_paths`, `only_paths` |
| clean | `section` | `name` |
| clean | `item` | dry run: `path`, `section`, `size_kb` (int/null), `size_known`, `item_count`, `covered_by` (string/null). A tool's own cleanup is a row too, keyed by the folder it works in (`/opt/homebrew/Cellar`, `~/.npm`, `/nix/store`…): never a path removed as such, only one to exclude; `size_kb` is null when the tool can't say ahead |
| clean | `summary` | `dry_run`, `status` (`complete` / `cancelled` / `interrupted` / `incomplete`), `exit_code`, `size_kb`, `size_partial`, `items`, `categories`, `system_clean`, `permission_denied`, `removal_timeouts`, `free_space_kb`, `preview_file`, `time_limited` (a section stopped at its time budget, so a preview may be missing rows), `failed` (FAILED operations), `not_listed` (paths skipped as not in `--only-from`) |
| installer | `start` | `dry_run`, `excluded_paths`, `only_paths` |
| installer | `item` | `path`, `kind` (`dmg` / `pkg` / `mpkg` / `iso` / `xip` / `zip`), `source`, `size_bytes`, `size_kb`, `selected` |
| installer | `failure` | `path`, `reason` (`missing` / `changed since scan` / `delete failed` / …) |
| installer | `summary` | `dry_run`, `status` (`complete` / `nothing_selected` / `nothing_found` / `incomplete` / `scan_failed` / `cancelled` / `interrupted`), `exit_code`, `candidates`, `selected`, `removed`, `size_kb`, `failed`, `scan_failure_path` |
| purge | `start` | `dry_run`, `search_paths`, `excluded_paths`, `only_paths` |
| purge | `item` | `path`, `project`, `artifact`, `size_kb` (int/null), `activity` (`old` / `recent` / `uncertain`), `age_days`, `cloud`, `selectable` (false = not removed unattended unless picked: a `recent` one is removed when listed in `--only-from`) |
| purge | `summary` | `dry_run`, `status` (upstream `PURGE_RUN_OUTCOME`: `completed` / `incomplete` / `no_candidates` / `cancelled` / `scan_failed`), `exit_code`, `candidates`, `items`, `size_kb`, `unmeasured` |
| optimize | `health` | `data`: upstream health JSON (memory, disk, uptime, suggestions) |
| optimize | `start` | `dry_run`, `admin`, `tasks` (`[{id, label, skip}]`) |
| optimize | `task` | `id`, `label`, `status` (`applied` / `unchanged` / `skipped` / `unavailable` / `attention` / `failed`), `detail` (task messages, `; `-joined) |
| optimize | `summary` | `dry_run`, `outcomes` (count per status), `cache_cleaned_kb`, `databases_optimized`, `configs_repaired` |
| uninstall | `start` | `mode` (`list` / `apps`), `dry_run`, `permanent`, `apps_requested` |
| uninstall | `app` | list: `path`, `name`, `bundle_id`, `size_kb` (null when not yet measured), `last_used`, `last_used_epoch` |
| uninstall | `error` | `code` (`unmatched` / `ambiguous`), `query`, `matches` (number of apps that matched) |
| uninstall | `plan` | `name`, `path`, `bundle_id`, `size_kb`, `needs_admin`, `brew_cask`, `sensitive_data`, `files`, `system_files`, `review_only` |
| uninstall | `blocked` | `name`, `reason` (`official_uninstaller` / `manual_removal`), `vendor` |
| uninstall | `delete` | per removal sink call: `mode` (`trash` / `permanent`), `status` (`ok` / `dry-run` / `rejected` / `identity-changed` / `trash-failed` / …; only `ok` means removed), `size_kb`, `path` |
| uninstall | `summary` | `mode`; apps: `dry_run`, `removed`, `failed`, `size_kb`, `failures`, `still_running`; list: `apps` |

Notes:
- clean `item` rows with `covered_by` sit inside another listed row. Show them (they can be
  excluded on their own), but don't add their size to a total.
- Sizes are KiB unless named `_bytes`. Mole's human output uses decimal units (1 GB = 10⁹ bytes).
- clean `--external` dry runs emit no `item` rows yet (upstream writes that preview as text only).
- uninstall exits 0 even when every app failed: read `summary.failed`.
- uninstall `plan.files` can hold paths no `delete` event follows even with `--with-data`:
  folders under `~/.config`, `~/.cache`, `~/.local/share` and `~/.local/state`, and data upstream
  never preselects (Group Containers, browser profiles). Show them as kept.
- uninstall and optimize keep a folder that holds a `PRISTINE_PROTECT_PATHS` path, not only
  what's inside one; optimize reports a task it skipped for that as `skipped` with the detail
  `Skipped (on your whitelist): <label>`.
- `--exclude-from` paths match as plain text: `[`, `*` and `?` in a path are characters, not
  patterns.
- Apple Events that remain, each only when the user starts that step: `uninstall` asks a running
  app to quit before removing it (`tell application "<bundle path>" to quit`, prompt names that
  app); a real `uninstall` removes the app's login item through System Events; `optimize`'s
  `login_items_audit` task scripts System Events, in a dry run too (skip it with `--skip-from` if
  that is unwanted);
  `uninstall` retries through Finder an app bundle that macOS's App Management refused to move.
  The native admin dialog under `--admin` is osascript's own `display dialog`, not an Apple Event
  to another app.
- New fields may be added within a schema version; consumers must ignore unknown fields and
  unknown `type`s. A breaking change bumps `schema_version`.
