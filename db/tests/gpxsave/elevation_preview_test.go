package gpxsave_test

import (
	"bytes"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/pocketbase/pocketbase/core"

	"pocketbase/gpx"
	"pocketbase/services/dem/demtest"
	"pocketbase/services/elevation"
)

const elevationPreviewPath = "/elevation/preview"

func preview(t *testing.T, f gpxSaveFixture, collection, id, direction string) (status int, body map[string]any) {
	t.Helper()
	rec := elevationRequest(t, f.handler, f.user, elevationPreviewPath,
		map[string]string{"collection": collection, "id": id, "direction": direction})
	return rec.Code, decodeBody(t, rec)
}

func TestElevationPreviewTracer(t *testing.T) {
	f := newGpxSaveFixture(t)
	created := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Walk", true))
	id, _ := created["id"].(string)

	terrain := []float64{100, 160}
	fake := demtest.NewFake(t, func(i int, _, _ float64) *float64 {
		h := terrain[i]
		return &h
	})
	t.Setenv("VALHALLA_URL", fake.URL())

	before := takeSnapshot(t, f, "trails", id)
	gpxName, gpxBytes := storedGpxBytes(t, f, "trails", id)

	ref, err := gpx.Parse(bytes.NewReader(gpxWithHeights(terrain...)), 25<<20, "")
	if err != nil {
		t.Fatal(err)
	}
	if ref.ElevationGain == 30 {
		t.Fatal("the reference must differ from the file's gain")
	}

	status, body := preview(t, f, "trails", id, "dem")
	if status != http.StatusOK {
		t.Fatalf("status %d, body %v", status, body)
	}
	if got := num(t, body, "elevation_gain"); got != ref.ElevationGain {
		t.Errorf("preview gain = %v, want %v", got, ref.ElevationGain)
	}
	if got := num(t, body, "elevation_loss"); got != ref.ElevationLoss {
		t.Errorf("preview loss = %v, want %v", got, ref.ElevationLoss)
	}
	if body["id"] != id {
		t.Errorf("id = %v, want %s", body["id"], id)
	}
	if body["terrain"] != true || body["file_heights"] != true {
		t.Errorf("terrain/file_heights = %v/%v, want true/true", body["terrain"], body["file_heights"])
	}
	if got := fake.Requests(); got != 1 {
		t.Errorf("valhalla requests = %d, want 1", got)
	}

	requireUnchanged(t, f, "trails", id, before)
	afterName, afterBytes := storedGpxBytes(t, f, "trails", id)
	if afterName != gpxName || !bytes.Equal(afterBytes, gpxBytes) {
		t.Error("the stored gpx changed")
	}

	rec := correct(t, f, "trails", id, "dem")
	if rec.Code != http.StatusOK {
		t.Fatalf("correct: status %d, body %s", rec.Code, rec.Body.String())
	}
	stored, err := f.app.FindRecordById("trails", id)
	if err != nil {
		t.Fatal(err)
	}
	if got := stored.GetFloat("elevation_gain"); got != num(t, body, "elevation_gain") {
		t.Errorf("stored gain = %v, want the previewed %v", got, num(t, body, "elevation_gain"))
	}
	if got := stored.GetFloat("elevation_loss"); got != num(t, body, "elevation_loss") {
		t.Errorf("stored loss = %v, want the previewed %v", got, num(t, body, "elevation_loss"))
	}
}

func previewAs(t *testing.T, f gpxSaveFixture, auth *core.Record, collection, id, direction string) *httptest.ResponseRecorder {
	t.Helper()
	return elevationRequest(t, f.handler, auth, elevationPreviewPath,
		map[string]string{"collection": collection, "id": id, "direction": direction})
}

