package regions

import (
	"bytes"
	"context"
	"fmt"
	"log"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"time"

	dbx "github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

const (
	// regionVectorMaxZoom mirrors the per-cell tile generator's vector
	// maxzoom (14) — kept in lockstep intentionally, but declared as a local,
	// parallel-path constant rather than a shared import.
	regionVectorMaxZoom = 14

	// regionDemMaxZoom mirrors the per-cell tile generator's DEM maxzoom
	// (12) — must stay in lockstep with that constant and the Dart
	// offline_style_rewriter.dart `_offlineDemMaxZoom` constant.
	regionDemMaxZoom = 12

	// mapterhornSource is Mapterhorn's downloadable global DEM pmtiles
	// archive. Mirrors the per-cell tile generator's own constant — a local,
	// parallel-path copy, not a shared import.
	mapterhornSource = "https://download.mapterhorn.com/planet.pmtiles"

	// extractOutputTail is how much pmtiles output is kept for the log when an
	// extract fails.
	extractOutputTail = 4 << 10
)

var (
	// inFlightMu / inFlight dedupe concurrent builds of the same region,
	// keyed by region id (regions.path) — mirrors the per-cell generator's
	// in-flight guard, re-keyed for region-scale builds.
	inFlightMu sync.Mutex
	inFlight   = map[string]*sync.WaitGroup{}

	// syncMu / syncRunning guard against two full BuildAll passes running
	// at once — whether cron-vs-cron (a slow prior run still going when the
	// next scheduled tick fires), cron-vs-manual, or manual-vs-manual (an
	// admin double-clicking "Sync now"). This is a coarser guard than
	// inFlight above: inFlight already dedupes concurrent work on any single
	// region, but two overlapping BuildAll loops would otherwise still both
	// iterate the full leaf list and contend/wait on every in-flight region
	// for no benefit, and there'd be no single "is a sync running" signal
	// for the admin UI to poll.
	syncMu      sync.Mutex
	syncRunning bool
)

// TryStartSync atomically claims the single global "a BuildAll pass is
// running" slot, returning false (claiming nothing) if one is already
// running. Callers that get true MUST call FinishSync when done (typically
// via defer), including on the goroutine driving a BuildAllLocked call.
func TryStartSync() bool {
	syncMu.Lock()
	defer syncMu.Unlock()
	if syncRunning {
		return false
	}
	syncRunning = true
	return true
}

// FinishSync releases the slot claimed by a prior successful TryStartSync.
func FinishSync() {
	syncMu.Lock()
	syncRunning = false
	syncMu.Unlock()
}

// SyncRunning reports whether a BuildAll pass (cron-triggered or manually
// triggered via the admin "Sync now" button) is currently in progress.
func SyncRunning() bool {
	syncMu.Lock()
	defer syncMu.Unlock()
	return syncRunning
}

// regionExtractTimeout bounds each region-scale pmtiles extract subprocess.
// It is intentionally distinct from (and longer than) the per-cell
// generator's extractTimeout (5m, tuned for 0.5° grid cells) — a region bbox
// can cover a metro area or an entire state, which needs much more time.
// Overridable via REGION_ARCHIVE_EXTRACT_TIMEOUT (a Go duration string,
// e.g. "45m"); defaults to 30 minutes when unset, unparseable or not positive.
func regionExtractTimeout() time.Duration {
	if v := os.Getenv("REGION_ARCHIVE_EXTRACT_TIMEOUT"); v != "" {
		if d, err := time.ParseDuration(v); err == nil && d > 0 {
			return d
		}
	}
	return 30 * time.Minute
}

// BuildAll is the cron entrypoint: it claims the sync slot (skipping this
// invocation entirely, logged, if one is already running — see syncRunning)
// and runs BuildAllLocked. This must never panic or block the cron.
func BuildAll(app core.App) {
	if !TryStartSync() {
		log.Printf("[regions] BuildAll already in progress, skipping this invocation")
		return
	}
	defer FinishSync()
	BuildAllLocked(app)
}

// BuildAllLocked queries the seeded `regions` table for every enabled leaf
// and pre-builds each region's vector + DEM archives, one
// region fully completing before the next starts (bounds subprocess
// concurrency to 1). A query error or a single region's build failure is
// logged and never aborts the whole pass. The Protomaps daily build is
// resolved once per pass rather than once per region. A pass can run for hours,
// so each leaf is read again right before its build: one that was disabled or
// deleted in the meantime is skipped. When no build answers within the
// lookback window, the pass stops before touching any region and the next pass
// tries again.
//
// The pass starts with the world archive when its file is missing, whether or
// not a region is enabled. That build does not use the sync slot but its own
// in-flight entry: a pass that meets a running build, such as the one at
// startup, waits for it and then builds the regions. A failed world build is
// not repeated within the pass and does not stop the regions.
//
// Callers MUST already hold the sync slot (via a successful TryStartSync,
// released with FinishSync) — this function does not claim it itself, so
// that a caller driving it from a goroutine (the manual "Sync now" HTTP
// route) can claim the slot synchronously and answer its request
// immediately with whether a sync actually started, before the goroutine
// (and thus this function) has even begun running.
func BuildAllLocked(app core.App) {
	needWorld := worldArchiveNeeded(app)

	leafRecords, err := app.FindAllRecords("regions",
		dbx.NewExp("kind = {:kind} AND enabled = {:enabled}",
			dbx.Params{"kind": "leaf", "enabled": true}),
	)
	if err != nil {
		log.Printf("[regions] failed to query enabled leaf regions: %v", err)
		leafRecords = nil
	}

	if len(leafRecords) == 0 && !needWorld {
		return
	}

	date, url, ok := ValidProtomapsDateAndURL()
	if !ok {
		log.Printf("[regions] no Protomaps daily build found in the last %d days, skipping this pass", protomapsLookbackDays)
		return
	}
	if needWorld {
		buildWorldArchive(app, url)
	}
	for _, snapshot := range leafRecords {
		path := snapshot.GetString("path")
		record, err := findEnabledLeaf(app, path)
		if err != nil {
			log.Printf("[regions] skipping region %s, it is no longer enabled: %v", path, err)
			continue
		}
		buildRegionSafely(app, record, date, url)
	}
}

// findEnabledLeaf returns the current record of an enabled leaf. Regions are
// looked up by path because their record ids change on every re-seed.
func findEnabledLeaf(app core.App, path string) (*core.Record, error) {
	return app.FindFirstRecordByFilter("regions",
		"path = {:path} && kind = 'leaf' && enabled = true",
		dbx.Params{"path": path})
}

// buildRegionSafely wraps buildRegion with a recover so a single region's
// unexpected panic can never abort BuildAll's loop over the remaining
// regions.
func buildRegionSafely(app core.App, record *core.Record, date, url string) {
	regionID := record.GetString("path")
	defer func() {
		if rec := recover(); rec != nil {
			log.Printf("[regions] recovered from panic building region %s: %v", regionID, rec)
		}
	}()
	buildRegion(app, record, date, url)
}

// buildRegion pre-builds one region's vector and, best-effort, DEM archive.
// Concurrent builds of the same region id are deduped via the package-level
// in-flight guard. regionID is the leaf's materialized `path`
// (A2 — the provably-unique key across the seeded catalog, unlike
// comaps_id).
func buildRegion(app core.App, record *core.Record, date, url string) {
	regionID := record.GetString("path")
	name := record.GetString("name")

	inFlightMu.Lock()
	if wg, ok := inFlight[regionID]; ok {
		inFlightMu.Unlock()
		wg.Wait()
		return
	}
	wg := &sync.WaitGroup{}
	wg.Add(1)
	inFlight[regionID] = wg
	inFlightMu.Unlock()

	defer func() {
		wg.Done()
		inFlightMu.Lock()
		delete(inFlight, regionID)
		inFlightMu.Unlock()
	}()

	// Geometry resolves before anything else, because the bbox lives in
	// region_geometry rather than on the regions record and a build needs both.
	//
	// Resolving up front also runs ahead of the !needsVector && !needsDem
	// early return below, which is what makes a deleted or corrupted
	// region_geometry row heal on the very next cron run even when nothing
	// else needed rebuilding. The accepted cost: a region whose
	// geometry row was destroyed costs one upstream request on the next run.
	// The preserved property: a well-formed cached row still costs zero
	// network (ResolveGeometry returns it with no fetch).
	//
	// Only a failed refetch reaches the error path — this is the last
	// resort, after ResolveGeometry has already attempted the self-heal. A
	// region that has never built gets a row without bounds to carry the
	// error; a later successful resolve fills them in through the
	// configChanged check below. Neither archive can be built, so a DEM that
	// does not exist yet fails too; one that exists has nothing to report, and
	// would keep the message forever because it is not rebuilt.
	geometry, bbox, err := ResolveGeometry(app, record)
	if err != nil {
		archive, findErr := findOrCreateRegionRecord(app, regionID, name, [4]float64{})
		if findErr != nil {
			log.Printf("[regions] failed to resolve geometry for region %s (no archive record to mark): %v (%v)", regionID, err, findErr)
			return
		}
		failure := fmt.Errorf("resolve geometry for region %s: %w", regionID, err)
		setVectorError(app, archive, regionID, failure)
		if !archiveFileExists(RegionDemPath(app, regionID)) {
			setDemError(app, archive, regionID, failure)
		}
		return
	}

	archive, err := findOrCreateRegionRecord(app, regionID, name, bbox)
	if err != nil {
		log.Printf("[regions] failed to find/create region_archives record for %s: %v", regionID, err)
		return
	}

	// A seed-catalog-refresh bbox change invalidates both the cached vector
	// staleness comparison and the DEM's "build once" guarantee —
	// detect it once up front and persist the new bbox before building.
	// Re-keyed to the seeded catalog's bbox per A4 (keep the check, do not
	// delete it).
	configChanged := bboxChanged(bbox,
		archive.GetFloat("min_lon"), archive.GetFloat("min_lat"),
		archive.GetFloat("max_lon"), archive.GetFloat("max_lat"),
	)
	if configChanged {
		archive.Set("min_lon", bbox[0])
		archive.Set("min_lat", bbox[1])
		archive.Set("max_lon", bbox[2])
		archive.Set("max_lat", bbox[3])
		archive.Set("name", name)
		if err := app.Save(archive); err != nil {
			log.Printf("[regions] failed to persist updated bbox for region %s: %v", regionID, err)
		}
	}

	// The file checks catch an archive deleted from disk: the row alone still
	// looks built, but the listing no longer advertises a download for it.
	needsVector := configChanged || !archiveFileExists(RegionArchivePath(app, regionID)) ||
		needsVectorRebuild(archive.GetString("vector_built_date"), date, rebuildDays())

	// DEM builds once and never auto-rebuilds unless the catalog bbox
	// changed or the file is gone — Mapterhorn's source has no date-stamped
	// URL to compare against.
	needsDem := archive.GetString("dem_status") != "ready" || configChanged ||
		!archiveFileExists(RegionDemPath(app, regionID))

	if !needsVector && !needsDem {
		return
	}

	// A first build's row says "building" until something reports otherwise,
	// so a failure here has to reach it too.
	setPreparationError := func(err error) {
		if needsVector {
			setVectorError(app, archive, regionID, err)
		}
		if needsDem {
			setDemError(app, archive, regionID, err)
		}
	}

	if err := os.MkdirAll(filepath.Join(CacheDir(app), regionID), 0755); err != nil {
		setPreparationError(fmt.Errorf("could not create the archive directory for region %s: %w", regionID, err))
		return
	}

	polyPath, err := writePolygonTempFile(geometry)
	if err != nil {
		setPreparationError(fmt.Errorf("could not write the polygon file for region %s: %w", regionID, err))
		return
	}
	defer os.Remove(polyPath)

	if needsVector {
		buildVector(app, archive, regionID, polyPath, url, date)
	}
	if needsDem {
		// The vector extract can take as long as the timeout allows.
		if _, err := findEnabledLeaf(app, regionID); err != nil {
			log.Printf("[regions] skipping DEM of region %s, it is no longer enabled: %v", regionID, err)
			return
		}
		buildDem(app, archive, regionID, polyPath)
	}
}

// runExtract runs a pmtiles extract with its output kept out of the log, where
// its progress bar would write thousands of lines. Only the last line of a
// failed run is logged. It stays out of the stored error, which signed-in users
// can read.
func runExtract(cmd *exec.Cmd, label string) error {
	output := &tailBuffer{}
	cmd.Stdout = output
	cmd.Stderr = output
	cmd.WaitDelay = 10 * time.Second

	err := cmd.Run()
	if err != nil {
		if line := output.lastLine(); line != "" {
			log.Printf("[regions] pmtiles output for %s: %s", label, line)
		}
	}
	return err
}

// tailBuffer keeps the last extractOutputTail bytes written to it.
type tailBuffer struct {
	data []byte
}

func (b *tailBuffer) Write(p []byte) (int, error) {
	b.data = append(b.data, p...)
	if excess := len(b.data) - extractOutputTail; excess > 0 {
		b.data = b.data[excess:]
	}
	return len(p), nil
}

// lastLine returns the last non-empty line. A progress bar redraws its line
// with carriage returns, so those end a line too.
func (b *tailBuffer) lastLine() string {
	lines := bytes.FieldsFunc(b.data, func(r rune) bool { return r == '\n' || r == '\r' })
	for i := len(lines) - 1; i >= 0; i-- {
		if line := strings.TrimSpace(string(lines[i])); line != "" {
			return line
		}
	}
	return ""
}

// findRegionArchiveRecord returns the existing region_archives record for
// regionID, or (nil, nil) when the region has never been built.
func findRegionArchiveRecord(app core.App, regionID string) (*core.Record, error) {
	records, err := app.FindAllRecords("region_archives",
		dbx.NewExp("path = {:path}", dbx.Params{"path": regionID}),
	)
	if err != nil {
		return nil, err
	}
	if len(records) == 0 {
		return nil, nil
	}
	return records[0], nil
}

// findOrCreateRegionRecord finds the region_archives record for regionID,
// creating one (status/dem_status "building") if none exists yet. Mirrors
// the per-cell generator's findOrCreateRecord shape. regionID is a
// regions.path value, stored in the region_archives.path field.
//
// bbox is the one resolved from region_geometry via ResolveGeometry (it does
// not live on the regions record), or all zeros when that failed and the record
// only carries the error. The bounds are optional for that reason.
func findOrCreateRegionRecord(app core.App, regionID, name string, bbox [4]float64) (*core.Record, error) {
	collection, err := app.FindCollectionByNameOrId("region_archives")
	if err != nil {
		return nil, fmt.Errorf("region_archives collection not found: %w", err)
	}

	existing, err := findRegionArchiveRecord(app, regionID)
	if err != nil {
		return nil, err
	}
	if existing != nil {
		return existing, nil
	}

	record := core.NewRecord(collection)
	record.Set("path", regionID)
	record.Set("name", name)
	record.Set("status", "building")
	record.Set("dem_status", "building")
	record.Set("min_lon", bbox[0])
	record.Set("min_lat", bbox[1])
	record.Set("max_lon", bbox[2])
	record.Set("max_lat", bbox[3])

	if err := app.Save(record); err != nil {
		return nil, err
	}

	return record, nil
}

// buildVector extracts region regionID's vector archive at
// regionVectorMaxZoom from url (a Protomaps daily-build URL) to a temp path,
// then atomically renames it into place on success (an already-ready
// region keeps serving its current file for the entire rebuild — status
// only ever flips to "building" here when there is no existing ready file to
// protect). Clips to the region's canonical polygon (polyPath)
// rather than its bounding box.
func buildVector(app core.App, archive *core.Record, regionID, polyPath, url, date string) {
	final := RegionArchivePath(app, regionID)
	tmp := final + ".building"

	if _, err := os.Stat(final); err != nil {
		archive.Set("status", "building")
		if err := app.Save(archive); err != nil {
			log.Printf("[regions] failed to mark region %s vector building: %v", regionID, err)
		}
	}

	log.Printf("[regions] building vector archive for region %s (region=%s)", regionID, polyPath)

	ctx, cancel := context.WithTimeout(context.Background(), regionExtractTimeout())
	defer cancel()

	cmd := exec.CommandContext(ctx, "pmtiles", "extract",
		url,
		tmp,
		"--region="+polyPath,
		fmt.Sprintf("--maxzoom=%d", regionVectorMaxZoom),
	)

	if err := runExtract(cmd, "region "+regionID); err != nil {
		os.Remove(tmp)
		setVectorError(app, archive, regionID, fmt.Errorf("pmtiles extract (vector) failed for region %s: %w", regionID, err))
		return
	}

	fi, err := os.Stat(tmp)
	if err != nil {
		setVectorError(app, archive, regionID, fmt.Errorf("could not stat vector output for region %s: %w", regionID, err))
		return
	}

	if err := os.Rename(tmp, final); err != nil {
		setVectorError(app, archive, regionID, fmt.Errorf("could not promote vector archive for region %s: %w", regionID, err))
		return
	}

	archive.Set("status", "ready")
	archive.Set("vector_size_bytes", fi.Size())
	archive.Set("vector_built_date", date)
	archive.Set("error_message", "")
	if err := app.Save(archive); err != nil {
		log.Printf("[regions] failed to save vector-ready record for region %s: %v", regionID, err)
		return
	}

	log.Printf("[regions] vector archive for region %s ready (%d bytes)", regionID, fi.Size())
}

// buildDem extracts region regionID's DEM archive at regionDemMaxZoom from
// mapterhornSource, same temp-path + atomic-rename discipline as
// buildVector. DEM is best-effort: it never returns an error and
// never blocks or affects the vector build's result — mirrors the per-cell
// generator's generateDemCell. Clips to the region's canonical polygon
// (polyPath) rather than its bounding box.
func buildDem(app core.App, archive *core.Record, regionID, polyPath string) {
	final := RegionDemPath(app, regionID)
	tmp := final + ".building"

	if _, err := os.Stat(final); err != nil {
		archive.Set("dem_status", "building")
		if err := app.Save(archive); err != nil {
			log.Printf("[regions] failed to mark region %s DEM building: %v", regionID, err)
		}
	}

	log.Printf("[regions] building DEM archive for region %s (region=%s)", regionID, polyPath)

	ctx, cancel := context.WithTimeout(context.Background(), regionExtractTimeout())
	defer cancel()

	cmd := exec.CommandContext(ctx, "pmtiles", "extract",
		mapterhornSource,
		tmp,
		"--region="+polyPath,
		fmt.Sprintf("--maxzoom=%d", regionDemMaxZoom),
	)

	if err := runExtract(cmd, "region "+regionID); err != nil {
		os.Remove(tmp)
		setDemError(app, archive, regionID, fmt.Errorf("pmtiles extract (DEM) failed for region %s: %w", regionID, err))
		return
	}

	fi, err := os.Stat(tmp)
	if err != nil {
		setDemError(app, archive, regionID, fmt.Errorf("could not stat DEM output for region %s: %w", regionID, err))
		return
	}

	if err := os.Rename(tmp, final); err != nil {
		setDemError(app, archive, regionID, fmt.Errorf("could not promote DEM archive for region %s: %w", regionID, err))
		return
	}

	archive.Set("dem_status", "ready")
	archive.Set("dem_size_bytes", fi.Size())
	archive.Set("dem_error_message", "")
	if err := app.Save(archive); err != nil {
		log.Printf("[regions] failed to save DEM-ready record for region %s: %v", regionID, err)
		return
	}

	log.Printf("[regions] DEM archive for region %s ready (%d bytes)", regionID, fi.Size())
}

// setVectorError records a failed vector build. When a previous archive is
// still on disk the region stays "ready" so clients keep downloading it; the
// failure is only recorded in error_message. Without one the region is marked
// "error".
func setVectorError(app core.App, record *core.Record, regionID string, err error) {
	log.Printf("[regions] %v", err)
	if !archiveFileExists(RegionArchivePath(app, regionID)) {
		record.Set("status", "error")
	}
	record.Set("error_message", err.Error())
	if saveErr := app.Save(record); saveErr != nil {
		log.Printf("[regions] failed to save vector error for region %s: %v", regionID, saveErr)
	}
}

// setDemError is setVectorError for the DEM archive.
func setDemError(app core.App, record *core.Record, regionID string, err error) {
	log.Printf("[regions] %v", err)
	if !archiveFileExists(RegionDemPath(app, regionID)) {
		record.Set("dem_status", "error")
	}
	record.Set("dem_error_message", err.Error())
	if saveErr := app.Save(record); saveErr != nil {
		log.Printf("[regions] failed to save DEM error for region %s: %v", regionID, saveErr)
	}
}
