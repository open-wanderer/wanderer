package gpxsave_test

import (
	"bytes"
	"io"
	"net/http"
	"net/http/httptest"
	"testing"

	"pocketbase/gpx"
	"pocketbase/services/dem/demtest"
)

const elevationCorrectPath = "/elevation/correct"

func storedGpxBytes(t *testing.T, f gpxSaveFixture, collection, id string) (name string, content []byte) {
	t.Helper()
	record, err := f.app.FindRecordById(collection, id)
	if err != nil {
		t.Fatal(err)
	}
	name = record.GetString("gpx")
	fsys, err := f.app.NewFilesystem()
	if err != nil {
		t.Fatal(err)
	}
	defer fsys.Close()
	reader, err := fsys.GetReader(record.BaseFilesPath() + "/" + name)
	if err != nil {
		t.Fatal(err)
	}
	defer reader.Close()
	content, err = io.ReadAll(reader)
	if err != nil {
		t.Fatal(err)
	}
	return name, content
}

func TestElevationCorrectTracer(t *testing.T) {
	f := newGpxSaveFixture(t)
	created := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Walk", true))
	id, _ := created["id"].(string)
	if got := num(t, created, "elevation_gain"); got != 30 {
		t.Fatalf("file gain = %v, want 30", got)
	}

	terrain := []float64{100, 160}
	fake := demtest.NewFake(t, func(i int, _, _ float64) *float64 {
		h := terrain[i]
		return &h
	})
	t.Setenv("VALHALLA_URL", fake.URL())

	gpxName, gpxBytes := storedGpxBytes(t, f, "trails", id)

	ref, err := gpx.Parse(bytes.NewReader(gpxWithHeights(terrain...)), 25<<20, "")
	if err != nil {
		t.Fatal(err)
	}
	if ref.ElevationGain == 30 {
		t.Fatal("the reference must differ from the file's gain")
	}

	rec := elevationRequest(t, f.handler, f.user, elevationCorrectPath,
		map[string]string{"collection": "trails", "id": id, "direction": "dem"})
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
	}
	body := decodeBody(t, rec)
	if got := num(t, body, "elevation_gain"); got != ref.ElevationGain {
		t.Errorf("answer gain = %v, want %v", got, ref.ElevationGain)
	}
	if got := num(t, body, "elevation_loss"); got != ref.ElevationLoss {
		t.Errorf("answer loss = %v, want %v", got, ref.ElevationLoss)
	}
	if body["terrain"] != true || body["file_heights"] != true {
		t.Errorf("terrain/file_heights = %v/%v, want true/true", body["terrain"], body["file_heights"])
	}

	stored, err := f.app.FindRecordById("trails", id)
	if err != nil {
		t.Fatal(err)
	}
	if got := stored.GetFloat("elevation_gain"); got != ref.ElevationGain {
		t.Errorf("stored gain = %v, want %v", got, ref.ElevationGain)
	}
	if got := stored.GetFloat("elevation_loss"); got != ref.ElevationLoss {
		t.Errorf("stored loss = %v, want %v", got, ref.ElevationLoss)
	}

	_, version, doc := storedTrack(t, f.app, "trails", id)
	if version != gpx.GeoJSONVersion {
		t.Errorf("track_version = %d, want %d", version, gpx.GeoJSONVersion)
	}
	if doc == nil {
		t.Fatal("the track must be stored")
	}
	props, _ := doc["wanderer"].(map[string]any)
	if props["elevation"] != "dem" {
		t.Errorf("wanderer.elevation = %v, want dem", props["elevation"])
	}
	heights := trackHeights(t, doc)
	if len(heights) != 2 || heights[0] != 100 || heights[1] != 160 {
		t.Errorf("track heights = %v, want [100 160]", heights)
	}
	if keys := trackObjects(t, f.app, "trails", id); len(keys) != 1 {
		t.Errorf("track objects = %v, want exactly one", keys)
	}

	afterName, afterBytes := storedGpxBytes(t, f, "trails", id)
	if afterName != gpxName {
		t.Errorf("gpx name %q -> %q, want unchanged", gpxName, afterName)
	}
	if !bytes.Equal(afterBytes, gpxBytes) {
		t.Error("the stored gpx bytes changed")
	}
	if got := fake.Requests(); got != 1 {
		t.Errorf("valhalla requests = %d, want 1", got)
	}
}

