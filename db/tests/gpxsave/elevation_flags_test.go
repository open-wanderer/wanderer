package gpxsave_test

import (
	"net/http"
	"testing"

	"github.com/pocketbase/pocketbase/core"
)

// elevationFlags reads from the database, so the checks do not depend on the
// record API.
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

func viewFlags(t *testing.T, f gpxSaveFixture, auth *core.Record, collection, id string) (dem, fileHeights any) {
	t.Helper()
	rec := jsonRequestAs(t, f.handler, auth, http.MethodGet, "/api/collections/"+collection+"/records/"+id, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("view %s/%s: status %d, body %s", collection, id, rec.Code, rec.Body.String())
	}
	body := decodeBody(t, rec)
	return body["elevation_dem"], body["file_has_elevation"]
}

// TestElevationFlags checks the server-derived elevation flags, their schema
// and their visibility in the record API.
func TestElevationFlags(t *testing.T) {
	f := newGpxSaveFixture(t)

	t.Run("both fields are visible bools on trails and summit logs", func(t *testing.T) {
		for _, name := range []string{"trails", "summit_logs"} {
			collection, err := f.app.FindCollectionByNameOrId(name)
			if err != nil {
				t.Fatal(err)
			}
			for _, field := range []string{"elevation_dem", "file_has_elevation"} {
				got, ok := collection.Fields.GetByName(field).(*core.BoolField)
				if !ok {
					t.Errorf("%s.%s is not a bool field", name, field)
					continue
				}
				if got.Hidden {
					t.Errorf("%s.%s is hidden, want visible", name, field)
				}
			}
		}
	})

	t.Run("a create without heights and without terrain ignores client flags", func(t *testing.T) {
		fields := map[string]string{"elevation_dem": "true", "file_has_elevation": "true"}
		body := createTrail(t, f, fields, "blob", minimalGpx("Flat", false))
		requireFlags(t, f, "trails", body["id"].(string), false, false)
	})

	t.Run("an update ignores client flags", func(t *testing.T) {
		body := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Flat", false))
		id := body["id"].(string)

		rec := patchTrail(t, f, id, map[string]string{"elevation_dem": "true", "file_has_elevation": "true"}, "", nil)
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		requireFlags(t, f, "trails", id, false, false)
	})

	t.Run("removing the gpx resets both", func(t *testing.T) {
		body := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Walk", true))
		id := body["id"].(string)
		requireFlags(t, f, "trails", id, false, true)

		rec := patchTrail(t, f, id, map[string]string{"gpx": ""}, "", nil)
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		requireFlags(t, f, "trails", id, false, false)
	})

	t.Run("a batch create with file heights", func(t *testing.T) {
		f.app.Settings().Batch.Enabled = true
		f.app.Settings().Batch.MaxRequests = 10
		f.app.Settings().Batch.Timeout = 10
		fake := newMinimalFake(t)

		rec := batchRequest(t, f, map[string]any{"name": "Batch", "author": f.actor.Id}, minimalGpx("Walk", true))
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		trail, err := f.app.FindFirstRecordByData("trails", "name", "Batch")
		if err != nil {
			t.Fatal(err)
		}
		requireFlags(t, f, "trails", trail.Id, false, true)
		if got := fake.Requests(); got != 0 {
			t.Errorf("valhalla requests = %d, want 0", got)
		}
	})

	t.Run("the record API shows both", func(t *testing.T) {
		other, _ := secondUser(t, f, "other")
		id := newCorrectableTrail(t, f, map[string]string{"public": "true"})
		requireFlags(t, f, "trails", id, false, true)

		if dem, file := viewFlags(t, f, f.user, "trails", id); dem != false || file != true {
			t.Errorf("owner: elevation_dem/file_has_elevation = %v/%v, want false/true", dem, file)
		}
		if dem, file := viewFlags(t, f, other, "trails", id); dem != false || file != true {
			t.Errorf("viewer of a public trail: elevation_dem/file_has_elevation = %v/%v, want false/true", dem, file)
		}

		logID := summitLogOf(t, f, id, f.actor)
		if dem, file := viewFlags(t, f, f.user, "summit_logs", logID); dem != false || file != true {
			t.Errorf("summit log: elevation_dem/file_has_elevation = %v/%v, want false/true", dem, file)
		}

		newMinimalFake(t)
		rec := jsonRequestAs(t, f.handler, f.user, http.MethodPatch, trailsPath+"/"+id, map[string]string{"elevation_source": "dem"})
		if rec.Code != http.StatusOK {
			t.Fatalf("dem: status %d, body %s", rec.Code, rec.Body.String())
		}
		requireFlags(t, f, "trails", id, true, true)
		if dem, file := viewFlags(t, f, f.user, "trails", id); dem != true || file != true {
			t.Errorf("after the correction: elevation_dem/file_has_elevation = %v/%v, want true/true", dem, file)
		}
	})
}
