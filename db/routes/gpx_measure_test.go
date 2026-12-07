package routes

import (
	"errors"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/router"
)

// TestGpxMeasureBusy pins the concurrency limit: with every parse slot
// taken the preview answers an immediate 503 server_busy, before it touches the
// app or the body.
func TestGpxMeasureBusy(t *testing.T) {
	for range cap(measureSlots) {
		measureSlots <- struct{}{}
	}
	t.Cleanup(func() {
		for range len(measureSlots) {
			<-measureSlots
		}
	})

	e := &core.RequestEvent{}
	e.Request = httptest.NewRequest(http.MethodPost, "/gpx/measure", nil)
	e.Response = httptest.NewRecorder()

	err := GpxMeasure(e)
	var apiErr *router.ApiError
	if !errors.As(err, &apiErr) {
		t.Fatalf("error = %v, want an ApiError", err)
	}
	if apiErr.Status != http.StatusServiceUnavailable || apiErr.Message != "server_busy" {
		t.Errorf("ApiError = %d %q, want 503 server_busy", apiErr.Status, apiErr.Message)
	}
}
