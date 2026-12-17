package hooks

import (
	"errors"
	"net/http"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/hook"
	"pocketbase/gpx"
	"pocketbase/services/dem"
	"pocketbase/services/elevation"
	"pocketbase/services/gpxfile"
	"pocketbase/services/gpxmeasure"
	"pocketbase/services/trackfile"
	"pocketbase/util"
)

// elevationSourceField is a request-only field, not a collection field: "dem"
// stores the terrain gain and loss the server measures, "file" the file's own.
// The client sends only this intent, never numbers or flags.
const elevationSourceField = "elevation_source"

// loadedUpdatedKey holds, on a record whose request waited on Valhalla, the
// updated value the request loaded. RefuseChangedAfterTerrainWait compares it
// with the stored row when the record is written.
const loadedUpdatedKey = "__elevation_loaded_updated"

// markTerrainWait makes the save of rec fail with record_changed when another
// save changes the record before rec is written.
func markTerrainWait(rec *core.Record) {
	if !rec.IsNew() {
		rec.Set(loadedUpdatedKey, rec.Original().GetString("updated"))
	}
}

// ValidateGpxHandler rejects an unusable gpx upload with a coded 400 and writes
// the server-measured values into the same save.
//
// Duration, elevation_gain and elevation_loss take the value measured from the
// new file, else the value sent in this request, else 0, never the value stored
// for the previous file. An upload with the stored file's exact bytes is not a
// new file: the stored file is kept and nothing is derived.
//
// A request with elevation_source is measured in that direction and refused
// with a coded error (elevation.APIError) when the measurement fails.
func ValidateGpxHandler() func(e *core.RecordRequestEvent) error {
	return func(e *core.RecordRequestEvent) error {
		rec := e.Record
		has := func(name string) bool { return rec.Collection().Fields.GetByName(name) != nil }

		// The server derives these from the gpx, so client values are discarded.
		for _, name := range []string{"track", "track_version", "elevation_dem", "file_has_elevation"} {
			if has(name) {
				rec.Set(name, rec.Original().GetRaw(name))
			}
		}

		intent, err := elevationIntent(e)
		if err != nil {
			return err
		}

		uploads := rec.GetUnsavedFiles("gpx")
		if len(uploads) > 0 && gpxfile.SameAsStored(e.App, rec) {
			// Clients resend the unchanged file with metadata-only edits. The
			// stored file is kept, so the request leaves gpx alone and the
			// stored values are not measured away.
			rec.Set("gpx", rec.Original().GetString("gpx"))
			uploads = nil
		}
		if len(uploads) > 0 && intent != "" {
			if !elevation.LocalAuthor(e.App, rec) {
				return elevation.Coded(http.StatusUnprocessableEntity, "remote_record")
			}
			if err := refuseDEMInTransaction(e, intent); err != nil {
				return err
			}
		}
		if len(uploads) == 0 {
			staged := false
			if intent != "" {
				var release func()
				if staged, release, err = stageStoredElevation(e, intent); err != nil {
					return err
				}
				if release != nil {
					// Held through the save so no correction runs between the
					// measurement and the write.
					defer release()
				}
			}
			// A client object loaded before a terrain correction (a list
			// selection, a stale tab) must not write the file's numbers back.
			if !staged && has("elevation_dem") && !rec.IsNew() && rec.Original().GetBool("elevation_dem") &&
				rec.GetString("gpx") == rec.Original().GetString("gpx") {
				for _, name := range []string{"elevation_gain", "elevation_loss"} {
					if has(name) {
						rec.Set(name, rec.Original().GetRaw(name))
					}
				}
			}
			// Removing the file resets the geometry but keeps the metrics.
			if !rec.IsNew() && rec.GetString("gpx") != rec.Original().GetString("gpx") && has("polyline") {
				resetGeometry(rec)
				gpxfile.MarkDerived(rec)
			}
			return e.Next()
		}

		p, err := gpxfile.Load(e.App, e.Record, gpxmeasure.FallbackName(uploads[len(uploads)-1].OriginalName))
		if p == nil {
			// A read or configuration failure is a server error, not a field error.
			return err
		}
		if apiErr := gpxmeasure.FieldError(err); apiErr != nil {
			return apiErr
		}
		if errors.Is(err, gpx.ErrNoTrack) {
			if intent != "" {
				return elevation.Coded(http.StatusUnprocessableEntity, "gpx_unusable")
			}
			// The web editor uploads a track-less gpx when the user deletes
			// every anchor; it saves with zeroed metrics and no geometry.
			for _, name := range []string{"distance", "elevation_gain", "elevation_loss", "duration"} {
				if has(name) {
					rec.Set(name, 0)
				}
			}
			if has("polyline") {
				resetGeometry(rec)
			}
			p.Result = nil
			gpxfile.Stash(rec, p)
			gpxfile.MarkDerived(rec)
			return e.Next()
		}
		if err != nil {
			return err
		}

		res := p.Result
		// The DEM request can take up to 30 s. Ordinary requests run this hook
		// before the save's transaction opens, but /api/batch runs inside one,
		// where the wait would hold the write lock and outlast Batch.Timeout.
		var m gpxmeasure.Measurement
		switch {
		case intent != "":
			fileHeights, release, err := remeasureUpload(e, res, intent)
			if err != nil {
				return err
			}
			if intent == elevation.DirectionDEM {
				markTerrainWait(rec)
			}
			if release != nil {
				// Held through the save so no stored correction of this record
				// runs before the new file is written.
				defer release()
			}
			p.FileHeights = &fileHeights
			m = gpxmeasure.FromResult(res, rec.Collection())
		case e.App.IsTransactional():
			m = gpxmeasure.FromResult(res, rec.Collection())
			if !m.HasElevation && m.PointCount > 0 {
				e.App.Logger().Info("dem correction skipped: the request runs inside a transaction", "collection", rec.Collection().Name)
			}
		default:
			if res.PointCount > 0 && !res.HasElevation && dem.Configured() {
				markTerrainWait(rec)
			}
			m = gpxmeasure.Measure(e.Request.Context(), e.App.Logger(), res, rec.Collection(), true)
		}

		if has("distance") {
			rec.Set("distance", m.Distance)
		}
		if has("duration") {
			if m.HasDuration {
				rec.Set("duration", m.Duration)
			} else if err := resetUnlessSent(e, "duration"); err != nil {
				return err
			}
		}
		// HasElevation is also true when DEM heights were applied; a failed or
		// unconfigured DEM lands in the else branch.
		if m.HasElevation {
			if has("elevation_gain") {
				rec.Set("elevation_gain", m.ElevationGain)
			}
			if has("elevation_loss") {
				rec.Set("elevation_loss", m.ElevationLoss)
			}
		} else {
			for _, name := range []string{"elevation_gain", "elevation_loss"} {
				if err := resetUnlessSent(e, name); err != nil {
					return err
				}
			}
		}

		// Name and date are filled only when the record has none. The start
		// follows a replacement file unless this request sent lat or lon; a 0, 0
		// start counts as no start.
		if has("name") && rec.GetString("name") == "" && m.Name != "" {
			rec.Set("name", m.Name)
		}
		if rec.Collection().Name == "trails" && has("date") && rec.GetDateTime("date").IsZero() && m.Date != "" {
			rec.Set("date", m.Date)
		}
		if has("lat") && has("lon") {
			fillStart := rec.GetFloat("lat") == 0 && rec.GetFloat("lon") == 0
			if !fillStart && !rec.IsNew() {
				info, err := e.RequestInfo()
				if err != nil {
					return err
				}
				fillStart = !requestSets(info, "lat") && !requestSets(info, "lon")
			}
			if fillStart {
				rec.Set("lat", m.Lat)
				rec.Set("lon", m.Lon)
			}
		}

		if has("polyline") {
			g, gerr := util.GeometryFromResult(res, rec.GetFloat("lat"), rec.GetFloat("lon"))
			if apiErr := gpxmeasure.FieldError(gerr); apiErr != nil {
				return apiErr
			}
			if gerr != nil {
				e.App.Logger().Warn("gpx polyline dropped", "collection", rec.Collection().Name, "id", rec.Id)
			}
			util.ApplyGeometry(rec, g)
		}

		gpxfile.Stash(rec, p)
		gpxfile.MarkDerived(rec)
		return e.Next()
	}
}

