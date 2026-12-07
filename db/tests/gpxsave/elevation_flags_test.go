package gpxsave_test

import (
	"net/http"
	"testing"

	"github.com/pocketbase/pocketbase/core"
)

// elevationFlags reads from the database because the record API hides these
// fields.
func elevationFlags(t *testing.T, f gpxSaveFixture, collection, id string) (dem, fileHeights bool) {
	t.Helper()
	record, err := f.app.FindRecordById(collection, id)
	if err != nil {
		t.Fatal(err)
	}
	return record.GetBool("elevation_dem"), record.GetBool("file_has_elevation")
}

func requireFlags(t *testing.T, f gpxSaveFixture, collection, id string, wantDem, wantFile bool) {
	t.Helper()
	dem, file := elevationFlags(t, f, collection, id)
	if dem != wantDem || file != wantFile {
		t.Errorf("elevation_dem/file_has_elevation = %v/%v, want %v/%v", dem, file, wantDem, wantFile)
	}
}

func TestElevationStateFieldsExist(t *testing.T) {
	app := newGpxSaveApp(t)
	for _, name := range []string{"trails", "summit_logs"} {
		collection, err := app.FindCollectionByNameOrId(name)
		if err != nil {
			t.Fatal(err)
		}
		for _, field := range []string{"elevation_dem", "file_has_elevation"} {
			got, ok := collection.Fields.GetByName(field).(*core.BoolField)
			if !ok {
				t.Errorf("%s.%s is not a bool field", name, field)
				continue
			}
			if !got.Hidden {
				t.Errorf("%s.%s is not hidden", name, field)
			}
		}
	}
}

func TestElevationFlagsOnSave(t *testing.T) {
	t.Run("create with file heights", func(t *testing.T) {
		f := newGpxSaveFixture(t)
		body := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Walk", true))
		requireFlags(t, f, "trails", body["id"].(string), false, true)
	})

	t.Run("create without heights uses terrain at save", func(t *testing.T) {
		f := newGpxSaveFixture(t)
		newMinimalFake(t)
		body := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Flat", false))
		requireFlags(t, f, "trails", body["id"].(string), true, false)
	})

	t.Run("create without heights and without terrain", func(t *testing.T) {
		f := newGpxSaveFixture(t)
		body := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Flat", false))
		requireFlags(t, f, "trails", body["id"].(string), false, false)
	})

	t.Run("removing the gpx resets both", func(t *testing.T) {
		f := newGpxSaveFixture(t)
		body := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Walk", true))
		id := body["id"].(string)
		requireFlags(t, f, "trails", id, false, true)

		rec := patchTrail(t, f, id, map[string]string{"gpx": ""}, "", nil)
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		requireFlags(t, f, "trails", id, false, false)
	})

	t.Run("batch create with file heights", func(t *testing.T) {
		f := newGpxSaveFixture(t)
		f.app.Settings().Batch.Enabled = true
		f.app.Settings().Batch.MaxRequests = 10
		f.app.Settings().Batch.Timeout = 10
		fake := newMinimalFake(t)

		rec := batchRequest(t, f, map[string]any{"name": "Batch", "author": f.actor.Id}, minimalGpx("Walk", true))
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		trails, err := f.app.FindAllRecords("trails")
		if err != nil || len(trails) != 1 {
			t.Fatalf("trails = %d, err %v, want 1", len(trails), err)
		}
		requireFlags(t, f, "trails", trails[0].Id, false, true)
		if got := fake.Requests(); got != 0 {
			t.Errorf("valhalla requests = %d, want 0", got)
		}
	})

	t.Run("summit log create with file heights", func(t *testing.T) {
		f := newGpxSaveFixture(t)
		trailID := newOwnedTrail(t, f)
		rec := gpxRequest(t, f.handler, f.user, http.MethodPost, summitLogsPath, map[string]string{
			"trail": trailID, "author": f.actor.Id, "date": "2024-01-01",
		}, "Log.gpx", minimalGpx("Log", true))
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		requireFlags(t, f, "summit_logs", decodeBody(t, rec)["id"].(string), false, true)
	})
}

func TestElevationFlagsIgnoreClientValues(t *testing.T) {
	f := newGpxSaveFixture(t)
	flags := map[string]string{"elevation_dem": "true", "file_has_elevation": "true"}

	t.Run("create", func(t *testing.T) {
		fields := map[string]string{"elevation_dem": "true", "file_has_elevation": "true"}
		body := createTrail(t, f, fields, "blob", minimalGpx("Flat", false))
		requireFlags(t, f, "trails", body["id"].(string), false, false)
	})

	t.Run("update", func(t *testing.T) {
		body := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Flat", false))
		id := body["id"].(string)

		rec := patchTrail(t, f, id, flags, "", nil)
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		requireFlags(t, f, "trails", id, false, false)
	})
}

func TestElevationFlagsAfterCorrection(t *testing.T) {
	f := newGpxSaveFixture(t)
	body := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Walk", true))
	id := body["id"].(string)
	requireFlags(t, f, "trails", id, false, true)

	newMinimalFake(t)
	rec := elevationRequest(t, f.handler, f.user, elevationCorrectPath,
		map[string]string{"collection": "trails", "id": id, "direction": "dem"})
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
	}
	requireFlags(t, f, "trails", id, true, true)
}
