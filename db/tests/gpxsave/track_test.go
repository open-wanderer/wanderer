package gpxsave_test

import (
	"bytes"
	"compress/gzip"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"slices"
	"testing"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"
)

func TestTrackWrittenOnTrailCreate(t *testing.T) {
	f := newGpxSaveFixture(t)

	body := createTrail(t, f, map[string]string{}, "walk.gpx", minimalGpx("Walk", true))
	id := body["id"].(string)

	name, version, doc := storedTrack(t, f.app, "trails", id)
	if name == "" {
		t.Fatal("the create stored no track")
	}
	if version != 1 {
		t.Errorf("track_version = %d, want 1", version)
	}
	if doc["type"] != "FeatureCollection" {
		t.Errorf("type = %v, want FeatureCollection", doc["type"])
	}
	marker, _ := doc["wanderer"].(map[string]any)
	if marker["v"] != float64(1) || marker["elevation"] != "file" {
		t.Errorf("wanderer = %v, want v 1 and elevation file", doc["wanderer"])
	}
	features, _ := doc["features"].([]any)
	if len(features) == 0 {
		t.Fatal("the track has no features")
	}
	geometry := features[0].(map[string]any)["geometry"].(map[string]any)
	positions := geometry["coordinates"].([]any)
	if len(positions) != 2 {
		t.Fatalf("positions = %d, want 2", len(positions))
	}
	for i, position := range positions {
		if got := len(position.([]any)); got != 3 {
			t.Errorf("position %d has %d numbers, want 3", i, got)
		}
	}
	if bbox, _ := doc["bbox"].([]any); len(bbox) != 4 {
		t.Errorf("bbox = %v, want 4 numbers", doc["bbox"])
	}
	if keys := trackObjects(t, f.app, "trails", id); len(keys) != 1 {
		t.Errorf("track objects = %v, want exactly one", keys)
	}
}

// trackElevation returns wanderer.elevation of a decoded track.
func trackElevation(t *testing.T, doc map[string]any) string {
	t.Helper()
	marker, ok := doc["wanderer"].(map[string]any)
	if !ok {
		t.Fatalf("track has no wanderer marker: %v", doc)
	}
	s, _ := marker["elevation"].(string)
	return s
}

// firstFeatureHeights returns the third number of every position of the first
// feature.
func firstFeatureHeights(t *testing.T, doc map[string]any) []float64 {
	t.Helper()
	features, _ := doc["features"].([]any)
	if len(features) == 0 {
		t.Fatal("the track has no features")
	}
	geometry := features[0].(map[string]any)["geometry"].(map[string]any)
	var heights []float64
	for _, position := range geometry["coordinates"].([]any) {
		numbers := position.([]any)
		if len(numbers) != 3 {
			t.Fatalf("position %v has no height", numbers)
		}
		heights = append(heights, numbers[2].(float64))
	}
	return heights
}

func TestTrackCarriesDemHeights(t *testing.T) {
	f := newGpxSaveFixture(t)
	fake := newMinimalFake(t)

	body := createTrail(t, f, map[string]string{}, "flat.gpx", minimalGpx("Flat", false))

	_, version, doc := storedTrack(t, f.app, "trails", body["id"].(string))
	if version != 1 || doc == nil {
		t.Fatalf("track version %d, doc %v: want a written track", version, doc)
	}
	if got := trackElevation(t, doc); got != "dem" {
		t.Errorf("elevation = %q, want dem", got)
	}
	if got := firstFeatureHeights(t, doc); !slices.Equal(got, minimalGpxHeights) {
		t.Errorf("heights = %v, want the DEM heights %v", got, minimalGpxHeights)
	}
	requireOneRequestOfTwoPoints(t, fake)
}

func TestTrackReplaceKeepsOneObject(t *testing.T) {
	f := newGpxSaveFixture(t)
	body := createTrail(t, f, map[string]string{}, "a.gpx", minimalGpx("A", true))
	id := body["id"].(string)
	before, _, _ := storedTrack(t, f.app, "trails", id)

	rec := patchTrail(t, f, id, map[string]string{}, "b.gpx", minimalGpx("B", true))
	if rec.Code != http.StatusOK {
		t.Fatalf("patch: status %d, body %s", rec.Code, rec.Body.String())
	}

	after, version, doc := storedTrack(t, f.app, "trails", id)
	if after == "" || after == before {
		t.Errorf("track name %q after the replacement, was %q: want a new file", after, before)
	}
	if version != 1 || doc == nil {
		t.Errorf("version %d, doc %v: want a readable track", version, doc)
	}
	if keys := trackObjects(t, f.app, "trails", id); len(keys) != 1 {
		t.Errorf("track objects = %v, want exactly one", keys)
	}
}

