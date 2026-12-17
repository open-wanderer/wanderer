package gpxsave_test

import (
	"bytes"
	"net/http"
	"slices"
	"testing"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"

	"pocketbase/gpx"
	"pocketbase/services/dem/demtest"
)

// minimalGpxHeights are the heights minimalGpx("...", true) carries, in order.
var minimalGpxHeights = []float64{100, 130}

// newMinimalFake starts a fake Valhalla that answers the two points of
// minimalGpx with the heights that minimalGpx(.., true) carries, and points
// VALHALLA_URL at it. The fake listens on 127.0.0.1, which the SSRF-filtering
// clients refuse, so these tests also prove the dem client is a plain one.
func newMinimalFake(t *testing.T) *demtest.Fake {
	t.Helper()
	fake := demtest.NewFake(t, func(i int, _, _ float64) *float64 {
		h := minimalGpxHeights[i]
		return &h
	})
	t.Setenv("VALHALLA_URL", fake.URL())
	return fake
}

// withElevationGainLoss is gpx.Parse of the same file with the fake's heights
// as <ele>: what DEM correction must reproduce bit for bit.
func withElevationGainLoss(t *testing.T) (gain, loss float64) {
	t.Helper()
	res, err := gpx.Parse(bytes.NewReader(minimalGpx("Flat", true)), 25<<20, "")
	if err != nil {
		t.Fatal(err)
	}
	if !res.HasElevation {
		t.Fatal("the reference file must carry elevation")
	}
	return res.ElevationGain, res.ElevationLoss
}

func requireOneRequestOfTwoPoints(t *testing.T, fake *demtest.Fake) {
	t.Helper()
	if got := fake.Requests(); got != 1 {
		t.Errorf("valhalla requests = %d, want 1", got)
	}
	if got := fake.PointsPerRequest(); !slices.Equal(got, []int{2}) {
		t.Errorf("points per request = %v, want [2]", got)
	}
}

func TestDemCorrectsTrailWithoutElevation(t *testing.T) {
	f := newGpxSaveFixture(t)
	fake := newMinimalFake(t)
	wantGain, wantLoss := withElevationGainLoss(t)
	if wantGain != 30 || wantLoss != 0 {
		t.Fatalf("reference gain/loss = %v/%v, want 30/0", wantGain, wantLoss)
	}

	body := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Flat", false))

	if got := num(t, body, "elevation_gain"); got != wantGain {
		t.Errorf("elevation_gain = %v, want DEM %v", got, wantGain)
	}
	if got := num(t, body, "elevation_loss"); got != wantLoss {
		t.Errorf("elevation_loss = %v, want DEM %v", got, wantLoss)
	}
	requireOneRequestOfTwoPoints(t, fake)
}

func TestDemSkipsFileWithElevation(t *testing.T) {
	f := newGpxSaveFixture(t)
	fake := newMinimalFake(t)
	wantGain, _ := withElevationGainLoss(t)

	body := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Hill", true))

	if got := fake.Requests(); got != 0 {
		t.Errorf("valhalla requests = %d, want 0 for a file with its own elevation", got)
	}
	if got := num(t, body, "elevation_gain"); got != wantGain {
		t.Errorf("elevation_gain = %v, want the file's %v", got, wantGain)
	}
}

func TestDemCorrectsSummitLogWithoutElevation(t *testing.T) {
	f := newGpxSaveFixture(t)
	fake := newMinimalFake(t)
	trailID := newOwnedTrail(t, f)
	wantGain, wantLoss := withElevationGainLoss(t)

	rec := gpxRequest(t, f.handler, f.user, http.MethodPost, summitLogsPath, map[string]string{
		"trail": trailID, "author": f.actor.Id, "date": "2024-01-01",
	}, "Log.gpx", minimalGpx("", false))
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
	}
	body := decodeBody(t, rec)

	if got := num(t, body, "elevation_gain"); got != wantGain {
		t.Errorf("elevation_gain = %v, want DEM %v", got, wantGain)
	}
	if got := num(t, body, "elevation_loss"); got != wantLoss {
		t.Errorf("elevation_loss = %v, want DEM %v", got, wantLoss)
	}
	requireOneRequestOfTwoPoints(t, fake)
}

