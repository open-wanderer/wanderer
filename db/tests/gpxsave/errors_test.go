package gpxsave_test

import (
	"bytes"
	"encoding/json"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

// TestGpxErrorCodes drives every reachable gpx sentinel over real HTTP and
// requires the stable code, the static message, no parser text and nothing
// saved (PARSE-02, D-04).
func TestGpxErrorCodes(t *testing.T) {
	f := newGpxSaveFixture(t)
	input := corpusInput(t, "10-realistic-track")

	table := []struct {
		name     string
		filename string
		content  []byte
		code     string
		message  string
	}{
		{"truncated", "Cut.gpx", input[:len(input)/2], "validation_gpx_truncated", "The GPX file is incomplete."},
		{"not xml", "Text.gpx", []byte("hello, this is not xml"), "validation_gpx_malformed", "The GPX file could not be read."},
		{"empty file", "empty.gpx", []byte{}, "validation_gpx_malformed", "The GPX file could not be read."},
		{"nesting deeper than 32", "Deep.gpx",
			[]byte("<gpx>" + strings.Repeat("<a>", 40) + strings.Repeat("</a>", 40) + "</gpx>"),
			"validation_gpx_malformed", "The GPX file could not be read."},
		{"10,001 tracks", "Many.gpx",
			[]byte("<gpx>" + strings.Repeat("<trk></trk>", 10001) + "</gpx>"),
			"validation_gpx_too_large", "The GPX file is too large."},
	}

	for _, row := range table {
		t.Run(row.name, func(t *testing.T) {
			before := trailCount(t, f.app)
			rec := gpxRequest(t, f.handler, f.user, http.MethodPost, trailsPath,
				map[string]string{"name": "Bad", "author": f.actor.Id}, row.filename, row.content)
			t.Logf("%d body: %s", rec.Code, rec.Body.String())
			if rec.Code != http.StatusBadRequest {
				t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
			}

			var body struct {
				Data map[string]struct{ Code, Message string }
			}
			if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
				t.Fatal(err)
			}
			field, ok := body.Data["gpx"]
			if !ok {
				t.Fatalf("no data.gpx in %s", rec.Body.String())
			}
			if field.Code != row.code || field.Message != row.message {
				t.Errorf("data.gpx = %+v, want code %q message %q", field, row.code, row.message)
			}
			raw := rec.Body.String()
			if strings.Contains(raw, "gpx:") || strings.Contains(raw, "line ") {
				t.Errorf("body carries parser text: %s", raw)
			}
			if after := trailCount(t, f.app); after != before {
				t.Errorf("trails count %d -> %d, want unchanged", before, after)
			}
		})
	}
}

func TestRejectedUpdateKeepsRecord(t *testing.T) {
	f := newGpxSaveFixture(t)
	input := corpusInput(t, "10-realistic-track")
	created := createTrail(t, f, map[string]string{"name": "Stored"}, "blob", input)
	id := created["id"].(string)
	before := trailCount(t, f.app)

	rec := patchTrail(t, f, id, map[string]string{}, "blob", input[:len(input)/2])
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
	}
	if got := fieldCode(t, rec, "gpx"); got != "validation_gpx_truncated" {
		t.Errorf("data.gpx.code = %q, want validation_gpx_truncated", got)
	}

	stored, err := f.app.FindRecordById("trails", id)
	if err != nil {
		t.Fatal(err)
	}
	if got, want := stored.GetString("gpx"), created["gpx"]; got != want {
		t.Errorf("stored gpx = %q, want %q", got, want)
	}
	if got, want := stored.GetString("polyline"), created["polyline"]; got != want {
		t.Errorf("stored polyline changed")
	}
	if got, want := stored.GetFloat("distance"), created["distance"].(float64); got != want {
		t.Errorf("stored distance = %v, want %v", got, want)
	}
	if after := trailCount(t, f.app); after != before {
		t.Errorf("trails count %d -> %d, want unchanged", before, after)
	}
}

