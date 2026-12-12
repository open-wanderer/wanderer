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
	t.Run("wrong count", func(t *testing.T) {
		fake := newMinimalFake(t).WrongCount()
		requireMessage(t, previewGpx(t, f, f.user, "", minimalGpx("Walk", true)), http.StatusBadGateway, "terrain_failed")
		if got := fake.Requests(); got != 1 {
			t.Errorf("valhalla requests = %d, want 1", got)
		}
	})
	t.Run("no terrain data", func(t *testing.T) {
		fake := demtest.NewFake(t, func(int, float64, float64) *float64 { return nil })
		t.Setenv("VALHALLA_URL", fake.URL())
		requireMessage(t, previewGpx(t, f, f.user, "", minimalGpx("Walk", true)), http.StatusUnprocessableEntity, "no_terrain_data")
		if got := fake.Requests(); got != 1 {
			t.Errorf("valhalla requests = %d, want 1", got)
		}
	})
	t.Run("all heights identical", func(t *testing.T) {
		fake := demtest.NewFake(t, func(int, float64, float64) *float64 {
			h := 250.0
			return &h
		})
		t.Setenv("VALHALLA_URL", fake.URL())
		requireMessage(t, previewGpx(t, f, f.user, "", minimalGpx("Walk", true)), http.StatusUnprocessableEntity, "no_terrain_data")
		if got := fake.Requests(); got != 1 {
			t.Errorf("valhalla requests = %d, want 1", got)
		}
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
		// Without elevation_source the measurement never touches the terrain pool.
		requireMessage(t, measureRequest(t, f.handler, f.user, "collection=trails", minimalGpx("Walk", true)), http.StatusOK, "")

		first.cancel()
		second.cancel()
		for _, s := range []*slowCorrection{first, second} {
			select {
			case <-s.done:
			case <-time.After(20 * time.Second):
				t.Fatal("a canceled correction did not end")
			}
		}

		// The pool holds two slots, so a third measurement in a row only
		// succeeds if the corrections and each measurement released theirs.
		withFake(t)
		for i := 0; i < 3; i++ {
			requireMessage(t, previewGpx(t, f, f.user, "", minimalGpx("Walk", true)), http.StatusOK, "")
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
