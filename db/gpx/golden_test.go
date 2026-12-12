package gpx

import (
	"bytes"
	"fmt"
	"math"
	"math/rand/v2"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
)

// These tests pin Result.Polyline to the polyline gpxgo v1.4.0 wrote, which is
// the polyline existing trails store. It is frozen in testdata/gpxgo-v1.4.0
// because gpxgo is not a dependency. Only Result.Polyline encodes here.

// goldenDir holds the frozen polylines: corpus.txt (one line per corpus fixture
// that is not skipped) and generated.txt (one line per seeded document).
const goldenDir = "testdata/gpxgo-v1.4.0"

// goldenSkips are the corpus fixtures where gpxgo v1.4.0 and this package do
// not read the same point set, so byte identity is not claimed. Each reason
// records the observed difference. A skipped fixture has no line in
// corpus.txt, and TestPolylineGoldenCorpus fails on a skipped fixture that has
// one.
var goldenSkips = []struct{ dir, reason string }{
	{"14-positionless-ends", `gpxgo fails the whole parse on <wpt lat="bad"> (strconv.ParseFloat), and would read a <trkpt> without lat as 0; this package drops unusable points and waypoints`},
	{"17-route-only-promotion", "gpxgo ignores <rte> for the polyline and yields an empty string; this package promotes routes, so a route-only file gets a real polyline"},
	{"20-empty-trk-route-fallback", "gpxgo ignores <rte> for the polyline and yields an empty string; this package promotes the routes when no track has a usable point"},
}

func goldenSkip(dir string) (string, bool) {
	for _, s := range goldenSkips {
		if s.dir == dir {
			return s.reason, true
		}
	}
	return "", false
}

// readGoldenLines returns the data lines of a frozen golden file. Lines that
// start with '#' are header lines and are dropped. A polyline only uses bytes
// 63-126, so a data line never contains a space, '#' or a newline.
func readGoldenLines(t *testing.T, name string) []string {
	t.Helper()
	raw, err := os.ReadFile(filepath.Join(goldenDir, name))
	if err != nil {
		t.Fatalf("read golden file: %v", err)
	}
	if bytes.Contains(raw, []byte("\r")) {
		t.Fatalf("%s contains a carriage return; the golden files use LF only", name)
	}
	if len(raw) == 0 || raw[len(raw)-1] != '\n' {
		t.Fatalf("%s does not end in a newline", name)
	}
	parts := strings.Split(string(raw), "\n")
	parts = parts[:len(parts)-1]
	lines := make([]string, 0, len(parts))
	for _, line := range parts {
		if strings.HasPrefix(line, "#") {
			continue
		}
		lines = append(lines, line)
	}
	return lines
}

func TestPolylineGoldenCorpus(t *testing.T) {
	golden := map[string]string{}
	for _, line := range readGoldenLines(t, "corpus.txt") {
		dir, poly, ok := strings.Cut(line, " ")
		if !ok {
			t.Fatalf("corpus.txt line has no space: %.80q", line)
		}
		if _, dup := golden[dir]; dup {
			t.Fatalf("corpus.txt has more than one line for %s", dir)
		}
		golden[dir] = poly
	}

	seen := map[string]bool{}
	for _, f := range loadCorpus(t) {
		seen[f.dir] = true
		t.Run(f.dir, func(t *testing.T) {
			want, has := golden[f.dir]
			if reason, skip := goldenSkip(f.dir); skip {
				if has {
					t.Fatalf("skipped fixture (%s) has a golden line; remove one of them", reason)
				}
				return
			}
			if !has {
				t.Fatalf("fixture has no golden line in %s/corpus.txt", goldenDir)
			}
			res := parseCorpus(t, f)
			if res == nil {
				// A file without a measured point has no Result and stores an
				// empty polyline.
				if want != "" {
					t.Fatalf("golden polyline for a file without a measured point: %.60q; want an empty one", want)
				}
				return
			}
			got, err := res.Polyline()
			if err != nil {
				t.Fatalf("Polyline: %v", err)
			}
			if got != want {
				t.Fatalf("polyline differs from the frozen gpxgo v1.4.0 output:\n got %q\nwant %q", got, want)
			}
		})
	}
	for dir := range golden {
		if !seen[dir] {
			t.Errorf("corpus.txt has a line for %s, which is not a corpus fixture", dir)
		}
	}
}

// goldenCases is the number of generated documents, at least 1000.
const goldenCases = 1200

// genDoc writes one generated GPX document. The coordinates are formatted with
// the shortest round-tripping decimal, so gpxgo and Parse read the same values.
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
	case 5: // spans above 0.2 degrees, gpxgo's haversine branch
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
	sb.WriteString(`<?xml version="1.0" encoding="UTF-8"?><gpx version="1.1" creator="golden"><trk>`)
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

// TestPolylineGoldenGenerated regenerates the seeded documents and compares
// each polyline to line N of generated.txt. The documents are not stored; if
// math/rand/v2 ever changed its stream, the polyline would differ and this
// test would fail instead of passing silently.
func TestPolylineGoldenGenerated(t *testing.T) {
	const shapes = 7
	lines := readGoldenLines(t, "generated.txt")
	if len(lines) != goldenCases {
		t.Fatalf("generated.txt has %d data lines, want %d", len(lines), goldenCases)
	}
	for c := 0; c < goldenCases; c++ {
		seed := uint64(c)*2654435761 + 12345
		rng := rand.New(rand.NewPCG(seed, seed))
		shape := c % shapes
		doc := genDoc(rng, shape)

		res, err := Parse(strings.NewReader(doc), parseLimit, "")
		if err != nil {
			t.Fatalf("case %d (seed %d, shape %d): Parse: %v", c, seed, shape, err)
		}
		got, err := res.Polyline()
		if err != nil {
			t.Fatalf("case %d (seed %d, shape %d): Polyline: %v", c, seed, shape, err)
		}
		if got != lines[c] {
			t.Fatalf("case %d (seed %d, shape %d): polyline differs from the frozen gpxgo v1.4.0 output:\n got %.200q\nwant %.200q", c, seed, shape, got, lines[c])
		}
	}
}
