package gpx

import (
	"slices"
	"testing"
)

// TestSegmentsMatchMeasuredSource pins Segments to the same point set the
// metrics, bounds and polyline read, over the whole corpus.
func TestSegmentsMatchMeasuredSource(t *testing.T) {
	for _, f := range loadCorpus(t) {
		t.Run(f.dir, func(t *testing.T) {
			res := parseCorpus(t, f)
			if res == nil {
				return
			}
			segs := res.Segments()
			total := 0
			for _, seg := range segs {
				if len(seg) == 0 {
					t.Fatal("an empty segment was returned")
				}
				total += len(seg)
			}
			if total != res.PointCount {
				t.Fatalf("segment points = %d, PointCount = %d", total, res.PointCount)
			}
			if total == 0 {
				return
			}
			if segs[0][0] != res.Start {
				t.Fatalf("first point %v, Start %v", segs[0][0], res.Start)
			}
			b := res.Bounds
			for _, seg := range segs {
				for _, p := range seg {
					if p.Lat < b.MinLat || p.Lat > b.MaxLat || p.Lon < b.MinLon || p.Lon > b.MaxLon {
						t.Fatalf("point %v outside bounds %+v", p, b)
					}
				}
			}
		})
	}
}

func TestSegmentsRouteOnlyAndMixed(t *testing.T) {
	route, _ := fixtureResult(t, "17-route-only-promotion")
	if len(route.Segments()) == 0 {
		t.Fatal("a route-only file must yield its promoted route points")
	}

	mixed, _ := fixtureResult(t, "18-mixed-rte-trk")
	routeFirst := LatLon{Lat: -33.85, Lon: 151.2}
	for _, seg := range mixed.Segments() {
		for _, p := range seg {
			if p == routeFirst {
				t.Fatalf("a mixed file returned the route point %v", p)
			}
		}
	}
}

func TestSegmentsMultiSegment(t *testing.T) {
	res, _ := fixtureResult(t, "09-multi-segment-planner-route")
	if n := len(res.Segments()); n < 2 {
		t.Fatalf("segments = %d, want more than one", n)
	}
}

func TestSegmentsAreCopies(t *testing.T) {
	res, _ := fixtureResult(t, "09-multi-segment-planner-route")
	before, err := res.Polyline()
	if err != nil {
		t.Fatal(err)
	}
	first := res.Segments()
	want := make([][]LatLon, len(first))
	for i := range first {
		want[i] = slices.Clone(first[i])
	}

	for i := range first {
		for j := range first[i] {
			first[i][j] = LatLon{Lat: 99, Lon: 99}
		}
		first[i] = append(first[i][:0], LatLon{})
	}

	second := res.Segments()
	if len(second) != len(want) {
		t.Fatalf("segment count changed: %d, want %d", len(second), len(want))
	}
	for i := range want {
		if !slices.Equal(second[i], want[i]) {
			t.Fatalf("segment %d changed after the caller mutated its copy", i)
		}
	}
	after, err := res.Polyline()
	if err != nil {
		t.Fatal(err)
	}
	if after != before {
		t.Fatal("Polyline changed after the caller mutated Segments")
	}
}
