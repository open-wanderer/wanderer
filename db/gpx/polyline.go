package gpx

import (
	"fmt"
	"math"

	"github.com/twpayne/go-polyline"
)

const metersPerDegree = 6371000 * math.Pi / 180

// simplifyWorkBudget is the most points the simplification may scan before
// Polyline gives up with ErrTooComplex. The simplification is O(n^2) in the
// worst case, which an adversarial zigzag can reach; the budget is about
// two seconds of work. It is a variable only so a test can lower it.
var simplifyWorkBudget int64 = 250_000_000

// simplifyTolerance is the simplification distance in metres for a track whose
// bounding box has the given diagonal. 0.2% of it is about 2 px when the trail
// fills the map.
func simplifyTolerance(diagonal float64) float64 {
	if !isFinite(diagonal) {
		return 50
	}
	return min(max(diagonal*0.002, 5), 50)
}

// squaredDistanceToSegment is the squared distance from p to the segment
// between the origin and b. It is not the distance to the infinite line, which
// can pass close to every point of a loop whose ends nearly coincide.
func squaredDistanceToSegment(px, py, bx, by float64) float64 {
	t := 0.0
	if l2 := bx*bx + by*by; l2 > 0 {
		t = max(0, min(1, (px*bx+py*by)/l2))
	}
	dx, dy := px-t*bx, py-t*by
	return dx*dx + dy*dy
}

// simplify runs Ramer-Douglas-Peucker over one segment and returns the kept
// point indices in order. It uses an explicit stack, so a long shrinking zigzag
// cannot exhaust the goroutine stack. Every scanned span is charged against
// budget.
func simplify(lat, lon []float64, maxDistance float64, budget *int64) ([]int, error) {
	if len(lat) == 0 {
		return nil, nil
	}
	type span struct{ from, to int }
	last := len(lat) - 1
	var out []int
	stack := []span{{0, last}}
	for len(stack) > 0 {
		s := stack[len(stack)-1]
		stack = stack[:len(stack)-1]
		*budget -= int64(s.to - s.from)
		if *budget < 0 {
			return nil, fmt.Errorf("%w: work budget exceeded", ErrTooComplex)
		}

		// Metres east and north of the span's first point.
		lonScale := metersPerDegree * math.Cos(lat[s.from]*math.Pi/180)
		project := func(i int) (x, y float64) {
			return (lon[i] - lon[s.from]) * lonScale, (lat[i] - lat[s.from]) * metersPerDegree
		}
		bx, by := project(s.to)
		farthest, split := maxDistance*maxDistance, -1
		for i := s.from + 1; i < s.to; i++ {
			px, py := project(i)
			if d := squaredDistanceToSegment(px, py, bx, by); d >= farthest {
				farthest, split = d, i
			}
		}
		if split < 0 {
			out = append(out, s.from)
			continue
		}
		// Pushed last-to-first so the left span is processed first.
		stack = append(stack, span{split, s.to}, span{s.from, split})
	}
	if last > 0 {
		out = append(out, last)
	}
	return out, nil
}

// Polyline is the encoded, simplified track: every segment of the measured
// source is simplified on its own and the kept points are concatenated, in order, as one encoded string of [lat, lon] pairs at 1e5
// precision. The measured source already holds a route-only file's promoted
// routes and leaves a mixed file's routes out. The caller decides
// what to do with a polyline over its own length limit.
//
// It returns ErrTooComplex when the geometry would need more work than the
// budget allows. Parse and the metrics are unaffected by that.
func (r *Result) Polyline() (string, error) {
	budget := simplifyWorkBudget
	tolerance := simplifyTolerance(haversine(r.Bounds.MinLat, r.Bounds.MinLon, r.Bounds.MaxLat, r.Bounds.MaxLon))
	coords := make([][]float64, 0)
	for ti := range r.tracks {
		for si := range r.tracks[ti].segments {
			seg := &r.tracks[ti].segments[si]
			kept, err := simplify(seg.lat, seg.lon, tolerance, &budget)
			if err != nil {
				return "", err
			}
			for _, i := range kept {
				coords = append(coords, []float64{seg.lat[i], seg.lon[i]})
			}
		}
	}
	return string(polyline.EncodeCoords(coords)), nil
}
