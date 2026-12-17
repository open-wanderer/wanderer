package importer_test

import (
	"bytes"
	"context"
	"encoding/base64"
	"fmt"
	"strings"
	"testing"

	"github.com/pocketbase/dbx"

	"pocketbase/gpx"
	"pocketbase/plugins/importer"
	"pocketbase/pluginsystem"
	"pocketbase/services/dem/demtest"
)

// demHeights are the heights the fake Valhalla answers for the three points of
// demGpx.
var demHeights = []float64{100, 130, 110}

// demGpx is a three-point file, with <ele> when withEle, without otherwise.
func demGpx(withEle bool) []byte {
	var b strings.Builder
	b.WriteString(`<?xml version="1.0"?><gpx version="1.1" creator="t"><trk><trkseg>`)
	for i, h := range demHeights {
		fmt.Fprintf(&b, `<trkpt lat="%.3f" lon="11.000">`, 47+float64(i)/1000)
		if withEle {
			fmt.Fprintf(&b, "<ele>%g</ele>", h)
		}
		fmt.Fprintf(&b, "<time>2026-01-01T10:%02d:00Z</time></trkpt>", i*5)
	}
	b.WriteString(`</trkseg></trk></gpx>`)
	return []byte(b.String())
}

func demTrack(withEle bool) pluginsystem.Track {
	return pluginsystem.Track{Format: "gpx", ContentBase64: base64.StdEncoding.EncodeToString(demGpx(withEle))}
}

// demReference is the gain and loss of the same file carrying the fake's heights.
func demReference(t *testing.T) (gain, loss float64) {
	t.Helper()
	res, err := gpx.Parse(bytes.NewReader(demGpx(true)), 25<<20, "")
	if err != nil {
		t.Fatal(err)
	}
	if !res.HasElevation || res.ElevationGain <= 0 {
		t.Fatalf("reference gain/loss = %v/%v with elevation %v, want a positive gain", res.ElevationGain, res.ElevationLoss, res.HasElevation)
	}
	return res.ElevationGain, res.ElevationLoss
}

func newDemFake(t *testing.T) *demtest.Fake {
	t.Helper()
	fake := demtest.NewFake(t, func(i int, _, _ float64) *float64 {
		h := demHeights[i]
		return &h
	})
	t.Setenv("VALHALLA_URL", fake.URL())
	return fake
}

func demItem(externalID string, withEle bool) pluginsystem.TrailImport {
	return pluginsystem.TrailImport{
		Name:   "Dem",
		Kind:   "completed",
		Source: pluginsystem.TrailImportSource{Provider: "test-provider", ExternalID: externalID},
		Track:  demTrack(withEle),
	}
}

func TestImportWithoutElevationGetsDem(t *testing.T) {
	app, opts := newProviderDifficultyApp(t)
	opts.CreateSummitLogForCompleted = true
	fake := newDemFake(t)
	wantGain, wantLoss := demReference(t)

	result, err := importer.ImportTrail(context.Background(), app, demItem("no-ele", false), opts)
	if err != nil {
		t.Fatal(err)
	}

	trail := providerDifficultyTrail(t, app, result.TrailID)
	near(t, "elevation_gain", trail.GetFloat("elevation_gain"), wantGain)
	near(t, "elevation_loss", trail.GetFloat("elevation_loss"), wantLoss)
	log, err := app.FindFirstRecordByFilter("summit_logs", "trail={:t}", dbx.Params{"t": result.TrailID})
	if err != nil {
		t.Fatal(err)
	}
	near(t, "summit log elevation_gain", log.GetFloat("elevation_gain"), wantGain)
	near(t, "summit log elevation_loss", log.GetFloat("elevation_loss"), wantLoss)
	if got := fake.Requests(); got != 1 {
		t.Errorf("valhalla requests = %d, want 1", got)
	}
}

