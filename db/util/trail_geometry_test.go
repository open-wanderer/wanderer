package util

import (
	"bytes"
	"errors"
	"os"
	"path/filepath"
	"testing"

	"github.com/pocketbase/pocketbase/core"
	"pocketbase/gpx"
)

func TestGeometryFromResult(t *testing.T) {
	t.Run("no result collapses the box onto the record's lat and lon", func(t *testing.T) {
		g, err := GeometryFromResult(nil, 47.5, 11.5)
		if err != nil {
			t.Fatalf("err = %v", err)
		}
		want := TrailGeometry{MinLat: 47.5, MaxLat: 47.5, MinLon: 11.5, MaxLon: 11.5}
		if *g != want {
			t.Errorf("geometry = %+v, want %+v", *g, want)
		}
	})

	t.Run("a mixed rte and trk file is measured from its track", func(t *testing.T) {
		input, err := os.ReadFile(filepath.Join("..", "..", "fixtures", "gpx-corpus", "18-mixed-rte-trk", "input.gpx"))
		if err != nil {
			t.Fatal(err)
		}
		res, err := gpx.Parse(bytes.NewReader(input), 25<<20, "")
		if err != nil {
			t.Fatal(err)
		}
		wantPolyline, err := res.Polyline()
		if err != nil {
			t.Fatal(err)
		}

		g, err := GeometryFromResult(res, 0, 0)
		if err != nil {
			t.Fatalf("err = %v", err)
		}
		if g.MinLat != res.Bounds.MinLat || g.MaxLat != res.Bounds.MaxLat ||
			g.MinLon != res.Bounds.MinLon || g.MaxLon != res.Bounds.MaxLon {
			t.Errorf("bbox = %v/%v/%v/%v, want %+v", g.MinLat, g.MaxLat, g.MinLon, g.MaxLon, res.Bounds)
		}
		if g.Polyline != wantPolyline || g.Polyline == "" {
			t.Errorf("polyline = %q, want %q", g.Polyline, wantPolyline)
		}
		if want := HaversineDistance(res.Bounds.MinLat, res.Bounds.MinLon, res.Bounds.MaxLat, res.Bounds.MaxLon); g.BoundingBoxDiagonal != want {
			t.Errorf("diagonal = %v, want %v", g.BoundingBoxDiagonal, want)
		}
	})

	t.Run("a polyline over the limit is dropped and the bbox kept", func(t *testing.T) {
		lowerPolylineLimit(t, 1)
		res := polylineParse(t, corpusInput(t, "18-mixed-rte-trk"))

		g, err := GeometryFromResult(res, 0, 0)
		if !errors.Is(err, ErrPolylineTooLong) {
			t.Fatalf("err = %v, want ErrPolylineTooLong", err)
		}
		if g == nil || g.Polyline != "" {
			t.Fatalf("geometry = %+v, want it without a polyline", g)
		}
		if got := (gpx.Bounds{MinLat: g.MinLat, MaxLat: g.MaxLat, MinLon: g.MinLon, MaxLon: g.MaxLon}); got != res.Bounds {
			t.Errorf("bbox = %+v, want %+v", got, res.Bounds)
		}
	})
}

// lowerPolylineLimit lowers the package seam for one test. Tests that call it
// must not run in parallel.
func lowerPolylineLimit(t *testing.T, limit int) {
	t.Helper()
	previous := polylineLimit
	polylineLimit = limit
	t.Cleanup(func() { polylineLimit = previous })
}

func TestCapPolyline(t *testing.T) {
	got, err := capPolyline("abcdef", 3)
	if got != "" || !errors.Is(err, ErrPolylineTooLong) {
		t.Errorf("capPolyline(abcdef, 3) = %q, %v; want empty, ErrPolylineTooLong", got, err)
	}
	got, err = capPolyline("abc", 3)
	if got != "abc" || err != nil {
		t.Errorf("capPolyline(abc, 3) = %q, %v; want abc, nil", got, err)
	}
}

func TestApplyGeometry(t *testing.T) {
	trails := core.NewBaseCollection("trails")
	trails.Fields.Add(
		&core.TextField{Name: "polyline"},
		&core.NumberField{Name: "min_lat"},
		&core.NumberField{Name: "max_lat"},
		&core.NumberField{Name: "min_lon"},
		&core.NumberField{Name: "max_lon"},
		&core.NumberField{Name: "bounding_box_diagonal"},
	)
	record := core.NewRecord(trails)
	record.Set("polyline", "stale")

	ApplyGeometry(record, &TrailGeometry{MinLat: 1, MaxLat: 2, MinLon: 3, MaxLon: 4, BoundingBoxDiagonal: 5})

	if got := record.GetString("polyline"); got != "" {
		t.Errorf("polyline = %q, want the stale value cleared", got)
	}
	for field, want := range map[string]float64{"min_lat": 1, "max_lat": 2, "min_lon": 3, "max_lon": 4, "bounding_box_diagonal": 5} {
		if got := record.GetFloat(field); got != want {
			t.Errorf("%s = %v, want %v", field, got, want)
		}
	}
}
