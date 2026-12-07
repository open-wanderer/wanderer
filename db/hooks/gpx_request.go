package hooks

import (
	"errors"
	"math"
	"path"
	"strings"
	"unicode/utf8"

	validation "github.com/go-ozzo/ozzo-validation/v4"
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"pocketbase/gpx"
	"pocketbase/services/gpxfile"
	"pocketbase/util"
)

// gpxFieldError maps a gpx.Parse sentinel to a 400 field error on "gpx".
//
// The codes are a client-visible contract: clients translate them by code, so
// renaming one breaks every client translation. Only the four sentinels that
// make a file unusable reject. gpx.ErrNoTrack never does (the web editor
// uploads a track-less gpx when the user deletes every anchor), nil does not,
// and neither does an I/O failure, which stays a 500.
//
// The messages are static English. The parser's own error text can carry line
// numbers and is never returned or logged. Messages end with a period because
// PocketBase sentenizes them.
func gpxFieldError(err error) error {
	var code, message string
	switch {
	case errors.Is(err, gpx.ErrTruncated):
		code, message = "validation_gpx_truncated", "The GPX file is incomplete."
	case errors.Is(err, gpx.ErrMalformed):
		code, message = "validation_gpx_malformed", "The GPX file could not be read."
	case errors.Is(err, gpx.ErrTooLarge):
		code, message = "validation_gpx_too_large", "The GPX file is too large."
	case errors.Is(err, gpx.ErrTooComplex):
		code, message = "validation_gpx_too_complex", "The GPX track is too complex to process."
	default:
		return nil
	}
	return apis.NewBadRequestError("The GPX file is unusable.", validation.Errors{
		"gpx": validation.NewError(code, message),
	})
}

