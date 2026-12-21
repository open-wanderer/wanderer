package gpxsave_test

import (
	"bytes"
	"net/http"
	"net/http/httptest"
	"slices"
	"strconv"
	"strings"
	"testing"

	"github.com/pocketbase/pocketbase/core"

	"pocketbase/services/dem/demtest"
)

// TestGpxMeasureTracer: the preview of a corpus file returns
// the numbers a bare trail create of the same bytes and file name stores, and
// the preview itself writes nothing.
func TestGpxMeasureTracer(t *testing.T) {
	f := newGpxSaveFixture(t)
	input := corpusInput(t, "10-realistic-track")

	before := trailCount(t, f.app)
	rec := measureRequest(t, f.handler, f.user, "collection=trails&filename=Track.gpx", input)
	if rec.Code != http.StatusOK {
		t.Fatalf("preview: status %d, body %s", rec.Code, rec.Body.String())
	}
	preview := decodeBody(t, rec)
	if after := trailCount(t, f.app); after != before {
		t.Fatalf("preview changed trails count %d -> %d", before, after)
	}

	stored := createTrail(t, f, map[string]string{}, "Track.gpx", input)
	if after := trailCount(t, f.app); after != before+1 {
		t.Fatalf("trails count %d -> %d, want exactly one more from the create", before, after)
	}

	if got, want := num(t, preview, "distance"), num(t, stored, "distance"); !closeTo(got, want, 1e-9) {
		t.Errorf("distance preview %v, stored %v", got, want)
	}
	for _, key := range []string{
		"duration", "elevation_gain", "elevation_loss", "lat", "lon",
		"min_lat", "max_lat", "min_lon", "max_lon", "bounding_box_diagonal",
	} {
		if got, want := num(t, preview, key), num(t, stored, key); got != want {
			t.Errorf("%s preview %v, stored %v", key, got, want)
		}
	}
	if preview["name"] != stored["name"] {
		t.Errorf("name preview %q, stored %q", preview["name"], stored["name"])
	}
	if num(t, preview, "point_count") <= 0 {
		t.Errorf("point_count = %v, want > 0", preview["point_count"])
	}
	if preview["elevation_source"] != "file" {
		t.Errorf("elevation_source = %v, want file", preview["elevation_source"])
	}
}

// requireMeasured fails t unless the preview carries the stored value of every
// key: distance within 1e-9, the rest exactly.
func requireMeasured(t *testing.T, preview, stored map[string]any, keys ...string) {
	t.Helper()
	for _, key := range keys {
		got, want := num(t, preview, key), num(t, stored, key)
		if key == "distance" {
			if !closeTo(got, want, 1e-9) {
				t.Errorf("%s preview %v, stored %v", key, got, want)
			}
			continue
		}
		if got != want {
			t.Errorf("%s preview %v, stored %v", key, got, want)
		}
	}
}

// TestGpxMeasureMatchesSaveForCorpus is the parity oracle: for every
// corpus fixture the preview equals what a bare API trail create of the same
// bytes and file name stores.
func TestGpxMeasureMatchesSaveForCorpus(t *testing.T) {
	f := newGpxSaveFixture(t)

	for _, fx := range loadCorpusFixtures(t) {
		t.Run(fx.dir, func(t *testing.T) {
			filename := fx.dir + ".gpx"
			rec := measureRequest(t, f.handler, f.user, "collection=trails&filename="+filename, fx.input)
			if rec.Code != http.StatusOK {
				t.Fatalf("preview: status %d, body %s", rec.Code, rec.Body.String())
			}
			preview := decodeBody(t, rec)
			fields := map[string]string{}
			// A file without a measured point gives no name, so the save needs
			// one from the client.
			unnamed := preview["name"] == ""
			if unnamed {
				fields["name"] = "No track"
			}
			stored := createTrail(t, f, fields, filename, fx.input)

			requireMeasured(t, preview, stored,
				"distance", "duration", "elevation_gain", "elevation_loss", "lat", "lon",
				"min_lat", "max_lat", "min_lon", "max_lon", "bounding_box_diagonal")
			if !unnamed && preview["name"] != stored["name"] {
				t.Errorf("name preview %q, stored %q", preview["name"], stored["name"])
			}
			if got, _ := preview["date"].(string); got != datePrefix(stored) {
				t.Errorf("date preview %q, stored %q", got, datePrefix(stored))
			}
		})
	}
}

