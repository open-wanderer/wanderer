package gpxsave_test

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/pocketbase/pocketbase/core"

	"pocketbase/services/dem/demtest"
	"pocketbase/services/elevation"
)

// A save with the request-only field elevation_source stores the numbers, track
// and state the server measures; the gpx itself is never rewritten.

func requireStoredNumbers(t *testing.T, f gpxSaveFixture, collection, id string, gain, loss float64) {
	t.Helper()
	stored, err := f.app.FindRecordById(collection, id)
	if err != nil {
		t.Fatal(err)
	}
	if got := stored.GetFloat("elevation_gain"); got != gain {
		t.Errorf("stored gain = %v, want %v", got, gain)
	}
	if got := stored.GetFloat("elevation_loss"); got != loss {
		t.Errorf("stored loss = %v, want %v", got, loss)
	}
}

func requireTrack(t *testing.T, f gpxSaveFixture, collection, id, marker string, heights ...float64) {
	t.Helper()
	_, _, doc := storedTrack(t, f.app, collection, id)
	if doc == nil {
		t.Fatal("the track must be stored")
	}
	props, _ := doc["wanderer"].(map[string]any)
	if props["elevation"] != marker {
		t.Errorf("wanderer.elevation = %v, want %s", props["elevation"], marker)
	}
	got := trackHeights(t, doc)
	if len(got) != len(heights) {
		t.Fatalf("track heights = %v, want %v", got, heights)
	}
	for i := range heights {
		if got[i] != heights[i] {
			t.Errorf("track heights = %v, want %v", got, heights)
			break
		}
	}
}

func requireGpxUnchanged(t *testing.T, f gpxSaveFixture, collection, id, name string, content []byte) {
	t.Helper()
	afterName, afterBytes := storedGpxBytes(t, f, collection, id)
	if afterName != name {
		t.Errorf("gpx name %q -> %q, want unchanged", name, afterName)
	}
	if !bytes.Equal(afterBytes, content) {
		t.Error("the stored gpx bytes changed")
	}
}

// terrainFake answers 100/160 for the two points of minimalGpx: gain 60, loss 0,
// where the file itself gives 30/0.
func terrainFake(t *testing.T) *demtest.Fake {
	t.Helper()
	fake := demtest.NewFake(t, func(i int, _, _ float64) *float64 {
		h := []float64{100, 160}[i]
		return &h
	})
	t.Setenv("VALHALLA_URL", fake.URL())
	return fake
}