func TestElevationPreviewFile(t *testing.T) {
	f := newGpxSaveFixture(t)

	t.Run("terrain-corrected trail", func(t *testing.T) {
		id := newCorrectableTrail(t, f, map[string]string{})
		fake := demtest.NewFake(t, func(i int, _, _ float64) *float64 {
			h := []float64{100, 160}[i]
			return &h
		})
		t.Setenv("VALHALLA_URL", fake.URL())
		requireMessage(t, correct(t, f, "trails", id, "dem"), http.StatusOK, "")
		if got := takeSnapshot(t, f, "trails", id); got.Gain != 60 || !got.Dem {
			t.Fatalf("setup: stored gain %v, dem %v, want 60 and true", got.Gain, got.Dem)
		}
		before := takeSnapshot(t, f, "trails", id)
		requests := fake.Requests()

		status, body := preview(t, f, "trails", id, "file")
		if status != http.StatusOK {
			t.Fatalf("status %d, body %v", status, body)
		}
		if got := num(t, body, "elevation_gain"); got != 30 {
			t.Errorf("gain = %v, want the file's 30", got)
		}
		if body["terrain"] != false || body["file_heights"] != true {
			t.Errorf("terrain/file_heights = %v/%v, want false/true", body["terrain"], body["file_heights"])
		}
		if got := fake.Requests(); got != requests {
			t.Errorf("valhalla requests went %d -> %d, want none", requests, got)
		}
		requireUnchanged(t, f, "trails", id, before)
	})

	t.Run("file without heights", func(t *testing.T) {
		t.Setenv("VALHALLA_URL", "")
		id, _ := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Flat", false))["id"].(string)
		before := takeSnapshot(t, f, "trails", id)
		requireMessage(t, previewAs(t, f, f.user, "trails", id, "file"), http.StatusUnprocessableEntity, "no_file_heights")
		requireUnchanged(t, f, "trails", id, before)
	})
}

func TestElevationPreviewAccess(t *testing.T) {
	f := newGpxSaveFixture(t)
	other, otherActor := secondUser(t, f, "other")
	newMinimalFake(t)

	trailID := newCorrectableTrail(t, f, map[string]string{"public": "false"})
	before := takeSnapshot(t, f, "trails", trailID)

	t.Run("no auth", func(t *testing.T) {
		requireMessage(t, previewAs(t, f, nil, "trails", trailID, "dem"), http.StatusUnauthorized, "")
	})
	t.Run("stranger on a private trail", func(t *testing.T) {
		requireMessage(t, previewAs(t, f, other, "trails", trailID, "dem"), http.StatusNotFound, "")
	})
	t.Run("unknown record", func(t *testing.T) {
		requireMessage(t, previewAs(t, f, f.user, "trails", "aaaaaaaaaaaaaaa", "dem"), http.StatusNotFound, "")
	})
	t.Run("view share", func(t *testing.T) {
		shareTrail(t, f, trailID, otherActor, "view")
		requireMessage(t, previewAs(t, f, other, "trails", trailID, "dem"), http.StatusNotFound, "")
	})
	t.Run("edit share", func(t *testing.T) {
		shared := newCorrectableTrail(t, f, map[string]string{"public": "false"})
		shareTrail(t, f, shared, otherActor, "edit")
		before := takeSnapshot(t, f, "trails", shared)
		requireMessage(t, previewAs(t, f, other, "trails", shared, "dem"), http.StatusOK, "")
		requireUnchanged(t, f, "trails", shared, before)
	})
	t.Run("remote author shared for edit", func(t *testing.T) {
		remote := remoteTrail(t, f, remoteActor(t, f), false)
		shareTrail(t, f, remote, f.actor, "edit")
		requireMessage(t, previewAs(t, f, f.user, "trails", remote, "dem"), http.StatusUnprocessableEntity, "remote_record")
		requireMessage(t, previewAs(t, f, f.user, "trails", remote, "file"), http.StatusUnprocessableEntity, "remote_record")
	})
	t.Run("invalid requests", func(t *testing.T) {
		requireMessage(t, previewAs(t, f, f.user, "trails", trailID[:14], "dem"), http.StatusBadRequest, "invalid_request")
		requireMessage(t, previewAs(t, f, f.user, "lists", trailID, "dem"), http.StatusBadRequest, "invalid_request")
		requireMessage(t, previewAs(t, f, f.user, "trails", trailID, "auto"), http.StatusBadRequest, "invalid_request")
	})
	t.Run("trail without gpx", func(t *testing.T) {
		requireMessage(t, previewAs(t, f, f.user, "trails", newOwnedTrail(t, f), "dem"), http.StatusUnprocessableEntity, "no_gpx")
	})
	t.Run("summit log without gpx", func(t *testing.T) {
		logID := saveRecord(t, f.app, "summit_logs", map[string]any{
			"trail": trailID, "author": f.actor.Id, "date": "2024-01-01",
		}).Id
		requireMessage(t, previewAs(t, f, f.user, "summit_logs", logID, "dem"), http.StatusUnprocessableEntity, "no_gpx")
	})
	t.Run("summit log with gpx", func(t *testing.T) {
		logID := summitLogOf(t, f, trailID, f.actor)
		before := takeSnapshot(t, f, "summit_logs", logID)
		requireMessage(t, previewAs(t, f, f.user, "summit_logs", logID, "dem"), http.StatusOK, "")
		requireUnchanged(t, f, "summit_logs", logID, before)
	})

	requireUnchanged(t, f, "trails", trailID, before)
}