// gpxFallbackName derives the name a file would get when the gpx names itself
// nowhere: the upload's file name without directories and extension. An empty
// result or "blob" (what a browser Blob upload arrives as) means no name, so the
// server never invents one and the required name fails exactly as it does for a
// bare upload today (D-07, D-08).
func gpxFallbackName(originalName string) string {
	name := originalName
	if i := strings.LastIndexAny(name, `/\`); i >= 0 {
		name = name[i+1:]
	}
	name = strings.TrimSpace(strings.TrimSuffix(name, path.Ext(name)))
	if strings.EqualFold(name, "blob") {
		return ""
	}
	return name
}

// defaultNameMax is PocketBase's text field limit when TextField.Max is 0.
const defaultNameMax = 5000

// nameMax returns the record's name field limit in code points.
func nameMax(rec *core.Record) int {
	if field, ok := rec.Collection().Fields.GetByName("name").(*core.TextField); ok && field.Max > 0 {
		return field.Max
	}
	return defaultNameMax
}

// truncateRunes cuts s to at most max code points. PocketBase measures text
// length in code points, so cutting by bytes would split a character or still
// fail validation.
func truncateRunes(s string, max int) string {
	if max < 0 || utf8.RuneCountInString(s) <= max {
		return s
	}
	return string([]rune(s)[:max])
}

// ValidateGpxHandler runs on API create and update requests of the collections
// with a gpx field. It reads the pending upload once, rejects an unusable file
// with a coded 400, and writes the server-measured values into the same save,
// so the response already carries them (D-05, D-06).
//
// Duration, elevation_gain and elevation_loss follow D-05b: the value measured
// from the new file, else the value the client sent in this same request, else
// 0. Never the value stored for the previous file.
func ValidateGpxHandler() func(e *core.RecordRequestEvent) error {
	return func(e *core.RecordRequestEvent) error {
		rec := e.Record
		has := func(name string) bool { return rec.Collection().Fields.GetByName(name) != nil }

		uploads := rec.GetUnsavedFiles("gpx")
		if len(uploads) == 0 {
			// Removing the file resets the geometry. The metrics stay, as
			// nothing measured them away (RESEARCH Open Question 4). A request
			// that leaves gpx alone derives nothing.
			if !rec.IsNew() && rec.GetString("gpx") != rec.Original().GetString("gpx") && has("polyline") {
				resetGeometry(rec)
				gpxfile.MarkDerived(rec)
			}
			return e.Next()
		}

		p, err := gpxfile.Load(e.App, e.Record, gpxFallbackName(uploads[len(uploads)-1].OriginalName))
		if p == nil {
			// A read or configuration failure is a server problem, never a
			// field error.
			return err
		}
		if apiErr := gpxFieldError(err); apiErr != nil {
			return apiErr
		}
		if errors.Is(err, gpx.ErrNoTrack) {
			// The web editor uploads a track-less gpx when the user deletes
			// every anchor, so this saves with zeroed metrics and no geometry
			// (D-02). Nothing is filled: there is no file data to fill from.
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

		if has("distance") {
			rec.Set("distance", finiteOrZero(res.Distance))
		}
		if has("duration") {
			if res.DurationMs > 0 {
				rec.Set("duration", finiteOrZero(float64(res.DurationMs)/1000))
			} else if err := resetUnlessSent(e, "duration"); err != nil {
				return err
			}
		}
		// D-05b: a file with elevation measures gain and loss. One without keeps
		// the values the client sent in this request (D-05a: they are DEM-
		// corrected, so a measured value is the only thing that replaces them)
		// and otherwise resets to 0, never the previous file's values.
		if res.HasElevation {
			if has("elevation_gain") {
				rec.Set("elevation_gain", finiteOrZero(res.ElevationGain))
			}
			if has("elevation_loss") {
				rec.Set("elevation_loss", finiteOrZero(res.ElevationLoss))
			}
		} else {
			for _, name := range []string{"elevation_gain", "elevation_loss"} {
				if err := resetUnlessSent(e, name); err != nil {
					return err
				}
			}
		}

		// Missing values only: a client-sent name, date or start always wins (D-07).
		if has("name") && rec.GetString("name") == "" && res.Name != "" {
			rec.Set("name", truncateRunes(res.Name, nameMax(rec)))
		}
		if rec.Collection().Name == "trails" && has("date") && rec.GetDateTime("date").IsZero() && res.StartDate != "" {
			rec.Set("date", res.StartDate)
		}
		if has("lat") && has("lon") && rec.GetFloat("lat") == 0 && rec.GetFloat("lon") == 0 {
			rec.Set("lat", finiteOrZero(res.Start.Lat))
			rec.Set("lon", finiteOrZero(res.Start.Lon))
		}

		if has("polyline") {
			g, gerr := util.GeometryFromResult(res, rec.GetFloat("lat"), rec.GetFloat("lon"))
			if apiErr := gpxFieldError(gerr); apiErr != nil {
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

// requestSets reports whether the request body carries field. PocketBase keeps
// the raw keys in RequestInfo.Body, modifiers included, so "duration+" and
// "duration-" count as sent (a "+field" prefix exists only for arrays). Only the
// key matters: an explicit null counts as sent.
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

// resetUnlessSent applies D-05b step 3 for a field the new file could not
// measure: it keeps what the client sent in this request and otherwise sets 0,
// so a replacement file never inherits the previous track's value. The decision
// reads only this request's own cached RequestInfo and record.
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

// BindGpxRequestHooks binds the gpx validator on the API request hooks only.
// Model and after-success hooks also fire for federation ingest and the plugin
// importer, where one bad remote file must never drop a trail (D-01).
func BindGpxRequestHooks(app core.App) {
	app.OnRecordCreateRequest("trails", "summit_logs").BindFunc(ValidateGpxHandler())
	app.OnRecordUpdateRequest("trails", "summit_logs").BindFunc(ValidateGpxHandler())
}

// finiteOrZero keeps NaN and Inf out of number fields, which reject them.
func finiteOrZero(v float64) float64 {
	if math.IsNaN(v) || math.IsInf(v, 0) {
		return 0
	}
	return v
}