// trackHeights returns the heights of the first feature of a track document.
func trackHeights(t *testing.T, doc map[string]any) []float64 {
	t.Helper()
	var out []float64
	var walk func(v any)
	walk = func(v any) {
		list, ok := v.([]any)
		if !ok {
			return
		}
		if len(list) >= 3 {
			if _, isNum := list[0].(float64); isNum {
				if h, ok := list[2].(float64); ok {
					out = append(out, h)
				}
				return
			}
		}
		for _, item := range list {
			walk(item)
		}
	}
	features, _ := doc["features"].([]any)
	for _, feature := range features {
		fm, _ := feature.(map[string]any)
		geometry, _ := fm["geometry"].(map[string]any)
		walk(geometry["coordinates"])
	}
	return out
}

func correct(t *testing.T, f gpxSaveFixture, collection, id, direction string) *httptest.ResponseRecorder {
	t.Helper()
	return elevationRequest(t, f.handler, f.user, elevationCorrectPath,
		map[string]string{"collection": collection, "id": id, "direction": direction})
}

func TestElevationCorrectRestoresFileHeights(t *testing.T) {
	f := newGpxSaveFixture(t)
	created := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Walk", true))
	id, _ := created["id"].(string)

	terrain := []float64{100, 160}
	fake := demtest.NewFake(t, func(i int, _, _ float64) *float64 {
		h := terrain[i]
		return &h
	})
	t.Setenv("VALHALLA_URL", fake.URL())

	gpxName, gpxBytes := storedGpxBytes(t, f, "trails", id)

	rec := correct(t, f, "trails", id, "dem")
	if rec.Code != http.StatusOK {
		t.Fatalf("dem: status %d, body %s", rec.Code, rec.Body.String())
	}
	if got := num(t, decodeBody(t, rec), "elevation_gain"); got != 60 {
		t.Fatalf("terrain gain = %v, want 60", got)
	}
	requireFlags(t, f, "trails", id, true, true)

	rec = correct(t, f, "trails", id, "file")
	if rec.Code != http.StatusOK {
		t.Fatalf("file: status %d, body %s", rec.Code, rec.Body.String())
	}
	body := decodeBody(t, rec)
	if got := num(t, body, "elevation_gain"); got != 30 {
		t.Errorf("answer gain = %v, want 30", got)
	}
	if got := num(t, body, "elevation_loss"); got != 0 {
		t.Errorf("answer loss = %v, want 0", got)
	}
	if body["terrain"] != false || body["file_heights"] != true {
		t.Errorf("terrain/file_heights = %v/%v, want false/true", body["terrain"], body["file_heights"])
	}

	stored, err := f.app.FindRecordById("trails", id)
	if err != nil {
		t.Fatal(err)
	}
	if got := stored.GetFloat("elevation_gain"); got != 30 {
		t.Errorf("stored gain = %v, want 30", got)
	}
	if got := stored.GetFloat("elevation_loss"); got != 0 {
		t.Errorf("stored loss = %v, want 0", got)
	}
	requireFlags(t, f, "trails", id, false, true)

	_, _, doc := storedTrack(t, f.app, "trails", id)
	if doc == nil {
		t.Fatal("the track must be stored")
	}
	props, _ := doc["wanderer"].(map[string]any)
	if props["elevation"] != "file" {
		t.Errorf("wanderer.elevation = %v, want file", props["elevation"])
	}
	heights := trackHeights(t, doc)
	if len(heights) != 2 || heights[0] != 100 || heights[1] != 130 {
		t.Errorf("track heights = %v, want [100 130]", heights)
	}
	if keys := trackObjects(t, f.app, "trails", id); len(keys) != 1 {
		t.Errorf("track objects = %v, want exactly one", keys)
	}
	if got := fake.Requests(); got != 1 {
		t.Errorf("valhalla requests = %d, want 1 (the file direction never calls it)", got)
	}

	afterName, afterBytes := storedGpxBytes(t, f, "trails", id)
	if afterName != gpxName {
		t.Errorf("gpx name %q -> %q, want unchanged", gpxName, afterName)
	}
	if !bytes.Equal(afterBytes, gpxBytes) {
		t.Error("the stored gpx bytes changed")
	}
}

