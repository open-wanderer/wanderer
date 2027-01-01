package gpx

import (
	"fmt"
	"math"
	"math/rand/v2"
	"strconv"
	"strings"
	"testing"
)

// assertWithinTolerance checks every point of res against the line kept for its
// segment.
func assertWithinTolerance(t *testing.T, res *Result, tolerance float64) {
	t.Helper()
	budget := simplifyWorkBudget
	for _, track := range res.tracks {
		for _, seg := range track.segments {
			kept, err := simplify(seg.lat, seg.lon, tolerance, &budget)
			if err != nil {
				t.Fatal(err)
			}
			if n := len(seg.lat); n > 0 && (kept[0] != 0 || kept[len(kept)-1] != n-1) {
				t.Fatalf("kept %v, want both ends of %d points", kept, n)
			}
			for k := 1; k < len(kept); k++ {
				from, to := kept[k-1], kept[k]
				if from >= to {
					t.Fatalf("kept indices are not in order: %v", kept)
				}
				lonScale := metersPerDegree * math.Cos(seg.lat[from]*math.Pi/180)
				bx, by := (seg.lon[to]-seg.lon[from])*lonScale, (seg.lat[to]-seg.lat[from])*metersPerDegree
				for i := from + 1; i < to; i++ {
					px, py := (seg.lon[i]-seg.lon[from])*lonScale, (seg.lat[i]-seg.lat[from])*metersPerDegree
					if d := math.Sqrt(squaredDistanceToSegment(px, py, bx, by)); d > tolerance {
						t.Fatalf("point %d is %.1f m off the line, want at most %.1f m", i, d, tolerance)
					}
				}
			}
		}
	}
}

func TestSimplifyStaysWithinTolerance(t *testing.T) {
	for _, f := range loadCorpus(t) {
		t.Run(f.dir, func(t *testing.T) {
			if res := parseCorpus(t, f); res != nil {
				assertWithinTolerance(t, res, 5)
				assertWithinTolerance(t, res, 50)
			}
		})
	}
	for c := 0; c < 1200; c++ {
		seed := uint64(c)*2654435761 + 12345
		res := mustParse(t, genDoc(rand.New(rand.NewPCG(seed, seed)), c%7), "")
		assertWithinTolerance(t, res, 50)
	}
}

func TestSimplifyTolerance(t *testing.T) {
	for diagonal, want := range map[float64]float64{0: 5, 1_000: 5, 5_000: 10, 15_000: 30, 25_000: 50, 400_000: 50} {
		if got := simplifyTolerance(diagonal); math.Abs(got-want) > 1e-9 {
			t.Errorf("simplifyTolerance(%v) = %v, want %v", diagonal, got, want)
		}
	}
	if got := simplifyTolerance(math.NaN()); got != 50 {
		t.Errorf("simplifyTolerance(NaN) = %v, want 50", got)
	}
}

// trackDoc is a track with a point about every 10 m between the corners, which
// are metres east and north of the equator at 0, 0.
func trackDoc(corners ...[2]float64) string {
	var sb strings.Builder
	sb.WriteString(`<gpx><trk><trkseg>`)
	for i := 1; i < len(corners); i++ {
		a, b := corners[i-1], corners[i]
		n := math.Ceil(math.Hypot(b[0]-a[0], b[1]-a[1]) / 10)
		for k := 0.0; k <= n; k++ {
			fmt.Fprintf(&sb, `<trkpt lat="%.7f" lon="%.7f"/>`,
				(a[1]+(b[1]-a[1])*k/n)/metersPerDegree, (a[0]+(b[0]-a[0])*k/n)/metersPerDegree)
		}
	}
	sb.WriteString(`</trkseg></trk></gpx>`)
	return sb.String()
}

