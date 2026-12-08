package gpxsave_test

import (
	"net/http"
	"testing"

	"github.com/pocketbase/pocketbase/core"
)

func viewFlags(t *testing.T, f gpxSaveFixture, auth *core.Record, collection, id string) (dem, fileHeights any) {
	t.Helper()
	rec := jsonRequestAs(t, f.handler, auth, http.MethodGet, "/api/collections/"+collection+"/records/"+id, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("view %s/%s: status %d, body %s", collection, id, rec.Code, rec.Body.String())
	}
	body := decodeBody(t, rec)
	return body["elevation_dem"], body["file_has_elevation"]
}

func TestElevationFlagsInRecordAPI(t *testing.T) {
	f := newGpxSaveFixture(t)
	other, _ := secondUser(t, f, "other")
	id := newCorrectableTrail(t, f, map[string]string{"public": "true"})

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
	if rec := correct(t, f, "trails", id, "dem"); rec.Code != http.StatusOK {
		t.Fatalf("dem: status %d, body %s", rec.Code, rec.Body.String())
	}
	if dem, file := viewFlags(t, f, f.user, "trails", id); dem != true || file != true {
		t.Errorf("after the correction: elevation_dem/file_has_elevation = %v/%v, want true/true", dem, file)
	}
}