func TestElevationSaveTracer(t *testing.T) {
	f := newGpxSaveFixture(t)
	created := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Walk", true))
	id, _ := created["id"].(string)
	fake := terrainFake(t)
	gpxName, gpxBytes := storedGpxBytes(t, f, "trails", id)

	measured := previewGpx(t, f, f.user, "?collection=trails", gpxBytes)
	if measured.Code != http.StatusOK {
		t.Fatalf("preview: status %d, body %s", measured.Code, measured.Body.String())
	}
	previewed := decodeBody(t, measured)
	wantGain, wantLoss := num(t, previewed, "elevation_gain"), num(t, previewed, "elevation_loss")
	if wantGain == 30 {
		t.Fatal("the preview must differ from the file's gain")
	}

	rec := patchTrail(t, f, id, map[string]string{"name": "Renamed", "elevation_source": "dem"}, "", nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("dem: status %d, body %s", rec.Code, rec.Body.String())
	}
	if _, ok := decodeBody(t, rec)["elevation_source"]; ok {
		t.Error("the response must not carry elevation_source")
	}
	stored, err := f.app.FindRecordById("trails", id)
	if err != nil {
		t.Fatal(err)
	}
	if got := stored.GetString("name"); got != "Renamed" {
		t.Errorf("name = %q, want Renamed", got)
	}
	requireStoredNumbers(t, f, "trails", id, wantGain, wantLoss)
	requireTrack(t, f, "trails", id, "dem", 100, 160)
	requireFlags(t, f, "trails", id, true, true)
	requireGpxUnchanged(t, f, "trails", id, gpxName, gpxBytes)
	if keys := trackObjects(t, f.app, "trails", id); len(keys) != 1 {
		t.Errorf("track objects = %v, want exactly one", keys)
	}
	requests := fake.Requests()
	if requests != 2 {
		t.Errorf("valhalla requests = %d, want 2 (the preview and the save)", requests)
	}

	fileMeasured := measureRequest(t, f.handler, f.user, "collection=trails", gpxBytes)
	if fileMeasured.Code != http.StatusOK {
		t.Fatalf("file preview: status %d, body %s", fileMeasured.Code, fileMeasured.Body.String())
	}
	fileBody := decodeBody(t, fileMeasured)
	fileGain, fileLoss := num(t, fileBody, "elevation_gain"), num(t, fileBody, "elevation_loss")
	if got := fake.Requests(); got != requests {
		t.Errorf("valhalla requests = %d, want %d: the file measurement never calls it", got, requests)
	}

	rec = patchTrail(t, f, id, map[string]string{"elevation_source": "file"}, "", nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("file: status %d, body %s", rec.Code, rec.Body.String())
	}
	requireStoredNumbers(t, f, "trails", id, fileGain, fileLoss)
	requireStoredNumbers(t, f, "trails", id, 30, 0)
	requireTrack(t, f, "trails", id, "file", 100, 130)
	requireFlags(t, f, "trails", id, false, true)
	requireGpxUnchanged(t, f, "trails", id, gpxName, gpxBytes)
	if got := fake.Requests(); got != requests {
		t.Errorf("valhalla requests = %d, want %d: the file direction never calls it", got, requests)
	}
}

func createWithSource(t *testing.T, f gpxSaveFixture, source, filename string, content []byte) *httptest.ResponseRecorder {
	t.Helper()
	fields := map[string]string{"author": f.actor.Id}
	if source != "" {
		fields["elevation_source"] = source
	}
	return gpxRequest(t, f.handler, f.user, http.MethodPost, trailsPath, fields, filename, content)
}

func requireStoredUpload(t *testing.T, f gpxSaveFixture, collection, id string, uploaded []byte) {
	t.Helper()
	if _, stored := storedGpxBytes(t, f, collection, id); !bytes.Equal(stored, uploaded) {
		t.Error("the stored gpx bytes differ from the uploaded bytes")
	}
}