// TestGpxMeasureMatchesSummitLogSaveForCorpus pins the same for summit logs,
// which store only distance, duration, gain and loss.
func TestGpxMeasureMatchesSummitLogSaveForCorpus(t *testing.T) {
	f := newGpxSaveFixture(t)
	trailID := newOwnedTrail(t, f)

	for _, fx := range loadCorpusFixtures(t) {
		t.Run(fx.dir, func(t *testing.T) {
			rec := measureRequest(t, f.handler, f.user, "collection=summit_logs&filename=Log.gpx", fx.input)
			if rec.Code != http.StatusOK {
				t.Fatalf("preview: status %d, body %s", rec.Code, rec.Body.String())
			}
			preview := decodeBody(t, rec)

			saved := gpxRequest(t, f.handler, f.user, http.MethodPost, summitLogsPath, map[string]string{
				"trail": trailID, "author": f.actor.Id, "date": "2024-01-01",
			}, "Log.gpx", fx.input)
			if saved.Code != http.StatusOK {
				t.Fatalf("save: status %d, body %s", saved.Code, saved.Body.String())
			}
			requireMeasured(t, preview, decodeBody(t, saved),
				"distance", "duration", "elevation_gain", "elevation_loss")
		})
	}
}

// newSteppedFake starts a fake Valhalla answering 100 + 7*i for point i, so a
// DEM-corrected two-point file has gain 7 and loss 0, and points VALHALLA_URL
// at it.
func newSteppedFake(t *testing.T) *demtest.Fake {
	t.Helper()
	fake := demtest.NewFake(t, func(i int, _, _ float64) *float64 {
		h := 100 + 7*float64(i)
		return &h
	})
	t.Setenv("VALHALLA_URL", fake.URL())
	return fake
}

// requireFilePreviewWithoutElevation fails t unless the preview body reports a
// file without elevation: source none, no elevation, gain and loss 0.
func requireFilePreviewWithoutElevation(t *testing.T, preview map[string]any) {
	t.Helper()
	if preview["elevation_source"] != "none" || preview["has_elevation"] != false {
		t.Fatalf("elevation_source %v has_elevation %v, want none and false", preview["elevation_source"], preview["has_elevation"])
	}
	if num(t, preview, "elevation_gain") != 0 || num(t, preview, "elevation_loss") != 0 {
		t.Errorf("gain/loss = %v/%v, want 0/0", preview["elevation_gain"], preview["elevation_loss"])
	}
}

