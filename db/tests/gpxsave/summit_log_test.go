package gpxsave_test

import (
	"bytes"
	"errors"
	"net/http"
	"testing"

	"pocketbase/gpx"
)

const summitLogsPath = "/api/collections/summit_logs/records"

// newOwnedTrail stores a trail owned by the fixture user. The model-level save
// runs no request hook, so the trail carries no derived values.
func newOwnedTrail(t *testing.T, f gpxSaveFixture) string {
	t.Helper()
	return saveRecord(t, f.app, "trails", map[string]any{
		"name": "Owned", "author": f.actor.Id, "public": false,
	}).Id
}

// TestCorpusSummitLogCreate: a summit log is measured like
// a trail, keeps the client's date, and never gets a polyline or a bbox.
func TestCorpusSummitLogCreate(t *testing.T) {
	f := newGpxSaveFixture(t)
	trailID := newOwnedTrail(t, f)

	for _, fx := range loadCorpusFixtures(t) {
		t.Run(fx.dir, func(t *testing.T) {
			res, err := gpx.Parse(bytes.NewReader(fx.input), 25<<20, "")
			noTrack := errors.Is(err, gpx.ErrNoTrack)
			if err != nil && !noTrack {
				t.Fatal(err)
			}
			rec := gpxRequest(t, f.handler, f.user, http.MethodPost, summitLogsPath, map[string]string{
				"trail": trailID, "author": f.actor.Id, "date": "2024-01-01",
				"elevation_gain": "111.5", "elevation_loss": "222.5",
			}, "Log.gpx", fx.input)
			if rec.Code != http.StatusOK {
				t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
			}
			body := decodeBody(t, rec)

			if got := num(t, body, "distance"); !closeTo(got, fx.trail.Distance, 1e-6) {
				t.Errorf("distance = %v, want %v", got, fx.trail.Distance)
			}
			if got := num(t, body, "duration"); got != fx.trail.Duration {
				t.Errorf("duration = %v, want %v", got, fx.trail.Duration)
			}
			// A file without a measured point resets gain and loss like every
			// other measured field.
			wantGain, wantLoss := 111.5, 222.5
			if noTrack {
				wantGain, wantLoss = 0, 0
			} else if res.HasElevation {
				wantGain, wantLoss = fx.trail.ElevationGain, fx.trail.ElevationLoss
			}
			if got := num(t, body, "elevation_gain"); !closeTo(got, wantGain, 1e-6) {
				t.Errorf("elevation_gain = %v, want %v", got, wantGain)
			}
			if got := num(t, body, "elevation_loss"); !closeTo(got, wantLoss, 1e-6) {
				t.Errorf("elevation_loss = %v, want %v", got, wantLoss)
			}
			if got := datePrefix(body); got != "2024-01-01" {
				t.Errorf("date = %q, want the client's 2024-01-01", got)
			}
			for _, key := range []string{"polyline", "min_lat", "max_lat", "min_lon", "max_lon", "bounding_box_diagonal"} {
				if _, ok := body[key]; ok {
					t.Errorf("summit log response carries %s", key)
				}
			}
		})
	}
}

func TestSummitLogWithoutDateStaysUndated(t *testing.T) {
	f := newGpxSaveFixture(t)
	trailID := newOwnedTrail(t, f)

	// Fixture 10 carries start times, so a server date fill would show here.
	rec := gpxRequest(t, f.handler, f.user, http.MethodPost, summitLogsPath, map[string]string{
		"trail": trailID, "author": f.actor.Id,
	}, "Log.gpx", corpusInput(t, "10-realistic-track"))
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
	}
	body := decodeBody(t, rec)
	if got := datePrefix(body); got != "" {
		t.Errorf("date = %q, want empty: the server never fills summit-log dates", got)
	}
	if got := num(t, body, "distance"); got <= 0 {
		t.Errorf("distance = %v, want the measured value", got)
	}
}

func TestSummitLogRejectsBadGpx(t *testing.T) {
	f := newGpxSaveFixture(t)
	trailID := newOwnedTrail(t, f)
	input := corpusInput(t, "10-realistic-track")
	before := collectionCount(t, f.app, "summit_logs")

	rec := gpxRequest(t, f.handler, f.user, http.MethodPost, summitLogsPath, map[string]string{
		"trail": trailID, "author": f.actor.Id, "date": "2024-01-01",
	}, "Log.gpx", input[:len(input)/2])
	t.Logf("400 body: %s", rec.Body.String())
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
	}
	if got := fieldCode(t, rec, "gpx"); got != "validation_gpx_truncated" {
		t.Errorf("data.gpx.code = %q, want validation_gpx_truncated", got)
	}
	if after := collectionCount(t, f.app, "summit_logs"); after != before {
		t.Errorf("summit_logs count %d -> %d, want unchanged", before, after)
	}
}

// TestSummitLogTimelessKeepsClientDuration: a timeless file keeps the duration
// sent in the same request, and a replacement timeless file without one resets
// it to 0.
func TestSummitLogTimelessKeepsClientDuration(t *testing.T) {
	f := newGpxSaveFixture(t)
	trailID := newOwnedTrail(t, f)

	rec := gpxRequest(t, f.handler, f.user, http.MethodPost, summitLogsPath, map[string]string{
		"trail": trailID, "author": f.actor.Id, "date": "2024-01-01", "duration": "5400",
	}, "Log.gpx", minimalGpx("", false))
	if rec.Code != http.StatusOK {
		t.Fatalf("create: status %d, body %s", rec.Code, rec.Body.String())
	}
	created := decodeBody(t, rec)
	id := created["id"].(string)
	if got := num(t, created, "duration"); got != 5400 {
		t.Errorf("created duration = %v, want the client's 5400", got)
	}
	stored, err := f.app.FindRecordById("summit_logs", id)
	if err != nil {
		t.Fatal(err)
	}
	if got := stored.GetFloat("duration"); got != 5400 {
		t.Errorf("stored duration = %v, want 5400", got)
	}

	// Resending the same file leaves gpx alone and keeps the duration.
	rec = gpxRequest(t, f.handler, f.user, http.MethodPatch, summitLogsPath+"/"+id, map[string]string{}, "Log.gpx", minimalGpx("", false))
	if rec.Code != http.StatusOK {
		t.Fatalf("unchanged update: status %d, body %s", rec.Code, rec.Body.String())
	}
	if got := num(t, decodeBody(t, rec), "duration"); got != 5400 {
		t.Errorf("duration after resending the same file = %v, want 5400", got)
	}

	rec = gpxRequest(t, f.handler, f.user, http.MethodPatch, summitLogsPath+"/"+id, map[string]string{}, "Log.gpx", minimalGpx("Other", false))
	if rec.Code != http.StatusOK {
		t.Fatalf("update: status %d, body %s", rec.Code, rec.Body.String())
	}
	if got := num(t, decodeBody(t, rec), "duration"); got != 0 {
		t.Errorf("updated duration = %v, want 0", got)
	}
	stored, err = f.app.FindRecordById("summit_logs", id)
	if err != nil {
		t.Fatal(err)
	}
	if got := stored.GetFloat("duration"); got != 0 {
		t.Errorf("stored duration after update = %v, want 0", got)
	}
}