func TestElevationSaveUpload(t *testing.T) {
	t.Run("create dem with a file that has heights", func(t *testing.T) {
		f := newGpxSaveFixture(t)
		fake := terrainFake(t)
		upload := minimalGpx("Walk", true)

		rec := createWithSource(t, f, "dem", "blob", upload)
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		body := decodeBody(t, rec)
		id, _ := body["id"].(string)
		if _, ok := body["elevation_source"]; ok {
			t.Error("the response must not carry elevation_source")
		}
		requireStoredNumbers(t, f, "trails", id, 60, 0)
		requireTrack(t, f, "trails", id, "dem", 100, 160)
		requireFlags(t, f, "trails", id, true, true)
		requireStoredUpload(t, f, "trails", id, upload)
		requireOneRequestOfTwoPoints(t, fake)
	})

	t.Run("create dem with a file without heights equals the automatic rule", func(t *testing.T) {
		f := newGpxSaveFixture(t)
		terrainFake(t)
		upload := minimalGpx("Flat", false)

		auto := createTrail(t, f, map[string]string{}, "blob", upload)
		rec := createWithSource(t, f, "dem", "blob", upload)
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		id, _ := decodeBody(t, rec)["id"].(string)
		autoID, _ := auto["id"].(string)
		requireStoredNumbers(t, f, "trails", id, 60, 0)
		requireTrack(t, f, "trails", id, "dem", 100, 160)
		requireFlags(t, f, "trails", id, true, false)
		requireFlags(t, f, "trails", autoID, true, false)
		requireStoredNumbers(t, f, "trails", autoID, 60, 0)
		requireStoredUpload(t, f, "trails", id, upload)
	})

	t.Run("update with a new gpx and dem", func(t *testing.T) {
		f := newGpxSaveFixture(t)
		created := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Walk", true))
		id, _ := created["id"].(string)
		fake := terrainFake(t)
		replacement := gpxWithHeights(50, 70)

		rec := patchTrail(t, f, id, map[string]string{"elevation_source": "dem"}, "blob", replacement)
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		requireStoredNumbers(t, f, "trails", id, 60, 0)
		requireTrack(t, f, "trails", id, "dem", 100, 160)
		requireFlags(t, f, "trails", id, true, true)
		requireStoredUpload(t, f, "trails", id, replacement)
		requireOneRequestOfTwoPoints(t, fake)

		// Without the field the file's own numbers are stored.
		rec = patchTrail(t, f, id, map[string]string{}, "blob", replacement)
		if rec.Code != http.StatusOK {
			t.Fatalf("plain: status %d, body %s", rec.Code, rec.Body.String())
		}
		requireStoredNumbers(t, f, "trails", id, 20, 0)
		requireTrack(t, f, "trails", id, "file", 50, 70)
		requireFlags(t, f, "trails", id, false, true)
		if got := fake.Requests(); got != 1 {
			t.Errorf("valhalla requests = %d, want 1: a plain save of a file with heights asks nobody", got)
		}
	})

	t.Run("create file with a file that has heights", func(t *testing.T) {
		f := newGpxSaveFixture(t)
		fake := terrainFake(t)
		upload := minimalGpx("Walk", true)

		rec := createWithSource(t, f, "file", "blob", upload)
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		id, _ := decodeBody(t, rec)["id"].(string)
		requireStoredNumbers(t, f, "trails", id, 30, 0)
		requireTrack(t, f, "trails", id, "file", 100, 130)
		requireFlags(t, f, "trails", id, false, true)
		requireStoredUpload(t, f, "trails", id, upload)
		if got := fake.Requests(); got != 0 {
			t.Errorf("valhalla requests = %d, want 0", got)
		}
	})

	t.Run("create file with a file without heights", func(t *testing.T) {
		f := newGpxSaveFixture(t)
		fake := terrainFake(t)
		before := trailCount(t, f.app)

		rec := createWithSource(t, f, "file", "blob", minimalGpx("Flat", false))
		requireMessage(t, rec, http.StatusUnprocessableEntity, "no_file_heights")
		if after := trailCount(t, f.app); after != before {
			t.Errorf("trails %d -> %d, want nothing created", before, after)
		}
		if got := fake.Requests(); got != 0 {
			t.Errorf("valhalla requests = %d, want 0", got)
		}
	})

	t.Run("summit log create with dem", func(t *testing.T) {
		f := newGpxSaveFixture(t)
		terrainFake(t)
		trailID := newOwnedTrail(t, f)
		upload := minimalGpx("Log", true)

		rec := gpxRequest(t, f.handler, f.user, http.MethodPost, summitLogsPath, map[string]string{
			"trail": trailID, "author": f.actor.Id, "date": "2024-01-01", "elevation_source": "dem",
		}, "Log.gpx", upload)
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		id, _ := decodeBody(t, rec)["id"].(string)
		requireStoredNumbers(t, f, "summit_logs", id, 60, 0)
		requireTrack(t, f, "summit_logs", id, "dem", 100, 160)
		requireFlags(t, f, "summit_logs", id, true, true)
		requireStoredUpload(t, f, "summit_logs", id, upload)
	})
}

func saveWithSource(t *testing.T, f gpxSaveFixture, auth *core.Record, id, source string, extra map[string]string) *httptest.ResponseRecorder {
	t.Helper()
	fields := map[string]string{"elevation_source": source}
	for key, value := range extra {
		fields[key] = value
	}
	return gpxRequest(t, f.handler, auth, http.MethodPatch, trailsPath+"/"+id, fields, "", nil)
}

