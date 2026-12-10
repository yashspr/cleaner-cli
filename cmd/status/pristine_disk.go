// Pristine fork: the startup disk's free space without scripting Finder.
// Fork-only file; see CHANGES-FORK.md.

package main

import (
	"context"
	"errors"
	"fmt"
	"os"
	"strconv"
	"strings"
	"time"
)

// pristineAppMode reports a run started by the `pristine` entrypoint, which
// exports PRISTINE_APP_MODE=1. Such a run sends no Apple Event to Finder:
// macOS asks the user "… wants access to control Finder" for it, and the app
// runs `status --watch` as soon as it opens.
func pristineAppMode() bool {
	return os.Getenv("PRISTINE_APP_MODE") == "1"
}

// pristineVolumeCapacityScript reads the free space Finder shows ("available
// for important usage": free plus purgeable space) and the capacity of the
// startup disk through Foundation, inside osascript's own process. No Apple
// Event is sent, so there is no Automation prompt (upstream resolves Finder
// aliases the same way, lib/clean/app_caches.sh).
const pristineVolumeCapacityScript = `ObjC.import("Foundation");
var keys = [$.NSURLVolumeAvailableCapacityForImportantUsageKey, $.NSURLVolumeTotalCapacityKey];
var values = $.NSURL.fileURLWithPath("/").resourceValuesForKeysError($(keys), null);
if (!values || values.isNil()) throw new Error("no volume values");
keys.map(function (k) { return ObjC.unwrap(values.objectForKey(k)); }).join(",")`

// pristineStartupDiskFreeBytes is getFinderStartupDiskFreeBytes for every
// caller: outside app mode it is that function, unchanged. In app mode it
// returns the same pair, read through Foundation instead of Finder, with the
// same test-mode guard and the same 2-minute cache.
func pristineStartupDiskFreeBytes() (free, total uint64, err error) {
	if !pristineAppMode() {
		return getFinderStartupDiskFreeBytes()
	}
	if authPromptsDisabled() {
		return 0, 0, errors.New("volume capacity query disabled in test mode")
	}

	finderDiskCacheMu.Lock()
	defer finderDiskCacheMu.Unlock()

	if !finderDiskCachedAt.IsZero() && time.Since(finderDiskCachedAt) < diskCacheTTL {
		return finderDiskFree, finderDiskTotal, nil
	}

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()

	out, err := runCmd(ctx, "/usr/bin/osascript", "-l", "JavaScript", "-e", pristineVolumeCapacityScript)
	if err != nil {
		// As upstream: a failure is cached too, so the next calls fall
		// through to the diskutil tier at once instead of waiting again.
		finderDiskCachedAt = time.Now()
		return 0, 0, err
	}

	parts := strings.SplitN(strings.TrimSpace(out), ",", 2)
	if len(parts) != 2 {
		return 0, 0, fmt.Errorf("unexpected volume capacity output: %q", out)
	}
	freeF, err1 := strconv.ParseFloat(strings.TrimSpace(parts[0]), 64)
	totalF, err2 := strconv.ParseFloat(strings.TrimSpace(parts[1]), 64)
	if err1 != nil || err2 != nil || freeF <= 0 || totalF <= 0 {
		return 0, 0, fmt.Errorf("failed to parse volume capacity output: %q", out)
	}

	finderDiskFree = uint64(freeF)
	finderDiskTotal = uint64(totalF)
	finderDiskCachedAt = time.Now()
	return finderDiskFree, finderDiskTotal, nil
}