func TestPolylineKeepsShape(t *testing.T) {
	for name, corners := range map[string][][2]float64{
		"nearly closed out and back": {{0, 0}, {1000, 0}, {1, 0}},
		"street corners":             {{0, 0}, {300, 0}, {300, 40}, {600, 40}, {600, 400}, {0, 400}, {0, 1}},
	} {
		t.Run(name, func(t *testing.T) {
			got, err := mustParse(t, trackDoc(corners...), "").Polyline()
			if err != nil {
				t.Fatal(err)
			}
			coords := decodePolyline(t, got)
			if len(coords) != len(corners) {
				t.Fatalf("kept %d points %v, want the %d corners", len(coords), coords, len(corners))
			}
			for i, c := range corners {
				if d := haversine(coords[i][0], coords[i][1], c[1]/metersPerDegree, c[0]/metersPerDegree); d > 2 {
					t.Errorf("point %d is %.1f m from its corner", i, d)
				}
			}
		})
	}
}

// genDoc writes one generated GPX document. The coordinates are formatted with
// the shortest round-tripping decimal, so Parse reads the generated values.
func genDoc(rng *rand.Rand, shape int) string {
	scales := []float64{1e-6, 1e-5, 1e-4, 1e-3, 1e-2, 1e-1}
	scale := scales[rng.IntN(len(scales))]
	baseLat := rng.Float64()*120 - 60
	baseLon := rng.Float64()*340 - 170

	walk := func(n int, step float64) [][2]float64 {
		pts := make([][2]float64, 0, n)
		lat, lon := baseLat, baseLon
		for i := 0; i < n; i++ {
			pts = append(pts, [2]float64{lat, lon})
			lat += (rng.Float64()*2 - 1) * step
			lon += (rng.Float64()*2 - 1) * step
		}
		return pts
	}

	var segs [][][2]float64
	switch shape {
	case 0: // random walk at a random step scale
		segs = [][][2]float64{walk(1+rng.IntN(400), scale)}
	case 1: // several segments
		for k := 2 + rng.IntN(3); k > 0; k-- {
			segs = append(segs, walk(1+rng.IntN(150), scale))
		}
	case 2: // vertical: constant longitude, with the odd off-line point
		n := 3 + rng.IntN(200)
		pts := make([][2]float64, 0, n)
		for i := 0; i < n; i++ {
			lon := baseLon
			if rng.IntN(8) == 0 && i != 0 && i != n-1 {
				lon += (rng.Float64()*2 - 1) * scale
			}
			pts = append(pts, [2]float64{baseLat + float64(i)*scale, lon})
		}
		segs = [][][2]float64{pts}
	case 3: // closed loop: first point equals last, so the base has length zero
		n := 4 + rng.IntN(200)
		radius := scale * float64(1+rng.IntN(50))
		pts := make([][2]float64, 0, n)
		for i := 0; i < n-1; i++ {
			a := 2 * math.Pi * float64(i) / float64(n-1)
			pts = append(pts, [2]float64{baseLat + radius*math.Sin(a), baseLon + radius*math.Cos(a)})
		}
		pts = append(pts, pts[0])
		segs = [][][2]float64{pts}
	case 4: // duplicate points
		raw := walk(2+rng.IntN(100), scale)
		var pts [][2]float64
		for _, p := range raw {
			for k := 1 + rng.IntN(3); k > 0; k-- {
				pts = append(pts, p)
			}
		}
		segs = [][][2]float64{pts}
	case 5: // spans above 0.2 degrees
		segs = [][][2]float64{walk(3+rng.IntN(60), 0.2+rng.Float64()*0.4)}
	default: // dense switchback, like fixture 12
		n := 20 + rng.IntN(300)
		pts := make([][2]float64, 0, n)
		for i := 0; i < n; i++ {
			side := 1.0
			if i%2 == 1 {
				side = -1
			}
			pts = append(pts, [2]float64{baseLat + float64(i)*0.0001, baseLon + side*0.0005*(1+rng.Float64()*0.2)})
		}
		segs = [][][2]float64{pts}
	}

	num := func(v float64) string { return strconv.FormatFloat(v, 'f', -1, 64) }
	var sb strings.Builder
	sb.WriteString(`<?xml version="1.0" encoding="UTF-8"?><gpx version="1.1" creator="test"><trk>`)
	for _, seg := range segs {
		sb.WriteString("<trkseg>")
		for _, p := range seg {
			fmt.Fprintf(&sb, `<trkpt lat="%s" lon="%s"></trkpt>`, num(p[0]), num(p[1]))
		}
		sb.WriteString("</trkseg>")
	}
	sb.WriteString("</trk></gpx>")
	return sb.String()
}