// A refused terrain step writes nothing, not even the other fields of the same
// request.
func TestElevationSaveRefusals(t *testing.T) {
	flat := func(int, float64, float64) *float64 {
		h := 250.0
		return &h
	}
	cases := []struct {
		name   string
		setup  func(t *testing.T) *demtest.Fake
		status int
		code   string
	}{
		{"valhalla fails", func(t *testing.T) *demtest.Fake { return newMinimalFake(t).Status(500, "boom") }, http.StatusBadGateway, "terrain_failed"},
		{"not configured", func(t *testing.T) *demtest.Fake {
			fake := newMinimalFake(t)
			t.Setenv("VALHALLA_URL", "")
			return fake
		}, http.StatusServiceUnavailable, "terrain_unavailable"},
		{"all heights null", func(t *testing.T) *demtest.Fake {
			fake := demtest.NewFake(t, func(int, float64, float64) *float64 { return nil })
			t.Setenv("VALHALLA_URL", fake.URL())
			return fake
		}, http.StatusUnprocessableEntity, "no_terrain_data"},
		{"all heights identical", func(t *testing.T) *demtest.Fake {
			fake := demtest.NewFake(t, flat)
			t.Setenv("VALHALLA_URL", fake.URL())
			return fake
		}, http.StatusUnprocessableEntity, "no_terrain_data"},
	}
	for _, c := range cases {
		t.Run("update, "+c.name, func(t *testing.T) {
			f := newGpxSaveFixture(t)
			id := newCorrectableTrail(t, f, map[string]string{})
			before := takeSnapshot(t, f, "trails", id)
			gpxName, gpxBytes := storedGpxBytes(t, f, "trails", id)
			fake := c.setup(t)

			rec := saveWithSource(t, f, f.user, id, "dem", map[string]string{"name": "Not stored"})
			requireMessage(t, rec, c.status, c.code)
			requireUnchanged(t, f, "trails", id, before)
			requireGpxUnchanged(t, f, "trails", id, gpxName, gpxBytes)
			stored, err := f.app.FindRecordById("trails", id)
			if err != nil {
				t.Fatal(err)
			}
			if got := stored.GetString("name"); got == "Not stored" {
				t.Error("the name of the refused request was stored")
			}
			if c.code == "terrain_unavailable" && fake.Requests() != 0 {
				t.Errorf("valhalla requests = %d, want 0", fake.Requests())
			}
		})
		t.Run("create, "+c.name, func(t *testing.T) {
			f := newGpxSaveFixture(t)
			c.setup(t)
			before := trailCount(t, f.app)

			requireMessage(t, createWithSource(t, f, "dem", "blob", minimalGpx("Walk", true)), c.status, c.code)
			if after := trailCount(t, f.app); after != before {
				t.Errorf("trails %d -> %d, want nothing created", before, after)
			}
		})
	}

	t.Run("a file without heights has nothing to restore", func(t *testing.T) {
		f := newGpxSaveFixture(t)
		fake := newMinimalFake(t)
		id, _ := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Flat", false))["id"].(string)
		requireFlags(t, f, "trails", id, true, false)
		before := takeSnapshot(t, f, "trails", id)
		requests := fake.Requests()

		requireMessage(t, saveWithSource(t, f, f.user, id, "file", map[string]string{"name": "Not stored"}),
			http.StatusUnprocessableEntity, "no_file_heights")
		requireUnchanged(t, f, "trails", id, before)
		if got := fake.Requests(); got != requests {
			t.Errorf("valhalla requests %d -> %d, want none", requests, got)
		}
	})

	t.Run("a trail without a gpx", func(t *testing.T) {
		f := newGpxSaveFixture(t)
		fake := newMinimalFake(t)
		id := newOwnedTrail(t, f)

		requireMessage(t, saveWithSource(t, f, f.user, id, "dem", nil), http.StatusUnprocessableEntity, "no_gpx")
		requireMessage(t, saveWithSource(t, f, f.user, id, "file", nil), http.StatusUnprocessableEntity, "no_gpx")
		if got := fake.Requests(); got != 0 {
			t.Errorf("valhalla requests = %d, want 0", got)
		}
	})

	t.Run("a request that removes the gpx", func(t *testing.T) {
		f := newGpxSaveFixture(t)
		fake := newMinimalFake(t)
		id := newCorrectableTrail(t, f, map[string]string{})
		before := takeSnapshot(t, f, "trails", id)

		rec := saveWithSource(t, f, f.user, id, "dem", map[string]string{"gpx": ""})
		requireMessage(t, rec, http.StatusUnprocessableEntity, "no_gpx")
		requireUnchanged(t, f, "trails", id, before)
		if got := fake.Requests(); got != 0 {
			t.Errorf("valhalla requests = %d, want 0", got)
		}
	})

	t.Run("an unknown value", func(t *testing.T) {
		f := newGpxSaveFixture(t)
		fake := newMinimalFake(t)
		id := newCorrectableTrail(t, f, map[string]string{})
		before := takeSnapshot(t, f, "trails", id)
		count := trailCount(t, f.app)

		requireMessage(t, saveWithSource(t, f, f.user, id, "terrain", nil), http.StatusBadRequest, "invalid_request")
		requireUnchanged(t, f, "trails", id, before)
		requireMessage(t, createWithSource(t, f, "terrain", "blob", minimalGpx("Walk", true)), http.StatusBadRequest, "invalid_request")
		if after := trailCount(t, f.app); after != count {
			t.Errorf("trails %d -> %d, want nothing created", count, after)
		}
		if got := fake.Requests(); got != 0 {
			t.Errorf("valhalla requests = %d, want 0", got)
		}
	})

	t.Run("dem inside a batch", func(t *testing.T) {
		f := newGpxSaveFixture(t)
		f.app.Settings().Batch.Enabled = true
		f.app.Settings().Batch.MaxRequests = 10
		f.app.Settings().Batch.Timeout = 10
		fake := newMinimalFake(t)
		before := trailCount(t, f.app)

		rec := batchRequest(t, f, map[string]any{
			"name": "Batch Dem", "author": f.actor.Id, "elevation_source": "dem",
		}, minimalGpx("", true))
		if rec.Code != http.StatusBadRequest {
			t.Fatalf("status %d, want 400, body %s", rec.Code, rec.Body.String())
		}
		if !strings.Contains(rec.Body.String(), "invalid_request") {
			t.Errorf("body %s, want the invalid_request of the failed sub-request", rec.Body.String())
		}
		if after := trailCount(t, f.app); after != before {
			t.Errorf("trails %d -> %d, want nothing created", before, after)
		}
		if got := fake.Requests(); got != 0 {
			t.Errorf("valhalla requests = %d, want 0 inside a batch transaction", got)
		}
	})
}

