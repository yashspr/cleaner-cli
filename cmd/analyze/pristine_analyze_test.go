//go:build darwin

// Pristine fork tests for pristine_analyze.go. Fork-only file.

package main

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

func setPristineRefresh(t *testing.T, on bool) {
	t.Helper()
	previous := *pristineRefresh
	*pristineRefresh = on
	t.Cleanup(func() { *pristineRefresh = previous })
}

func TestPristineOverviewRowTimeoutIsLongerOnlyForUserLibrary(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)

	if got := pristineOverviewRowTimeout(filepath.Join(home, "Library")); got != pristineLibraryDuTimeout {
		t.Fatalf("User Library: got %v, want %v", got, pristineLibraryDuTimeout)
	}
	if got := pristineOverviewRowTimeout(filepath.Join(home, "Library") + "/"); got != pristineLibraryDuTimeout {
		t.Fatalf("User Library with a trailing slash: got %v, want %v", got, pristineLibraryDuTimeout)
	}
	for _, path := range []string{home, filepath.Join(home, "Library", "Caches"), "/Library", "/Applications"} {
		if got := pristineOverviewRowTimeout(path); got != duTimeout {
			t.Fatalf("%s: got %v, want upstream %v", path, got, duTimeout)
		}
	}
	// The du inside a row must be allowed at least as long as the row, or
	// the longer row deadline does nothing.
	if overviewDuTimeout < pristineLibraryDuTimeout {
		t.Fatalf("overviewDuTimeout %v is shorter than the Library row's %v", overviewDuTimeout, pristineLibraryDuTimeout)
	}
}

// End to end through the --json overview: a User Library whose du outlasts
// upstream's row limit still gets its size, and any other row doesn't.
func TestPristineJSONOverviewGivesUserLibraryItsLongerBound(t *testing.T) {
	library := useSlowDu(t, 100*time.Millisecond, 10*time.Second)
	resetOverviewSnapshotForTest()
	t.Cleanup(resetOverviewSnapshotForTest)

	result := performOverviewScanForJSONWithEntries("/", nil, []dirEntry{{
		Name: "Library", Path: library, IsDir: true, Size: -1,
	}})
	if result.TotalSize != slowDuKB*1024 {
		t.Fatalf("User Library row: total = %d; want %d", result.TotalSize, slowDuKB*1024)
	}

	other := filepath.Join(filepath.Dir(library), "Other")
	if err := os.Mkdir(other, 0o755); err != nil {
		t.Fatal(err)
	}
	result = performOverviewScanForJSONWithEntries("/", nil, []dirEntry{{
		Name: "Other", Path: other, IsDir: true, Size: -1,
	}})
	if result.TotalSize != 0 {
		t.Fatalf("other row: total = %d; want no size past upstream's limit", result.TotalSize)
	}
}

func TestPristineMeasureOverviewSizeMeasuresUserLibrary(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	resetOverviewSnapshotForTest()
	t.Cleanup(resetOverviewSnapshotForTest)
	library := filepath.Join(home, "Library")
	writeFileWithSize(t, filepath.Join(library, "Caches", "cache.dat"), 64*1024)

	size, err := pristineMeasureOverviewSize(context.Background(), library)
	if err != nil {
		t.Fatalf("pristineMeasureOverviewSize: %v", err)
	}
	if size < 64*1024 {
		t.Fatalf("expected the Library's bytes, got %d", size)
	}
}

func TestPristineRefreshSkipsStoredOverviewSize(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	resetOverviewSnapshotForTest()
	t.Cleanup(resetOverviewSnapshotForTest)
	target := filepath.Join(home, "Applications")
	writeFileWithSize(t, filepath.Join(target, "app.dat"), 4096)
	if err := storeOverviewMeasurement(target, 12345, false); err != nil {
		t.Fatalf("storeOverviewMeasurement: %v", err)
	}

	setPristineRefresh(t, false)
	if size, _, err := pristineCachedOverviewMeasurement(target); err != nil || size != 12345 {
		t.Fatalf("without --refresh: got %d, %v; want the stored 12345", size, err)
	}
	setPristineRefresh(t, true)
	if size, _, err := pristineCachedOverviewMeasurement(target); err == nil {
		t.Fatalf("with --refresh: got stored size %d, want a miss", size)
	}
}

