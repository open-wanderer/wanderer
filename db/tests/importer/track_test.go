package importer_test

import (
	"compress/gzip"
	"context"
	"encoding/json"
	"slices"
	"testing"

	"github.com/pocketbase/pocketbase/core"

	"pocketbase/hooks"
	"pocketbase/plugins/importer"
)

// storedTrackOf reads and gunzips the track the importer stored for the trail.
func storedTrackOf(t *testing.T, app core.App, trailID string) map[string]any {
	t.Helper()
	trail := providerDifficultyTrail(t, app, trailID)
	name := trail.GetString("track")
	if name == "" {
		t.Fatal("the import stored no track")
	}
	fsys, err := app.NewFilesystem()
	if err != nil {
		t.Fatal(err)
	}
	defer fsys.Close()
	reader, err := fsys.GetReader(trail.BaseFilesPath() + "/" + name)
	if err != nil {
		t.Fatal(err)
	}
	defer reader.Close()
	gz, err := gzip.NewReader(reader)
	if err != nil {
		t.Fatal(err)
	}
	defer gz.Close()
	var doc map[string]any
	if err := json.NewDecoder(gz).Decode(&doc); err != nil {
		t.Fatal(err)
	}
	return doc
}

func trackElevationOf(t *testing.T, doc map[string]any) string {
	t.Helper()
	marker, ok := doc["wanderer"].(map[string]any)
	if !ok {
		t.Fatalf("track has no wanderer marker: %v", doc)
	}
	s, _ := marker["elevation"].(string)
	return s
}

func trackHeightsOf(t *testing.T, doc map[string]any) []float64 {
	t.Helper()
	features, _ := doc["features"].([]any)
	if len(features) != 1 {
		t.Fatalf("features = %d, want 1", len(features))
	}
	var heights []float64
	for _, position := range features[0].(map[string]any)["geometry"].(map[string]any)["coordinates"].([]any) {
		numbers := position.([]any)
		if len(numbers) != 3 {
			t.Fatalf("position %v has no height", numbers)
		}
		heights = append(heights, numbers[2].(float64))
	}
	return heights
}

func TestImportTrackCarriesDem(t *testing.T) {
	app, opts := newProviderDifficultyApp(t)
	hooks.BindTrackHooks(app)
	fake := newDemFake(t)

	result, err := importer.ImportTrail(context.Background(), app, demItem("track-dem", false), opts)
	if err != nil {
		t.Fatal(err)
	}

	doc := storedTrackOf(t, app, result.TrailID)
	if got := trackElevationOf(t, doc); got != "dem" {
		t.Errorf("elevation = %q, want dem", got)
	}
	if got := trackHeightsOf(t, doc); !slices.Equal(got, demHeights) {
		t.Errorf("heights = %v, want the DEM heights %v", got, demHeights)
	}
	if got := providerDifficultyTrail(t, app, result.TrailID).GetInt("track_version"); got != 1 {
		t.Errorf("track_version = %d, want 1", got)
	}
	if got := fake.Requests(); got != 1 {
		t.Errorf("valhalla requests = %d, want exactly 1", got)
	}
}

func TestImportTrackWithoutDemFollowsTheFile(t *testing.T) {
	t.Run("provider supplies gain and loss", func(t *testing.T) {
		app, opts := newProviderDifficultyApp(t)
		hooks.BindTrackHooks(app)
		fake := newDemFake(t)
		item := demItem("track-provider", false)
		item.Metadata = map[string]any{"elevationGain": 320.5, "elevationLoss": 318.1}

		result, err := importer.ImportTrail(context.Background(), app, item, opts)
		if err != nil {
			t.Fatal(err)
		}

		if got := trackElevationOf(t, storedTrackOf(t, app, result.TrailID)); got != "none" {
			t.Errorf("elevation = %q, want none", got)
		}
		if got := fake.Requests(); got != 0 {
			t.Errorf("valhalla requests = %d, want 0", got)
		}
	})

	t.Run("file carries its own elevation", func(t *testing.T) {
		app, opts := newProviderDifficultyApp(t)
		hooks.BindTrackHooks(app)
		fake := newDemFake(t)

		result, err := importer.ImportTrail(context.Background(), app, demItem("track-file", true), opts)
		if err != nil {
			t.Fatal(err)
		}

		doc := storedTrackOf(t, app, result.TrailID)
		if got := trackElevationOf(t, doc); got != "file" {
			t.Errorf("elevation = %q, want file", got)
		}
		if got := trackHeightsOf(t, doc); !slices.Equal(got, demHeights) {
			t.Errorf("heights = %v, want the file's %v", got, demHeights)
		}
		if got := fake.Requests(); got != 0 {
			t.Errorf("valhalla requests = %d, want 0", got)
		}
	})
}