// TestGpxMeasureSkipsDemAndTheSaveCorrectsOnce: the preview reports
// the file's own numbers and makes no Valhalla request, and the save of the
// same bytes, sent the preview's gain and loss as the web and the app do, makes
// the one request and stores the DEM numbers.
func TestGpxMeasureSkipsDemAndTheSaveCorrectsOnce(t *testing.T) {
	input := minimalGpx("Flat", false)
	sent := func(preview map[string]any, key string) string {
		return strconv.FormatFloat(num(t, preview, key), 'f', -1, 64)
	}

	t.Run("trails", func(t *testing.T) {
		f := newGpxSaveFixture(t)
		fake := newSteppedFake(t)

		rec := measureRequest(t, f.handler, f.user, "collection=trails&filename=Flat.gpx", input)
		if rec.Code != http.StatusOK {
			t.Fatalf("preview: status %d, body %s", rec.Code, rec.Body.String())
		}
		preview := decodeBody(t, rec)
		requireFilePreviewWithoutElevation(t, preview)
		if got := fake.Requests(); got != 0 {
			t.Fatalf("valhalla requests after the preview = %d, want 0", got)
		}

		stored := createTrail(t, f, map[string]string{
			"elevation_gain": sent(preview, "elevation_gain"),
			"elevation_loss": sent(preview, "elevation_loss"),
		}, "Flat.gpx", input)
		if got := num(t, stored, "elevation_gain"); got != 7 {
			t.Errorf("stored elevation_gain = %v, want the DEM 7", got)
		}
		if got := num(t, stored, "elevation_loss"); got != 0 {
			t.Errorf("stored elevation_loss = %v, want 0", got)
		}
		if got := fake.Requests(); got != 1 {
			t.Errorf("valhalla requests after preview and save = %d, want 1", got)
		}
		if got := fake.PointsPerRequest(); !slices.Equal(got, []int{2}) {
			t.Errorf("points per request = %v, want [2]", got)
		}
	})

	t.Run("summit_logs", func(t *testing.T) {
		f := newGpxSaveFixture(t)
		trailID := newOwnedTrail(t, f)
		fake := newSteppedFake(t)

		rec := measureRequest(t, f.handler, f.user, "collection=summit_logs&filename=Log.gpx", input)
		if rec.Code != http.StatusOK {
			t.Fatalf("preview: status %d, body %s", rec.Code, rec.Body.String())
		}
		preview := decodeBody(t, rec)
		requireFilePreviewWithoutElevation(t, preview)
		if got := fake.Requests(); got != 0 {
			t.Fatalf("valhalla requests after the preview = %d, want 0", got)
		}

		saved := gpxRequest(t, f.handler, f.user, http.MethodPost, summitLogsPath, map[string]string{
			"trail": trailID, "author": f.actor.Id, "date": "2024-01-01",
			"elevation_gain": sent(preview, "elevation_gain"),
			"elevation_loss": sent(preview, "elevation_loss"),
		}, "Log.gpx", input)
		if saved.Code != http.StatusOK {
			t.Fatalf("save: status %d, body %s", saved.Code, saved.Body.String())
		}
		stored := decodeBody(t, saved)
		if got := num(t, stored, "elevation_gain"); got != 7 {
			t.Errorf("stored elevation_gain = %v, want the DEM 7", got)
		}
		if got := num(t, stored, "elevation_loss"); got != 0 {
			t.Errorf("stored elevation_loss = %v, want 0", got)
		}
		if got := fake.Requests(); got != 1 {
			t.Errorf("valhalla requests after preview and save = %d, want 1", got)
		}
	})
}

func TestGpxMeasureWithoutDemReportsNone(t *testing.T) {
	f := newGpxSaveFixture(t)
	rec := measureRequest(t, f.handler, f.user, "collection=trails", minimalGpx("Flat", false))
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
	}
	body := decodeBody(t, rec)
	if body["elevation_source"] != "none" || body["has_elevation"] != false {
		t.Errorf("elevation_source %v has_elevation %v, want none and false", body["elevation_source"], body["has_elevation"])
	}
	if num(t, body, "elevation_gain") != 0 || num(t, body, "elevation_loss") != 0 {
		t.Errorf("gain/loss = %v/%v, want 0/0", body["elevation_gain"], body["elevation_loss"])
	}
}

// TestGpxMeasureFileElevationMakesNoDemRequest pins that a file with its own
// elevation reports source file and never reaches Valhalla.
func TestGpxMeasureFileElevationMakesNoDemRequest(t *testing.T) {
	f := newGpxSaveFixture(t)
	fake := demtest.NewFake(t, func(int, float64, float64) *float64 { h := 1.0; return &h })
	t.Setenv("VALHALLA_URL", fake.URL())

	rec := measureRequest(t, f.handler, f.user, "collection=trails", minimalGpx("Flat", true))
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
	}
	if got := decodeBody(t, rec)["elevation_source"]; got != "file" {
		t.Errorf("elevation_source = %v, want file", got)
	}
	if got := fake.Requests(); got != 0 {
		t.Errorf("valhalla requests = %d, want 0", got)
	}
}

// watchedBody records whether the handler read the request body.
type watchedBody struct {
	reader *bytes.Reader
	read   bool
}

func (b *watchedBody) Read(p []byte) (int, error) {
	b.read = true
	return b.reader.Read(p)
}