func TestDemCorrectsUpdateWithoutElevation(t *testing.T) {
	f := newGpxSaveFixture(t)
	fake := newMinimalFake(t)
	wantGain, wantLoss := withElevationGainLoss(t)

	created := createTrail(t, f, map[string]string{}, "blob", minimalGpx("A", true))
	if got := fake.Requests(); got != 0 {
		t.Fatalf("create with elevation made %d valhalla requests, want 0", got)
	}

	rec := patchTrail(t, f, created["id"].(string), map[string]string{}, "blob", minimalGpx("A", false))
	if rec.Code != http.StatusOK {
		t.Fatalf("patch: status %d, body %s", rec.Code, rec.Body.String())
	}
	body := decodeBody(t, rec)

	if got := num(t, body, "elevation_gain"); got != wantGain {
		t.Errorf("elevation_gain = %v, want DEM %v", got, wantGain)
	}
	if got := num(t, body, "elevation_loss"); got != wantLoss {
		t.Errorf("elevation_loss = %v, want DEM %v", got, wantLoss)
	}
	requireOneRequestOfTwoPoints(t, fake)
}

func TestDemFailureKeepsClientGainLoss(t *testing.T) {
	f := newGpxSaveFixture(t)
	fake := newMinimalFake(t).Status(500, "boom")

	body := createTrail(t, f, map[string]string{"elevation_gain": "111.5", "elevation_loss": "222.5"}, "blob", minimalGpx("Flat", false))

	if got := fake.Requests(); got != 1 {
		t.Errorf("valhalla requests = %d, want 1", got)
	}
	if num(t, body, "elevation_gain") != 111.5 || num(t, body, "elevation_loss") != 222.5 {
		t.Errorf("gain/loss = %v/%v, want the client's 111.5/222.5", body["elevation_gain"], body["elevation_loss"])
	}
}

func TestDemFailureWithoutClientValuesSavesZero(t *testing.T) {
	f := newGpxSaveFixture(t)
	newMinimalFake(t).Status(500, "boom")

	body := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Flat", false))

	if num(t, body, "elevation_gain") != 0 || num(t, body, "elevation_loss") != 0 {
		t.Errorf("gain/loss = %v/%v, want 0/0", body["elevation_gain"], body["elevation_loss"])
	}
	if num(t, body, "distance") <= 0 {
		t.Error("distance must still be measured from the file")
	}
}

func TestDemUnsetMakesNoRequest(t *testing.T) {
	f := newGpxSaveFixture(t)
	// The fake exists, but VALHALLA_URL stays empty (newGpxSaveApp cleared it).
	fake := demtest.NewFake(t, func(i int, _, _ float64) *float64 {
		h := minimalGpxHeights[i]
		return &h
	})

	body := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Flat", false))

	if got := fake.Requests(); got != 0 {
		t.Errorf("valhalla requests = %d, want 0 while VALHALLA_URL is empty", got)
	}
	if num(t, body, "elevation_gain") != 0 || num(t, body, "elevation_loss") != 0 {
		t.Errorf("gain/loss = %v/%v, want 0/0", body["elevation_gain"], body["elevation_loss"])
	}
}

// TestNonRequestSaveGetsNoDem: a save through app.Save, the path
// federation ingest and every model hook use, never calls Valhalla.
func TestNonRequestSaveGetsNoDem(t *testing.T) {
	f := newGpxSaveFixture(t)
	fake := newMinimalFake(t)
	col, err := f.app.FindCollectionByNameOrId("trails")
	if err != nil {
		t.Fatal(err)
	}
	record := core.NewRecord(col)
	record.Set("name", "Federated")
	record.Set("author", f.actor.Id)
	record.Set("lat", 1)
	record.Set("lon", 2)
	file, err := filesystem.NewFileFromBytes(minimalGpx("Federated", false), "federated.gpx")
	if err != nil {
		t.Fatal(err)
	}
	record.Set("gpx", file)

	if err := f.app.Save(record); err != nil {
		t.Fatalf("a non-request save must succeed, got %v", err)
	}

	if got := fake.Requests(); got != 0 {
		t.Errorf("valhalla requests = %d, want 0 on a non-request save", got)
	}
}

