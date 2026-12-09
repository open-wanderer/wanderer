package importer_test

import (
	"context"
	"encoding/base64"
	"math"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/pocketbase/dbx"

	"pocketbase/gpx"
	"pocketbase/plugins/importer"
	"pocketbase/pluginsystem"
	"pocketbase/util"
)

// corpusTrack reads a fixtures/gpx-corpus input. The working directory of this
// test is db/tests/importer.
func corpusTrack(t *testing.T, dir string) (pluginsystem.Track, []byte) {
	t.Helper()
	raw, err := os.ReadFile(filepath.Join("..", "..", "..", "fixtures", "gpx-corpus", dir, "input.gpx"))
	if err != nil {
		t.Fatal(err)
	}
	return pluginsystem.Track{Format: "gpx", ContentBase64: base64.StdEncoding.EncodeToString(raw)}, raw
}

func near(t *testing.T, label string, got, want float64) {
	t.Helper()
	if math.Abs(got-want) > 1e-6 {
		t.Errorf("%s = %v, want %v", label, got, want)
	}
}

func TestImportRouteOnlyGpx(t *testing.T) {
	track, raw := corpusTrack(t, "17-route-only-promotion")
	wantStart, err := gpx.Parse(strings.NewReader(string(raw)), 25<<20, "")
	if err != nil {
		t.Fatal(err)
	}
	waypoint := pluginsystem.Waypoint{Name: "Mid", Lat: 47.101, Lon: 11.2}

	t.Run("the gpx fills the name and date and measures the routes", func(t *testing.T) {
		app, opts := newProviderDifficultyApp(t)
		item := pluginsystem.TrailImport{
			Source:    pluginsystem.TrailImportSource{Provider: "test-provider", ExternalID: "route-only"},
			Track:     track,
			Waypoints: []pluginsystem.Waypoint{waypoint},
		}
		result, err := importer.ImportTrail(context.Background(), app, item, opts)
		if err != nil {
			t.Fatal(err)
		}
		trail := providerDifficultyTrail(t, app, result.TrailID)
		if got := trail.GetString("name"); got != "Route Only North" {
			t.Errorf("name = %q", got)
		}
		if got := trail.GetDateTime("date").Time().UTC(); !got.Equal(wantStart.StartTime) {
			t.Errorf("date = %v, want the gpx start %v", got, wantStart.StartTime)
		}
		near(t, "lat", trail.GetFloat("lat"), 47.1)
		near(t, "lon", trail.GetFloat("lon"), 11.2)
		near(t, "distance", trail.GetFloat("distance"), 558.314502163481)
		near(t, "duration", trail.GetFloat("duration"), 240)
		near(t, "elevation_gain", trail.GetFloat("elevation_gain"), 20)
		near(t, "elevation_loss", trail.GetFloat("elevation_loss"), 24)
		if file := trail.GetString("gpx"); !strings.HasPrefix(file, "route_only_north_") {
			t.Errorf("stored gpx file name = %q, want a route_only_north_ prefix", file)
		}

		stored, err := app.FindFirstRecordByFilter("waypoints", "trail={:t}", dbx.Params{"t": result.TrailID})
		if err != nil {
			t.Fatal(err)
		}
		want := util.HaversineDistanceMeters(47.1, 11.2, 47.101, 11.2)
		near(t, "distance_from_start", stored.GetFloat("distance_from_start"), want)
		if stored.GetFloat("distance_from_start") <= 100 {
			t.Errorf("distance_from_start = %v, want above 100", stored.GetFloat("distance_from_start"))
		}
	})

	t.Run("a plugin name and start time win over the gpx", func(t *testing.T) {
		app, opts := newProviderDifficultyApp(t)
		startedAt := time.Date(2025, 6, 1, 7, 30, 0, 0, time.UTC)
		item := pluginsystem.TrailImport{
			Name:      "Plugin Name",
			StartedAt: &startedAt,
			Source:    pluginsystem.TrailImportSource{Provider: "test-provider", ExternalID: "route-only-plugin"},
			Track:     track,
		}
		result, err := importer.ImportTrail(context.Background(), app, item, opts)
		if err != nil {
			t.Fatal(err)
		}
		trail := providerDifficultyTrail(t, app, result.TrailID)
		if got := trail.GetString("name"); got != "Plugin Name" {
			t.Errorf("name = %q, want the plugin's", got)
		}
		if got := trail.GetDateTime("date").Time().UTC(); !got.Equal(startedAt) {
			t.Errorf("date = %v, want %v", got, startedAt)
		}
	})

	t.Run("a provider start within one kilometre still replaces the start", func(t *testing.T) {
		app, opts := newProviderDifficultyApp(t)
		item := pluginsystem.TrailImport{
			Source:   pluginsystem.TrailImportSource{Provider: "test-provider", ExternalID: "route-only-start"},
			Track:    track,
			Metadata: map[string]any{"providerStart": map[string]any{"lat": 47.1005, "lon": 11.2}},
		}
		result, err := importer.ImportTrail(context.Background(), app, item, opts)
		if err != nil {
			t.Fatal(err)
		}
		trail := providerDifficultyTrail(t, app, result.TrailID)
		near(t, "lat", trail.GetFloat("lat"), 47.1005)
		near(t, "lon", trail.GetFloat("lon"), 11.2)
	})
}