func TestImportProviderElevationWinsOverDem(t *testing.T) {
	app, opts := newProviderDifficultyApp(t)
	fake := newDemFake(t)
	item := demItem("provider-wins", false)
	item.Metadata = map[string]any{"elevationGain": 320.5, "elevationLoss": 318.1}

	result, err := importer.ImportTrail(context.Background(), app, item, opts)
	if err != nil {
		t.Fatal(err)
	}

	if got := fake.Requests(); got != 0 {
		t.Errorf("valhalla requests = %d, want 0 when the provider supplies gain and loss", got)
	}
	trail := providerDifficultyTrail(t, app, result.TrailID)
	near(t, "elevation_gain", trail.GetFloat("elevation_gain"), 320.5)
	near(t, "elevation_loss", trail.GetFloat("elevation_loss"), 318.1)
}

// With only one of the two values the other still needs the DEM.
func TestImportProviderGainOnlyStillGetsDem(t *testing.T) {
	app, opts := newProviderDifficultyApp(t)
	fake := newDemFake(t)
	_, wantLoss := demReference(t)
	if wantLoss <= 0 {
		t.Fatalf("reference loss = %v, want a positive loss", wantLoss)
	}
	item := demItem("gain-only", false)
	item.Metadata = map[string]any{"elevationGain": 320.5}

	result, err := importer.ImportTrail(context.Background(), app, item, opts)
	if err != nil {
		t.Fatal(err)
	}

	if got := fake.Requests(); got != 1 {
		t.Errorf("valhalla requests = %d, want 1 when only the gain is supplied", got)
	}
	trail := providerDifficultyTrail(t, app, result.TrailID)
	near(t, "elevation_gain", trail.GetFloat("elevation_gain"), 320.5)
	near(t, "elevation_loss", trail.GetFloat("elevation_loss"), wantLoss)
}

// A value that is not positive does not override anything, so the DEM runs.
func TestImportNonPositiveProviderElevationGetsDem(t *testing.T) {
	app, opts := newProviderDifficultyApp(t)
	fake := newDemFake(t)
	wantGain, wantLoss := demReference(t)
	item := demItem("non-positive", false)
	item.Metadata = map[string]any{"elevationGain": 0, "elevationLoss": -5}

	result, err := importer.ImportTrail(context.Background(), app, item, opts)
	if err != nil {
		t.Fatal(err)
	}

	if got := fake.Requests(); got != 1 {
		t.Errorf("valhalla requests = %d, want 1 for non-positive provider values", got)
	}
	trail := providerDifficultyTrail(t, app, result.TrailID)
	near(t, "elevation_gain", trail.GetFloat("elevation_gain"), wantGain)
	near(t, "elevation_loss", trail.GetFloat("elevation_loss"), wantLoss)
}

func TestImportWithElevationSkipsDem(t *testing.T) {
	app, opts := newProviderDifficultyApp(t)
	fake := newDemFake(t)
	wantGain, wantLoss := demReference(t)

	result, err := importer.ImportTrail(context.Background(), app, demItem("with-ele", true), opts)
	if err != nil {
		t.Fatal(err)
	}

	if got := fake.Requests(); got != 0 {
		t.Errorf("valhalla requests = %d, want 0 for a file with its own elevation", got)
	}
	trail := providerDifficultyTrail(t, app, result.TrailID)
	near(t, "elevation_gain", trail.GetFloat("elevation_gain"), wantGain)
	near(t, "elevation_loss", trail.GetFloat("elevation_loss"), wantLoss)
}

func TestImportSucceedsWhenDemFails(t *testing.T) {
	app, opts := newProviderDifficultyApp(t)
	fake := newDemFake(t).Status(500, "boom")

	result, err := importer.ImportTrail(context.Background(), app, demItem("dem-down", false), opts)
	if err != nil {
		t.Fatalf("a failing Valhalla must not fail the import, got %v", err)
	}

	if got := fake.Requests(); got != 1 {
		t.Errorf("valhalla requests = %d, want 1", got)
	}
	trail := providerDifficultyTrail(t, app, result.TrailID)
	near(t, "elevation_gain", trail.GetFloat("elevation_gain"), 0)
	near(t, "elevation_loss", trail.GetFloat("elevation_loss"), 0)
	if trail.GetFloat("distance") <= 0 {
		t.Error("distance must still be measured from the file")
	}
}