// elevationIntent returns "" when elevation_source is absent or empty. A
// multipart value arrives as a string or a one-element list.
func elevationIntent(e *core.RecordRequestEvent) (string, error) {
	info, err := e.RequestInfo()
	if err != nil {
		return "", err
	}
	value := info.Body[elevationSourceField]
	switch list := value.(type) {
	case []string:
		if len(list) != 1 {
			return "", elevation.Coded(http.StatusBadRequest, "invalid_request")
		}
		value = list[0]
	case []any:
		if len(list) != 1 {
			return "", elevation.Coded(http.StatusBadRequest, "invalid_request")
		}
		value = list[0]
	}
	switch value {
	case nil, "":
		return "", nil
	case elevation.DirectionDEM:
		return elevation.DirectionDEM, nil
	case elevation.DirectionFile:
		return elevation.DirectionFile, nil
	}
	return "", elevation.Coded(http.StatusBadRequest, "invalid_request")
}

// refuseDEMInTransaction refuses the terrain direction inside a transaction
// (/api/batch), where the Valhalla wait would hold the write lock.
func refuseDEMInTransaction(e *core.RecordRequestEvent, direction string) error {
	if direction != elevation.DirectionDEM || !e.App.IsTransactional() {
		return nil
	}
	e.App.Logger().Info("elevation source dem refused: the request runs inside a transaction",
		"collection", e.Record.Collection().Name)
	return elevation.Coded(http.StatusBadRequest, "invalid_request")
}