func TestElevationPreviewFailures(t *testing.T) {
	f := newGpxSaveFixture(t)
	flat := func(int, float64, float64) *float64 {
		h := 250.0
		return &h
	}
	cases := []struct {
		name     string
		setup    func(t *testing.T) *demtest.Fake
		status   int
		code     string
		requests int
	}{
		{"not configured", func(t *testing.T) *demtest.Fake {
			t.Setenv("VALHALLA_URL", "")
			return nil
		}, http.StatusServiceUnavailable, "terrain_unavailable", 0},
		{"status 500", func(t *testing.T) *demtest.Fake { return newMinimalFake(t).Status(500, "boom") },
			http.StatusBadGateway, "terrain_failed", 1},
		{"wrong count", func(t *testing.T) *demtest.Fake { return newMinimalFake(t).WrongCount() },
			http.StatusBadGateway, "terrain_failed", 1},
		{"all heights null", func(t *testing.T) *demtest.Fake {
			fake := demtest.NewFake(t, func(int, float64, float64) *float64 { return nil })
			t.Setenv("VALHALLA_URL", fake.URL())
			return fake
		}, http.StatusUnprocessableEntity, "no_terrain_data", 1},
		{"all heights identical", func(t *testing.T) *demtest.Fake {
			fake := demtest.NewFake(t, flat)
			t.Setenv("VALHALLA_URL", fake.URL())
			return fake
		}, http.StatusUnprocessableEntity, "no_terrain_data", 1},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			id := newCorrectableTrail(t, f, map[string]string{})
			before := takeSnapshot(t, f, "trails", id)
			fake := c.setup(t)

			requireMessage(t, previewAs(t, f, f.user, "trails", id, "dem"), c.status, c.code)
			if fake != nil && fake.Requests() != c.requests {
				t.Errorf("valhalla requests = %d, want %d", fake.Requests(), c.requests)
			}
			requireUnchanged(t, f, "trails", id, before)
		})
	}
}

func TestElevationPreviewSharesSlots(t *testing.T) {
	f := newGpxSaveFixture(t)
	a := newCorrectableTrail(t, f, map[string]string{})
	b := newCorrectableTrail(t, f, map[string]string{})
	c := newCorrectableTrail(t, f, map[string]string{})
	fake := newMinimalFake(t).Hang()
	beforeC := takeSnapshot(t, f, "trails", c)

	first := startCorrection(t, f, a)
	defer first.cancel()
	waitForRequests(t, fake, 1)
	second := startCorrection(t, f, b)
	defer second.cancel()
	waitForRequests(t, fake, 2)

	requireMessage(t, previewAs(t, f, f.user, "trails", c, "dem"), http.StatusServiceUnavailable, "server_busy")
	requireMessage(t, previewAs(t, f, f.user, "trails", c, "file"), http.StatusServiceUnavailable, "server_busy")
	// Refused by the full pool, not by the per-record guard: previews take no key.
	requireMessage(t, previewAs(t, f, f.user, "trails", a, "dem"), http.StatusServiceUnavailable, "server_busy")

	first.cancel()
	second.cancel()
	for _, s := range []*slowCorrection{first, second} {
		select {
		case <-s.done:
		case <-time.After(20 * time.Second):
			t.Fatal("a canceled correction did not end")
		}
	}
	requireUnchanged(t, f, "trails", c, beforeC)

	requireMessage(t, previewAs(t, f, f.user, "trails", c, "file"), http.StatusOK, "")
	requireMessage(t, previewAs(t, f, f.user, "trails", c, "file"), http.StatusOK, "")
	requireMessage(t, previewAs(t, f, f.user, "trails", c, "file"), http.StatusOK, "")
}

const terrainMeasurePath = "/gpx/measure?elevation_source=dem"

// previewGpx measures unsaved bytes with terrain heights. query is "" or
// "?collection=...".
func previewGpx(t *testing.T, f gpxSaveFixture, auth *core.Record, query string, content []byte) *httptest.ResponseRecorder {
	t.Helper()
	path := terrainMeasurePath
	if query != "" {
		path += "&" + strings.TrimPrefix(query, "?")
	}
	request := httptest.NewRequest(http.MethodPost, path, bytes.NewReader(content))
	request.Header.Set("Content-Type", "application/gpx+xml")
	if auth != nil {
		token, err := auth.NewAuthToken()
		if err != nil {
			t.Fatal(err)
		}
		request.Header.Set("Authorization", "Bearer "+token)
	}
	response := httptest.NewRecorder()
	f.handler.ServeHTTP(response, request)
	return response
}

