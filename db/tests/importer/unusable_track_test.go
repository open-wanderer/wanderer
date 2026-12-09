package importer_test

import (
	"context"
	"encoding/base64"
	"errors"
	"testing"

	"github.com/pocketbase/pocketbase/core"

	"pocketbase/gpx"
	"pocketbase/plugins/importer"
	"pocketbase/pluginsystem"
)

func encodedTrack(doc string) pluginsystem.Track {
	return pluginsystem.Track{Format: "gpx", ContentBase64: base64.StdEncoding.EncodeToString([]byte(doc))}
}

// TestImportUnusableTrackSavesNothing pins every track-content failure as an
// ErrUnusableTrack that saves no trail and no external reference, so the next
// sync can try the item again.
func TestImportUnusableTrackSavesNothing(t *testing.T) {
	app, opts := newProviderDifficultyApp(t)
	good := providerDifficultyGPX()
	goodDoc, err := base64.StdEncoding.DecodeString(good.ContentBase64)
	if err != nil {
		t.Fatal(err)
	}
	cases := []struct {
		name     string
		track    pluginsystem.Track
		sentinel error
	}{
		{"unsupported format", pluginsystem.Track{Format: "tcx", ContentBase64: good.ContentBase64}, nil},
		{"empty contentBase64", pluginsystem.Track{Format: "gpx"}, nil},
		{"invalid base64", pluginsystem.Track{Format: "gpx", ContentBase64: "!!!not-base64"}, nil},
		{"malformed document", encodedTrack(" \n\t "), gpx.ErrMalformed},
		{"truncated document", encodedTrack(string(goodDoc[:len(goodDoc)/2])), gpx.ErrTruncated},
		// Without a provider start or a waypoint a trackless file has no place
		// to be saved at, and is never saved at 0, 0.
		{"no track", encodedTrack(`<gpx version="1.1"></gpx>`), gpx.ErrNoTrack},
		{"track without a usable point", encodedTrack(`<gpx version="1.1"><trk><trkseg></trkseg></trk></gpx>`), gpx.ErrNoTrack},
	}
	for i, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			trails := providerDifficultyRecordCount(t, app, "trails")
			refs := providerDifficultyRecordCount(t, app, "trail_external_reference")
			item := pluginsystem.TrailImport{
				Name:   "Unusable",
				Source: pluginsystem.TrailImportSource{Provider: "test-provider", ExternalID: "unusable-" + string(rune('a'+i))},
				Track:  tc.track,
			}
			result, err := importer.ImportTrail(context.Background(), app, item, opts)
			if result != nil {
				t.Fatalf("result = %#v, want nil", result)
			}
			if !errors.Is(err, importer.ErrUnusableTrack) {
				t.Fatalf("error is not ErrUnusableTrack: %v", err)
			}
			if tc.sentinel != nil && !errors.Is(err, tc.sentinel) {
				t.Fatalf("error lost %v: %v", tc.sentinel, err)
			}
			if got := providerDifficultyRecordCount(t, app, "trails"); got != trails {
				t.Fatalf("trails %d -> %d, want unchanged", trails, got)
			}
			if got := providerDifficultyRecordCount(t, app, "trail_external_reference"); got != refs {
				t.Fatalf("trail_external_reference %d -> %d, want unchanged", refs, got)
			}
		})
	}
}