func TestTrackRemovedWithGpx(t *testing.T) {
	f := newGpxSaveFixture(t)
	body := createTrail(t, f, map[string]string{}, "a.gpx", minimalGpx("A", true))
	id := body["id"].(string)

	rec := patchTrail(t, f, id, map[string]string{"gpx": ""}, "", nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("patch: status %d, body %s", rec.Code, rec.Body.String())
	}

	name, version, _ := storedTrack(t, f.app, "trails", id)
	if name != "" || version != 0 {
		t.Errorf("track %q version %d, want empty and 0", name, version)
	}
	if keys := trackObjects(t, f.app, "trails", id); len(keys) != 0 {
		t.Errorf("track objects = %v, want none", keys)
	}
}

func TestTrackUnchangedWithoutGpxChange(t *testing.T) {
	f := newGpxSaveFixture(t)
	body := createTrail(t, f, map[string]string{}, "a.gpx", minimalGpx("A", true))
	id := body["id"].(string)
	before, _, _ := storedTrack(t, f.app, "trails", id)

	rec := patchTrail(t, f, id, map[string]string{"name": "Renamed"}, "", nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("patch: status %d, body %s", rec.Code, rec.Body.String())
	}

	after, version, _ := storedTrack(t, f.app, "trails", id)
	if after != before || version != 1 {
		t.Errorf("track %q version %d, want %q and 1 unchanged", after, version, before)
	}
	if keys := trackObjects(t, f.app, "trails", id); len(keys) != 1 {
		t.Errorf("track objects = %v, want exactly one", keys)
	}
}

func TestTrackTerminalForTracklessGpx(t *testing.T) {
	f := newGpxSaveFixture(t)
	waypointOnly := []byte(`<?xml version="1.0"?><gpx version="1.1" creator="t" xmlns="http://www.topografix.com/GPX/1/1"><wpt lat="47" lon="11"><name>Peak</name></wpt></gpx>`)

	body := createTrail(t, f, map[string]string{"name": "Waypoints"}, "wpt.gpx", waypointOnly)

	name, version, _ := storedTrack(t, f.app, "trails", body["id"].(string))
	if name != "" || version != 1 {
		t.Errorf("track %q version %d, want empty and the terminal version 1", name, version)
	}
}

// multipartRequest sends fields and file parts, which gpxRequest cannot do
// for more than the gpx part.
func multipartRequest(t *testing.T, f gpxSaveFixture, method, path string, fields map[string]string, files map[string][]byte) *httptest.ResponseRecorder {
	t.Helper()
	var data bytes.Buffer
	writer := multipart.NewWriter(&data)
	for key, value := range fields {
		if err := writer.WriteField(key, value); err != nil {
			t.Fatal(err)
		}
	}
	for field, content := range files {
		part, err := writer.CreateFormFile(field, field+".bin")
		if err != nil {
			t.Fatal(err)
		}
		if _, err := part.Write(content); err != nil {
			t.Fatal(err)
		}
	}
	if err := writer.Close(); err != nil {
		t.Fatal(err)
	}
	token, err := f.user.NewAuthToken()
	if err != nil {
		t.Fatal(err)
	}
	request := httptest.NewRequest(method, path, &data)
	request.Header.Set("Content-Type", writer.FormDataContentType())
	request.Header.Set("Authorization", "Bearer "+token)
	response := httptest.NewRecorder()
	f.handler.ServeHTTP(response, request)
	return response
}

func hostileTrack(t *testing.T) []byte {
	t.Helper()
	var buf bytes.Buffer
	zw := gzip.NewWriter(&buf)
	if _, err := zw.Write([]byte(`{"hostile":true}`)); err != nil {
		t.Fatal(err)
	}
	if err := zw.Close(); err != nil {
		t.Fatal(err)
	}
	return buf.Bytes()
}

