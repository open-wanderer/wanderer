package trackfile

import (
	"context"
	"errors"
	"fmt"
	"log"
	"time"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"

	"pocketbase/gpx"
	"pocketbase/services/gpxfile"
)

// Write derives the track of r from the gpx stored on this instance and writes
// it as a compare-and-set: the file is uploaded first, then one UPDATE sets
// track and track_version only while id, gpx, track and elevation_dem still
// hold the values that were read. When no row matches, a save changed the record meanwhile; the
// uploaded object is deleted and Skipped is returned, so the newer writer wins.
//
// The UPDATE only sees saves that were written before it. A whole-record save
// of a copy loaded earlier writes the old track and version back; Apply then
// writes a fresh track in that same save, and the object uploaded here stays
// in storage unreferenced, which is accepted.
//
// No hooks run, so no federation activity is sent, nothing is written to the
// search index and `updated` does not change. A whole-record save is not an
// option for a pass that can run for an hour: it could undo an edit made after
// the record was loaded. Saves go through Apply; only the backfill uses Write.
//
// A gpx without a usable track, or one over the GeoJSON cap, gets track "" and
// the current version (Terminal), so the pass does not read it again. A storage
// failure returns Failed and leaves the version alone, so the next start
// retries it.
//
// The backfill never calls Valhalla, so it never changes a record's terrain
// state. A row with elevation_dem keeps it and its elevation_gain and
// elevation_loss, and its rewritten track carries the heights of the file or
// none. file_has_elevation is written from the file. elevation_dem is part of
// the compare-and-set, so a correction or reset that lands during the pass wins.
func Write(app core.App, r *core.Record) (Outcome, error) {
	gpxName := r.GetString("gpx")
	if gpxName == "" || r.Collection().Fields.GetByName("track") == nil {
		return Skipped, nil
	}
	oldTrack := r.GetString("track")
	fields := r.Collection().Fields
	hasDem := fields.GetByName("elevation_dem") != nil
	dem := hasDem && r.GetBool("elevation_dem")
	hasFileFlag := fields.GetByName("file_has_elevation") != nil

	p, err := gpxfile.Load(app, r, "")
	if p == nil {
		return Failed, fmt.Errorf("read gpx: %w", err)
	}

	var (
		file    *filesystem.File
		outcome = Terminal
	)
	if err == nil && p.Result != nil {
		file, err = NewFile(p.Result)
		switch {
		case err == nil:
			outcome = Written
		case errors.Is(err, gpx.ErrGeoJSONTooLarge):
			file = nil
		default:
			return Failed, fmt.Errorf("encode track: %w", err)
		}
	}

	fsys, err := app.NewFilesystem()
	if err != nil {
		return Failed, fmt.Errorf("open storage: %w", err)
	}
	defer fsys.Close()

	newName := ""
	if file != nil {
		newName = file.Name
		if err := fsys.UploadFile(file, r.BaseFilesPath()+"/"+newName); err != nil {
			return Failed, fmt.Errorf("upload track: %w", err)
		}
	}

	fileHeights := outcome == Written && p.Result.HasElevation
	params := dbx.Params{"track": newName, "track_version": gpx.GeoJSONVersion}
	if hasFileFlag {
		params["file_has_elevation"] = fileHeights
	}
	match := dbx.HashExp{"id": r.Id, "gpx": gpxName, "track": oldTrack}
	if hasDem {
		match["elevation_dem"] = dem
	}
	res, err := app.NonconcurrentDB().Update(
		r.Collection().Name,
		params,
		dbx.And(
			match,
			dbx.NewExp("COALESCE(track_version, 0) < {:v}", dbx.Params{"v": gpx.GeoJSONVersion}),
		),
	).Execute()
	var rows int64
	if err == nil {
		rows, err = res.RowsAffected()
	}
	if err != nil || rows == 0 {
		if newName != "" {
			if delErr := fsys.Delete(r.BaseFilesPath() + "/" + newName); delErr != nil {
				app.Logger().Warn("track object not removed", "collection", r.Collection().Name, "id", r.Id, "error", delErr)
			}
		}
		if err != nil {
			return Failed, fmt.Errorf("write track: %w", err)
		}
		return Skipped, nil
	}

	if oldTrack != "" && oldTrack != newName {
		if err := fsys.Delete(r.BaseFilesPath() + "/" + oldTrack); err != nil {
			app.Logger().Warn("previous track object not removed", "collection", r.Collection().Name, "id", r.Id, "error", err)
		}
	}
	r.SetRaw("track", newName)
	r.SetRaw("track_version", gpx.GeoJSONVersion)
	if hasFileFlag {
		r.SetRaw("file_has_elevation", fileHeights)
	}
	return outcome, nil
}