func TestElevationSaveNoOps(t *testing.T) {
	t.Run("dem on a record already marked dem", func(t *testing.T) {
		f := newGpxSaveFixture(t)
		id := newCorrectableTrail(t, f, map[string]string{})
		fake := terrainFake(t)
		if rec := correct(t, f, "trails", id, "dem"); rec.Code != http.StatusOK {
			t.Fatalf("dem: status %d, body %s", rec.Code, rec.Body.String())
		}
		requests := fake.Requests()

		rec := saveWithSource(t, f, f.user, id, "dem", map[string]string{
			"name": "Renamed", "elevation_gain": "1", "elevation_loss": "2",
		})
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		stored, err := f.app.FindRecordById("trails", id)
		if err != nil {
			t.Fatal(err)
		}
		if got := stored.GetString("name"); got != "Renamed" {
			t.Errorf("name = %q, want Renamed", got)
		}
		// What a plain save of a terrain-corrected record stores: its numbers stay.
		requireStoredNumbers(t, f, "trails", id, 60, 0)
		requireFlags(t, f, "trails", id, true, true)
		if got := fake.Requests(); got != requests {
			t.Errorf("valhalla requests %d -> %d, want none", requests, got)
		}
	})

	t.Run("file on a record not marked dem", func(t *testing.T) {
		f := newGpxSaveFixture(t)
		id := newCorrectableTrail(t, f, map[string]string{})
		fake := terrainFake(t)

		rec := saveWithSource(t, f, f.user, id, "file", map[string]string{"elevation_gain": "77"})
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		// What a plain save of an uncorrected record stores: the client's number.
		stored, err := f.app.FindRecordById("trails", id)
		if err != nil {
			t.Fatal(err)
		}
		if got := stored.GetFloat("elevation_gain"); got != 77 {
			t.Errorf("gain = %v, want the client's 77", got)
		}
		requireTrack(t, f, "trails", id, "file", 100, 130)
		requireFlags(t, f, "trails", id, false, true)
		if got := fake.Requests(); got != 0 {
			t.Errorf("valhalla requests = %d, want 0", got)
		}
	})

	t.Run("an empty value is no intent", func(t *testing.T) {
		f := newGpxSaveFixture(t)
		id := newCorrectableTrail(t, f, map[string]string{})
		fake := terrainFake(t)

		rec := saveWithSource(t, f, f.user, id, "", map[string]string{"elevation_gain": "77"})
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		requireFlags(t, f, "trails", id, false, true)
		if got := fake.Requests(); got != 0 {
			t.Errorf("valhalla requests = %d, want 0", got)
		}
	})
}