func TestTrackIgnoresClientValues(t *testing.T) {
	f := newGpxSaveFixture(t)

	t.Run("create with a gpx", func(t *testing.T) {
		rec := multipartRequest(t, f, http.MethodPost, trailsPath,
			map[string]string{"author": f.actor.Id, "track_version": "9"},
			map[string][]byte{"gpx": minimalGpx("A", true), "track": hostileTrack(t)})
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		id := decodeBody(t, rec)["id"].(string)

		_, version, doc := storedTrack(t, f.app, "trails", id)
		if version != 1 {
			t.Errorf("track_version = %d, want the server's 1", version)
		}
		if doc["hostile"] != nil || doc["type"] != "FeatureCollection" {
			t.Errorf("stored track = %v, want the server's encode of the gpx", doc)
		}
		if keys := trackObjects(t, f.app, "trails", id); len(keys) != 1 {
			t.Errorf("track objects = %v, want exactly one", keys)
		}
	})

	t.Run("create without a gpx", func(t *testing.T) {
		rec := multipartRequest(t, f, http.MethodPost, trailsPath,
			map[string]string{"name": "No gpx", "author": f.actor.Id, "track_version": "9"},
			map[string][]byte{"track": hostileTrack(t)})
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		id := decodeBody(t, rec)["id"].(string)

		name, version, _ := storedTrack(t, f.app, "trails", id)
		if name != "" || version != 0 {
			t.Errorf("track %q version %d, want empty and 0", name, version)
		}
		if keys := trackObjects(t, f.app, "trails", id); len(keys) != 0 {
			t.Errorf("track objects = %v, want none", keys)
		}
	})

	t.Run("update", func(t *testing.T) {
		id := createTrail(t, f, map[string]string{}, "a.gpx", minimalGpx("A", true))["id"].(string)
		before, _, _ := storedTrack(t, f.app, "trails", id)

		rec := multipartRequest(t, f, http.MethodPatch, trailsPath+"/"+id,
			map[string]string{"track_version": "7"},
			map[string][]byte{"track": hostileTrack(t)})
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}

		after, version, doc := storedTrack(t, f.app, "trails", id)
		if after != before || version != 1 || doc["hostile"] != nil {
			t.Errorf("track %q version %d doc %v, want %q, 1 and the server's file", after, version, doc, before)
		}
	})
}

func TestTrackSummitLogCreate(t *testing.T) {
	f := newGpxSaveFixture(t)
	trailID := newOwnedTrail(t, f)

	rec := gpxRequest(t, f.handler, f.user, http.MethodPost, summitLogsPath, map[string]string{
		"trail": trailID, "author": f.actor.Id, "date": "2024-01-01",
	}, "Log.gpx", minimalGpx("Log", true))
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
	}

	name, version, doc := storedTrack(t, f.app, "summit_logs", decodeBody(t, rec)["id"].(string))
	if name == "" || version != 1 {
		t.Fatalf("track %q version %d, want a written track", name, version)
	}
	if got := trackElevation(t, doc); got != "file" {
		t.Errorf("elevation = %q, want file", got)
	}
}

func TestTrackInsideBatch(t *testing.T) {
	f := newGpxSaveFixture(t)
	f.app.Settings().Batch.Enabled = true
	f.app.Settings().Batch.MaxRequests = 10
	f.app.Settings().Batch.Timeout = 10
	fake := newMinimalFake(t)

	rec := batchRequest(t, f, map[string]any{"name": "Batch Track", "author": f.actor.Id}, minimalGpx("", false))
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
	}
	record, err := f.app.FindFirstRecordByData("trails", "name", "Batch Track")
	if err != nil {
		t.Fatal(err)
	}

	name, version, doc := storedTrack(t, f.app, "trails", record.Id)
	if name == "" || version != 1 {
		t.Fatalf("track %q version %d, want a written track", name, version)
	}
	if got := trackElevation(t, doc); got != "none" {
		t.Errorf("elevation = %q, want none: no DEM inside a batch", got)
	}
	if got := fake.Requests(); got != 0 {
		t.Errorf("valhalla requests = %d, want 0 inside a batch transaction", got)
	}
}

// newIngestTrail builds an unsaved trail with a pending gpx file, the shape
// federation ingest and remote sync save without a request.
func newIngestTrail(t *testing.T, f gpxSaveFixture, name string, content []byte) *core.Record {
	t.Helper()
	col, err := f.app.FindCollectionByNameOrId("trails")
	if err != nil {
		t.Fatal(err)
	}
	record := core.NewRecord(col)
	record.Set("name", name)
	record.Set("author", f.actor.Id)
	record.Set("lat", 1)
	record.Set("lon", 2)
	file, err := filesystem.NewFileFromBytes(content, "ingest.gpx")
	if err != nil {
		t.Fatal(err)
	}
	record.Set("gpx", file)
	return record
}

