package util

import (
	"fmt"

	"github.com/pocketbase/pocketbase/core"
	"github.com/tkrajina/gpxgo/gpx"
	"github.com/twpayne/go-polyline"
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

func ComputeTrailGeometry(app core.App, r *core.Record) (*TrailGeometry, error) {
	geometry := &TrailGeometry{
		MinLat: r.GetFloat("lat"),
		MaxLat: r.GetFloat("lat"),
		MinLon: r.GetFloat("lon"),
		MaxLon: r.GetFloat("lon"),
	}

	content, err := ReadTrailGPX(app, r)
	if err != nil {
		return nil, err
	}
	if content == nil {
		return geometry, nil
	}

	gpxData, err := gpx.ParseBytes(content)
	if err != nil {
		return nil, fmt.Errorf("parse gpx file %q: %w", r.BaseFilesPath()+"/"+r.GetString("gpx"), err)
	}

	minLat, maxLat, minLon, maxLon := 90.0, -90.0, 180.0, -180.0
	hasPoints := false

	addPoint := func(lat, lon float64) {
		if lat < minLat {
			minLat = lat
		}
		if lat > maxLat {
			maxLat = lat
		}
		if lon < minLon {
			minLon = lon
		}
		if lon > maxLon {
			maxLon = lon
		}
		hasPoints = true
	}

	for _, trk := range gpxData.Tracks {
		for _, seg := range trk.Segments {
			for _, pt := range seg.Points {
				addPoint(pt.Latitude, pt.Longitude)
			}
		}
	}

	for _, rte := range gpxData.Routes {
		for _, pt := range rte.Points {
			addPoint(pt.Latitude, pt.Longitude)
		}
	}

	if hasPoints {
		geometry.MinLat = minLat
		geometry.MaxLat = maxLat
		geometry.MinLon = minLon
		geometry.MaxLon = maxLon
		geometry.BoundingBoxDiagonal = HaversineDistance(minLat, minLon, maxLat, maxLon)
	}

	gpxData.SimplifyTracks(simplifyTolerance(geometry.BoundingBoxDiagonal))
	coordinates := make([][]float64, 0)
	for _, trk := range gpxData.Tracks {
		for _, seg := range trk.Segments {
			for _, pt := range seg.Points {
				coordinates = append(coordinates, []float64{pt.Latitude, pt.Longitude})
			}
		}
	}
	geometry.Polyline = string(polyline.EncodeCoords(coordinates))

	return geometry, nil
}

// simplifyTolerance is in meters, about 2 px when the trail fills the map. A
// fixed 50 m is wider than a street corner, which shows on a short trail.
func simplifyTolerance(diagonal float64) float64 {
	return min(max(diagonal*0.002, 5), 50)
}

func ComputePolyline(app core.App, r *core.Record) (string, error) {
	geometry, err := ComputeTrailGeometry(app, r)
	if err != nil {
		return "", err
	}
	return geometry.Polyline, nil
}

func SavePolyline(app core.App, r *core.Record) error {
	geometry, err := ComputeTrailGeometry(app, r)
	if err != nil {
		return err
	}
	// Encoded polylines are ASCII-only, so byte length matches character length.
	if len(geometry.Polyline) > PolylineMaxLength {
		return fmt.Errorf("polyline exceeds maximum length of %d characters", PolylineMaxLength)
	}
	r.Set("polyline", geometry.Polyline)
	r.Set("min_lat", geometry.MinLat)
	r.Set("max_lat", geometry.MaxLat)
	r.Set("min_lon", geometry.MinLon)
	r.Set("max_lon", geometry.MaxLon)
	r.Set("bounding_box_diagonal", geometry.BoundingBoxDiagonal)
	if err := app.UnsafeWithoutHooks().Save(r); err != nil {
		return fmt.Errorf("save trail geometry: %w", err)
	}
	return nil
}