func TestPristineRefreshRescansDirectoryInsteadOfReusingFolderCache(t *testing.T) {
	home := scanHome(t)
	t.Setenv("HOME", home)
	root := filepath.Join(home, "root")
	sub := filepath.Join(root, "sub")
	writeFileWithSize(t, filepath.Join(sub, "file.dat"), 4096)
	// A stored result for sub that no longer matches it: sub's own listing is
	// unchanged, so upstream's change check accepts it.
	if err := saveCacheToDisk(sub, scanResult{TotalSize: 1 << 30, TotalFiles: 1}); err != nil {
		t.Fatalf("saveCacheToDisk: %v", err)
	}

	scan := func() int64 {
		var files, dirs, bytes int64
		current := &atomic.Value{}
		current.Store("")
		result, err := pristineScanDirectoryForJSON(context.Background(), root, &files, &dirs, &bytes, current)
		if err != nil {
			t.Fatalf("pristineScanDirectoryForJSON: %v", err)
		}
		return result.TotalSize
	}

	setPristineRefresh(t, false)
	if got := scan(); got < 1<<30 {
		t.Fatalf("without --refresh: expected the stored folder size to be reused, got %d", got)
	}
	setPristineRefresh(t, true)
	if got := scan(); got >= 1<<20 {
		t.Fatalf("with --refresh: expected the folder to be measured again, got %d", got)
	}
}

// Merge guard: the --json overview row deadline goes through
// pristineOverviewRowTimeout, or the User Library row silently returns to
// upstream's 30 s. If an upstream merge moves the row deadline, route the new
// one (a "// pristine-fork" hook line).
func TestPristineOverviewRowDeadlineIsHooked(t *testing.T) {
	source, err := os.ReadFile("json.go")
	if err != nil {
		t.Fatalf("read json.go: %v", err)
	}
	text := string(source)
	if n := strings.Count(text, "WithTimeout(context.Background(), duTimeout)"); n != 0 {
		t.Fatalf("json.go has %d row deadline(s) not routed through pristineOverviewRowTimeout", n)
	}
	if n := strings.Count(text, "pristineOverviewRowTimeout(item.Path)"); n != 1 {
		t.Fatalf("expected the 1 hooked row deadline in json.go, found %d", n)
	}
	if n := strings.Count(text, "pristineMeasureOverviewSize(ctx, item.Path)"); n != 1 {
		t.Fatalf("expected the overview row to be measured through pristineMeasureOverviewSize with its deadline, found %d", n)
	}
}

// du exits 1 when one folder can't be read for a reason other than permission
// (a File Provider folder answers "Resource deadlock avoided"); the Library's
// size is still stored so the next overview doesn't measure it again.
func TestPristineUserLibraryWithUnreadableCloudFolderIsStored(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	resetOverviewSnapshotForTest()
	t.Cleanup(resetOverviewSnapshotForTest)
	library := filepath.Join(home, "Library")
	writeFileWithSize(t, filepath.Join(library, "Caches", "cache.dat"), 4096)

	binDir := t.TempDir()
	stub := "#!/bin/sh\n" +
		"for operand; do :; done\n" +
		"printf 'du: %s/CloudStorage/Drive: Resource deadlock avoided\\n' \"$operand\" >&2\n" +
		"printf '2048\\t%s\\n' \"$operand\"\n" +
		"exit 1\n"
	if err := os.WriteFile(filepath.Join(binDir, "du"), []byte(stub), 0o755); err != nil {
		t.Fatalf("write du stub: %v", err)
	}
	useDuStub(t, filepath.Join(binDir, "du"))

	size, err := pristineMeasureOverviewSize(context.Background(), library)
	if size != 2048*1024 || err == nil {
		t.Fatalf("got %d, %v; want 2 MB with the du failure kept", size, err)
	}
	stored, state, err := loadStoredOverviewMeasurement(library)
	if err != nil || stored != 2048*1024 || state != scanPartial {
		t.Fatalf("stored: got %d, %v, %v; want 2 MB, partial", stored, state, err)
	}

	// Other rows keep upstream's rule: a non-permission failure isn't stored.
	other := filepath.Join(home, "Other")
	writeFileWithSize(t, filepath.Join(other, "file.dat"), 4096)
	if _, err := pristineMeasureOverviewSize(context.Background(), other); err == nil {
		t.Fatalf("expected the du failure for %s", other)
	}
	if _, _, err := loadStoredOverviewMeasurement(other); err == nil {
		t.Fatalf("expected no stored size for %s", other)
	}
}