func TestElevationCorrectFileWithoutHeights(t *testing.T) {
	f := newGpxSaveFixture(t)
	fake := newMinimalFake(t)
	created := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Flat", false))
	id, _ := created["id"].(string)
	requireFlags(t, f, "trails", id, true, false)

	before, err := f.app.FindRecordById("trails", id)
	if err != nil {
		t.Fatal(err)
	}
	trackName, _, _ := storedTrack(t, f.app, "trails", id)
	requestsBefore := fake.Requests()

	rec := correct(t, f, "trails", id, "file")
	if rec.Code != http.StatusUnprocessableEntity {
		t.Fatalf("status %d, want 422, body %s", rec.Code, rec.Body.String())
	}
	if got := decodeBody(t, rec)["message"]; got != "no_file_heights" {
		t.Errorf("message = %v, want no_file_heights", got)
	}

	after, err := f.app.FindRecordById("trails", id)
	if err != nil {
		t.Fatal(err)
	}
	if after.GetFloat("elevation_gain") != before.GetFloat("elevation_gain") ||
		after.GetFloat("elevation_loss") != before.GetFloat("elevation_loss") {
		t.Errorf("gain/loss %v/%v -> %v/%v, want unchanged",
			before.GetFloat("elevation_gain"), before.GetFloat("elevation_loss"),
			after.GetFloat("elevation_gain"), after.GetFloat("elevation_loss"))
	}
	if gotName, _, _ := storedTrack(t, f.app, "trails", id); gotName != trackName {
		t.Errorf("track %q -> %q, want unchanged", trackName, gotName)
	}
	requireFlags(t, f, "trails", id, true, false)
	if got := fake.Requests(); got != requestsBefore {
		t.Errorf("valhalla requests %d -> %d, want none", requestsBefore, got)
	}
}

func TestElevationCorrectFileWithoutValhalla(t *testing.T) {
	f := newGpxSaveFixture(t)
	created := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Walk", true))
	id, _ := created["id"].(string)
	t.Setenv("VALHALLA_URL", "")

	rec := correct(t, f, "trails", id, "file")
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
	}
	if got := num(t, decodeBody(t, rec), "elevation_gain"); got != 30 {
		t.Errorf("gain = %v, want 30", got)
	}
	requireFlags(t, f, "trails", id, false, true)
}

func TestElevationCorrectSummitLog(t *testing.T) {
	f := newGpxSaveFixture(t)
	trailID := newOwnedTrail(t, f)
	rec := gpxRequest(t, f.handler, f.user, http.MethodPost, summitLogsPath, map[string]string{
		"trail": trailID, "author": f.actor.Id, "date": "2024-01-01",
	}, "Log.gpx", minimalGpx("Log", true))
	if rec.Code != http.StatusOK {
		t.Fatalf("create: status %d, body %s", rec.Code, rec.Body.String())
	}
	id, _ := decodeBody(t, rec)["id"].(string)
	requireFlags(t, f, "summit_logs", id, false, true)

	terrain := []float64{100, 160}
	fake := demtest.NewFake(t, func(i int, _, _ float64) *float64 {
		h := terrain[i]
		return &h
	})
	t.Setenv("VALHALLA_URL", fake.URL())

	rec = correct(t, f, "summit_logs", id, "dem")
	if rec.Code != http.StatusOK {
		t.Fatalf("dem: status %d, body %s", rec.Code, rec.Body.String())
	}
	stored, err := f.app.FindRecordById("summit_logs", id)
	if err != nil {
		t.Fatal(err)
	}
	if got := stored.GetFloat("elevation_gain"); got != 60 {
		t.Errorf("terrain gain = %v, want 60", got)
	}
	requireFlags(t, f, "summit_logs", id, true, true)

	rec = correct(t, f, "summit_logs", id, "file")
	if rec.Code != http.StatusOK {
		t.Fatalf("file: status %d, body %s", rec.Code, rec.Body.String())
	}
	stored, err = f.app.FindRecordById("summit_logs", id)
	if err != nil {
		t.Fatal(err)
	}
	if stored.GetFloat("elevation_gain") != 30 || stored.GetFloat("elevation_loss") != 0 {
		t.Errorf("restored gain/loss = %v/%v, want 30/0", stored.GetFloat("elevation_gain"), stored.GetFloat("elevation_loss"))
	}
	requireFlags(t, f, "summit_logs", id, false, true)
	if got := fake.Requests(); got != 1 {
		t.Errorf("valhalla requests = %d, want 1", got)
	}
}