// batchRequest posts one trail create through /api/batch with body as the
// request's @jsonPayload body and the gpx as the file part of request 0.
func batchRequest(t *testing.T, f gpxSaveFixture, body map[string]any, content []byte) *httptest.ResponseRecorder {
	t.Helper()
	payload, err := json.Marshal(map[string]any{"requests": []map[string]any{{
		"method": "POST",
		"url":    "/api/collections/trails/records",
		"body":   body,
	}}})
	if err != nil {
		t.Fatal(err)
	}

	var data bytes.Buffer
	writer := multipart.NewWriter(&data)
	if err := writer.WriteField("@jsonPayload", string(payload)); err != nil {
		t.Fatal(err)
	}
	part, err := writer.CreateFormFile("requests.0.gpx", "Batch.gpx")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := part.Write(content); err != nil {
		t.Fatal(err)
	}
	if err := writer.Close(); err != nil {
		t.Fatal(err)
	}

	token, err := f.user.NewAuthToken()
	if err != nil {
		t.Fatal(err)
	}
	request := httptest.NewRequest(http.MethodPost, "/api/batch", &data)
	request.Header.Set("Content-Type", writer.FormDataContentType())
	request.Header.Set("Authorization", "Bearer "+token)
	response := httptest.NewRecorder()
	f.handler.ServeHTTP(response, request)
	return response
}

// TestBatchCreateRunsGpxValidation proves /api/batch goes through the same
// request hook as a direct create (threat T-47-10, assumption A3).
func TestBatchCreateRunsGpxValidation(t *testing.T) {
	f := newGpxSaveFixture(t)
	f.app.Settings().Batch.Enabled = true
	f.app.Settings().Batch.MaxRequests = 10
	f.app.Settings().Batch.Timeout = 10

	input := corpusInput(t, "01-two-point-segment")

	t.Run("truncated file is rejected", func(t *testing.T) {
		before := trailCount(t, f.app)
		rec := batchRequest(t, f, map[string]any{"name": "Batch", "author": f.actor.Id}, input[:len(input)/2])
		t.Logf("%d body: %s", rec.Code, rec.Body.String())
		if rec.Code == http.StatusOK {
			t.Fatalf("status %d, want a rejection", rec.Code)
		}
		if !strings.Contains(rec.Body.String(), "validation_gpx_truncated") {
			t.Errorf("batch body carries no validation_gpx_truncated code: %s", rec.Body.String())
		}
		if after := trailCount(t, f.app); after != before {
			t.Errorf("trails count %d -> %d, want unchanged", before, after)
		}
	})

	t.Run("valid file carries the measured distance", func(t *testing.T) {
		rec := batchRequest(t, f, map[string]any{"name": "Batch", "author": f.actor.Id}, input)
		t.Logf("%d body: %s", rec.Code, rec.Body.String())
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		stored, err := f.app.FindFirstRecordByData("trails", "name", "Batch")
		if err != nil {
			t.Fatal(err)
		}
		if got, want := stored.GetFloat("distance"), 134.59240148587796; !closeTo(got, want, 1e-6) {
			t.Errorf("stored distance = %v, want %v", got, want)
		}
	})
}

// TestBatchTimelessGpxKeepsClientDuration proves requestSets reads the batch
// sub-request's own body: the @jsonPayload duration survives a timeless file.
func TestBatchTimelessGpxKeepsClientDuration(t *testing.T) {
	f := newGpxSaveFixture(t)
	f.app.Settings().Batch.Enabled = true
	f.app.Settings().Batch.MaxRequests = 10
	f.app.Settings().Batch.Timeout = 10

	rec := batchRequest(t, f, map[string]any{"name": "Batch Planned", "author": f.actor.Id, "duration": 5400}, minimalGpx("", false))
	t.Logf("%d body: %s", rec.Code, rec.Body.String())
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
	}
	stored, err := f.app.FindFirstRecordByData("trails", "name", "Batch Planned")
	if err != nil {
		t.Fatal(err)
	}
	if got := stored.GetFloat("duration"); got != 5400 {
		t.Errorf("stored duration = %v, want the client's 5400", got)
	}
}