func TestTrackOnNonRequestSave(t *testing.T) {
	f := newGpxSaveFixture(t)
	fake := newMinimalFake(t)
	record := newIngestTrail(t, f, "Federated", minimalGpx("Federated", false))

	if err := f.app.Save(record); err != nil {
		t.Fatalf("a non-request save must succeed, got %v", err)
	}

	name, version, doc := storedTrack(t, f.app, "trails", record.Id)
	if name == "" || version != 1 {
		t.Fatalf("track %q version %d, want a written track", name, version)
	}
	if got := trackElevation(t, doc); got != "none" {
		t.Errorf("elevation = %q, want none: a non-request save applies no DEM", got)
	}
	if got := fake.Requests(); got != 0 {
		t.Errorf("valhalla requests = %d, want 0", got)
	}
}

func TestTrackInsideTransactionSave(t *testing.T) {
	f := newGpxSaveFixture(t)
	fake := newMinimalFake(t)
	var id string

	err := f.app.RunInTransaction(func(tx core.App) error {
		record := newIngestTrail(t, f, "Merged", minimalGpx("Merged", true))
		if err := tx.Save(record); err != nil {
			return err
		}
		id = record.Id
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}

	name, version, doc := storedTrack(t, f.app, "trails", id)
	if name == "" || version != 1 {
		t.Fatalf("track %q version %d, want a written track", name, version)
	}
	if got := trackElevation(t, doc); got != "file" {
		t.Errorf("elevation = %q, want file", got)
	}
	if keys := trackObjects(t, f.app, "trails", id); len(keys) != 1 {
		t.Errorf("track objects = %v, want exactly one", keys)
	}
	if got := fake.Requests(); got != 0 {
		t.Errorf("valhalla requests = %d, want 0 inside a transaction", got)
	}
}

// TestTrackSurvivesNoHookResave: the iri write after a trail is created saves
// the full record without hooks, which must not undo the track.
func TestTrackSurvivesNoHookResave(t *testing.T) {
	f := newGpxSaveFixture(t)
	record := newIngestTrail(t, f, "Resaved", minimalGpx("Resaved", true))
	if err := f.app.Save(record); err != nil {
		t.Fatal(err)
	}
	before, _, _ := storedTrack(t, f.app, "trails", record.Id)
	if before == "" {
		t.Fatal("the hooked save wrote no track")
	}

	record.Set("iri", "https://example.com/trail/"+record.Id)
	if err := f.app.UnsafeWithoutHooks().Save(record); err != nil {
		t.Fatal(err)
	}

	after, version, doc := storedTrack(t, f.app, "trails", record.Id)
	if after != before || version != 1 || doc == nil {
		t.Errorf("track %q version %d, want %q and 1 unchanged", after, version, before)
	}
	if keys := trackObjects(t, f.app, "trails", record.Id); len(keys) != 1 {
		t.Errorf("track objects = %v, want exactly one", keys)
	}
}

func TestTrackSummitLogNonRequestSave(t *testing.T) {
	f := newGpxSaveFixture(t)
	trailID := newOwnedTrail(t, f)
	col, err := f.app.FindCollectionByNameOrId("summit_logs")
	if err != nil {
		t.Fatal(err)
	}
	record := core.NewRecord(col)
	record.Set("trail", trailID)
	record.Set("author", f.actor.Id)
	record.Set("date", "2024-01-01")
	file, err := filesystem.NewFileFromBytes(minimalGpx("", true), "log.gpx")
	if err != nil {
		t.Fatal(err)
	}
	record.Set("gpx", file)

	if err := f.app.Save(record); err != nil {
		t.Fatal(err)
	}

	name, version, doc := storedTrack(t, f.app, "summit_logs", record.Id)
	if name == "" || version != 1 {
		t.Fatalf("track %q version %d, want a written track", name, version)
	}
	if got := trackElevation(t, doc); got != "file" {
		t.Errorf("elevation = %q, want file", got)
	}
}

// TestTrackTerminalOnUnusableIngest: one bad remote file never fails the
// save; it gets the terminal version so the backfill does not retry it.
func TestTrackTerminalOnUnusableIngest(t *testing.T) {
	f := newGpxSaveFixture(t)
	truncated := minimalGpx("Cut", true)
	truncated = truncated[:len(truncated)-40]
	record := newIngestTrail(t, f, "Truncated", truncated)

	if err := f.app.Save(record); err != nil {
		t.Fatalf("an unusable gpx must not fail the save, got %v", err)
	}

	name, version, _ := storedTrack(t, f.app, "trails", record.Id)
	if name != "" || version != 1 {
		t.Errorf("track %q version %d, want empty and the terminal version 1", name, version)
	}
}