func requireTerrain(direction string) error {
	if direction == elevation.DirectionDEM && !dem.Configured() {
		return elevation.Coded(http.StatusServiceUnavailable, "terrain_unavailable")
	}
	return nil
}

// remeasureUpload measures the uploaded file in direction and reports whether
// it has usable heights of its own.
//
// For the terrain direction it returns the per-record guard's release, which
// the caller holds until after the save. The shared slot only bounds Valhalla
// work and is released right after the measurement.
func remeasureUpload(e *core.RecordRequestEvent, res *gpx.Result, direction string) (fileHeights bool, release func(), err error) {
	rec := e.Record
	if err := requireTerrain(direction); err != nil {
		return false, nil, err
	}
	if direction == elevation.DirectionDEM {
		key := ""
		if !rec.IsNew() {
			key = rec.Collection().Name + "/" + rec.Id
		}
		releaseSlot, releaseGuard, err := elevation.AcquireSplit(key)
		if err != nil {
			return false, nil, elevation.APIError(err)
		}
		defer releaseSlot()
		release = releaseGuard
	}
	fileHeights, err = elevation.Remeasure(e.Request.Context(), res, direction)
	if err != nil {
		if release != nil {
			release()
		}
		logRemeasureFailure(e, rec, direction, err)
		return false, nil, elevation.APIError(err)
	}
	return fileHeights, release, nil
}

// stageStoredElevation measures the stored gpx of a save that uploads none and
// sets gain, loss, track and elevation state on the record. This is how a
// stored record switches between terrain and file heights. It reports false
// when the intent equals the stored state.
//
// When it staged something it returns the per-record guard's release, which the
// caller holds until after the save. The shared slot only bounds Valhalla work
// and is released right after the measurement.
func stageStoredElevation(e *core.RecordRequestEvent, direction string) (staged bool, release func(), err error) {
	rec := e.Record
	collection := rec.Collection()

	if !elevation.LocalAuthor(e.App, rec) {
		return false, nil, elevation.Coded(http.StatusUnprocessableEntity, "remote_record")
	}
	// Only a record that keeps its stored gpx has a file to measure: a new
	// record, a removed gpx and a record without gpx have none.
	if rec.IsNew() || rec.GetString("gpx") == "" || rec.GetString("gpx") != rec.Original().GetString("gpx") {
		return false, nil, elevation.Coded(http.StatusUnprocessableEntity, "no_gpx")
	}
	original := rec.Original()
	if (direction == elevation.DirectionDEM) == original.GetBool("elevation_dem") {
		return false, nil, nil
	}
	if err := refuseDEMInTransaction(e, direction); err != nil {
		return false, nil, err
	}
	if direction == elevation.DirectionFile && !original.GetBool("file_has_elevation") {
		return false, nil, elevation.Coded(http.StatusUnprocessableEntity, "no_file_heights")
	}

	if err := requireTerrain(direction); err != nil {
		return false, nil, err
	}
	releaseSlot, releaseGuard, err := elevation.AcquireSplit(collection.Name + "/" + rec.Id)
	if err != nil {
		return false, nil, elevation.APIError(err)
	}
	defer releaseSlot()
	done := false
	defer func() {
		if !done {
			releaseGuard()
		}
	}()

	parsed, err := gpxfile.Load(e.App, rec, "")
	if parsed == nil {
		return false, nil, e.InternalServerError("", err)
	}
	if err != nil || parsed.Result == nil {
		return false, nil, elevation.Coded(http.StatusUnprocessableEntity, "gpx_unusable")
	}
	res := parsed.Result

	fileHeights, err := elevation.Remeasure(e.Request.Context(), res, direction)
	releaseSlot()
	if err != nil {
		logRemeasureFailure(e, rec, direction, err)
		return false, nil, elevation.APIError(err)
	}
	m := gpxmeasure.FromResult(res, collection)

	// A save that replaced the gpx during the wait gets its own code. Any other
	// change is refused when the record is written (markTerrainWait).
	fresh, err := e.App.FindRecordById(collection, rec.Id)
	if err != nil || fresh.GetString("gpx") != original.GetString("gpx") {
		return false, nil, elevation.Coded(http.StatusConflict, "gpx_changed")
	}
	markTerrainWait(rec)

	if collection.Fields.GetByName("elevation_gain") != nil {
		rec.Set("elevation_gain", m.ElevationGain)
	}
	if collection.Fields.GetByName("elevation_loss") != nil {
		rec.Set("elevation_loss", m.ElevationLoss)
	}
	if trackfile.Replace(rec, res, fileHeights) == trackfile.Failed {
		return false, nil, e.InternalServerError("", nil)
	}
	done = true
	return true, releaseGuard, nil
}

