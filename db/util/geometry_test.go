package util

import (
	"bytes"
	"errors"
	"os"
	"path/filepath"
	"testing"

	"github.com/pocketbase/pocketbase/core"
	pbtests "github.com/pocketbase/pocketbase/tests"
	"github.com/pocketbase/pocketbase/tools/filesystem"
	"pocketbase/gpx"
)

const geometryTestMaxGpx = 25 << 20

func setupTrailCoordinatesApp(t *testing.T) *pbtests.TestApp {
	t.Helper()
	app, err := pbtests.NewTestApp(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(app.Cleanup)

	trails := core.NewBaseCollection("trails")
	trails.Fields.Add(
		&core.TextField{Name: "name"},
		&core.FileField{Name: "gpx", MaxSelect: 1, MaxSize: 10 << 20},
	)
	if err := app.Save(trails); err != nil {
		t.Fatal(err)
	}
	return app
}

// storedTrail saves a trail with the given gpx bytes (none when empty) and
// reloads it, so TrailCoordinates reads the stored file.
func storedTrail(t *testing.T, app core.App, content []byte) *core.Record {
	t.Helper()
	c, err := app.FindCollectionByNameOrId("trails")
	if err != nil {
		t.Fatal(err)
	}
	record := core.NewRecord(c)
	record.Set("name", "t")
	if len(content) > 0 {
		f, err := filesystem.NewFileFromBytes(content, "track.gpx")
		if err != nil {
			t.Fatal(err)
		}
		record.Set("gpx", f)
	}
	if err := app.Save(record); err != nil {
		t.Fatal(err)
	}
	reloaded, err := app.FindRecordById("trails", record.Id)
	if err != nil {
		t.Fatal(err)
	}
	return reloaded
}

func corpusInput(t *testing.T, dir string) []byte {
	t.Helper()
	input, err := os.ReadFile(filepath.Join("..", "..", "fixtures", "gpx-corpus", dir, "input.gpx"))
	if err != nil {
		t.Fatal(err)
	}
	return input
}

func corpusPointCount(t *testing.T, input []byte) int {
	t.Helper()
	res, err := gpx.Parse(bytes.NewReader(input), geometryTestMaxGpx, "")
	if err != nil {
		t.Fatal(err)
	}
	return res.PointCount
}

func TestTrailCoordinatesRouteOnly(t *testing.T) {
	app := setupTrailCoordinatesApp(t)
	input := corpusInput(t, "17-route-only-promotion")
	want := corpusPointCount(t, input)
	if want == 0 {
		t.Fatal("fixture 17 has no measured points")
	}

	a := storedTrail(t, app, input)
	b := storedTrail(t, app, input)

	coords, err := TrailCoordinates(app, a)
	if err != nil {
		t.Fatal(err)
	}
	if len(coords) != want {
		t.Fatalf("points = %d, want %d", len(coords), want)
	}

	metrics, err := TrailGeometrySimilarity(app, a, b)
	if err != nil {
		t.Fatalf("two route-only trails must compare, got %v", err)
	}
	if metrics.MaxDistanceMeters != 0 {
		t.Errorf("identical trails differ by %v m", metrics.MaxDistanceMeters)
	}
}

func TestTrailCoordinatesMixed(t *testing.T) {
	app := setupTrailCoordinatesApp(t)
	input := corpusInput(t, "18-mixed-rte-trk")
	want := corpusPointCount(t, input)

	coords, err := TrailCoordinates(app, storedTrail(t, app, input))
	if err != nil {
		t.Fatal(err)
	}
	if len(coords) != want {
		t.Fatalf("points = %d, want the %d track points", len(coords), want)
	}
	for _, c := range coords {
		if c == [2]float64{-33.85, 151.2} {
			t.Fatalf("the route's first point %v was returned", c)
		}
	}
}

func TestTrailCoordinatesEmpty(t *testing.T) {
	app := setupTrailCoordinatesApp(t)

	t.Run("no gpx", func(t *testing.T) {
		coords, err := TrailCoordinates(app, storedTrail(t, app, nil))
		if coords != nil || err != nil {
			t.Fatalf("got %v, %v; want nil, nil", coords, err)
		}
	})

	t.Run("no track", func(t *testing.T) {
		record := storedTrail(t, app, []byte(`<gpx><trk><trkseg></trkseg></trk></gpx>`))
		coords, err := TrailCoordinates(app, record)
		if coords != nil || err != nil {
			t.Fatalf("got %v, %v; want nil, nil", coords, err)
		}
	})
}

func TestTrailCoordinatesDropsBadPoints(t *testing.T) {
	app := setupTrailCoordinatesApp(t)
	record := storedTrail(t, app, []byte(`<gpx><trk><trkseg>
<trkpt lat="46.60" lon="7.20"/>
<trkpt lon="7.21"/>
<trkpt lat="46.62" lon="7.22"/>
</trkseg></trk></gpx>`))

	coords, err := TrailCoordinates(app, record)
	if err != nil {
		t.Fatal(err)
	}
	if len(coords) != 2 {
		t.Fatalf("points = %v, want 2", coords)
	}
	for _, c := range coords {
		if c[0] == 0 {
			t.Fatalf("a point without lat came back as %v", c)
		}
	}
}

func TestTrailCoordinatesTruncated(t *testing.T) {
	app := setupTrailCoordinatesApp(t)
	input := corpusInput(t, "10-realistic-track")
	record := storedTrail(t, app, input[:len(input)/2])

	coords, err := TrailCoordinates(app, record)
	if err == nil {
		t.Fatalf("a truncated file returned %d points and no error", len(coords))
	}
	if !errors.Is(err, gpx.ErrTruncated) {
		t.Fatalf("error = %v, want gpx.ErrTruncated", err)
	}
}
