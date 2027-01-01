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
// A record without a file, or with a file that has no usable point, gets the
// default geometry. Any other parse failure returns a nil geometry. A polyline
// that can not be produced returns the geometry together with the error.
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
// It returns an error only when it saved nothing; callers read an error as
// "nothing was stored". Two cases are saved, logged and reported as success:
//   - the polyline was dropped (gpx.ErrTooComplex or ErrPolylineTooLong), and
//     the real bounding box is stored without it;
//   - a file that is new in this save can not be parsed, and the geometry
//     resets to the default.
//
// An unchanged file that can not be parsed saves nothing and returns the
// error, so an existing polyline is never erased.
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