func TestElevationSaveConcurrency(t *testing.T) {
	f := newGpxSaveFixture(t)
	a := newCorrectableTrail(t, f, map[string]string{})
	b := newCorrectableTrail(t, f, map[string]string{})
	c := newCorrectableTrail(t, f, map[string]string{})
	beforeA, beforeC := takeSnapshot(t, f, "trails", a), takeSnapshot(t, f, "trails", c)
	fake := newMinimalFake(t).Hang()

	first := startCorrection(t, f, a)
	defer first.cancel()
	waitForRequests(t, fake, 1)
	requireMessage(t, saveWithSource(t, f, f.user, a, "dem", map[string]string{"name": "Not stored"}),
		http.StatusConflict, "correction_in_progress")
	requireUnchanged(t, f, "trails", a, beforeA)

	second := startCorrection(t, f, b)
	defer second.cancel()
	waitForRequests(t, fake, 2)
	requireMessage(t, saveWithSource(t, f, f.user, c, "dem", map[string]string{"name": "Not stored"}),
		http.StatusServiceUnavailable, "server_busy")
	requireMessage(t, createWithSource(t, f, "dem", "blob", minimalGpx("Walk", true)),
		http.StatusServiceUnavailable, "server_busy")
	requireUnchanged(t, f, "trails", c, beforeC)

	// A server without terrain data says so before it says it is busy.
	t.Setenv("VALHALLA_URL", "")
	requireMessage(t, saveWithSource(t, f, f.user, c, "dem", nil), http.StatusServiceUnavailable, "terrain_unavailable")

	first.cancel()
	second.cancel()
	for _, s := range []*slowCorrection{first, second} {
		select {
		case <-s.done:
		case <-time.After(20 * time.Second):
			t.Fatal("a canceled correction did not end")
		}
	}

	// Both slots are free again: the file direction needs no Valhalla.
	rec := saveWithSource(t, f, f.user, a, "file", nil)
	if rec.Code != http.StatusOK {
		t.Errorf("a slot stayed taken after both corrections ended: status %d, body %s", rec.Code, rec.Body.String())
	}
}

func TestElevationSaveRejectsChangedGpx(t *testing.T) {
	f := newGpxSaveFixture(t)
	id := newCorrectableTrail(t, f, map[string]string{})
	replacement := gpxWithHeights(10, 40)

	var once sync.Once
	fake := demtest.NewFake(t, func(i int, _, _ float64) *float64 {
		once.Do(func() { replaceGpx(t, f, "trails", id, replacement) })
		h := []float64{100, 160}[i]
		return &h
	})
	t.Setenv("VALHALLA_URL", fake.URL())

	requireMessage(t, saveWithSource(t, f, f.user, id, "dem", map[string]string{"name": "Not stored"}),
		http.StatusConflict, "gpx_changed")

	_, stored := storedGpxBytes(t, f, "trails", id)
	if !bytes.Equal(stored, replacement) {
		t.Error("the replacement gpx must stay")
	}
	record, err := f.app.FindRecordById("trails", id)
	if err != nil {
		t.Fatal(err)
	}
	if record.GetString("name") == "Not stored" {
		t.Error("the refused save wrote its other fields")
	}
	if record.GetFloat("elevation_gain") == 60 {
		t.Error("the terrain gain of the old file was stored next to the new file")
	}
	requireFlags(t, f, "trails", id, false, true)

	release, err := elevation.Acquire("trails/" + id)
	if err != nil {
		t.Fatalf("Acquire after the refused save = %v, want a free guard", err)
	}
	release()
}