// logRemeasureFailure logs without coordinates. A file without heights is a
// refusal, not a failure.
func logRemeasureFailure(e *core.RecordRequestEvent, rec *core.Record, direction string, err error) {
	if errors.Is(err, elevation.ErrNoFileHeights) {
		return
	}
	e.App.Logger().Warn("elevation save failed",
		"collection", rec.Collection().Name, "id", rec.Id, "direction", direction, "error", err)
}

// requestSets reports whether the request body carries field. RequestInfo.Body
// keeps the raw keys, so "field+" and "field-" modifiers and an explicit null
// count as sent.
func requestSets(info *core.RequestInfo, field string) bool {
	if info == nil {
		return false
	}
	for _, key := range []string{field, field + "+", field + "-"} {
		if _, ok := info.Body[key]; ok {
			return true
		}
	}
	return false
}

// resetUnlessSent sets field to 0 unless this request sent it, so a
// replacement file never inherits the previous track's value.
func resetUnlessSent(e *core.RecordRequestEvent, field string) error {
	if e.Record.Collection().Fields.GetByName(field) == nil {
		return nil
	}
	info, err := e.RequestInfo()
	if err != nil {
		return err
	}
	if !requestSets(info, field) {
		e.Record.Set(field, 0)
	}
	return nil
}

// resetGeometry writes the default geometry: no polyline, the bounding box
// collapsed to the record's start and a diagonal of 0.
func resetGeometry(rec *core.Record) {
	g, _ := util.GeometryFromResult(nil, rec.GetFloat("lat"), rec.GetFloat("lon"))
	util.ApplyGeometry(rec, g)
}

// RefuseChangedAfterTerrainWait refuses the write of a record whose request
// waited on Valhalla (markTerrainWait) when the stored row changed since the
// request loaded it. Writing the request's copy would undo that change, such as
// a rename or a visibility change.
//
// The check and the write run in one transaction. PocketBase sends every write
// through its single nonconcurrent connection, so no other save can land
// between them.
func RefuseChangedAfterTerrainWait() func(e *core.RecordEvent) error {
	return func(e *core.RecordEvent) error {
		loaded, ok := e.Record.GetRaw(loadedUpdatedKey).(string)
		if !ok {
			return e.Next()
		}
		app := e.App
		err := app.RunInTransaction(func(tx core.App) error {
			stored, err := tx.FindRecordById(e.Record.Collection(), e.Record.Id)
			if err != nil {
				return err
			}
			if stored.GetString("updated") != loaded {
				return elevation.Coded(http.StatusConflict, "record_changed")
			}
			e.App = tx
			return e.Next()
		})
		// The after-save hooks run with this app; the transaction is over.
		e.App = app
		return err
	}
}

// BindGpxRequestHooks binds the gpx validator on the API request hooks only:
// model hooks also fire for federation ingest and the plugin importer, where
// one bad remote file must never drop a trail. The write check is a model hook
// but acts only on records the validator marked.
func BindGpxRequestHooks(app core.App) {
	app.OnRecordCreateRequest("trails", "summit_logs").BindFunc(ValidateGpxHandler())
	app.OnRecordUpdateRequest("trails", "summit_logs").BindFunc(ValidateGpxHandler())
	// Above PocketBase's own execute hook (99), so the transaction wraps only
	// the check and the row write, not the file uploads before it.
	app.OnRecordUpdateExecute("trails", "summit_logs").Bind(&hook.Handler[*core.RecordEvent]{
		Func:     RefuseChangedAfterTerrainWait(),
		Priority: 100,
	})
}
