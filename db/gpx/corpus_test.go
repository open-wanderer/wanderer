package gpx

import (
	"bytes"
	"encoding/json"
	"errors"
	"math"
	"os"
	"path/filepath"
	"testing"
)

// The corpus is one on-disk, language-neutral fixture set at the repository
// root, shared with the TypeScript and Dart suites. go test runs with the
// package directory as its working directory, so it is two levels up. The
// corpus is never copied or embedded. See fixtures/gpx-corpus/README.md for
// the contract this file implements.
var corpusRoot = filepath.Join("..", "..", "fixtures", "gpx-corpus")

// Absolute tolerances, declared once here and never inline in a test body.
// They are the README's tolerance table, with no Go-specific loosening.
const (
	metreTolerance  = 1e-6 // metres: distance, elevation gain and loss
	degreeTolerance = 1e-9 // degrees: centroid only
)

// corpusMinFixtures makes a corpus that silently shrinks fail loudly.
const corpusMinFixtures = 20

// parseLimit mirrors the web DEFAULT_GPX_FIELD_LIMIT (25 MiB).
const parseLimit = 25 << 20

type corpusWaypoint struct {
	Lat         float64 `json:"lat"`
	Lon         float64 `json:"lon"`
	Name        string  `json:"name"`
	Description *string `json:"description"`
	Icon        *string `json:"icon"`
}

type corpusExpected struct {
	ID         string   `json:"id"`
	Covers     []string `json:"covers"`
	Derivation string   `json:"derivation"`
	Notes      string   `json:"notes"`
	Metrics    struct {
		Distance      float64 `json:"distance"`
		ElevationGain float64 `json:"elevationGain"`
		ElevationLoss float64 `json:"elevationLoss"`
		DurationMs    int64   `json:"durationMs"`
		PointCount    int     `json:"pointCount"`
		BoundingBox   struct {
			MinLat *float64 `json:"minLat"`
			MaxLat *float64 `json:"maxLat"`
			MinLon *float64 `json:"minLon"`
			MaxLon *float64 `json:"maxLon"`
		} `json:"boundingBox"`
		Centroid struct {
			Lat *float64 `json:"lat"`
			Lon *float64 `json:"lon"`
		} `json:"centroid"`
	} `json:"metrics"`
	Trail struct {
		Name          string           `json:"name"`
		Description   *string          `json:"description"`
		Lat           float64          `json:"lat"`
		Lon           float64          `json:"lon"`
		Date          *string          `json:"date"`
		Distance      float64          `json:"distance"`
		ElevationGain float64          `json:"elevationGain"`
		ElevationLoss float64          `json:"elevationLoss"`
		Duration      float64          `json:"duration"`
		MinLat        *float64         `json:"minLat"`
		MaxLat        *float64         `json:"maxLat"`
		MinLon        *float64         `json:"minLon"`
		MaxLon        *float64         `json:"maxLon"`
		Waypoints     []corpusWaypoint `json:"waypoints"`
	} `json:"trail"`
}

type corpusFixture struct {
	dir      string
	input    []byte
	expected corpusExpected
}

// loadCorpus reads every fixture directory under the corpus root.
func loadCorpus(t *testing.T) []corpusFixture {
	t.Helper()
	if _, err := os.Stat(corpusRoot); err != nil {
		t.Fatalf("GPX corpus not found at %q (%v): run go test with the working directory set to db/gpx", corpusRoot, err)
	}
	entries, err := os.ReadDir(corpusRoot) // already sorted by name
	if err != nil {
		t.Fatalf("reading corpus %q: %v", corpusRoot, err)
	}
	var fixtures []corpusFixture
	for _, e := range entries {
		if !e.IsDir() {
			continue
		}
		input, err := os.ReadFile(filepath.Join(corpusRoot, e.Name(), "input.gpx"))
		if err != nil {
			t.Fatalf("fixture %s: %v", e.Name(), err)
		}
		raw, err := os.ReadFile(filepath.Join(corpusRoot, e.Name(), "expected.json"))
		if err != nil {
			t.Fatalf("fixture %s: %v", e.Name(), err)
		}
		var exp corpusExpected
		if err := json.Unmarshal(raw, &exp); err != nil {
			t.Fatalf("fixture %s: expected.json: %v", e.Name(), err)
		}
		fixtures = append(fixtures, corpusFixture{dir: e.Name(), input: input, expected: exp})
	}
	if len(fixtures) < corpusMinFixtures {
		t.Fatalf("corpus holds %d fixtures, want at least %d (a fixture was deleted or the path is wrong)", len(fixtures), corpusMinFixtures)
	}
	return fixtures
}

// assertCorpusMatch is the one comparison helper. A positive tol compares by
// absolute difference, anything else compares exactly.
func assertCorpusMatch(t *testing.T, field string, got, want, tol float64) {
	t.Helper()
	if tol > 0 {
		if diff := math.Abs(got - want); !(diff <= tol) {
			t.Errorf("field %q: %v not within %v of %v", field, got, tol, want)
		}
		return
	}
	if got != want {
		t.Errorf("field %q: got %v, want %v", field, got, want)
	}
}