func TestElevationSaveHoldsGuardNotSlot(t *testing.T) {
	f := newGpxSaveFixture(t)
	id := newCorrectableTrail(t, f, map[string]string{})
	newMinimalFake(t)

	// Probe from inside the write, where the hook-delayed save is running.
	var guardErr, slotErr error
	var probed bool
	f.app.OnRecordUpdate("trails").BindFunc(func(e *core.RecordEvent) error {
		if e.Record.Id == id {
			probed = true
			_, guardErr = elevation.Acquire("trails/" + id)
			first, err := elevation.Acquire("")
			if err == nil {
				second, err2 := elevation.Acquire("")
				err = err2
				if err2 == nil {
					second()
				}
				first()
			}
			slotErr = err
		}
		return e.Next()
	})

	if rec := saveWithSource(t, f, f.user, id, "dem", nil); rec.Code != http.StatusOK {
		t.Fatalf("staged save: status %d, body %s", rec.Code, rec.Body.String())
	}
	if !probed {
		t.Fatal("the probe in the save never ran")
	}
	if guardErr != elevation.ErrInProgress {
		t.Errorf("Acquire for the record during the save = %v, want ErrInProgress", guardErr)
	}
	if slotErr != nil {
		t.Errorf("both shared slots during the save = %v, want both free", slotErr)
	}

	// The guard and both slots are free after the successful save.
	release, err := elevation.Acquire("trails/" + id)
	if err != nil {
		t.Fatalf("Acquire after the staged save = %v, want a free guard", err)
	}
	release()
	for range 2 {
		slot, err := elevation.Acquire("")
		if err != nil {
			t.Fatalf("a slot stayed taken after the staged save: %v", err)
		}
		defer slot()
	}
}

func TestElevationSaveAccess(t *testing.T) {
	f := newGpxSaveFixture(t)
	other, _ := secondUser(t, f, "other")
	superuser := saveRecord(t, f.app, "_superusers", map[string]any{
		"email": "admin@example.com", "password": "test-password",
	})
	fake := newMinimalFake(t)

	t.Run("a superuser on a remote trail", func(t *testing.T) {
		remote := remoteTrail(t, f, remoteActor(t, f), true)
		before := takeSnapshot(t, f, "trails", remote)

		requireMessage(t, saveWithSource(t, f, superuser, remote, "dem", map[string]string{"name": "Not stored"}),
			http.StatusUnprocessableEntity, "remote_record")
		requireMessage(t, saveWithSource(t, f, superuser, remote, "file", nil),
			http.StatusUnprocessableEntity, "remote_record")
		requireUnchanged(t, f, "trails", remote, before)
	})

	t.Run("another user on a private trail", func(t *testing.T) {
		id := newCorrectableTrail(t, f, map[string]string{"public": "false"})
		before := takeSnapshot(t, f, "trails", id)

		requireMessage(t, saveWithSource(t, f, other, id, "dem", nil), http.StatusNotFound, "")
		requireUnchanged(t, f, "trails", id, before)
	})

	t.Run("no auth", func(t *testing.T) {
		id := newCorrectableTrail(t, f, map[string]string{"public": "true"})
		before := takeSnapshot(t, f, "trails", id)

		rec := saveWithSource(t, f, nil, id, "dem", nil)
		if rec.Code != http.StatusNotFound && rec.Code != http.StatusUnauthorized {
			t.Errorf("status %d, want the update rule's refusal", rec.Code)
		}
		requireUnchanged(t, f, "trails", id, before)
	})

	if got := fake.Requests(); got != 0 {
		t.Errorf("valhalla requests = %d, want 0", got)
	}
}

