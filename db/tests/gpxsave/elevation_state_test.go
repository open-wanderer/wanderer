package gpxsave_test

import (
	"net/http"
	"testing"

	"pocketbase/services/dem/demtest"
)

const elevationStatePath = "/elevation/state"

func stateOf(t *testing.T, f gpxSaveFixture, collection string, ids ...string) (available bool, records map[string]map[string]any) {
	t.Helper()
	rec := elevationRequest(t, f.handler, f.user, elevationStatePath,
		map[string]any{"collection": collection, "ids": ids})
	if rec.Code != http.StatusOK {
		t.Fatalf("state: status %d, body %s", rec.Code, rec.Body.String())
	}
	body := decodeBody(t, rec)
	available, _ = body["terrain_available"].(bool)
	records = map[string]map[string]any{}
	raw, _ := body["records"].(map[string]any)
	for id, v := range raw {
		records[id], _ = v.(map[string]any)
	}
	return available, records
}

func TestElevationStateTracer(t *testing.T) {
	f := newGpxSaveFixture(t)
	created := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Walk", true))
	id, _ := created["id"].(string)

	t.Setenv("VALHALLA_URL", "")
	available, records := stateOf(t, f, "trails", id)
	if available {
		t.Error("terrain_available = true without VALHALLA_URL, want false")
	}
	got, ok := records[id]
	if !ok {
		t.Fatalf("records = %v, want the owned trail", records)
	}
	if got["correctable"] != true || got["terrain"] != false || got["file_heights"] != true {
		t.Errorf("state = %v, want correctable true, terrain false, file_heights true", got)
	}

	terrain := []float64{100, 160}
	fake := demtest.NewFake(t, func(i int, _, _ float64) *float64 {
		h := terrain[i]
		return &h
	})
	t.Setenv("VALHALLA_URL", fake.URL())
	if available, _ := stateOf(t, f, "trails", id); !available {
		t.Error("terrain_available = false with a configured VALHALLA_URL, want true")
	}

	if rec := correct(t, f, "trails", id, "dem"); rec.Code != http.StatusOK {
		t.Fatalf("dem: status %d, body %s", rec.Code, rec.Body.String())
	}
	_, records = stateOf(t, f, "trails", id)
	got = records[id]
	if got["correctable"] != true || got["terrain"] != true || got["file_heights"] != true {
		t.Errorf("state after the correction = %v, want correctable true, terrain true, file_heights true", got)
	}
}
