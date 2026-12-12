package util

import (
	"fmt"
	"math"

	"github.com/pocketbase/pocketbase/core"
	"github.com/tkrajina/gpxgo/gpx"
	"github.com/twpayne/go-polyline"
)

const PolylineMaxLength = 5 * 1024 * 1024

// polylineToleranceMeters is the largest distance a dropped track point may lie
// from the simplified line that replaces it.
const polylineToleranceMeters = 50.0

const earthRadiusMeters = 6371000.0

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

	coordinates := make([][]float64, 0)
	for _, trk := range gpxData.Tracks {
		for _, seg := range trk.Segments {
			segCoordinates := make([][]float64, 0, len(seg.Points))
			for _, pt := range seg.Points {
				segCoordinates = append(segCoordinates, []float64{pt.Latitude, pt.Longitude})
			}
			coordinates = append(coordinates, simplifyCoordinates(segCoordinates, polylineToleranceMeters)...)
		}
	}
	geometry.Polyline = string(polyline.EncodeCoords(coordinates))

	if hasPoints {
		geometry.MinLat = minLat
		geometry.MaxLat = maxLat
		geometry.MinLon = minLon
		geometry.MaxLon = maxLon
		geometry.BoundingBoxDiagonal = HaversineDistance(minLat, minLon, maxLat, maxLon)
	}

	return geometry, nil
}

// simplifyCoordinates reduces a track segment with the Ramer-Douglas-Peucker
// algorithm. Each dropped point lies within maxMeters of the kept line between
// its neighbours. Distances are measured to the segment between the kept
// points, not to the infinite line through them: for a loop whose start and
// end nearly coincide, the infinite line can point in an arbitrary direction,
// which lets the simplification collapse the route into a straight chord.
func simplifyCoordinates(coords [][]float64, maxMeters float64) [][]float64 {
	if len(coords) < 3 {
		return coords
	}
	keep := make([]bool, len(coords))
	keep[0], keep[len(coords)-1] = true, true
	type span struct{ from, to int }
	spans := []span{{0, len(coords) - 1}}
	for len(spans) > 0 {
		s := spans[len(spans)-1]
		spans = spans[:len(spans)-1]
		worst, worstIndex := -1.0, -1
		for i := s.from + 1; i < s.to; i++ {
			if d := distanceToSegmentMeters(coords[i], coords[s.from], coords[s.to]); d > worst {
				worst, worstIndex = d, i
			}
		}
		if worstIndex < 0 || worst < maxMeters {
			continue
		}
		keep[worstIndex] = true
		spans = append(spans, span{s.from, worstIndex}, span{worstIndex, s.to})
	}
	out := make([][]float64, 0, len(coords))
	for i, c := range coords {
		if keep[i] {
			out = append(out, c)
		}
	}
	return out
}

// distanceToSegmentMeters returns the distance in metres from the [lat, lon]
// point p to the segment a-b, using a local equirectangular projection around a.
func distanceToSegmentMeters(p, a, b []float64) float64 {
	cosLat := math.Cos(a[0] * math.Pi / 180)
	toXY := func(q []float64) (float64, float64) {
		return (q[1] - a[1]) * math.Pi / 180 * earthRadiusMeters * cosLat,
			(q[0] - a[0]) * math.Pi / 180 * earthRadiusMeters
	}
	bx, by := toXY(b)
	px, py := toXY(p)
	t := 0.0
	if l2 := bx*bx + by*by; l2 > 0 {
		t = math.Max(0, math.Min(1, (px*bx+py*by)/l2))
	}
	return math.Hypot(px-t*bx, py-t*by)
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