// measureRequestWatched is measureRequest with a body that reports being read.
func measureRequestWatched(t *testing.T, handler http.Handler, auth *core.Record, query string, content []byte) (*httptest.ResponseRecorder, *watchedBody) {
	t.Helper()
	body := &watchedBody{reader: bytes.NewReader(content)}
	request := httptest.NewRequest(http.MethodPost, "/gpx/measure?"+query, body)
	request.Header.Set("Content-Type", "application/gpx+xml")
	if auth != nil {
		token, err := auth.NewAuthToken()
		if err != nil {
			t.Fatal(err)
		}
		request.Header.Set("Authorization", "Bearer "+token)
	}
	response := httptest.NewRecorder()
	handler.ServeHTTP(response, request)
	return response, body
}

// lowerGpxCap sets the byte cap of a collection's gpx file field.
func lowerGpxCap(t *testing.T, f gpxSaveFixture, collection string, size int64) {
	t.Helper()
	col, err := f.app.FindCollectionByNameOrId(collection)
	if err != nil {
		t.Fatal(err)
	}
	field, ok := col.Fields.GetByName("gpx").(*core.FileField)
	if !ok {
		t.Fatalf("%s has no gpx file field", collection)
	}
	field.MaxSize = size
	if err := f.app.Save(col); err != nil {
		t.Fatal(err)
	}
}

// paddedGpx is a valid track grown to exactly size bytes with trailing spaces.
func paddedGpx(t *testing.T, size int) []byte {
	t.Helper()
	input := minimalGpx("Padded", true)
	if len(input) > size {
		t.Fatalf("minimal gpx is %d bytes, over %d", len(input), size)
	}
	return append(input, bytes.Repeat([]byte(" "), size-len(input))...)
}

func TestGpxMeasureRequiresAuth(t *testing.T) {
	f := newGpxSaveFixture(t)

	rec, body := measureRequestWatched(t, f.handler, nil, "collection=trails", minimalGpx("Anon", true))
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("anonymous status %d, body %s", rec.Code, rec.Body.String())
	}
	if body.read {
		t.Error("an anonymous request's body was read")
	}
}

func TestGpxMeasureRejectsUnknownCollection(t *testing.T) {
	f := newGpxSaveFixture(t)

	rec, body := measureRequestWatched(t, f.handler, f.user, "collection=users", minimalGpx("X", true))
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("collection=users: status %d, body %s", rec.Code, rec.Body.String())
	}
	if body.read {
		t.Error("the body was read before the collection was rejected")
	}

	// An omitted collection means trails.
	rec = measureRequest(t, f.handler, f.user, "", minimalGpx("Default", true))
	if rec.Code != http.StatusOK {
		t.Fatalf("omitted collection: status %d, body %s", rec.Code, rec.Body.String())
	}
	if got := decodeBody(t, rec)["name"]; got != "Default" {
		t.Errorf("name = %v, want Default", got)
	}
}

func TestGpxMeasureFilenameRules(t *testing.T) {
	f := newGpxSaveFixture(t)

	rec, body := measureRequestWatched(t, f.handler, f.user,
		"collection=trails&filename="+strings.Repeat("a", 1025), minimalGpx("", true))
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("1025-byte filename: status %d, body %s", rec.Code, rec.Body.String())
	}
	if body.read {
		t.Error("the body was read before the filename was rejected")
	}

	rec = measureRequest(t, f.handler, f.user, "collection=trails&filename="+strings.Repeat("a", 1024), minimalGpx("", true))
	if rec.Code != http.StatusOK {
		t.Fatalf("1024-byte filename: status %d, body %s", rec.Code, rec.Body.String())
	}

	rec = measureRequest(t, f.handler, f.user, "collection=trails&filename=..%2F..%2Fx%2FMy%20Walk.gpx", minimalGpx("", true))
	if rec.Code != http.StatusOK {
		t.Fatalf("path filename: status %d, body %s", rec.Code, rec.Body.String())
	}
	if got := decodeBody(t, rec)["name"]; got != "My Walk" {
		t.Errorf("name = %v, want My Walk", got)
	}

	rec = measureRequest(t, f.handler, f.user, "collection=trails&filename=blob", minimalGpx("", true))
	if rec.Code != http.StatusOK {
		t.Fatalf("blob filename: status %d, body %s", rec.Code, rec.Body.String())
	}
	if got := decodeBody(t, rec)["name"]; got != "" {
		t.Errorf("name = %v, want empty for blob", got)
	}
}