func TestElevationSaveJSONAndSummitLog(t *testing.T) {
	t.Run("a JSON update body", func(t *testing.T) {
		f := newGpxSaveFixture(t)
		id := newCorrectableTrail(t, f, map[string]string{})
		fake := terrainFake(t)

		rec := jsonRequest(t, f, http.MethodPatch, trailsPath+"/"+id, map[string]any{
			"name": "Json", "elevation_source": "dem",
		})
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		requireStoredNumbers(t, f, "trails", id, 60, 0)
		requireTrack(t, f, "trails", id, "dem", 100, 160)
		requireFlags(t, f, "trails", id, true, true)
		if got := fake.Requests(); got != 1 {
			t.Errorf("valhalla requests = %d, want 1", got)
		}

		rec = jsonRequest(t, f, http.MethodPatch, trailsPath+"/"+id, map[string]any{"elevation_source": "bogus"})
		requireMessage(t, rec, http.StatusBadRequest, "invalid_request")
		rec = jsonRequest(t, f, http.MethodPatch, trailsPath+"/"+id, map[string]any{"elevation_source": 5})
		requireMessage(t, rec, http.StatusBadRequest, "invalid_request")
		requireFlags(t, f, "trails", id, true, true)
	})

	t.Run("a summit log restores the file numbers", func(t *testing.T) {
		f := newGpxSaveFixture(t)
		trailID := newOwnedTrail(t, f)
		upload := minimalGpx("Log", true)
		created := gpxRequest(t, f.handler, f.user, http.MethodPost, summitLogsPath, map[string]string{
			"trail": trailID, "author": f.actor.Id, "date": "2024-01-01",
		}, "Log.gpx", upload)
		if created.Code != http.StatusOK {
			t.Fatalf("create: status %d, body %s", created.Code, created.Body.String())
		}
		id, _ := decodeBody(t, created)["id"].(string)
		fake := terrainFake(t)
		gpxName, gpxBytes := storedGpxBytes(t, f, "summit_logs", id)

		rec := gpxRequest(t, f.handler, f.user, http.MethodPatch, summitLogsPath+"/"+id,
			map[string]string{"elevation_source": "dem"}, "", nil)
		if rec.Code != http.StatusOK {
			t.Fatalf("dem: status %d, body %s", rec.Code, rec.Body.String())
		}
		requireStoredNumbers(t, f, "summit_logs", id, 60, 0)
		requireFlags(t, f, "summit_logs", id, true, true)

		rec = gpxRequest(t, f.handler, f.user, http.MethodPatch, summitLogsPath+"/"+id,
			map[string]string{"elevation_source": "file"}, "", nil)
		if rec.Code != http.StatusOK {
			t.Fatalf("file: status %d, body %s", rec.Code, rec.Body.String())
		}
		requireStoredNumbers(t, f, "summit_logs", id, 30, 0)
		requireTrack(t, f, "summit_logs", id, "file", 100, 130)
		requireFlags(t, f, "summit_logs", id, false, true)
		requireGpxUnchanged(t, f, "summit_logs", id, gpxName, gpxBytes)
		if got := fake.Requests(); got != 1 {
			t.Errorf("valhalla requests = %d, want 1 (only the dem save)", got)
		}
	})
}

func jsonRequest(t *testing.T, f gpxSaveFixture, method, path string, body map[string]any) *httptest.ResponseRecorder {
	t.Helper()
	raw, err := json.Marshal(body)
	if err != nil {
		t.Fatal(err)
	}
	token, err := f.user.NewAuthToken()
	if err != nil {
		t.Fatal(err)
	}
	request := httptest.NewRequest(method, path, bytes.NewReader(raw))
	request.Header.Set("Content-Type", "application/json")
	request.Header.Set("Authorization", "Bearer "+token)
	response := httptest.NewRecorder()
	f.handler.ServeHTTP(response, request)
	return response
}
