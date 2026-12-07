package util

import (
	"bytes"
	"testing"

	"github.com/pocketbase/pocketbase/core"
	pbtests "github.com/pocketbase/pocketbase/tests"
	"github.com/pocketbase/pocketbase/tools/filesystem"
	"pocketbase/gpx"
)

func setupPolylineApp(t *testing.T) *pbtests.TestApp {
	t.Helper()
	app, err := pbtests.NewTestApp(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(app.Cleanup)

	trails := core.NewBaseCollection("trails")
	trails.Fields.Add(
		&core.NumberField{Name: "lat"},
		&core.NumberField{Name: "lon"},
		&core.NumberField{Name: "min_lat"},
		&core.NumberField{Name: "max_lat"},
		&core.NumberField{Name: "min_lon"},
		&core.NumberField{Name: "max_lon"},
		&core.NumberField{Name: "bounding_box_diagonal"},
		&core.NumberField{Name: "distance"},
		&core.NumberField{Name: "elevation_gain"},
		&core.NumberField{Name: "elevation_loss"},
		&core.NumberField{Name: "duration"},
		&core.TextField{Name: "polyline", Max: 5242880},
		&core.FileField{Name: "gpx", MaxSelect: 1, MaxSize: 10 << 20},
	)
	if err := app.Save(trails); err != nil {
		t.Fatal(err)
	}
	return app
}

// polylineTrail stores a trail with the given gpx bytes (none when empty) and
// the given values, then reloads it, so SavePolyline reads the stored file.
func polylineTrail(t *testing.T, app core.App, content []byte, values map[string]any) *core.Record {
	t.Helper()
	c, err := app.FindCollectionByNameOrId("trails")
	if err != nil {
		t.Fatal(err)
	}
	record := core.NewRecord(c)
	for k, v := range values {
		record.Set(k, v)
	}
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
	return polylineReload(t, app, record.Id)
}

func polylineReload(t *testing.T, app core.App, id string) *core.Record {
	t.Helper()
	r, err := app.FindRecordById("trails", id)
	if err != nil {
		t.Fatal(err)
	}
	return r
}

func polylineParse(t *testing.T, input []byte) *gpx.Result {
	t.Helper()
	res, err := gpx.Parse(bytes.NewReader(input), geometryTestMaxGpx, "")
	if err != nil {
		t.Fatal(err)
	}
	return res
}

func assertBounds(t *testing.T, r *core.Record, b gpx.Bounds) {
	t.Helper()
	got := gpx.Bounds{
		MinLat: r.GetFloat("min_lat"), MaxLat: r.GetFloat("max_lat"),
		MinLon: r.GetFloat("min_lon"), MaxLon: r.GetFloat("max_lon"),
	}
	if got != b {
		t.Fatalf("bounds = %+v, want %+v", got, b)
	}
}

func TestSavePolylineRouteOnly(t *testing.T) {
	app := setupPolylineApp(t)
	input := corpusInput(t, "17-route-only-promotion")
	res := polylineParse(t, input)
	want, err := res.Polyline()
	if err != nil {
		t.Fatal(err)
	}
	if want == "" {
		t.Fatal("fixture 17 has no polyline")
	}

	record := polylineTrail(t, app, input, map[string]any{"lat": 1, "lon": 2})
	if record.GetString("polyline") != "" {
		t.Fatal("a stored trail must start without a polyline")
	}
	if err := SavePolyline(app, record); err != nil {
		t.Fatalf("SavePolyline: %v", err)
	}

	got := polylineReload(t, app, record.Id)
	if got.GetString("polyline") != want {
		t.Fatalf("polyline = %q, want %q", got.GetString("polyline"), want)
	}
	assertBounds(t, got, res.Bounds)
}

func TestSavePolylineMixedBboxFromTrack(t *testing.T) {
	app := setupPolylineApp(t)
	input := corpusInput(t, "18-mixed-rte-trk")
	res := polylineParse(t, input)

	record := polylineTrail(t, app, input, map[string]any{"lat": 1, "lon": 2})
	if err := SavePolyline(app, record); err != nil {
		t.Fatalf("SavePolyline: %v", err)
	}

	got := polylineReload(t, app, record.Id)
	assertBounds(t, got, res.Bounds)
	if got.GetFloat("min_lat") <= -33.85 && -33.85 <= got.GetFloat("max_lat") &&
		got.GetFloat("min_lon") <= 151.2 && 151.2 <= got.GetFloat("max_lon") {
		t.Fatalf("the route point (-33.85, 151.2) widened the bbox: %+v", res.Bounds)
	}
}

func TestSavePolylineNoTrack(t *testing.T) {
	app := setupPolylineApp(t)
	record := polylineTrail(t, app, []byte(`<gpx><trk><trkseg></trkseg></trk></gpx>`),
		map[string]any{"lat": 47.1, "lon": 11.2, "polyline": "OLD"})

	if err := SavePolyline(app, record); err != nil {
		t.Fatalf("ErrNoTrack must be success, got %v", err)
	}

	got := polylineReload(t, app, record.Id)
	if got.GetString("polyline") != "" {
		t.Fatalf("polyline = %q, want empty", got.GetString("polyline"))
	}
	assertBounds(t, got, gpx.Bounds{MinLat: 47.1, MaxLat: 47.1, MinLon: 11.2, MaxLon: 11.2})
	if d := got.GetFloat("bounding_box_diagonal"); d != 0 {
		t.Fatalf("diagonal = %v, want 0", d)
	}
}

func TestSavePolylineNoGpx(t *testing.T) {
	app := setupPolylineApp(t)
	record := polylineTrail(t, app, nil, map[string]any{"lat": 47.1, "lon": 11.2})

	if err := SavePolyline(app, record); err != nil {
		t.Fatalf("SavePolyline: %v", err)
	}

	got := polylineReload(t, app, record.Id)
	assertBounds(t, got, gpx.Bounds{MinLat: 47.1, MaxLat: 47.1, MinLon: 11.2, MaxLon: 11.2})
}

func TestSavePolylineKeepsMetrics(t *testing.T) {
	app := setupPolylineApp(t)
	record := polylineTrail(t, app, corpusInput(t, "17-route-only-promotion"), map[string]any{
		"lat": 1, "lon": 2, "distance": 999, "elevation_gain": 5, "elevation_loss": 6, "duration": 7,
	})

	if err := SavePolyline(app, record); err != nil {
		t.Fatalf("SavePolyline: %v", err)
	}

	got := polylineReload(t, app, record.Id)
	for field, want := range map[string]float64{
		"distance": 999, "elevation_gain": 5, "elevation_loss": 6, "duration": 7,
	} {
		if v := got.GetFloat(field); v != want {
			t.Errorf("%s = %v, want %v", field, v, want)
		}
	}
}

func TestSavePolylineReplacesStale(t *testing.T) {
	app := setupPolylineApp(t)
	input := corpusInput(t, "17-route-only-promotion")
	want, err := polylineParse(t, input).Polyline()
	if err != nil {
		t.Fatal(err)
	}

	record := polylineTrail(t, app, input, map[string]any{"lat": 1, "lon": 2, "polyline": "OLD"})
	if err := SavePolyline(app, record); err != nil {
		t.Fatalf("SavePolyline: %v", err)
	}

	if got := polylineReload(t, app, record.Id).GetString("polyline"); got != want {
		t.Fatalf("polyline = %q, want %q", got, want)
	}
}

func TestSavePolylineUnreadable(t *testing.T) {
	app := setupPolylineApp(t)
	input := corpusInput(t, "01-two-point-segment")
	record := polylineTrail(t, app, input[:len(input)/2], map[string]any{"lat": 1, "lon": 2, "polyline": "OLD"})

	if err := SavePolyline(app, record); err == nil {
		t.Fatal("a truncated file must return an error")
	}

	if got := polylineReload(t, app, record.Id).GetString("polyline"); got != "OLD" {
		t.Fatalf("polyline = %q, want the untouched OLD", got)
	}
}

// A file that is new in this save and unusable resets the geometry (D-06a),
// as federation ingest and the importer see it: the record's gpx differs from
// Original().
func TestSavePolylineNewUnreadableFileResetsGeometry(t *testing.T) {
	app := setupPolylineApp(t)
	record := polylineTrail(t, app, corpusInput(t, "17-route-only-promotion"), map[string]any{
		"lat": 1, "lon": 2, "polyline": "OLD", "distance": 999,
	})
	truncated := corpusInput(t, "01-two-point-segment")
	file, err := filesystem.NewFileFromBytes(truncated[:len(truncated)/2], "replaced.gpx")
	if err != nil {
		t.Fatal(err)
	}
	record.Set("gpx", file)
	if err := app.Save(record); err != nil {
		t.Fatal(err)
	}

	if err := SavePolyline(app, record); err != nil {
		t.Fatalf("a new unusable file must reset the geometry and succeed, got %v", err)
	}

	got := polylineReload(t, app, record.Id)
	if p := got.GetString("polyline"); p != "" {
		t.Errorf("polyline = %q, want empty", p)
	}
	assertBounds(t, got, gpx.Bounds{MinLat: 1, MaxLat: 1, MinLon: 2, MaxLon: 2})
	if d := got.GetFloat("bounding_box_diagonal"); d != 0 {
		t.Errorf("diagonal = %v, want 0", d)
	}
	if d := got.GetFloat("distance"); d != 999 {
		t.Errorf("distance = %v, want the untouched 999", d)
	}
}

// A polyline that has to be dropped still saves the real bbox, and SavePolyline
// reports it as saved: the migration keeps the bounds it stored and the
// backfill reindexes the trail (D-11a). It is idempotent, because the backfill
// re-selects a trail with an empty polyline on every boot.
func TestSavePolylineDroppedPolylineKeepsBounds(t *testing.T) {
	lowerPolylineLimit(t, 1)
	app := setupPolylineApp(t)
	input := corpusInput(t, "17-route-only-promotion")
	res := polylineParse(t, input)
	record := polylineTrail(t, app, input, map[string]any{"lat": 1, "lon": 2, "polyline": "OLD"})

	if err := SavePolyline(app, record); err != nil {
		t.Fatalf("a saved geometry must not be reported as a failure, got %v", err)
	}

	got := polylineReload(t, app, record.Id)
	if p := got.GetString("polyline"); p != "" {
		t.Errorf("polyline = %q, want the dropped polyline empty", p)
	}
	assertBounds(t, got, res.Bounds)
	want := HaversineDistance(res.Bounds.MinLat, res.Bounds.MinLon, res.Bounds.MaxLat, res.Bounds.MaxLon)
	if d := got.GetFloat("bounding_box_diagonal"); d != want || d <= 0 {
		t.Errorf("diagonal = %v, want %v (> 0)", d, want)
	}

	if err := SavePolyline(app, got); err != nil {
		t.Fatalf("second SavePolyline: %v", err)
	}
	again := polylineReload(t, app, record.Id)
	assertBounds(t, again, res.Bounds)
	if again.GetString("polyline") != "" || again.GetFloat("bounding_box_diagonal") != want {
		t.Errorf("second save changed the geometry: polyline %q, diagonal %v", again.GetString("polyline"), again.GetFloat("bounding_box_diagonal"))
	}
}
