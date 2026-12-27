package regions

import (
	"context"
	"fmt"
	"log"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"

	"github.com/pocketbase/pocketbase/core"
)

// worldMaxZoom is the highest zoom level of the world archive.
const worldMaxZoom = 6

// invalidWorldSwitchWarning makes an unreadable REGION_ARCHIVE_WORLD value
// show up in the log once instead of on every build pass.
var invalidWorldSwitchWarning sync.Once

// worldArchiveEnabled reports whether this server builds the world archive.
// REGION_ARCHIVE_WORLD turns it off with a false value, "off" or "no"; unset,
// empty and unreadable values leave it on. Serving an existing archive does not
// depend on it.
func worldArchiveEnabled() bool {
	value := strings.TrimSpace(os.Getenv("REGION_ARCHIVE_WORLD"))
	if value == "" {
		return true
	}
	switch strings.ToLower(value) {
	case "off", "no":
		return false
	}
	enabled, err := strconv.ParseBool(value)
	if err != nil {
		invalidWorldSwitchWarning.Do(func() {
			log.Printf("[regions] REGION_ARCHIVE_WORLD must be true or false, got %q; building the world archive", value)
		})
		return true
	}
	return enabled
}

// worldArchiveNeeded reports whether a build pass has to build the world
// archive: it is switched on and its file is missing.
func worldArchiveNeeded(app core.App) bool {
	return worldArchiveEnabled() && !archiveFileExists(WorldArchivePath(app))
}

// BuildWorldArchiveInBackground builds the world archive in a goroutine when
// its file is missing and returns at once. It must run after ReconcileArchives,
// which deletes every unfinished build file.
func BuildWorldArchiveInBackground(app core.App) {
	go buildMissingWorldArchive(app)
}

// buildMissingWorldArchive builds the world archive from the newest Protomaps
// daily build unless the file exists. When no daily build answers, the next
// build pass tries again.
func buildMissingWorldArchive(app core.App) {
	defer recoverWorldBuild()

	if !worldArchiveNeeded(app) {
		return
	}
	_, url, ok := ValidProtomapsDateAndURL()
	if !ok {
		log.Printf("[regions] no Protomaps daily build found in the last %d days, the next build pass tries the world archive again", protomapsLookbackDays)
		return
	}
	buildWorldArchive(app, url)
}

// buildWorldArchive extracts the whole world up to worldMaxZoom from url, a
// Protomaps daily-build URL, and moves the result into place once the extract
// has finished. A build that is already running is waited for, not repeated, and
// a failed one is not tried again by the caller that waited.
func buildWorldArchive(app core.App, url string) {
	defer recoverWorldBuild()

	inFlightMu.Lock()
	if wg, ok := inFlight[worldArchiveDir]; ok {
		inFlightMu.Unlock()
		wg.Wait()
		return
	}
	wg := &sync.WaitGroup{}
	wg.Add(1)
	inFlight[worldArchiveDir] = wg
	inFlightMu.Unlock()

	defer func() {
		wg.Done()
		inFlightMu.Lock()
		delete(inFlight, worldArchiveDir)
		inFlightMu.Unlock()
	}()

	final := WorldArchivePath(app)
	if archiveFileExists(final) {
		return
	}
	tmp := final + ".building"

	if err := os.MkdirAll(filepath.Dir(final), 0755); err != nil {
		log.Printf("[regions] world archive build failed: %v", err)
		return
	}

	log.Printf("[regions] building the world archive from %s", url)

	ctx, cancel := context.WithTimeout(context.Background(), regionExtractTimeout())
	defer cancel()

	cmd := exec.CommandContext(ctx, "pmtiles", "extract",
		url,
		tmp,
		fmt.Sprintf("--maxzoom=%d", worldMaxZoom),
	)
	if err := runExtract(cmd, "the world archive"); err != nil {
		os.Remove(tmp)
		log.Printf("[regions] world archive build failed: %v", err)
		return
	}

	if err := syncFile(tmp); err != nil {
		os.Remove(tmp)
		log.Printf("[regions] world archive build failed: %v", err)
		return
	}

	info, err := os.Stat(tmp)
	if err != nil {
		os.Remove(tmp)
		log.Printf("[regions] world archive build failed: %v", err)
		return
	}

	if err := os.Rename(tmp, final); err != nil {
		os.Remove(tmp)
		log.Printf("[regions] world archive build failed: %v", err)
		return
	}

	log.Printf("[regions] world archive ready (%d bytes)", info.Size())
}

// syncFile flushes the file at path to disk. The world archive is never
// rebuilt once it exists, so a rename that survives a power loss must not point
// at data that did not.
func syncFile(path string) error {
	file, err := os.OpenFile(path, os.O_RDWR, 0)
	if err != nil {
		return err
	}
	syncErr := file.Sync()
	closeErr := file.Close()
	if syncErr != nil {
		return syncErr
	}
	return closeErr
}

// recoverWorldBuild turns a panic in a world archive build into a log line. It
// has to be deferred directly, because recover only works there.
func recoverWorldBuild() {
	if rec := recover(); rec != nil {
		log.Printf("[regions] recovered from panic building the world archive: %v", rec)
	}
}