// BackfillOptions tune the pace of Backfill.
type BackfillOptions struct {
	// BatchSize is how many ids one query returns.
	BatchSize int
	// MinPause is the shortest wait after a record.
	MinPause time.Duration
	// PauseFactor times the time a record took is the other candidate wait.
	PauseFactor int
}

// DefaultBackfillOptions is the pace for a Raspberry Pi 5: ids 50 at a time and
// a pause of max(25 ms, 2 x work) after each record, which keeps the pass at
// about a third of one core and follows slow storage.
func DefaultBackfillOptions() BackfillOptions {
	return BackfillOptions{BatchSize: 50, MinPause: 25 * time.Millisecond, PauseFactor: 2}
}

// BackfillStats counts what one Backfill did.
type BackfillStats struct {
	Written, Terminal, Skipped, Failed int
}

// pauseAfter is the wait after a record that took work.
func pauseAfter(work time.Duration, opts BackfillOptions) time.Duration {
	return max(opts.MinPause, time.Duration(opts.PauseFactor)*work)
}

// Backfill gives every trail and summit log whose gpx has no track of the
// current format its track, one record at a time. It selects ids only, without
// opening a file, by a non-empty gpx and a track_version below GeoJSONVersion, so a later
// bump of GeoJSONVersion rewrites old files through the same pass. It makes one
// pass per call and stops early when ctx is cancelled.
//
// It never calls Valhalla and writes through Write only: no hooks, no
// federation activity, no search write, `updated` unchanged.
func Backfill(ctx context.Context, app core.App, opts BackfillOptions) BackfillStats {
	var stats BackfillStats
	batch := opts.BatchSize
	if batch < 1 {
		batch = 1
	}

	for _, name := range []string{"trails", "summit_logs"} {
		collection, err := app.FindCachedCollectionByNameOrId(name)
		if err != nil || collection.Fields.GetByName("track") == nil {
			continue
		}

		last := ""
		for ctx.Err() == nil {
			query := app.DB().Select("id").From(name).
				Where(dbx.NewExp("gpx != '' AND COALESCE(track_version, 0) < {:v}", dbx.Params{"v": gpx.GeoJSONVersion}))
			if last != "" {
				query = query.AndWhere(dbx.NewExp("id > {:last}", dbx.Params{"last": last}))
			}
			var ids []string
			if err := query.OrderBy("id ASC").Limit(int64(batch)).Column(&ids); err != nil {
				log.Printf("backfill track query failed for %s after %q: %v", name, last, err)
				break
			}
			if len(ids) == 0 {
				break
			}

			for _, id := range ids {
				if ctx.Err() != nil {
					return stats
				}
				last = id

				record, err := app.FindRecordById(name, id)
				if err != nil {
					stats.Skipped++
					continue
				}

				started := time.Now()
				outcome, err := Write(app, record)
				elapsed := time.Since(started)
				switch outcome {
				case Written:
					stats.Written++
				case Terminal:
					stats.Terminal++
				case Failed:
					stats.Failed++
					log.Printf("backfill track failed for %s %s (gpx=%q): %v", name, id, record.GetString("gpx"), err)
				default:
					stats.Skipped++
				}

				if pause := pauseAfter(elapsed, opts); pause > 0 {
					timer := time.NewTimer(pause)
					select {
					case <-ctx.Done():
						timer.Stop()
						return stats
					case <-timer.C:
					}
				}
			}
		}
	}
	return stats
}
