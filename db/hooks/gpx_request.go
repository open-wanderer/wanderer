package hooks

import (
	"errors"

	"github.com/pocketbase/pocketbase/core"
	"pocketbase/gpx"
	"pocketbase/services/gpxfile"
	"pocketbase/services/gpxmeasure"
	"pocketbase/util"
)

// ValidateGpxHandler rejects an unusable gpx upload with a coded 400 and writes
// the server-measured values into the same save.
//
// Duration, elevation_gain and elevation_loss take the value measured from the
// new file, else the value sent in this request, else 0, never the value stored
// for the previous file. An upload with the stored file's exact bytes is not a
// new file: the stored file is kept and nothing is derived.
func ValidateGpxHandler() func(e *core.RecordRequestEvent) error {
	return func(e *core.RecordRequestEvent) error {
		rec := e.Record
		has := func(name string) bool { return rec.Collection().Fields.GetByName(name) != nil }

		// Both are derived by the server from the gpx; whatever the client sent
		// is discarded and the stored values stay (Pitfall 4). The track hook
		// then writes only server-encoded bytes.
		for _, name := range []string{"track", "track_version"} {
			if has(name) {
				rec.Set(name, rec.Original().GetRaw(name))
			}
		}

		uploads := rec.GetUnsavedFiles("gpx")
		if len(uploads) > 0 && gpxfile.SameAsStored(e.App, rec) {
			// Clients resend the unchanged file with metadata-only edits. The
			// stored file is kept, so the request leaves gpx alone and the
			// stored values are not measured away.
			rec.Set("gpx", rec.Original().GetString("gpx"))
			uploads = nil
		}
		if len(uploads) == 0 {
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
		if e.App.IsTransactional() {
			m = gpxmeasure.FromResult(res, rec.Collection())
			if !m.HasElevation && m.PointCount > 0 {
				e.App.Logger().Info("dem correction skipped: the request runs inside a transaction", "collection", rec.Collection().Name)
			}
		} else {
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

// BindGpxRequestHooks binds the gpx validator on the API request hooks only:
// model hooks also fire for federation ingest and the plugin importer, where
// one bad remote file must never drop a trail.
func BindGpxRequestHooks(app core.App) {
	app.OnRecordCreateRequest("trails", "summit_logs").BindFunc(ValidateGpxHandler())
	app.OnRecordUpdateRequest("trails", "summit_logs").BindFunc(ValidateGpxHandler())
}