// assertCorpusNullable compares like assertCorpusMatch, except that a nil
// expectation (JSON null) asserts that the value is not finite.
func assertCorpusNullable(t *testing.T, field string, got float64, want *float64, tol float64) {
	t.Helper()
	if want == nil {
		if !math.IsNaN(got) && !math.IsInf(got, 0) {
			t.Errorf("field %q: got %v, want a value that is not finite (expected null)", field, got)
		}
		return
	}
	assertCorpusMatch(t, field, got, *want, tol)
}

// isEmptyMeasurement reports whether the expected metrics describe a measured
// source without a point: every count and metric 0, no bounding box, no centroid.
func (e corpusExpected) isEmptyMeasurement() bool {
	m := e.Metrics
	return m.PointCount == 0 && m.Distance == 0 && m.ElevationGain == 0 &&
		m.ElevationLoss == 0 && m.DurationMs == 0 &&
		m.BoundingBox.MinLat == nil && m.BoundingBox.MaxLat == nil &&
		m.BoundingBox.MinLon == nil && m.BoundingBox.MaxLon == nil &&
		m.Centroid.Lat == nil && m.Centroid.Lon == nil
}

// parseCorpus parses a fixture's input. Parse reports a measured source without
// a point as ErrNoTrack and returns no Result, which is how Go spells the
// corpus's empty measurement; parseCorpus returns nil for that outcome, and only
// for a fixture whose expectations are the empty measurement. Any other error
// fails the test.
func parseCorpus(t *testing.T, f corpusFixture) *Result {
	t.Helper()
	res, err := Parse(bytes.NewReader(f.input), parseLimit, "")
	if err == nil {
		return res
	}
	if errors.Is(err, ErrNoTrack) && f.expected.isEmptyMeasurement() {
		return nil
	}
	t.Fatalf("Parse: %v (expected point count %d)", err, f.expected.Metrics.PointCount)
	return nil
}

// emptyMeasurement is the measurement Go stands for when Parse reports
// ErrNoTrack. NaN is "no finite value" for the bounding box and centroid; it is
// built by hand because measure requires at least one point.
func emptyMeasurement() *Result {
	nan := math.NaN()
	return &Result{
		Bounds:   Bounds{MinLat: nan, MaxLat: nan, MinLon: nan, MaxLon: nan},
		Centroid: LatLon{Lat: nan, Lon: nan},
	}
}

func TestCorpusMetrics(t *testing.T) {
	for _, f := range loadCorpus(t) {
		t.Run(f.dir, func(t *testing.T) {
			res := parseCorpus(t, f)
			if res == nil {
				res = emptyMeasurement()
			}
			want := f.expected.Metrics
			assertCorpusMatch(t, "distance", res.Distance, want.Distance, metreTolerance)
			assertCorpusMatch(t, "elevationGain", res.ElevationGain, want.ElevationGain, metreTolerance)
			assertCorpusMatch(t, "elevationLoss", res.ElevationLoss, want.ElevationLoss, metreTolerance)
			assertCorpusMatch(t, "durationMs", float64(res.DurationMs), float64(want.DurationMs), 0)
			assertCorpusMatch(t, "pointCount", float64(res.PointCount), float64(want.PointCount), 0)
			assertCorpusNullable(t, "boundingBox.minLat", res.Bounds.MinLat, want.BoundingBox.MinLat, 0)
			assertCorpusNullable(t, "boundingBox.maxLat", res.Bounds.MaxLat, want.BoundingBox.MaxLat, 0)
			assertCorpusNullable(t, "boundingBox.minLon", res.Bounds.MinLon, want.BoundingBox.MinLon, 0)
			assertCorpusNullable(t, "boundingBox.maxLon", res.Bounds.MaxLon, want.BoundingBox.MaxLon, 0)
			assertCorpusNullable(t, "centroid.lat", res.Centroid.Lat, want.Centroid.Lat, degreeTolerance)
			assertCorpusNullable(t, "centroid.lon", res.Centroid.Lon, want.Centroid.Lon, degreeTolerance)
		})
	}
}

func TestCorpusIntegrity(t *testing.T) {
	for _, f := range loadCorpus(t) {
		t.Run(f.dir, func(t *testing.T) {
			if f.expected.ID != f.dir {
				t.Errorf("expected.id %q does not equal directory name %q", f.expected.ID, f.dir)
			}
			if f.expected.Derivation == "hand" {
				if _, err := os.Stat(filepath.Join(corpusRoot, f.dir, "DERIVATION.md")); err != nil {
					t.Errorf("derivation \"hand\" requires DERIVATION.md: %v", err)
				}
			}
		})
	}
}