// A client object loaded before a correction must not write the file's numbers
// back; a new gpx ends the correction.
func TestElevationTerrainNumbersSurviveAPlainUpdate(t *testing.T) {
	f := newGpxSaveFixture(t)
	created := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Walk", true))
	id, _ := created["id"].(string)

	terrain := []float64{100, 160}
	fake := demtest.NewFake(t, func(i int, _, _ float64) *float64 {
		h := terrain[i]
		return &h
	})
	t.Setenv("VALHALLA_URL", fake.URL())
	if rec := correct(t, f, "trails", id, "dem"); rec.Code != http.StatusOK {
		t.Fatalf("dem: status %d, body %s", rec.Code, rec.Body.String())
	}

	rec := patchTrail(t, f, id, map[string]string{
		"name": "Renamed", "elevation_gain": "1", "elevation_loss": "2",
	}, "", nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("plain update: status %d, body %s", rec.Code, rec.Body.String())
	}
	stored, err := f.app.FindRecordById("trails", id)
	if err != nil {
		t.Fatal(err)
	}
	if got := stored.GetString("name"); got != "Renamed" {
		t.Errorf("name = %q, want Renamed", got)
	}
	if stored.GetFloat("elevation_gain") != 60 || stored.GetFloat("elevation_loss") != 0 {
		t.Errorf("gain/loss after a plain update = %v/%v, want the terrain 60/0",
			stored.GetFloat("elevation_gain"), stored.GetFloat("elevation_loss"))
	}
	requireFlags(t, f, "trails", id, true, true)

	t.Setenv("VALHALLA_URL", "")
	rec = patchTrail(t, f, id, map[string]string{}, "blob", gpxWithHeights(100, 120, 150))
	if rec.Code != http.StatusOK {
		t.Fatalf("new gpx: status %d, body %s", rec.Code, rec.Body.String())
	}
	stored, err = f.app.FindRecordById("trails", id)
	if err != nil {
		t.Fatal(err)
	}
	if stored.GetFloat("elevation_gain") != 50 || stored.GetFloat("elevation_loss") != 0 {
		t.Errorf("gain/loss after a new gpx = %v/%v, want the file's 50/0",
			stored.GetFloat("elevation_gain"), stored.GetFloat("elevation_loss"))
	}
	requireFlags(t, f, "trails", id, false, true)
}

func TestElevationUncorrectedTrailKeepsClientNumbers(t *testing.T) {
	f := newGpxSaveFixture(t)
	created := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Walk", true))
	id, _ := created["id"].(string)

	rec := patchTrail(t, f, id, map[string]string{"elevation_gain": "77"}, "", nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
	}
	stored, err := f.app.FindRecordById("trails", id)
	if err != nil {
		t.Fatal(err)
	}
	if got := stored.GetFloat("elevation_gain"); got != 77 {
		t.Errorf("gain = %v, want the client's 77", got)
	}
	requireFlags(t, f, "trails", id, false, true)
}