func TestGpxMeasureTerrain(t *testing.T) {
	f := newGpxSaveFixture(t)
	terrain := []float64{100, 160}
	ref, err := gpx.Parse(bytes.NewReader(gpxWithHeights(terrain...)), 25<<20, "")
	if err != nil {
		t.Fatal(err)
	}
	withFake := func(t *testing.T) *demtest.Fake {
		t.Helper()
		fake := demtest.NewFake(t, func(i int, _, _ float64) *float64 {
			h := terrain[i]
			return &h
		})
		t.Setenv("VALHALLA_URL", fake.URL())
		return fake
	}

	t.Run("bytes with heights", func(t *testing.T) {
		fake := withFake(t)
		trails, logs := collectionCount(t, f.app, "trails"), collectionCount(t, f.app, "summit_logs")
		rec := previewGpx(t, f, f.user, "?collection=trails", minimalGpx("Walk", true))
		requireMessage(t, rec, http.StatusOK, "")
		body := decodeBody(t, rec)
		if got := num(t, body, "elevation_gain"); got != ref.ElevationGain {
			t.Errorf("gain = %v, want %v", got, ref.ElevationGain)
		}
		if got := num(t, body, "elevation_loss"); got != ref.ElevationLoss {
			t.Errorf("loss = %v, want %v", got, ref.ElevationLoss)
		}
		if body["elevation_source"] != "dem" || body["has_elevation"] != true {
			t.Errorf("elevation_source/has_elevation = %v/%v, want dem/true", body["elevation_source"], body["has_elevation"])
		}
		if got := fake.Requests(); got != 1 {
			t.Errorf("valhalla requests = %d, want 1", got)
		}
		if collectionCount(t, f.app, "trails") != trails || collectionCount(t, f.app, "summit_logs") != logs {
			t.Error("a record was created")
		}
	})
	t.Run("bytes without heights", func(t *testing.T) {
		withFake(t)
		rec := previewGpx(t, f, f.user, "", minimalGpx("Flat", false))
		requireMessage(t, rec, http.StatusOK, "")
		body := decodeBody(t, rec)
		if got := num(t, body, "elevation_gain"); got != ref.ElevationGain {
			t.Errorf("gain = %v, want %v", got, ref.ElevationGain)
		}
		if body["elevation_source"] != "dem" {
			t.Errorf("elevation_source = %v, want dem", body["elevation_source"])
		}
	})
	t.Run("summit logs are accepted, other collections are not", func(t *testing.T) {
		withFake(t)
		requireMessage(t, previewGpx(t, f, f.user, "?collection=summit_logs", minimalGpx("Log", true)), http.StatusOK, "")
		requireMessage(t, previewGpx(t, f, f.user, "?collection=lists", minimalGpx("Log", true)), http.StatusBadRequest, "")
	})
	t.Run("over the collection cap", func(t *testing.T) {
		withFake(t)
		lowerGpxCap(t, f, "trails", 1024)
		defer lowerGpxCap(t, f, "trails", 25<<20)
		rec := previewGpx(t, f, f.user, "?collection=trails", paddedGpx(t, 1025))
		if rec.Code != http.StatusBadRequest || fieldCode(t, rec, "gpx") != "validation_gpx_too_large" {
			t.Fatalf("1025 bytes: status %d, body %s", rec.Code, rec.Body.String())
		}
		requireMessage(t, previewGpx(t, f, f.user, "?collection=trails", paddedGpx(t, 1024)), http.StatusOK, "")
	})
	t.Run("unusable bytes", func(t *testing.T) {
		fake := withFake(t)
		for name, row := range map[string]struct {
			content []byte
			code    string
		}{
			"malformed": {[]byte("hello, this is not xml"), "validation_gpx_malformed"},
			"truncated": {minimalGpx("Cut", true)[:60], "validation_gpx_truncated"},
		} {
			rec := previewGpx(t, f, f.user, "", row.content)
			if rec.Code != http.StatusBadRequest || fieldCode(t, rec, "gpx") != row.code {
				t.Errorf("%s: status %d, code %q, want 400 %s", name, rec.Code, fieldCode(t, rec, "gpx"), row.code)
			}
		}
		noTrack := []byte(`<?xml version="1.0"?><gpx version="1.1" creator="t" xmlns="http://www.topografix.com/GPX/1/1"><metadata><name>x</name></metadata></gpx>`)
		requireMessage(t, previewGpx(t, f, f.user, "", noTrack), http.StatusUnprocessableEntity, "gpx_unusable")
		if got := fake.Requests(); got != 0 {
			t.Errorf("valhalla requests = %d, want none for unusable bytes", got)
		}
	})
	t.Run("not configured answers before the body is read", func(t *testing.T) {
		t.Setenv("VALHALLA_URL", "")
		requireMessage(t, previewGpx(t, f, f.user, "", []byte("not xml at all")), http.StatusServiceUnavailable, "terrain_unavailable")
	})
	t.Run("terrain failure", func(t *testing.T) {
		newMinimalFake(t).Status(500, "boom")
		requireMessage(t, previewGpx(t, f, f.user, "", minimalGpx("Walk", true)), http.StatusBadGateway, "terrain_failed")
	})
	t.Run("no terrain data", func(t *testing.T) {
		fake := demtest.NewFake(t, func(int, float64, float64) *float64 { return nil })
		t.Setenv("VALHALLA_URL", fake.URL())
		requireMessage(t, previewGpx(t, f, f.user, "", minimalGpx("Walk", true)), http.StatusUnprocessableEntity, "no_terrain_data")
	})
	t.Run("an unknown elevation source", func(t *testing.T) {
		fake := withFake(t)
		rec := measureRequest(t, f.handler, f.user, "elevation_source=file", minimalGpx("Walk", true))
		requireMessage(t, rec, http.StatusBadRequest, "invalid_request")
		if got := fake.Requests(); got != 0 {
			t.Errorf("valhalla requests = %d, want 0", got)
		}
	})
	t.Run("no auth", func(t *testing.T) {
		withFake(t)
		requireMessage(t, previewGpx(t, f, nil, "", minimalGpx("Walk", true)), http.StatusUnauthorized, "")
	})
	t.Run("busy pool", func(t *testing.T) {
		a := newCorrectableTrail(t, f, map[string]string{})
		b := newCorrectableTrail(t, f, map[string]string{})
		fake := newMinimalFake(t).Hang()
		first := startCorrection(t, f, a)
		defer first.cancel()
		waitForRequests(t, fake, 1)
		second := startCorrection(t, f, b)
		defer second.cancel()
		waitForRequests(t, fake, 2)

		requireMessage(t, previewGpx(t, f, f.user, "", minimalGpx("Walk", true)), http.StatusServiceUnavailable, "server_busy")

		first.cancel()
		second.cancel()
		for _, s := range []*slowCorrection{first, second} {
			select {
			case <-s.done:
			case <-time.After(20 * time.Second):
				t.Fatal("a canceled correction did not end")
			}
		}
	})
}