// TestDemSkippedInsideBatchTransaction: PocketBase's batch API runs every
// sub-request inside one transaction, so the hook must not wait for Valhalla
// there.
func TestDemSkippedInsideBatchTransaction(t *testing.T) {
	f := newGpxSaveFixture(t)
	f.app.Settings().Batch.Enabled = true
	f.app.Settings().Batch.MaxRequests = 10
	f.app.Settings().Batch.Timeout = 10
	fake := newMinimalFake(t)

	stored := func(t *testing.T, name string) *core.Record {
		t.Helper()
		record, err := f.app.FindFirstRecordByData("trails", "name", name)
		if err != nil {
			t.Fatal(err)
		}
		return record
	}

	t.Run("no client values saves zero", func(t *testing.T) {
		rec := batchRequest(t, f, map[string]any{"name": "Batch Dem Zero", "author": f.actor.Id}, minimalGpx("", false))
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		record := stored(t, "Batch Dem Zero")
		if record.GetFloat("elevation_gain") != 0 || record.GetFloat("elevation_loss") != 0 {
			t.Errorf("gain/loss = %v/%v, want 0/0", record.GetFloat("elevation_gain"), record.GetFloat("elevation_loss"))
		}
		if record.GetFloat("distance") <= 0 {
			t.Error("distance must still be measured from the file")
		}
	})

	t.Run("client values are kept", func(t *testing.T) {
		rec := batchRequest(t, f, map[string]any{
			"name": "Batch Dem Client", "author": f.actor.Id,
			"elevation_gain": 111.5, "elevation_loss": 222.5,
		}, minimalGpx("", false))
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		record := stored(t, "Batch Dem Client")
		if record.GetFloat("elevation_gain") != 111.5 || record.GetFloat("elevation_loss") != 222.5 {
			t.Errorf("gain/loss = %v/%v, want the client's 111.5/222.5", record.GetFloat("elevation_gain"), record.GetFloat("elevation_loss"))
		}
	})

	t.Run("file elevation is kept", func(t *testing.T) {
		wantGain, wantLoss := withElevationGainLoss(t)
		rec := batchRequest(t, f, map[string]any{"name": "Batch Dem File", "author": f.actor.Id}, minimalGpx("", true))
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		record := stored(t, "Batch Dem File")
		if record.GetFloat("elevation_gain") != wantGain || record.GetFloat("elevation_loss") != wantLoss {
			t.Errorf("gain/loss = %v/%v, want the file's %v/%v", record.GetFloat("elevation_gain"), record.GetFloat("elevation_loss"), wantGain, wantLoss)
		}
	})

	if got := fake.Requests(); got != 0 {
		t.Errorf("valhalla requests = %d, want 0 inside a batch transaction", got)
	}
}

func TestUnchangedGpxKeepsTerrainCorrection(t *testing.T) {
	f := newGpxSaveFixture(t)
	terrain := []float64{100, 400}
	fake := demtest.NewFake(t, func(i int, _, _ float64) *float64 {
		h := terrain[i]
		return &h
	})
	t.Setenv("VALHALLA_URL", fake.URL())
	file := minimalGpx("Hill", true)

	created := createTrail(t, f, map[string]string{}, "track.gpx", file)
	id := created["id"].(string)
	if got := num(t, created, "elevation_gain"); got != 30 {
		t.Fatalf("setup: elevation_gain = %v, want the file's 30", got)
	}
	rec := jsonRequestAs(t, f.handler, f.user, http.MethodPatch, trailsPath+"/"+id, map[string]string{"elevation_source": "dem"})
	if rec.Code != http.StatusOK {
		t.Fatalf("dem: status %d, body %s", rec.Code, rec.Body.String())
	}
	if got := num(t, decodeBody(t, rec), "elevation_gain"); got != 300 {
		t.Fatalf("setup: elevation_gain after the correction = %v, want 300", got)
	}

	rec = patchTrail(t, f, id, map[string]string{"name": "Renamed"}, "track.gpx", file)
	if rec.Code != http.StatusOK {
		t.Fatalf("rename: status %d, body %s", rec.Code, rec.Body.String())
	}
	if got := num(t, decodeBody(t, rec), "elevation_gain"); got != 300 {
		t.Errorf("elevation_gain after resending the same file = %v, want the terrain 300", got)
	}
	requireFlags(t, f, "trails", id, true, true)

	rec = patchTrail(t, f, id, map[string]string{"elevation_source": "file"}, "track.gpx", file)
	if rec.Code != http.StatusOK {
		t.Fatalf("file: status %d, body %s", rec.Code, rec.Body.String())
	}
	if got := num(t, decodeBody(t, rec), "elevation_gain"); got != 30 {
		t.Errorf("elevation_gain after elevation_source=file with the same file = %v, want the file's 30", got)
	}
	requireFlags(t, f, "trails", id, false, true)
	if got := fake.Requests(); got != 1 {
		t.Errorf("valhalla requests = %d, want 1", got)
	}
}