func TestGpxMeasureErrorCodes(t *testing.T) {
	f := newGpxSaveFixture(t)
	input := corpusInput(t, "10-realistic-track")

	table := []struct {
		name    string
		content []byte
		code    string
	}{
		{"truncated", input[:len(input)/2], "validation_gpx_truncated"},
		{"malformed", []byte("hello, this is not xml"), "validation_gpx_malformed"},
		{"too complex", []byte("<gpx>" + strings.Repeat("<trk></trk>", 10001) + "</gpx>"), "validation_gpx_too_large"},
	}
	for _, row := range table {
		t.Run(row.name, func(t *testing.T) {
			rec := measureRequest(t, f.handler, f.user, "collection=trails&filename=Bad.gpx", row.content)
			if rec.Code != http.StatusBadRequest {
				t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
			}
			if got := fieldCode(t, rec, "gpx"); got != row.code {
				t.Errorf("data.gpx.code = %q, want %q", got, row.code)
			}
			if raw := rec.Body.String(); strings.Contains(raw, "gpx:") || strings.Contains(raw, "line ") {
				t.Errorf("body carries parser text: %s", raw)
			}
		})
	}
}

func TestGpxMeasureTooLargeUsesCollectionCap(t *testing.T) {
	f := newGpxSaveFixture(t)
	lowerGpxCap(t, f, "trails", 1024)

	rec := measureRequest(t, f.handler, f.user, "collection=trails", paddedGpx(t, 1025))
	if rec.Code != http.StatusBadRequest || fieldCode(t, rec, "gpx") != "validation_gpx_too_large" {
		t.Fatalf("trails 1025 bytes: status %d, body %s", rec.Code, rec.Body.String())
	}
	if rec = measureRequest(t, f.handler, f.user, "collection=trails", paddedGpx(t, 1024)); rec.Code != http.StatusOK {
		t.Fatalf("trails 1024 bytes: status %d, body %s", rec.Code, rec.Body.String())
	}

	// summit_logs has its own cap: still the default here, so the same body fits.
	if rec = measureRequest(t, f.handler, f.user, "collection=summit_logs", paddedGpx(t, 1025)); rec.Code != http.StatusOK {
		t.Fatalf("summit_logs 1025 bytes under its own cap: status %d, body %s", rec.Code, rec.Body.String())
	}
	lowerGpxCap(t, f, "summit_logs", 1024)
	rec = measureRequest(t, f.handler, f.user, "collection=summit_logs", paddedGpx(t, 1025))
	if rec.Code != http.StatusBadRequest || fieldCode(t, rec, "gpx") != "validation_gpx_too_large" {
		t.Fatalf("summit_logs 1025 bytes: status %d, body %s", rec.Code, rec.Body.String())
	}
}

// TestGpxMeasureCapAboveRouterBodyLimit: PocketBase limits every
// request body to 32 MiB router-wide, and an admin may raise the gpx field
// above that. The preview must follow the field size, not the router limit.
func TestGpxMeasureCapAboveRouterBodyLimit(t *testing.T) {
	f := newGpxSaveFixture(t)
	lowerGpxCap(t, f, "trails", 40<<20)

	t.Run("above the router limit and under the cap", func(t *testing.T) {
		rec := measureRequest(t, f.handler, f.user, "collection=trails", paddedGpx(t, (32<<20)+1024))
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, want 200 (a router limit answers 413), body %.200s", rec.Code, rec.Body.String())
		}
		body := decodeBody(t, rec)
		if got := num(t, body, "point_count"); got != 2 {
			t.Errorf("point_count = %v, want 2", got)
		}
		if got := num(t, body, "distance"); got <= 0 {
			t.Errorf("distance = %v, want > 0", got)
		}
	})

	t.Run("above the cap", func(t *testing.T) {
		rec := measureRequest(t, f.handler, f.user, "collection=trails", paddedGpx(t, (40<<20)+1))
		if rec.Code == http.StatusRequestEntityTooLarge {
			t.Fatalf("status 413, want the coded 400, body %.200s", rec.Body.String())
		}
		if rec.Code != http.StatusBadRequest || fieldCode(t, rec, "gpx") != "validation_gpx_too_large" {
			t.Fatalf("status %d, body %.200s", rec.Code, rec.Body.String())
		}
	})
}

