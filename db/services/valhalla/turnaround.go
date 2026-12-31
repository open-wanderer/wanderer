package valhalla

import (
	"math"
	"sort"
)

const (
	// turnaroundArm is how far along the track, in meters, the way in and the way
	// out of a turnaround are compared.
	turnaroundArm = 30.0
	// turnaroundMaxSpread is the largest distance in meters between the ends of
	// the two arms that still counts as going back the same way. The ends of a
	// straight track are 60 m apart.
	turnaroundMaxSpread = 25.0
	// joinMaxGap is the largest gap in meters between two matched sections that is
	// closed with a straight line.
	joinMaxGap = 50.0
	// joinMaxDeviation is how far in meters a recorded point may lie from the
	// matched shape of its section, and the ends of the recording from the ends of
	// the joined shape. A section on a way missing from OSM is matched to whatever
	// is near its ends, so the gap alone does not reveal that it was lost.
	joinMaxDeviation = 50.0
)

type planarPoint struct{ x, y float64 }

func (p planarPoint) distance(q planarPoint) float64 {
	return math.Hypot(p.x-q.x, p.y-q.y)
}

// planar projects points to meters around origin.
func planar(origin ShapePoint, points []ShapePoint) []planarPoint {
	const metersPerDegree = 111320.0
	scale := math.Cos(origin.Lat * math.Pi / 180)
	out := make([]planarPoint, len(points))
	for i, p := range points {
		out[i] = planarPoint{
			x: (p.Lon - origin.Lon) * metersPerDegree * scale,
			y: (p.Lat - origin.Lat) * metersPerDegree,
		}
	}
	return out
}

// SplitAtTurnarounds cuts track where it goes back the way it came. Neighboring
// sections share the point they are cut at. A track without a turnaround is
// returned as one section.
func SplitAtTurnarounds(track []ShapePoint) [][]ShapePoint {
	if len(track) < 3 {
		return [][]ShapePoint{track}
	}
	points := planar(track[0], track)
	along := make([]float64, len(points))
	for i := 1; i < len(points); i++ {
		along[i] = along[i-1] + points[i].distance(points[i-1])
	}
	total := along[len(along)-1]

	at := func(target float64) planarPoint {
		i := sort.SearchFloat64s(along, target)
		if i == 0 {
			return points[0]
		}
		if i == len(along) {
			return points[len(points)-1]
		}
		t := (target - along[i-1]) / (along[i] - along[i-1])
		a, b := points[i-1], points[i]
		return planarPoint{x: a.x + t*(b.x-a.x), y: a.y + t*(b.y-a.y)}
	}

	var cuts []int
	best := math.Inf(1)
	for i := range points {
		if along[i] < turnaroundArm || along[i] > total-turnaroundArm {
			continue
		}
		spread := at(along[i] - turnaroundArm).distance(at(along[i] + turnaroundArm))
		if spread > turnaroundMaxSpread {
			continue
		}
		// Every point near a turnaround qualifies; only the sharpest one is a cut.
		if n := len(cuts); n > 0 && along[i]-along[cuts[n-1]] < 2*turnaroundArm {
			if spread < best {
				cuts[n-1], best = i, spread
			}
			continue
		}
		cuts, best = append(cuts, i), spread
	}

	sections := make([][]ShapePoint, 0, len(cuts)+1)
	start := 0
	for _, cut := range cuts {
		sections = append(sections, track[start:cut+1])
		start = cut
	}
	return append(sections, track[start:])
}

// JoinSections concatenates shapes, the matched shapes of sections. It reports
// false when two neighbors do not meet, when a recorded point of a section is
// not covered by the shape of that section, or when the result does not start and
// end where the recording does.
//
// Each section is compared with its own shape only: on an out-and-back the way
// out also covers the points of the way back, so a comparison with the joined
// shape would not notice that part of the way back is missing.
func JoinSections(sections, shapes [][]ShapePoint) ([]ShapePoint, bool) {
	if len(shapes) == 0 || len(sections) != len(shapes) {
		return nil, false
	}
	joined := make([]ShapePoint, 0)
	for i, shape := range shapes {
		if len(sections[i]) == 0 || len(shape) == 0 || !covers(shape, sections[i]) {
			return nil, false
		}
		if len(joined) > 0 {
			if separation(joined[len(joined)-1], shape[0]) > joinMaxGap {
				return nil, false
			}
			if joined[len(joined)-1] == shape[0] {
				shape = shape[1:]
			}
		}
		joined = append(joined, shape...)
	}
	if len(joined) < 2 {
		return nil, false
	}

	last := sections[len(sections)-1]
	if separation(sections[0][0], joined[0]) > joinMaxDeviation ||
		separation(last[len(last)-1], joined[len(joined)-1]) > joinMaxDeviation {
		return nil, false
	}
	return joined, true
}

// separation is the distance between two points in meters.
func separation(a, b ShapePoint) float64 {
	p := planar(a, []ShapePoint{a, b})
	return p[0].distance(p[1])
}

// covers reports whether every point of section lies near shape.
func covers(shape, section []ShapePoint) bool {
	line := planar(section[0], shape)
	for _, p := range planar(section[0], section) {
		if distanceToLine(p, line) > joinMaxDeviation {
			return false
		}
	}
	return true
}

// distanceToLine is the distance from p to the nearest segment of line.
func distanceToLine(p planarPoint, line []planarPoint) float64 {
	nearest := math.Inf(1)
	for i := 1; i < len(line); i++ {
		a, b := line[i-1], line[i]
		dx, dy := b.x-a.x, b.y-a.y
		t := 0.0
		if length := dx*dx + dy*dy; length > 0 {
			t = math.Max(0, math.Min(1, ((p.x-a.x)*dx+(p.y-a.y)*dy)/length))
		}
		nearest = math.Min(nearest, p.distance(planarPoint{x: a.x + t*dx, y: a.y + t*dy}))
	}
	return nearest
}
