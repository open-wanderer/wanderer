package elevation_test

import (
	"context"
	"fmt"
	"net/http"
	"strings"
	"testing"

	"github.com/pocketbase/pocketbase/tools/router"

	"pocketbase/gpx"
	"pocketbase/services/dem"
	"pocketbase/services/dem/demtest"
	"pocketbase/services/elevation"
)

func TestAcquireSlots(t *testing.T) {
	first, err := elevation.Acquire("")
	if err != nil {
		t.Fatal(err)
	}
	second, err := elevation.Acquire("")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := elevation.Acquire(""); err != elevation.ErrBusy {
		t.Fatalf("third Acquire = %v, want ErrBusy", err)
	}
	first()
	third, err := elevation.Acquire("")
	if err != nil {
		t.Fatalf("Acquire after a release = %v, want success", err)
	}
	second()
	third()
}

func TestAcquireRecordGuard(t *testing.T) {
	release, err := elevation.Acquire("trails/abc")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := elevation.Acquire("trails/abc"); err != elevation.ErrInProgress {
		t.Fatalf("second Acquire of one key = %v, want ErrInProgress", err)
	}
	// Two more fit next to the held one, so the refused call kept no slot.
	other, err := elevation.Acquire("trails/other")
	if err != nil {
		t.Fatalf("a refused call kept a slot: %v", err)
	}
	if _, err := elevation.Acquire(""); err != elevation.ErrBusy {
		t.Fatalf("Acquire with both slots held = %v, want ErrBusy", err)
	}
	other()
	release()

	again, err := elevation.Acquire("trails/abc")
	if err != nil {
		t.Fatalf("the guard was not released: %v", err)
	}
	again()
}

func TestAcquireSplit(t *testing.T) {
	releaseSlot, releaseGuard, err := elevation.AcquireSplit("trails/split")
	if err != nil {
		t.Fatal(err)
	}
	releaseSlot()
	// A second call must not give a slot back that another request took.
	other, err := elevation.Acquire("")
	if err != nil {
		t.Fatal(err)
	}
	releaseSlot()
	third, err := elevation.Acquire("")
	if err != nil {
		t.Fatalf("the slot is free after releaseSlot: %v", err)
	}
	if _, err := elevation.Acquire(""); err != elevation.ErrBusy {
		t.Fatalf("a repeated releaseSlot freed a slot it did not hold: %v", err)
	}
	third()
	other()

	// The guard outlives the slot.
	if _, err := elevation.Acquire("trails/split"); err != elevation.ErrInProgress {
		t.Fatalf("Acquire while the guard is held = %v, want ErrInProgress", err)
	}
	releaseGuard()
	releaseGuard()
	again, err := elevation.Acquire("trails/split")
	if err != nil {
		t.Fatalf("the guard was not released: %v", err)
	}
	again()
}

func TestAPIError(t *testing.T) {
	cases := []struct {
		err    error
		status int
		code   string
	}{
		{dem.ErrNotConfigured, http.StatusServiceUnavailable, "terrain_unavailable"},
		{dem.ErrUnusableURL, http.StatusServiceUnavailable, "terrain_unavailable"},
		{dem.ErrNoUsableHeights, http.StatusUnprocessableEntity, "no_terrain_data"},
		{dem.ErrNoPoints, http.StatusUnprocessableEntity, "gpx_unusable"},
		{elevation.ErrNoFileHeights, http.StatusUnprocessableEntity, "no_file_heights"},
		{elevation.ErrBusy, http.StatusServiceUnavailable, "server_busy"},
		{elevation.ErrInProgress, http.StatusConflict, "correction_in_progress"},
		{fmt.Errorf("valhalla heights: %w", http.ErrHandlerTimeout), http.StatusBadGateway, "terrain_failed"},
		{fmt.Errorf("wrapped: %w", dem.ErrNoUsableHeights), http.StatusUnprocessableEntity, "no_terrain_data"},
	}
	for _, c := range cases {
		apiErr, ok := elevation.APIError(c.err).(*router.ApiError)
		if !ok {
			t.Fatalf("%v: not an ApiError", c.err)
		}
		if apiErr.Status != c.status || apiErr.Message != c.code {
			t.Errorf("%v -> %d %q, want %d %q", c.err, apiErr.Status, apiErr.Message, c.status, c.code)
		}
	}
}

func fakeValhalla(t *testing.T, heights ...float64) *demtest.Fake {
	t.Helper()
	fake := demtest.NewFake(t, func(i int, _, _ float64) *float64 {
		h := heights[i]
		return &h
	})
	t.Setenv("VALHALLA_URL", fake.URL())
	return fake
}

func parse(t *testing.T, withEle bool) *gpx.Result {
	t.Helper()
	var b strings.Builder
	b.WriteString(`<?xml version="1.0"?><gpx version="1.1" creator="t" xmlns="http://www.topografix.com/GPX/1/1"><trk><trkseg>`)
	for i, h := range []string{"100", "130"} {
		ele := ""
		if withEle {
			ele = "<ele>" + h + "</ele>"
		}
		fmt.Fprintf(&b, `<trkpt lat="%.3f" lon="%.3f">%s</trkpt>`, 47.0+0.001*float64(i), 11.0+0.001*float64(i), ele)
	}
	b.WriteString(`</trkseg></trk></gpx>`)
	res, err := gpx.Parse(strings.NewReader(b.String()), 1<<20, "")
	if err != nil {
		t.Fatal(err)
	}
	return res
}

func TestRemeasureFileWithoutHeights(t *testing.T) {
	res := parse(t, false)
	fileHeights, err := elevation.Remeasure(context.Background(), res, elevation.DirectionFile)
	if err != elevation.ErrNoFileHeights {
		t.Fatalf("err = %v, want ErrNoFileHeights", err)
	}
	if fileHeights || res.HasElevation || res.DEMElevation || res.ElevationGain != 0 {
		t.Errorf("the result changed: %+v", res)
	}
}

func TestRemeasureFileWithHeightsAsksNobody(t *testing.T) {
	fake := fakeValhalla(t, 500, 900)
	res := parse(t, true)
	gain := res.ElevationGain
	fileHeights, err := elevation.Remeasure(context.Background(), res, elevation.DirectionFile)
	if err != nil || !fileHeights {
		t.Fatalf("fileHeights, err = %v, %v, want true, nil", fileHeights, err)
	}
	if res.ElevationGain != gain || res.DEMElevation {
		t.Errorf("the result changed: gain %v -> %v, dem %v", gain, res.ElevationGain, res.DEMElevation)
	}
	if got := fake.Requests(); got != 0 {
		t.Errorf("valhalla requests = %d, want 0", got)
	}
}

func TestRemeasureDEMIsForcedPastTheGuard(t *testing.T) {
	fake := fakeValhalla(t, 100, 220)
	res := parse(t, true)
	fileHeights, err := elevation.Remeasure(context.Background(), res, elevation.DirectionDEM)
	if err != nil {
		t.Fatal(err)
	}
	if !fileHeights {
		t.Error("fileHeights = false, want true: it is read before the terrain step")
	}
	if !res.DEMElevation || res.ElevationGain != 120 {
		t.Errorf("DEMElevation = %v, gain = %v, want true and 120", res.DEMElevation, res.ElevationGain)
	}
	if got := fake.Requests(); got != 1 {
		t.Errorf("valhalla requests = %d, want 1", got)
	}
}