func TestGpxMeasureNoTrack(t *testing.T) {
	f := newGpxSaveFixture(t)
	waypointsOnly := []byte(`<?xml version="1.0"?><gpx version="1.1" creator="t" xmlns="http://www.topografix.com/GPX/1/1">` +
		`<metadata><desc>Huts of the Alps</desc></metadata>` +
		`<wpt lat="47.0" lon="11.0"><name>Hut</name></wpt></gpx>`)

	t.Run("empty gpx", func(t *testing.T) {
		rec := measureRequest(t, f.handler, f.user, "collection=trails&filename=Empty.gpx", []byte("<gpx/>"))
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		if !strings.Contains(rec.Body.String(), `"waypoints":[]`) {
			t.Errorf("body must carry an empty waypoint array: %s", rec.Body.String())
		}
		if body := decodeBody(t, rec); body["name"] != "Empty" {
			t.Errorf("name = %v, want the file name", body["name"])
		}
	})

	t.Run("waypoints only keeps the text and the waypoints", func(t *testing.T) {
		rec := measureRequest(t, f.handler, f.user, "collection=trails&filename=Huts.gpx", waypointsOnly)
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		body := decodeBody(t, rec)
		if body["name"] != "Huts" || body["description"] != "Huts of the Alps" {
			t.Errorf("name %v description %v, want Huts and Huts of the Alps", body["name"], body["description"])
		}
		waypoints, _ := body["waypoints"].([]any)
		if len(waypoints) != 1 || waypoints[0].(map[string]any)["name"] != "Hut" {
			t.Errorf("waypoints = %v, want the one Hut", body["waypoints"])
		}
	})

	for name, content := range map[string][]byte{"empty gpx": []byte("<gpx/>"), "waypoints only": waypointsOnly} {
		t.Run(name+" measures zero", func(t *testing.T) {
			rec := measureRequest(t, f.handler, f.user, "collection=trails&filename=Empty.gpx", content)
			if rec.Code != http.StatusOK {
				t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
			}
			body := decodeBody(t, rec)
			if num(t, body, "point_count") != 0 || num(t, body, "distance") != 0 {
				t.Errorf("point_count %v distance %v, want zeros", body["point_count"], body["distance"])
			}
			if body["elevation_source"] != "none" {
				t.Errorf("elevation_source = %v, want none", body["elevation_source"])
			}
		})
	}
}

func TestGpxMeasureWritesNothing(t *testing.T) {
	f := newGpxSaveFixture(t)
	trails, logs := trailCount(t, f.app), collectionCount(t, f.app, "summit_logs")

	for _, query := range []string{"collection=trails&filename=A.gpx", "collection=summit_logs", ""} {
		if rec := measureRequest(t, f.handler, f.user, query, corpusInput(t, "10-realistic-track")); rec.Code != http.StatusOK {
			t.Fatalf("%q: status %d, body %s", query, rec.Code, rec.Body.String())
		}
	}
	for _, content := range [][]byte{[]byte("not xml"), []byte("<gpx/>")} {
		measureRequest(t, f.handler, f.user, "collection=trails", content)
	}

	if got := trailCount(t, f.app); got != trails {
		t.Errorf("trails count %d -> %d", trails, got)
	}
	if got := collectionCount(t, f.app, "summit_logs"); got != logs {
		t.Errorf("summit_logs count %d -> %d", logs, got)
	}
}