func TestImportKeepsTheGpxStartInstant(t *testing.T) {
	app, opts := newProviderDifficultyApp(t)
	item := pluginsystem.TrailImport{
		Name:   "Late start",
		Source: pluginsystem.TrailImportSource{Provider: "test-provider", ExternalID: "start-instant"},
		Track: encodedTrack(`<gpx version="1.1"><trk><trkseg>
<trkpt lat="46" lon="8"><time>2024-06-01T23:30:00Z</time></trkpt>
<trkpt lat="46.001" lon="8.001"><time>2024-06-01T23:40:00Z</time></trkpt>
</trkseg></trk></gpx>`),
	}
	result, err := importer.ImportTrail(context.Background(), app, item, opts)
	if err != nil {
		t.Fatal(err)
	}
	date := providerDifficultyTrail(t, app, result.TrailID).GetDateTime("date").Time()
	if want := time.Date(2024, 6, 1, 23, 30, 0, 0, time.UTC); !date.Equal(want) {
		t.Fatalf("date = %v, want %v", date.UTC(), want)
	}
	local := date.In(time.FixedZone("UTC+2", 7200))
	if local.Day() != 2 || local.Hour() != 1 || local.Minute() != 30 {
		t.Fatalf("local date = %v, want 2 June 01:30", local)
	}
}

func TestImportMixedGpxMeasuresTheTrack(t *testing.T) {
	track, raw := corpusTrack(t, "18-mixed-rte-trk")
	want, err := gpx.Parse(strings.NewReader(string(raw)), 25<<20, "")
	if err != nil {
		t.Fatal(err)
	}
	app, opts := newProviderDifficultyApp(t)
	item := pluginsystem.TrailImport{
		Source: pluginsystem.TrailImportSource{Provider: "test-provider", ExternalID: "mixed"},
		Track:  track,
	}
	result, err := importer.ImportTrail(context.Background(), app, item, opts)
	if err != nil {
		t.Fatal(err)
	}
	trail := providerDifficultyTrail(t, app, result.TrailID)
	near(t, "distance", trail.GetFloat("distance"), want.Distance)
	near(t, "distance vs corpus", trail.GetFloat("distance"), 299.5180922016842)
	near(t, "lat", trail.GetFloat("lat"), want.Start.Lat)
	near(t, "lon", trail.GetFloat("lon"), want.Start.Lon)
	near(t, "lat is the trk's, not the rte's", trail.GetFloat("lat"), 47.2)
	if got := trail.GetString("name"); got != "Mixed Track Wins" {
		t.Errorf("name = %q", got)
	}
}