// TestImportTracklessGpx pins that a file without a usable track point is
// imported with zero metrics once the provider or a waypoint places it.
func TestImportTracklessGpx(t *testing.T) {
	waypointOnly := encodedTrack(`<gpx version="1.1"><wpt lat="46.5" lon="8.5"><name>Hut</name></wpt></gpx>`)
	emptySegment := encodedTrack(`<gpx version="1.1"><trk><trkseg></trkseg></trk></gpx>`)
	hut := pluginsystem.Waypoint{Name: "Hut", Lat: 46.5, Lon: 8.5}
	later := pluginsystem.Waypoint{Name: "Later", Lat: 47, Lon: 9}
	providerStart := map[string]any{"providerStart": map[string]any{"lat": 46.2, "lon": 8.2}}

	cases := []struct {
		name      string
		item      pluginsystem.TrailImport
		lat, lon  float64
		waypoints int
	}{
		{"waypoint only placed by the provider start", pluginsystem.TrailImport{Name: "Named", Track: waypointOnly, Metadata: providerStart, Waypoints: []pluginsystem.Waypoint{hut}}, 46.2, 8.2, 1},
		{"empty segment placed by the provider start", pluginsystem.TrailImport{Track: emptySegment, Metadata: providerStart}, 46.2, 8.2, 0},
		{"waypoint only placed by its first waypoint", pluginsystem.TrailImport{Track: waypointOnly, Waypoints: []pluginsystem.Waypoint{hut, later}}, 46.5, 8.5, 2},
		{"empty segment placed by its first waypoint", pluginsystem.TrailImport{Track: emptySegment, Waypoints: []pluginsystem.Waypoint{later}}, 47, 9, 1},
	}
	for i, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			app, opts := newProviderDifficultyApp(t)
			item := tc.item
			item.Source = pluginsystem.TrailImportSource{Provider: "test-provider", ExternalID: "trackless-" + string(rune('a'+i))}
			result, err := importer.ImportTrail(context.Background(), app, item, opts)
			if err != nil {
				t.Fatal(err)
			}
			if !result.Created {
				t.Fatalf("result = %#v, want Created", result)
			}
			trail := providerDifficultyTrail(t, app, result.TrailID)
			for _, field := range []string{"distance", "duration", "elevation_gain", "elevation_loss"} {
				if got := trail.GetFloat(field); got != 0 {
					t.Errorf("%s = %v, want 0", field, got)
				}
			}
			near(t, "lat", trail.GetFloat("lat"), tc.lat)
			near(t, "lon", trail.GetFloat("lon"), tc.lon)
			if got := providerDifficultyRecordCount(t, app, "trails"); got != 1 {
				t.Errorf("trails = %d, want 1", got)
			}
			if got := providerDifficultyRecordCount(t, app, "trail_external_reference"); got != 1 {
				t.Errorf("trail_external_reference = %d, want 1", got)
			}
			if got := providerDifficultyRecordCount(t, app, "waypoints"); got != int64(tc.waypoints) {
				t.Errorf("waypoints = %d, want %d", got, tc.waypoints)
			}
		})
	}

	t.Run("positive provider metrics fill the zeros", func(t *testing.T) {
		app, opts := newProviderDifficultyApp(t)
		item := pluginsystem.TrailImport{
			Source: pluginsystem.TrailImportSource{Provider: "test-provider", ExternalID: "trackless-metrics"},
			Track:  waypointOnly,
			Metadata: map[string]any{
				"providerStart": map[string]any{"lat": 46.2, "lon": 8.2},
				"distance":      1234.0,
				"duration":      600.0,
			},
		}
		result, err := importer.ImportTrail(context.Background(), app, item, opts)
		if err != nil {
			t.Fatal(err)
		}
		trail := providerDifficultyTrail(t, app, result.TrailID)
		near(t, "distance", trail.GetFloat("distance"), 1234)
		near(t, "duration", trail.GetFloat("duration"), 600)
		near(t, "elevation_gain", trail.GetFloat("elevation_gain"), 0)
	})

	t.Run("a name falls back to the plugin name then to Imported trail", func(t *testing.T) {
		app, opts := newProviderDifficultyApp(t)
		item := pluginsystem.TrailImport{
			Source:    pluginsystem.TrailImportSource{Provider: "test-provider", ExternalID: "trackless-name"},
			Track:     waypointOnly,
			Waypoints: []pluginsystem.Waypoint{hut},
		}
		result, err := importer.ImportTrail(context.Background(), app, item, opts)
		if err != nil {
			t.Fatal(err)
		}
		if got := providerDifficultyTrail(t, app, result.TrailID).GetString("name"); got != "Imported trail" {
			t.Errorf("name = %q, want Imported trail", got)
		}
	})
}

// TestImportAppFaultsAreNotUnusableTrack: a fault
// of the app, not of the track, must keep aborting the sync.
func TestImportAppFaultsAreNotUnusableTrack(t *testing.T) {
	validItem := func(id string) pluginsystem.TrailImport {
		return pluginsystem.TrailImport{
			Name:   "Valid",
			Source: pluginsystem.TrailImportSource{Provider: "test-provider", ExternalID: id},
			Track:  providerDifficultyGPX(),
		}
	}

	t.Run("origin", func(t *testing.T) {
		app, opts := newProviderDifficultyApp(t)
		t.Setenv("ORIGIN", "")
		opts.CreateSummitLogForCompleted = true
		item := validItem("origin")
		item.Kind = "completed"
		result, err := importer.ImportTrail(context.Background(), app, item, opts)
		if result != nil || err == nil || errors.Is(err, importer.ErrUnusableTrack) {
			t.Fatalf("result=%v err=%v, want a plain app error", result, err)
		}
	})

	t.Run("trail create hook", func(t *testing.T) {
		app, opts := newProviderDifficultyApp(t)
		app.OnRecordCreate("trails").BindFunc(func(*core.RecordEvent) error {
			return errors.New("trail save failed")
		})
		result, err := importer.ImportTrail(context.Background(), app, validItem("hook"), opts)
		if result != nil || err == nil || errors.Is(err, importer.ErrUnusableTrack) {
			t.Fatalf("result=%v err=%v, want a plain app error", result, err)
		}
		if got := providerDifficultyRecordCount(t, app, "trails"); got != 0 {
			t.Fatalf("trails = %d, want 0", got)
		}
		if got := providerDifficultyRecordCount(t, app, "trail_external_reference"); got != 0 {
			t.Fatalf("trail_external_reference = %d, want 0", got)
		}
	})

	t.Run("cancelled", func(t *testing.T) {
		app, opts := newProviderDifficultyApp(t)
		ctx := &cancelAfterChecks{Context: context.Background(), remaining: 0}
		result, err := importer.ImportTrail(ctx, app, validItem("cancelled"), opts)
		if err == nil {
			t.Fatalf("a cancelled import succeeded: %#v", result)
		}
		if errors.Is(err, importer.ErrUnusableTrack) {
			t.Fatalf("a cancelled context carries ErrUnusableTrack: %v", err)
		}
	})
}