func TestGpxMeasureTerrainSlowBodyHoldsNoSlot(t *testing.T) {
	f := newGpxSaveFixture(t)
	newMinimalFake(t)

	content := minimalGpx("Walk", true)
	reader, writer := io.Pipe()
	request := httptest.NewRequest(http.MethodPost, terrainMeasurePath+"&collection=trails", reader)
	request.Header.Set("Content-Type", "application/gpx+xml")
	token, err := f.user.NewAuthToken()
	if err != nil {
		t.Fatal(err)
	}
	request.Header.Set("Authorization", "Bearer "+token)
	response := httptest.NewRecorder()

	done := make(chan struct{})
	go func() {
		defer close(done)
		f.handler.ServeHTTP(response, request)
	}()

	// Only the first half is sent, so the handler blocks in the body read.
	half := len(content) / 2
	if _, err := writer.Write(content[:half]); err != nil {
		t.Fatal(err)
	}
	select {
	case <-done:
		t.Fatal("the handler answered before the body was complete")
	case <-time.After(300 * time.Millisecond):
	}

	first, err := elevation.Acquire("")
	if err != nil {
		t.Fatalf("first slot while a body is pending = %v, want a free slot", err)
	}
	second, err := elevation.Acquire("")
	if err != nil {
		first()
		t.Fatalf("second slot while a body is pending = %v, want a free slot", err)
	}
	first()
	second()

	if _, err := writer.Write(content[half:]); err != nil {
		t.Fatal(err)
	}
	writer.Close()
	select {
	case <-done:
	case <-time.After(20 * time.Second):
		t.Fatal("the preview did not answer after the body was complete")
	}
	requireMessage(t, response, http.StatusOK, "")
}