func TestImportGpxNameIsBounded(t *testing.T) {
	gpxWithName := func(name string) pluginsystem.TrailImport {
		doc := `<?xml version="1.0"?><gpx version="1.1"><metadata><name>` + name + `</name></metadata><trk><trkseg>
<trkpt lat="46" lon="8"><ele>100</ele><time>2026-01-01T10:00:00Z</time></trkpt>
<trkpt lat="46.001" lon="8.001"><ele>120</ele><time>2026-01-01T10:10:00Z</time></trkpt>
</trkseg></trk></gpx>`
		return pluginsystem.TrailImport{Track: encodedTrack(doc)}
	}

	t.Run("a name over the limit is cut instead of failing the save", func(t *testing.T) {
		app, opts := newProviderDifficultyApp(t)
		item := gpxWithName(strings.Repeat("ä", 6000))
		item.Source = pluginsystem.TrailImportSource{Provider: "test-provider", ExternalID: "long-name"}
		result, err := importer.ImportTrail(context.Background(), app, item, opts)
		if err != nil {
			t.Fatal(err)
		}
		if got := len([]rune(providerDifficultyTrail(t, app, result.TrailID).GetString("name"))); got != 5000 {
			t.Fatalf("name has %d code points, want 5000", got)
		}
	})

	t.Run("a hostile name cannot escape the stored file name", func(t *testing.T) {
		app, opts := newProviderDifficultyApp(t)
		item := gpxWithName("../../evil:*?")
		item.Source = pluginsystem.TrailImportSource{Provider: "test-provider", ExternalID: "hostile-name"}
		result, err := importer.ImportTrail(context.Background(), app, item, opts)
		if err != nil {
			t.Fatal(err)
		}
		file := providerDifficultyTrail(t, app, result.TrailID).GetString("gpx")
		if file == "" || strings.Contains(file, "/") || strings.Contains(file, "..") {
			t.Fatalf("stored gpx file name = %q", file)
		}
	})
}

func TestImportProviderMetricsOverride(t *testing.T) {
	app, opts := newProviderDifficultyApp(t)
	item := pluginsystem.TrailImport{
		Name:   "Override",
		Source: pluginsystem.TrailImportSource{Provider: "test-provider", ExternalID: "override"},
		Track:  providerDifficultyGPX(),
		Metadata: map[string]any{
			"distance": 9000.0, "elevationGain": 900.0, "elevationLoss": 800.0, "duration": 7200.0,
		},
	}
	result, err := importer.ImportTrail(context.Background(), app, item, opts)
	if err != nil {
		t.Fatal(err)
	}
	trail := providerDifficultyTrail(t, app, result.TrailID)
	near(t, "distance", trail.GetFloat("distance"), 9000)
	near(t, "elevation_gain", trail.GetFloat("elevation_gain"), 900)
	near(t, "elevation_loss", trail.GetFloat("elevation_loss"), 800)
	near(t, "duration", trail.GetFloat("duration"), 7200)
}

func TestImportSummitLogGetsTrailMetrics(t *testing.T) {
	app, opts := newProviderDifficultyApp(t)
	opts.CreateSummitLogForCompleted = true
	item := pluginsystem.TrailImport{
		Name:   "Done",
		Kind:   "completed",
		Source: pluginsystem.TrailImportSource{Provider: "test-provider", ExternalID: "summit"},
		Track:  providerDifficultyGPX(),
	}
	result, err := importer.ImportTrail(context.Background(), app, item, opts)
	if err != nil {
		t.Fatal(err)
	}
	trail := providerDifficultyTrail(t, app, result.TrailID)
	log, err := app.FindFirstRecordByFilter("summit_logs", "trail={:t}", dbx.Params{"t": result.TrailID})
	if err != nil {
		t.Fatal(err)
	}
	for _, field := range []string{"distance", "duration", "elevation_gain", "elevation_loss"} {
		near(t, "summit log "+field, log.GetFloat(field), trail.GetFloat(field))
	}
	if trail.GetFloat("distance") <= 0 || trail.GetFloat("duration") != 600 || trail.GetFloat("elevation_gain") != 20 {
		t.Errorf("trail metrics = distance %v duration %v gain %v", trail.GetFloat("distance"), trail.GetFloat("duration"), trail.GetFloat("elevation_gain"))
	}
}
