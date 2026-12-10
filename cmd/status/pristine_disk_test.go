// Pristine fork: tests for the startup disk's free space without Finder.
// Fork-only file; see CHANGES-FORK.md.

package main

import (
	"context"
	"runtime"
	"strings"
	"testing"
	"time"
)

// stubStartupDiskQuery clears the test-mode guards and the Finder cache,
// records every command the disk tiers run and answers osascript with out.
func stubStartupDiskQuery(t *testing.T, out string) *[]string {
	t.Helper()
	t.Setenv("MOLE_TEST_MODE", "")
	t.Setenv("MOLE_TEST_NO_AUTH", "")

	origRunCmd, origCommandExists := runCmd, commandExists
	origCachedAt, origFree, origTotal := finderDiskCachedAt, finderDiskFree, finderDiskTotal
	t.Cleanup(func() {
		runCmd, commandExists = origRunCmd, origCommandExists
		finderDiskCachedAt, finderDiskFree, finderDiskTotal = origCachedAt, origFree, origTotal
	})
	finderDiskCachedAt = time.Time{}

	var calls []string
	commandExists = func(name string) bool { return name == "osascript" }
	runCmd = func(_ context.Context, name string, args ...string) (string, error) {
		calls = append(calls, name+" "+strings.Join(args, " "))
		if strings.HasSuffix(name, "osascript") {
			return out, nil
		}
		return "", context.DeadlineExceeded
	}
	return &calls
}

// The app starts `status --watch` when it opens. An Apple Event to Finder
// there showed "Pristine wants access to control Finder" before the user did
// anything; in app mode the same figures come from Foundation instead.
func TestPristineAppModeNeverScriptsFinder(t *testing.T) {
	if runtime.GOOS != "darwin" {
		t.Skip("APFS Finder corrections are macOS-only")
	}
	t.Setenv("PRISTINE_APP_MODE", "1")
	calls := stubStartupDiskQuery(t, "79087898845,494384795648\n")

	total := uint64(494384795648)
	rawFree := uint64(69365837824)
	used, _, purgeable := correctAPFSDiskUsage("/", total, total-rawFree, rawFree)

	if len(*calls) != 1 {
		t.Fatalf("calls = %q, want one volume capacity query", *calls)
	}
	call := (*calls)[0]
	if strings.Contains(call, "tell application") || strings.Contains(call, "Finder") {
		t.Fatalf("app mode sent an Apple Event: %q", call)
	}
	if !strings.HasPrefix(call, "/usr/bin/osascript -l JavaScript -e ") ||
		!strings.Contains(call, "NSURLVolumeAvailableCapacityForImportantUsageKey") {
		t.Fatalf("call = %q, want the Foundation volume capacity query", call)
	}
	if want := total - 79087898845; used != want {
		t.Fatalf("used = %d, want %d", used, want)
	}
	if want := uint64(79087898845) - rawFree; purgeable != want {
		t.Fatalf("purgeable = %d, want %d", purgeable, want)
	}

	// Cached like the Finder query: a second read within the TTL runs nothing.
	correctAPFSDiskUsage("/", total, total-rawFree, rawFree)
	if len(*calls) != 1 {
		t.Fatalf("calls after a cached read = %q, want still one", *calls)
	}
}

func TestPristineAppModeFallsThroughWhenTheQueryFails(t *testing.T) {
	if runtime.GOOS != "darwin" {
		t.Skip("APFS Finder corrections are macOS-only")
	}
	t.Setenv("PRISTINE_APP_MODE", "1")
	calls := stubStartupDiskQuery(t, "garbage")

	total := uint64(494384795648)
	rawFree := uint64(69365837824)
	used, _, purgeable := correctAPFSDiskUsage("/", total, total-rawFree, rawFree)
	if used != total-rawFree || purgeable != 0 {
		t.Fatalf("used, purgeable = %d, %d; want the statfs figures %d, 0", used, purgeable, total-rawFree)
	}
	for _, call := range *calls {
		if strings.Contains(call, "Finder") {
			t.Fatalf("app mode fell back to Finder: %q", call)
		}
	}
}

func TestPristineAppModeKeepsTheTestModeGuard(t *testing.T) {
	t.Setenv("PRISTINE_APP_MODE", "1")
	calls := stubStartupDiskQuery(t, "79087898845,494384795648")
	t.Setenv("MOLE_TEST_NO_AUTH", "1")

	if _, _, err := pristineStartupDiskFreeBytes(); err == nil {
		t.Fatal("want an error under MOLE_TEST_NO_AUTH")
	}
	if len(*calls) != 0 {
		t.Fatalf("calls = %q, want none in test mode", *calls)
	}
}

// Outside app mode (Mole's own `mo status`) upstream's Finder query is kept.
func TestPristineOutsideAppModeKeepsUpstreamFinderQuery(t *testing.T) {
	t.Setenv("PRISTINE_APP_MODE", "")
	calls := stubStartupDiskQuery(t, "78472040669, 494384795648")

	free, total, err := pristineStartupDiskFreeBytes()
	if err != nil || free != 78472040669 || total != 494384795648 {
		t.Fatalf("got %d, %d, %v", free, total, err)
	}
	if len(*calls) != 1 || !strings.Contains((*calls)[0], `tell application "Finder"`) {
		t.Fatalf("calls = %q, want upstream's Finder query", *calls)
	}
}

// Runs the real Foundation query: no Apple Event, so it is safe anywhere.
// Skipped where test mode forbids osascript (scripts/test.sh).
func TestPristineVolumeCapacityScriptRunsOnThisMac(t *testing.T) {
	if runtime.GOOS != "darwin" {
		t.Skip("macOS only")
	}
	if authPromptsDisabled() || !commandExists("/usr/bin/osascript") {
		t.Skip("osascript not allowed here")
	}
	t.Setenv("PRISTINE_APP_MODE", "1")
	origCachedAt := finderDiskCachedAt
	t.Cleanup(func() { finderDiskCachedAt = origCachedAt })
	finderDiskCachedAt = time.Time{}

	free, total, err := pristineStartupDiskFreeBytes()
	if err != nil {
		t.Fatalf("query failed: %v", err)
	}
	if total < 1<<30 || free == 0 || free > total {
		t.Fatalf("free, total = %d, %d", free, total)
	}
}
