package util

import (
	"errors"
	"fmt"

	"github.com/pocketbase/pocketbase/core"
	"pocketbase/gpx"
	"pocketbase/services/gpxfile"
)

const PolylineMaxLength = 5 * 1024 * 1024

type TrailGeometry struct {
	Polyline            string
	MinLat              float64
	MaxLat              float64
	MinLon              float64
	MaxLon              float64
	BoundingBoxDiagonal float64
}

// ComputeTrailGeometry measures the record's stored gpx with db/gpx.
//
// A record without a file, or with a file that has no usable point
// (gpx.ErrNoTrack), gets the default geometry: the bounding box collapses to
// lat/lon and there is no polyline. Any other parse failure returns a nil
// geometry. A polyline that can not be produced returns the geometry together
// with the error, so the caller can store it without a stale polyline;
// SavePolyline stores it and reports the trail as saved.
func ComputeTrailGeometry(app core.App, r *core.Record) (*TrailGeometry, error) {
	lat, lon := r.GetFloat("lat"), r.GetFloat("lon")
	if r.GetString("gpx") == "" {
		return GeometryFromResult(nil, lat, lon)
	}

	p, err := gpxfile.Load(app, r, "")
	if errors.Is(err, gpx.ErrNoTrack) {
		return GeometryFromResult(nil, lat, lon)
	}
	if err != nil {
		return nil, fmt.Errorf("parse gpx file %q: %w", r.BaseFilesPath()+"/"+r.GetString("gpx"), err)
	}
	return GeometryFromResult(p.Result, lat, lon)
}

// unusableGpx reports whether err says the file itself can not be used, as
// opposed to a storage problem reading it.
func unusableGpx(err error) bool {
	return errors.Is(err, gpx.ErrTruncated) ||
		errors.Is(err, gpx.ErrMalformed) ||
		errors.Is(err, gpx.ErrTooLarge)
}

// SavePolyline recomputes the geometry of the record's stored gpx and saves it
// without hooks. It writes only the polyline and the bounding box, never the
// metrics, so federated and imported trails keep the origin's values.
//
// It returns an error only when it saved nothing: a read failure, an unusable
// file that did not change in this save, or a failed save. A geometry that is
// saved with a problem is logged once and reported as saved, because the
// callers read an error as "nothing was stored": migration 1778583800 falls
// back to the start point and backfillPolylines counts a failure and skips the
// reindex. Two cases save with a problem:
//   - the polyline was dropped (gpx.ErrTooComplex or ErrPolylineTooLong), and
//     the real bounding box is stored without it;
//   - a file that is new in this save (the record's gpx differs from
//     Original(), which is what the after-success hooks see for federation
//     ingest and the importer) can not be parsed, and the geometry resets to
//     the default: no polyline, the box collapsed onto lat/lon. Keeping the
//     previous file's polyline and box would describe a file the trail no
//     longer has.
//
// A file that did not change in this save and can not be parsed saves nothing
// and returns the error, because its polyline came from the same file through
// an earlier, more lenient reader; the migration and the startup backfill load
// records fresh and must never erase it.
func SavePolyline(app core.App, r *core.Record) error {
	geometry, err := ComputeTrailGeometry(app, r)
	if geometry == nil {
		if !unusableGpx(err) || r.GetString("gpx") == r.Original().GetString("gpx") {
			return err
		}
		geometry, _ = GeometryFromResult(nil, r.GetFloat("lat"), r.GetFloat("lon"))
	}
	ApplyGeometry(r, geometry)
	if saveErr := app.UnsafeWithoutHooks().Save(r); saveErr != nil {
		return fmt.Errorf("save trail geometry: %w", saveErr)
	}
	if err != nil {
		app.Logger().Warn("trail geometry saved without a polyline",
			"trail", r.Id, "gpx", r.GetString("gpx"), "error", err)
	}
	return nil
}
