package util

import (
	"errors"
	"fmt"
	"math"

	"github.com/pocketbase/pocketbase/core"
	"pocketbase/gpx"
)

// polylineLimit is the longest encoded polyline GeometryFromResult keeps. It is
// a variable so a test can lower it.
var polylineLimit = PolylineMaxLength

// ErrPolylineTooLong reports an encoded polyline over PolylineMaxLength.
var ErrPolylineTooLong = errors.New("polyline exceeds maximum length")

// GeometryFromResult maps a db/gpx Result to the stored trail geometry.
//
// The geometry is never nil, even when err is not. A nil res gives the default:
// the bounding box collapsed to lat/lon, no polyline, diagonal 0. When the
// polyline can not be produced, err wraps gpx.ErrTooComplex or is
// ErrPolylineTooLong and Polyline is ""; callers apply the geometry anyway.
func GeometryFromResult(res *gpx.Result, lat, lon float64) (*TrailGeometry, error) {
	if res == nil {
		return &TrailGeometry{MinLat: lat, MaxLat: lat, MinLon: lon, MaxLon: lon}, nil
	}

	bounds := BoundsGeometry(res)
	geometry := &bounds

	encoded, err := res.Polyline()
	if err != nil {
		return geometry, fmt.Errorf("simplify polyline: %w", err)
	}
	geometry.Polyline, err = capPolyline(encoded, polylineLimit)
	return geometry, err
}

// BoundsGeometry maps the bounding box of a Result to a geometry with no
// polyline: the box is the file's own and the diagonal is the haversine of its
// corners, with NaN and Inf mapped to 0 because a NumberField rejects them.
func BoundsGeometry(res *gpx.Result) TrailGeometry {
	geometry := TrailGeometry{
		MinLat: res.Bounds.MinLat,
		MaxLat: res.Bounds.MaxLat,
		MinLon: res.Bounds.MinLon,
		MaxLon: res.Bounds.MaxLon,
	}
	diagonal := HaversineDistance(geometry.MinLat, geometry.MinLon, geometry.MaxLat, geometry.MaxLon)
	if math.IsNaN(diagonal) || math.IsInf(diagonal, 0) {
		diagonal = 0
	}
	geometry.BoundingBoxDiagonal = diagonal
	return geometry
}

// capPolyline drops a polyline that would not fit the field. Encoded polylines
// are ASCII-only, so byte length matches character length.
func capPolyline(encoded string, max int) (string, error) {
	if len(encoded) > max {
		return "", ErrPolylineTooLong
	}
	return encoded, nil
}

// ApplyGeometry writes the geometry fields onto the record.
func ApplyGeometry(r *core.Record, g *TrailGeometry) {
	r.Set("polyline", g.Polyline)
	r.Set("min_lat", g.MinLat)
	r.Set("max_lat", g.MaxLat)
	r.Set("min_lon", g.MinLon)
	r.Set("max_lon", g.MaxLon)
	r.Set("bounding_box_diagonal", g.BoundingBoxDiagonal)
}
