package routes

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/router"
)

const threePointGpx = `<?xml version="1.0"?>
<gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1"><trk><trkseg>
<trkpt lat="47.0" lon="11.0"><ele>500</ele></trkpt>
<trkpt lat="47.001" lon="11.001"><ele>510</ele></trkpt>
<trkpt lat="47.002" lon="11.002"><ele>520</ele></trkpt>
</trkseg></trk></gpx>`

// fillMeasureSlots takes every preview slot and frees them when the test ends.
func fillMeasureSlots(t *testing.T) {
	t.Helper()
	for range cap(measureSlots) {
		measureSlots <- struct{}{}
	}
	t.Cleanup(func() {
		for range len(measureSlots) {
			<-measureSlots
		}
	})
}

// setMeasureSlotWait sets the wait for the test and restores it afterwards.
func setMeasureSlotWait(t *testing.T, d time.Duration) {
	t.Helper()
	previous := measureSlotWait
	measureSlotWait = d
	t.Cleanup(func() { measureSlotWait = previous })
}

func requireServerBusy(t *testing.T, err error) {
	t.Helper()
	var apiErr *router.ApiError
	if !errors.As(err, &apiErr) {
		t.Fatalf("error = %v, want an ApiError", err)
	}
	if apiErr.Status != http.StatusServiceUnavailable || apiErr.Message != "server_busy" {
		t.Errorf("ApiError = %d %q, want 503 server_busy", apiErr.Status, apiErr.Message)
	}
}

// A preview that finds every slot taken waits, and is measured normally once a
// slot frees within the wait.
func TestGpxMeasureWaitsForAFreeSlot(t *testing.T) {
	app := newRemoteRealSchemaApp(t)
	setMeasureSlotWait(t, 10*time.Second)
	fillMeasureSlots(t)

	rec := httptest.NewRecorder()
	e := &core.RequestEvent{App: app}
	e.Request = httptest.NewRequest(http.MethodPost, "/gpx/measure?collection=trails", strings.NewReader(threePointGpx))
	e.Response = rec

	done := make(chan error, 1)
	go func() { done <- GpxMeasure(e) }()

	select {
	case err := <-done:
		t.Fatalf("GpxMeasure returned %v while every slot was taken", err)
	case <-time.After(200 * time.Millisecond):
	}

	<-measureSlots

	select {
	case err := <-done:
		if err != nil {
			t.Fatalf("GpxMeasure: %v", err)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("GpxMeasure did not return after a slot freed")
	}
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200: %s", rec.Code, rec.Body.String())
	}
	var body struct {
		PointCount int `json:"point_count"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("decode: %v", err)
	}
	if body.PointCount != 3 {
		t.Errorf("point_count = %d, want 3", body.PointCount)
	}
	if want := cap(measureSlots) - 1; len(measureSlots) != want {
		t.Errorf("len(measureSlots) = %d, want %d", len(measureSlots), want)
	}
}

// With no slot freeing, the preview answers 503 server_busy only after the
// wait, before it touches the app or the body, and takes no slot.
func TestGpxMeasureBusyAfterTheWait(t *testing.T) {
	setMeasureSlotWait(t, 50*time.Millisecond)
	fillMeasureSlots(t)

	e := &core.RequestEvent{}
	e.Request = httptest.NewRequest(http.MethodPost, "/gpx/measure", nil)
	e.Response = httptest.NewRecorder()

	start := time.Now()
	err := GpxMeasure(e)
	elapsed := time.Since(start)

	requireServerBusy(t, err)
	if elapsed < 50*time.Millisecond || elapsed > 2*time.Second {
		t.Errorf("waited %v, want about 50ms", elapsed)
	}
	if len(measureSlots) != cap(measureSlots) {
		t.Errorf("len(measureSlots) = %d, want %d", len(measureSlots), cap(measureSlots))
	}
}

// A request that ends while it waits stops waiting at once with the same
// answer and frees no slot it did not take.
func TestGpxMeasureStopsWaitingWhenTheRequestEnds(t *testing.T) {
	setMeasureSlotWait(t, 10*time.Second)
	fillMeasureSlots(t)

	ctx, cancel := context.WithTimeout(context.Background(), 50*time.Millisecond)
	defer cancel()
	e := &core.RequestEvent{}
	e.Request = httptest.NewRequest(http.MethodPost, "/gpx/measure", nil).WithContext(ctx)
	e.Response = httptest.NewRecorder()

	start := time.Now()
	err := GpxMeasure(e)
	elapsed := time.Since(start)

	requireServerBusy(t, err)
	if elapsed > 2*time.Second {
		t.Errorf("waited %v, want about 50ms", elapsed)
	}
	if len(measureSlots) != cap(measureSlots) {
		t.Errorf("len(measureSlots) = %d, want %d", len(measureSlots), cap(measureSlots))
	}
}
