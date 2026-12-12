package importer

import (
	"context"
	"encoding/base64"
	"errors"
	"fmt"
	"strings"
	"testing"
	"time"
	"unicode/utf8"

	"github.com/pocketbase/pocketbase/core"
	pbtests "github.com/pocketbase/pocketbase/tests"

	"pocketbase/gpx"
	pluginsystem "pocketbase/pluginsystem"
	"pocketbase/util"
)

const sampleGPX = `<?xml version="1.0" encoding="UTF-8"?>
<gpx version="1.1" creator="test">
  <trk><trkseg>
    <trkpt lat="46.000000" lon="8.000000"><ele>100</ele><time>2026-01-01T10:00:00Z</time></trkpt>
    <trkpt lat="46.001000" lon="8.001000"><ele>120</ele><time>2026-01-01T10:10:00Z</time></trkpt>
  </trkseg></trk>
</gpx>`

func gpxTrack() pluginsystem.Track {
	return pluginsystem.Track{
		Format:        "gpx",
		ContentBase64: base64.StdEncoding.EncodeToString([]byte(sampleGPX)),
	}
}

func TestDecodeAndParseGPX(t *testing.T) {
	encode := func(doc string) pluginsystem.Track {
		return pluginsystem.Track{Format: "gpx", ContentBase64: base64.StdEncoding.EncodeToString([]byte(doc))}
	}
	size := int64(len(sampleGPX))

	t.Run("valid", func(t *testing.T) {
		raw, parsed, err := decodeAndParseGPX(gpxTrack(), 1<<20)
		if err != nil {
			t.Fatalf("unexpected error: %v", err)
		}
		if parsed == nil {
			t.Fatal("expected parsed gpx")
		}
		if string(raw) != sampleGPX {
			t.Fatal("decoded bytes do not match input")
		}
	})

	t.Run("a document of exactly maxBytes imports", func(t *testing.T) {
		if _, parsed, err := decodeAndParseGPX(gpxTrack(), size); err != nil || parsed == nil {
			t.Fatalf("a document at the cap was refused: %v", err)
		}
	})

	failing := []struct {
		name     string
		track    pluginsystem.Track
		maxBytes int64
		sentinel error // the gpx sentinel that must stay matchable, nil for none
	}{
		{"unsupported format", pluginsystem.Track{Format: "tcx", ContentBase64: "x"}, 1 << 20, nil},
		{"empty content", pluginsystem.Track{Format: "gpx"}, 1 << 20, nil},
		{"invalid base64", pluginsystem.Track{Format: "gpx", ContentBase64: "!!!not-base64"}, 1 << 20, nil},
		// db/gpx pins a whitespace-only document as ErrMalformed (TestMalformed).
		{"malformed document", encode(" \n\t "), 1 << 20, gpx.ErrMalformed},
		{"truncated document", encode(sampleGPX[:len(sampleGPX)/2]), 1 << 20, gpx.ErrTruncated},
		{"over the cap", gpxTrack(), size - 1, gpx.ErrTooLarge},
		// Parse stops at the root close, so Parse alone accepts this document: its
		// trailing bytes are never read. The explicit decoded-length guard is what
		// refuses it, before PocketBase would reject the file at Save.
		{"trailing bytes past the cap that Parse alone accepts", encode(sampleGPX + strings.Repeat(" ", 5000)), size + 10, gpx.ErrTooLarge},
	}
	for _, tc := range failing {
		t.Run(tc.name, func(t *testing.T) {
			raw, parsed, err := decodeAndParseGPX(tc.track, tc.maxBytes)
			if err == nil {
				t.Fatal("expected an error")
			}
			if raw != nil || parsed != nil {
				t.Fatal("a failure must not return content or a result")
			}
			if !errors.Is(err, ErrUnusableTrack) {
				t.Fatalf("error is not ErrUnusableTrack: %v", err)
			}
			if tc.sentinel != nil && !errors.Is(err, tc.sentinel) {
				t.Fatalf("error lost %v: %v", tc.sentinel, err)
			}
		})
	}

	t.Run("a document without a usable point returns its content and no result", func(t *testing.T) {
		for name, doc := range map[string]string{
			"no track":            `<gpx version="1.1"></gpx>`,
			"only waypoints":      `<gpx version="1.1"><wpt lat="46" lon="8"><name>Hut</name></wpt></gpx>`,
			"empty track segment": `<gpx version="1.1"><trk><trkseg></trkseg></trk></gpx>`,
		} {
			t.Run(name, func(t *testing.T) {
				raw, parsed, err := decodeAndParseGPX(encode(doc), 1<<20)
				if err != nil {
					t.Fatalf("unexpected error: %v", err)
				}
				if parsed != nil {
					t.Fatalf("result = %#v, want nil", parsed)
				}
				if string(raw) != doc {
					t.Fatalf("content = %q, want the decoded document", raw)
				}
			})
		}
	})

	t.Run("trailing bytes parse without the explicit guard", func(t *testing.T) {
		doc := sampleGPX + strings.Repeat(" ", 5000)
		if _, err := gpx.Parse(strings.NewReader(doc), size+10, ""); err != nil {
			t.Fatalf("this case only proves the guard if Parse accepts it: %v", err)
		}
	})
}

func TestMetricsFromResult(t *testing.T) {
	_, parsed, err := decodeAndParseGPX(gpxTrack(), 1<<20)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}

	metrics := metricsFromResult(parsed)
	if metrics.StartLat != 46.0 || metrics.StartLon != 8.0 {
		t.Fatalf("unexpected start point: %v, %v", metrics.StartLat, metrics.StartLon)
	}
	if metrics.Distance <= 0 {
		t.Fatalf("expected positive distance, got %v", metrics.Distance)
	}
	if metrics.ElevationGain != 20 {
		t.Fatalf("elevation gain = %v, want 20", metrics.ElevationGain)
	}
	if metrics.Duration != 600 {
		t.Fatalf("duration = %v, want 600 seconds", metrics.Duration)
	}
	if !metrics.HasStartTime || !metrics.StartTime.Equal(time.Date(2026, 1, 1, 10, 0, 0, 0, time.UTC)) {
		t.Fatalf("unexpected start time: %v (has %v)", metrics.StartTime, metrics.HasStartTime)
	}
	if got := metricsFromResult(nil); got != (trailMetrics{}) {
		t.Fatalf("a nil result gives %#v, want zero metrics", got)
	}

	metricsOf := func(t *testing.T, doc string) trailMetrics {
		t.Helper()
		res, err := gpx.Parse(strings.NewReader(doc), 1<<20, "")
		if err != nil {
			t.Fatal(err)
		}
		return metricsFromResult(res)
	}
	t.Run("identical elevations store no gain or loss", func(t *testing.T) {
		flat := `<gpx><trk><trkseg>
<trkpt lat="46.000" lon="8.000"><ele>100</ele></trkpt>
<trkpt lat="46.001" lon="8.001"><ele>100</ele></trkpt>
<trkpt lat="46.002" lon="8.002"><ele>100</ele></trkpt>
</trkseg></trk></gpx>`
		res, err := gpx.Parse(strings.NewReader(flat), 1<<20, "")
		if err != nil || res.HasElevation {
			t.Fatalf("fixture must lack usable elevation: %v, HasElevation=%v", err, res != nil && res.HasElevation)
		}
		if m := metricsFromResult(res); m.ElevationGain != 0 || m.ElevationLoss != 0 {
			t.Fatalf("gain/loss = %v/%v, want 0/0", m.ElevationGain, m.ElevationLoss)
		}
	})
	t.Run("a track without elevation stores no gain or loss", func(t *testing.T) {
		m := metricsOf(t, `<gpx><trk><trkseg>
<trkpt lat="46.000" lon="8.000"/><trkpt lat="46.001" lon="8.001"/><trkpt lat="46.002" lon="8.002"/>
</trkseg></trk></gpx>`)
		if m.ElevationGain != 0 || m.ElevationLoss != 0 {
			t.Fatalf("gain/loss = %v/%v, want 0/0", m.ElevationGain, m.ElevationLoss)
		}
		if m.Distance <= 0 || m.Duration != 0 || m.HasStartTime {
			t.Fatalf("unexpected metrics: %#v", m)
		}
	})
}

// importTestApp builds the collections ImportTrail writes to, with the trails
// gpx file field capped at gpxMaxSize.
func importTestApp(t *testing.T, gpxMaxSize int64) (core.App, Options) {
	t.Helper()
	t.Setenv("ORIGIN", "https://wanderer.example.test")
	app, err := pbtests.NewTestApp(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(app.Cleanup)

	collection := func(name string, fields ...core.Field) *core.Collection {
		t.Helper()
		c := core.NewBaseCollection(name)
		c.Fields.Add(fields...)
		if err := app.Save(c); err != nil {
			t.Fatal(err)
		}
		return c
	}
	actors := collection("activitypub_actors", &core.TextField{Name: "user"})
	actor := core.NewRecord(actors)
	actor.Set("user", "import-test-user")
	if err := app.Save(actor); err != nil {
		t.Fatal(err)
	}
	trails := collection("trails",
		&core.TextField{Name: "name"}, &core.TextField{Name: "description"},
		&core.RelationField{Name: "author", CollectionId: actors.Id, MaxSelect: 1},
		&core.FileField{Name: "gpx", MaxSelect: 1, MaxSize: gpxMaxSize},
		&core.BoolField{Name: "completed"}, &core.DateField{Name: "date"},
	)
	collection("trail_external_reference",
		&core.RelationField{Name: "trail", CollectionId: trails.Id, MaxSelect: 1},
		&core.TextField{Name: "user"}, &core.TextField{Name: "provider"},
		&core.TextField{Name: "external_id"}, &core.TextField{Name: "plugin_id"},
		&core.TextField{Name: "provider_category"}, &core.DateField{Name: "provider_category_checked_at"},
		&core.AutodateField{Name: "created", OnCreate: true},
	)
	return app, Options{UserID: "import-test-user", ActorID: actor.Id, Manifest: pluginsystem.Manifest{ID: "test"}}
}

// TestImportTrailCapsGpxAtTheCollectionLimit proves the decode cap comes from
// the trails collection's gpx field. The real 25 MiB cap is not built
// here: the size of the input is the only difference, so a small field cap
// proves the same wiring.
func TestImportTrailCapsGpxAtTheCollectionLimit(t *testing.T) {
	var padding strings.Builder
	for i := range 40 {
		fmt.Fprintf(&padding, "    <trkpt lat=\"46.%04d\" lon=\"8.%04d\"><ele>130</ele></trkpt>\n", 2+i, 2+i)
	}
	doc := strings.Replace(sampleGPX, "  </trkseg>", padding.String()+"  </trkseg>", 1)
	if len(doc) <= 1024 {
		t.Fatalf("fixture is only %d bytes", len(doc))
	}
	item := pluginsystem.TrailImport{
		Source: pluginsystem.TrailImportSource{Provider: "test", ExternalID: "big"},
		Name:   "Big",
		Track:  pluginsystem.Track{Format: "gpx", ContentBase64: base64.StdEncoding.EncodeToString([]byte(doc))},
	}

	t.Run("a field cap below the document refuses it", func(t *testing.T) {
		app, opts := importTestApp(t, 1024)
		result, err := ImportTrail(context.Background(), app, item, opts)
		if result != nil || !errors.Is(err, ErrUnusableTrack) || !errors.Is(err, gpx.ErrTooLarge) {
			t.Fatalf("result=%v err=%v, want ErrUnusableTrack wrapping gpx.ErrTooLarge", result, err)
		}
		if n, err := app.CountRecords("trails"); err != nil || n != 0 {
			t.Fatalf("trails = %d, err=%v; want none", n, err)
		}
	})

	t.Run("a larger field cap imports it", func(t *testing.T) {
		app, opts := importTestApp(t, 1<<20)
		result, err := ImportTrail(context.Background(), app, item, opts)
		if err != nil || result == nil || !result.Created {
			t.Fatalf("result=%v err=%v, want a created trail", result, err)
		}
	})
}

func TestApplyProviderMetrics(t *testing.T) {
	metrics := trailMetrics{
		Distance:      1,
		ElevationGain: 2,
		ElevationLoss: 3,
		Duration:      4,
		StartLat:      46,
		StartLon:      8,
	}

	applyProviderMetrics(&metrics, map[string]any{
		"distance":      1234.5,
		"elevationGain": 234.5,
		"elevationLoss": 45.5,
		"duration":      3600,
	})

	if metrics.Distance != 1234.5 {
		t.Fatalf("distance = %v", metrics.Distance)
	}
	if metrics.ElevationGain != 234.5 {
		t.Fatalf("elevation gain = %v", metrics.ElevationGain)
	}
	if metrics.ElevationLoss != 45.5 {
		t.Fatalf("elevation loss = %v", metrics.ElevationLoss)
	}
	if metrics.Duration != 3600 {
		t.Fatalf("duration = %v", metrics.Duration)
	}
	if metrics.StartLat != 46 || metrics.StartLon != 8 {
		t.Fatalf("provider metadata must not override start point")
	}
}

func TestApplyProviderStart(t *testing.T) {
	_, parsed, err := decodeAndParseGPX(gpxTrack(), 1<<20)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	trackIndex := trackDistanceIndexFromSegments(parsed.Segments())

	t.Run("uses plausible provider start", func(t *testing.T) {
		metrics := metricsFromResult(parsed)
		applyProviderStart(&metrics, trackIndex, map[string]any{
			"providerStart": map[string]any{
				"lat": 45.9995,
				"lon": 7.9995,
			},
		})

		if metrics.StartLat != 45.9995 || metrics.StartLon != 7.9995 {
			t.Fatalf("unexpected provider start: %v, %v", metrics.StartLat, metrics.StartLon)
		}
	})

	t.Run("ignores distant provider start", func(t *testing.T) {
		metrics := metricsFromResult(parsed)
		applyProviderStart(&metrics, trackIndex, map[string]any{
			"providerStart": map[string]any{
				"lat": 47.0,
				"lon": 8.0,
			},
		})

		if metrics.StartLat != 46.0 || metrics.StartLon != 8.0 {
			t.Fatalf("distant provider start should be ignored: %v, %v", metrics.StartLat, metrics.StartLon)
		}
	})

	t.Run("ignores invalid provider start", func(t *testing.T) {
		metrics := metricsFromResult(parsed)
		applyProviderStart(&metrics, trackIndex, map[string]any{
			"providerStart": map[string]any{
				"lat": 91.0,
				"lon": 8.0,
			},
		})

		if metrics.StartLat != 46.0 || metrics.StartLon != 8.0 {
			t.Fatalf("invalid provider start should be ignored: %v, %v", metrics.StartLat, metrics.StartLon)
		}
	})
}

func TestTrackDistanceIndexNearest(t *testing.T) {
	_, parsed, err := decodeAndParseGPX(gpxTrack(), 1<<20)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	trackIndex := trackDistanceIndexFromSegments(parsed.Segments())
	total := util.HaversineDistanceMeters(46.0, 8.0, 46.001, 8.001)

	t.Run("start point", func(t *testing.T) {
		distance, ok := trackIndex.nearest(geoPoint{Lat: 46.0, Lon: 8.0})
		if !ok {
			t.Fatal("expected nearest distance")
		}
		if distance.fromStart != 0 {
			t.Fatalf("got %v, want 0", distance.fromStart)
		}
	})

	t.Run("mid segment projection", func(t *testing.T) {
		distance, ok := trackIndex.nearest(geoPoint{Lat: 46.0005, Lon: 8.0005})
		if !ok {
			t.Fatal("expected nearest distance")
		}
		if distance.fromStart < total*0.45 || distance.fromStart > total*0.55 {
			t.Fatalf("got %v, want about half of %v", distance.fromStart, total)
		}
	})

	t.Run("end point", func(t *testing.T) {
		distance, ok := trackIndex.nearest(geoPoint{Lat: 46.001, Lon: 8.001})
		if !ok {
			t.Fatal("expected nearest distance")
		}
		if distance.fromStart < total-0.001 || distance.fromStart > total+0.001 {
			t.Fatalf("got %v, want %v", distance.fromStart, total)
		}
	})
}

func TestApplyProviderMetricsIgnoresEmptyValues(t *testing.T) {
	metrics := trailMetrics{
		Distance:      1,
		ElevationGain: 2,
		ElevationLoss: 3,
		Duration:      4,
	}

	applyProviderMetrics(&metrics, map[string]any{
		"distance":      0,
		"elevationGain": -1,
		"elevationLoss": "",
		"duration":      nil,
	})

	if metrics.Distance != 1 || metrics.ElevationGain != 2 || metrics.ElevationLoss != 3 || metrics.Duration != 4 {
		t.Fatalf("unexpected metrics after empty metadata: %#v", metrics)
	}
}

func TestPublicFromPrivacy(t *testing.T) {
	public := "public"
	private := "private"
	empty := ""

	cases := []struct {
		name          string
		privacy       *string
		defaultPublic bool
		want          bool
	}{
		{"nil keeps default true", nil, true, true},
		{"nil keeps default false", nil, false, false},
		{"explicit public", &public, false, true},
		{"explicit private", &private, true, false},
		{"empty keeps default", &empty, true, true},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := publicFromPrivacy(tc.privacy, tc.defaultPublic); got != tc.want {
				t.Fatalf("got %v, want %v", got, tc.want)
			}
		})
	}
}

func TestCategoryIDForImportDoesNotFallbackWhenProviderMappingIsBlank(t *testing.T) {
	item := pluginsystem.TrailImport{
		ActivityType: "biking",
		Metadata: map[string]any{
			"providerCategory": " Ride ",
		},
	}

	if got := categoryIDForImport(nil, item, map[string]CategoryMappingValue{"Ride": {}}); got != "" {
		t.Fatalf("expected blank provider mapping to suppress activity fallback, got %q", got)
	}
}

func TestProviderCategoryFromImport(t *testing.T) {
	if got := ProviderCategoryFromImport(pluginsystem.TrailImport{
		Metadata: map[string]any{"providerCategory": " Ride "},
	}); got != "Ride" {
		t.Fatalf("got %q", got)
	}
	if got := ProviderCategoryFromImport(pluginsystem.TrailImport{
		Metadata: map[string]any{"sourceSport": " hiking "},
	}); got != "hiking" {
		t.Fatalf("got %q", got)
	}
}

func TestCategoryNameForActivityType(t *testing.T) {
	cases := map[string]string{
		"run":        "Running",
		"running":    "Running",
		"VirtualRun": "Running",
		"trailrun":   "Running",
		"jogging":    "Running",
		"walk":       "Walking",
		"hike":       "Hiking",
		"unknown":    "",
	}

	for activityType, want := range cases {
		if got := categoryNameForActivityType(activityType); got != want {
			t.Fatalf("categoryNameForActivityType(%q) = %q, want %q", activityType, got, want)
		}
	}
}

func TestCategoryFromProviderMappingUsesNormalizedCategoryName(t *testing.T) {
	app := setupImporterCategoryTestApp(t)

	category := core.NewRecord(mustFindImporterTestCollection(t, app, "categories"))
	category.Set("name", "Trail Running")
	if err := app.Save(category); err != nil {
		t.Fatal(err)
	}

	got, matched := CategoryFromProviderMapping(app, "Run", map[string]CategoryMappingValue{"Run": {Category: "trail-running"}})
	if !matched {
		t.Fatal("expected provider mapping to match")
	}
	if got != category.Id {
		t.Fatalf("CategoryFromProviderMapping() = %q, want %q", got, category.Id)
	}
}

func TestCategoryTargetFromProviderMappingSupportsSubcategoryPath(t *testing.T) {
	app := setupImporterCategoryTestApp(t)

	category := core.NewRecord(mustFindImporterTestCollection(t, app, "categories"))
	category.Set("name", "Running")
	if err := app.Save(category); err != nil {
		t.Fatal(err)
	}

	subcategory := core.NewRecord(mustFindImporterTestCollection(t, app, "subcategories"))
	subcategory.Set("category", category.Id)
	subcategory.Set("name", "Trail")
	if err := app.Save(subcategory); err != nil {
		t.Fatal(err)
	}

	target, matched := CategoryTargetFromProviderMapping(app, "TrailRun", map[string]CategoryMappingValue{"TrailRun": {Category: "Running", Subcategory: "Trail"}})
	if !matched {
		t.Fatal("expected provider mapping to match")
	}
	if target.CategoryID != category.Id || target.SubcategoryID != subcategory.Id {
		t.Fatalf("CategoryTargetFromProviderMapping() = %#v, want category=%q subcategory=%q", target, category.Id, subcategory.Id)
	}
}

func TestCategoryTargetFromProviderMappingPrefersLiteralCategoryWithSlash(t *testing.T) {
	app := setupImporterCategoryTestApp(t)

	slashCategory := core.NewRecord(mustFindImporterTestCollection(t, app, "categories"))
	slashCategory.Set("name", "Foo/Bar")
	if err := app.Save(slashCategory); err != nil {
		t.Fatal(err)
	}

	parentCategory := core.NewRecord(mustFindImporterTestCollection(t, app, "categories"))
	parentCategory.Set("name", "Foo")
	if err := app.Save(parentCategory); err != nil {
		t.Fatal(err)
	}

	subcategory := core.NewRecord(mustFindImporterTestCollection(t, app, "subcategories"))
	subcategory.Set("category", parentCategory.Id)
	subcategory.Set("name", "Bar")
	if err := app.Save(subcategory); err != nil {
		t.Fatal(err)
	}

	target, matched := CategoryTargetFromProviderMapping(app, "Provider", map[string]CategoryMappingValue{"Provider": {Category: "Foo/Bar"}})
	if !matched {
		t.Fatal("expected provider mapping to match")
	}
	if target.CategoryID != slashCategory.Id || target.SubcategoryID != "" {
		t.Fatalf("CategoryTargetFromProviderMapping() = %#v, want literal category %q", target, slashCategory.Id)
	}
}

func TestCategoryTargetFromProviderMappingDoesNotSplitSlashCategoryName(t *testing.T) {
	app := setupImporterCategoryTestApp(t)

	category := core.NewRecord(mustFindImporterTestCollection(t, app, "categories"))
	category.Set("name", "Foo")
	if err := app.Save(category); err != nil {
		t.Fatal(err)
	}

	subcategory := core.NewRecord(mustFindImporterTestCollection(t, app, "subcategories"))
	subcategory.Set("category", category.Id)
	subcategory.Set("name", "Bar")
	if err := app.Save(subcategory); err != nil {
		t.Fatal(err)
	}

	target, matched := CategoryTargetFromProviderMapping(app, "Provider", map[string]CategoryMappingValue{"Provider": {Category: "Foo/Bar"}})
	if matched {
		t.Fatalf("CategoryTargetFromProviderMapping() = %#v, expected slash category name not to be split", target)
	}
}

func TestDateFromImport(t *testing.T) {
	started := time.Date(2025, 6, 1, 8, 0, 0, 0, time.UTC)

	t.Run("uses StartedAt", func(t *testing.T) {
		item := pluginsystem.TrailImport{StartedAt: &started}
		if got := dateFromImport(item, trailMetrics{}); !got.Equal(started) {
			t.Fatalf("got %v, want %v", got, started)
		}
	})

	t.Run("falls back to metrics start time", func(t *testing.T) {
		metricStart := time.Date(2024, 1, 2, 3, 0, 0, 0, time.UTC)
		if got := dateFromImport(pluginsystem.TrailImport{}, trailMetrics{StartTime: metricStart, HasStartTime: true}); !got.Equal(metricStart) {
			t.Fatalf("got %v, want %v", got, metricStart)
		}
	})

	t.Run("a start at the zero time is still a start", func(t *testing.T) {
		if got := dateFromImport(pluginsystem.TrailImport{}, trailMetrics{HasStartTime: true}); !got.IsZero() {
			t.Fatalf("got %v, want the zero time", got)
		}
	})

	t.Run("a start time without the flag is ignored", func(t *testing.T) {
		got := dateFromImport(pluginsystem.TrailImport{}, trailMetrics{StartTime: time.Date(2024, 1, 2, 3, 0, 0, 0, time.UTC)})
		if time.Since(got) > time.Minute {
			t.Fatalf("expected ~now, got %v", got)
		}
	})

	t.Run("falls back to now", func(t *testing.T) {
		got := dateFromImport(pluginsystem.TrailImport{}, trailMetrics{})
		if time.Since(got) > time.Minute {
			t.Fatalf("expected ~now, got %v", got)
		}
	})
}

func TestFallbackName(t *testing.T) {
	if got := fallbackName("My Trail"); got != "My Trail" {
		t.Fatalf("got %q", got)
	}
	if got := fallbackName(""); got != "Imported trail" {
		t.Fatalf("got %q", got)
	}
	if got := fallbackName("   "); got != "Imported trail" {
		t.Fatalf("got %q", got)
	}
}

func TestSafeGPXFileName(t *testing.T) {
	cases := map[string]string{
		"track.gpx":        "track.gpx",
		"My Trip":          "My Trip.gpx",
		"":                 "imported-trail.gpx",
		"../../etc/passwd": "passwd.gpx",
		"a:b*c?":           "a-b-c-.gpx",
	}
	for in, want := range cases {
		if got := safeGPXFileName(in); got != want {
			t.Fatalf("safeGPXFileName(%q) = %q, want %q", in, got, want)
		}
	}

	t.Run("a long multibyte name is cut at a character boundary", func(t *testing.T) {
		got := safeGPXFileName(strings.Repeat("ä", 6000))
		stem := strings.TrimSuffix(got, ".gpx")
		if len(stem) > maxGPXFileStemBytes || !utf8.ValidString(stem) || stem == "" {
			t.Fatalf("stem = %d bytes, valid UTF-8 %v", len(stem), utf8.ValidString(stem))
		}
		// Every rune here is two bytes, so a cut at 101 bytes must back off to 100.
		if got := safeGPXFileName(strings.Repeat("ä", 51)); len(got) != maxGPXFileStemBytes+len(".gpx") {
			t.Fatalf("got %d bytes", len(got))
		}
	})
}

func TestSafeMediaFileName(t *testing.T) {
	t.Run("keeps valid filename", func(t *testing.T) {
		if got := safeMediaFileName("photo.jpg"); got != "photo.jpg" {
			t.Fatalf("got %q", got)
		}
	})
	t.Run("skips empty and slashed candidates", func(t *testing.T) {
		if got := safeMediaFileName("", "a/b.jpg", "c.png"); got != "c.png" {
			t.Fatalf("got %q", got)
		}
	})
	t.Run("falls back to photo.jpg when no candidate", func(t *testing.T) {
		if got := safeMediaFileName(""); got != "photo.jpg" {
			t.Fatalf("got %q", got)
		}
	})
	t.Run("rejects slashed traversal candidate", func(t *testing.T) {
		// Candidates containing "/" are rejected outright (not stripped), so a
		// path-traversal candidate falls back to the safe default name.
		if got := safeMediaFileName("../../x.png"); got != "photo.jpg" {
			t.Fatalf("got %q", got)
		}
	})
	t.Run("rejects dotdot candidate", func(t *testing.T) {
		if got := safeMediaFileName(".."); got != "photo.jpg" {
			t.Fatalf("got %q", got)
		}
	})
}

func TestExtensionFromContentTypes(t *testing.T) {
	if got := extensionFromContentTypes("application/x-unknown-xyz"); got != ".jpg" {
		t.Fatalf("expected .jpg fallback, got %q", got)
	}
	if got := extensionFromContentTypes("image/png"); !strings.HasPrefix(got, ".") {
		t.Fatalf("expected an extension, got %q", got)
	}
}

func TestValidateRemoteMediaURLSyntax(t *testing.T) {
	t.Run("rejects non-http scheme", func(t *testing.T) {
		if err := validateRemoteMediaURLSyntax("ftp://example.com/x"); err == nil {
			t.Fatal("expected error for ftp scheme")
		}
	})
	t.Run("rejects missing host", func(t *testing.T) {
		if err := validateRemoteMediaURLSyntax("http://"); err == nil {
			t.Fatal("expected error for missing host")
		}
	})
	t.Run("allows http syntax", func(t *testing.T) {
		if err := validateRemoteMediaURLSyntax("https://8.8.8.8/photo.jpg"); err != nil {
			t.Fatalf("unexpected error: %v", err)
		}
	})
}

func TestPhotoFile(t *testing.T) {
	ctx := context.Background()

	t.Run("empty url", func(t *testing.T) {
		photo := pluginsystem.Photo{Source: pluginsystem.MediaSource{Type: "url"}}
		if _, _, err := photoFile(ctx, photo, Options{}, 1024, nil); err == nil {
			t.Fatal("expected error for empty url")
		}
	})

	t.Run("unsupported type", func(t *testing.T) {
		photo := pluginsystem.Photo{Source: pluginsystem.MediaSource{Type: "carrier"}}
		if _, _, err := photoFile(ctx, photo, Options{}, 1024, nil); err == nil {
			t.Fatal("expected error for unsupported source type")
		}
	})
}

func TestValidatePhotoMimeType(t *testing.T) {
	t.Run("allows detected image type", func(t *testing.T) {
		jpegHeader := []byte{0xff, 0xd8, 0xff, 0xe0, 0x00, 0x10, 'J', 'F', 'I', 'F', 0x00}
		if err := validatePhotoMimeType(jpegHeader, []string{"image/jpeg", "image/png"}); err != nil {
			t.Fatalf("unexpected error: %v", err)
		}
	})

	t.Run("rejects response body with unsupported type", func(t *testing.T) {
		err := validatePhotoMimeType([]byte("<html><body>not an image</body></html>"), []string{"image/jpeg", "image/png"})
		if err == nil {
			t.Fatal("expected unsupported MIME type error")
		}
		if !strings.Contains(err.Error(), "text/html") {
			t.Fatalf("error should contain detected MIME type, got %q", err)
		}
	})

	t.Run("skips validation without field restrictions", func(t *testing.T) {
		if err := validatePhotoMimeType([]byte("not an image"), nil); err != nil {
			t.Fatalf("unexpected error: %v", err)
		}
	})
}

func TestFetchPluginMediaWithRetry(t *testing.T) {
	t.Run("succeeds after transient failures", func(t *testing.T) {
		attempts := 0
		want := &util.SafeFetchResult{Body: []byte("ok")}
		got, err := fetchPluginMediaWithRetry(context.Background(), []time.Duration{0, 0}, func() (*util.SafeFetchResult, error) {
			attempts++
			if attempts < 3 {
				return nil, util.ValidatePluginMediaStatus(502)
			}
			return want, nil
		})
		if err != nil {
			t.Fatalf("unexpected error: %v", err)
		}
		if got != want || attempts != 3 {
			t.Fatalf("got result %#v after %d attempts", got, attempts)
		}
	})

	t.Run("does not retry permanent status", func(t *testing.T) {
		attempts := 0
		_, err := fetchPluginMediaWithRetry(context.Background(), []time.Duration{0, 0}, func() (*util.SafeFetchResult, error) {
			attempts++
			return nil, util.ValidatePluginMediaStatus(404)
		})
		if err == nil || attempts != 1 {
			t.Fatalf("got error %v after %d attempts", err, attempts)
		}
	})

	t.Run("stops after configured retries", func(t *testing.T) {
		attempts := 0
		_, err := fetchPluginMediaWithRetry(context.Background(), []time.Duration{0, 0}, func() (*util.SafeFetchResult, error) {
			attempts++
			return nil, util.ValidatePluginMediaStatus(503)
		})
		if err == nil || attempts != 3 || !strings.Contains(err.Error(), "after 3 attempts") {
			t.Fatalf("got error %v after %d attempts", err, attempts)
		}
	})

	t.Run("stops retry wait when context is cancelled", func(t *testing.T) {
		ctx, cancel := context.WithCancel(context.Background())
		attempts := 0
		_, err := fetchPluginMediaWithRetry(ctx, []time.Duration{time.Hour}, func() (*util.SafeFetchResult, error) {
			attempts++
			cancel()
			return nil, util.ValidatePluginMediaStatus(502)
		})
		if !errors.Is(err, context.Canceled) || attempts != 1 {
			t.Fatalf("got error %v after %d attempts", err, attempts)
		}
	})
}

func TestPluginMediaBudgetRemainingBytes(t *testing.T) {
	budget := &pluginMediaBudget{}
	if got := budget.remainingBytes(); got != util.DefaultPluginMediaMaxBytes {
		t.Fatalf("got %d, want per-file limit %d", got, util.DefaultPluginMediaMaxBytes)
	}
	budget.bytes = util.DefaultPluginMaxImportMediaBytes - 10
	if got := budget.remainingBytes(); got != 10 {
		t.Fatalf("got %d, want remaining aggregate budget", got)
	}
	budget.bytes = util.DefaultPluginMaxImportMediaBytes
	if got := budget.remainingBytes(); got != 0 {
		t.Fatalf("got %d, want exhausted budget", got)
	}
}

func TestRemoveRawQueryParamOrdered(t *testing.T) {
	raw := "z=last&api_key=secret&a=first&api_key=second"
	if got := removeRawQueryParamOrdered(raw, "api_key"); got != "z=last&a=first" {
		t.Fatalf("unexpected query: %q", got)
	}
}

func setupImporterCategoryTestApp(t *testing.T) *pbtests.TestApp {
	t.Helper()

	app, err := pbtests.NewTestApp(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}

	categories := core.NewBaseCollection("categories")
	categories.Fields.Add(&core.TextField{Name: "name", Required: true})
	if err := app.Save(categories); err != nil {
		app.Cleanup()
		t.Fatal(err)
	}

	subcategories := core.NewBaseCollection("subcategories")
	subcategories.Fields.Add(
		&core.RelationField{Name: "category", CollectionId: categories.Id, MaxSelect: 1, Required: true},
		&core.TextField{Name: "name", Required: true},
	)
	if err := app.Save(subcategories); err != nil {
		app.Cleanup()
		t.Fatal(err)
	}

	return app
}

func mustFindImporterTestCollection(t *testing.T, app core.App, name string) *core.Collection {
	t.Helper()

	collection, err := app.FindCollectionByNameOrId(name)
	if err != nil {
		t.Fatal(err)
	}

	return collection
}

func TestTrackDistanceIndexCountsGapsBetweenSegments(t *testing.T) {
	_, parsed, err := decodeAndParseGPX(pluginsystem.Track{
		Format: "gpx",
		ContentBase64: base64.StdEncoding.EncodeToString([]byte(`<?xml version="1.0" encoding="UTF-8"?>
<gpx version="1.1" creator="test">
  <trk>
    <trkseg>
      <trkpt lat="46.000000" lon="8.000000"></trkpt>
      <trkpt lat="46.001000" lon="8.000000"></trkpt>
    </trkseg>
    <trkseg>
      <trkpt lat="46.001000" lon="8.001000"></trkpt>
      <trkpt lat="46.002000" lon="8.001000"></trkpt>
    </trkseg>
  </trk>
</gpx>`)),
	}, 1<<20)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	trackIndex := trackDistanceIndexFromSegments(parsed.Segments())
	first := util.HaversineDistanceMeters(46.000, 8.000, 46.001, 8.000)
	gap := util.HaversineDistanceMeters(46.001, 8.000, 46.001, 8.001)

	for name, test := range map[string]struct {
		point geoPoint
		want  float64
	}{
		"start of the second segment":  {geoPoint{Lat: 46.001, Lon: 8.001}, first + gap},
		"middle of the second segment": {geoPoint{Lat: 46.0015, Lon: 8.001}, first + gap + first/2},
		"beside the gap":               {geoPoint{Lat: 46.0011, Lon: 8.0004}, first},
	} {
		distance, ok := trackIndex.nearest(test.point)
		if !ok {
			t.Fatalf("%s: expected nearest distance", name)
		}
		if distance.fromStart < test.want-0.01 || distance.fromStart > test.want+0.01 {
			t.Errorf("%s: got %v, want %v", name, distance.fromStart, test.want)
		}
	}
}

func TestResolveName(t *testing.T) {
	longGPX := strings.Repeat("ä", 6000)
	longPlugin := strings.Repeat("x", 6000)
	for _, tc := range []struct {
		name, item, gpx, want string
	}{
		{"plugin name wins", "Plugin", "Gpx", "Plugin"},
		{"blank plugin name falls to the gpx", "  ", "Gpx", "Gpx"},
		{"nothing names the trail", "", "", "Imported trail"},
		{"blank plugin name and no gpx name", " \t", "", "Imported trail"},
		{"a long gpx name is cut to the limit in code points", "", longGPX, strings.Repeat("ä", 5000)},
		{"a long plugin name passes through unchanged", longPlugin, "", longPlugin},
	} {
		t.Run(tc.name, func(t *testing.T) {
			got := resolveName(tc.item, tc.gpx, 5000)
			if got != tc.want {
				t.Fatalf("resolveName = %d runes %q, want %d runes", len([]rune(got)), got[:min(len(got), 20)], len([]rune(tc.want)))
			}
		})
	}
}

func TestTracklessStart(t *testing.T) {
	provider := map[string]any{"providerStart": map[string]any{"lat": 46.5, "lon": 8.5}}
	waypoints := []pluginsystem.Waypoint{
		{Name: "unset"},
		{Name: "out of range", Lat: 91, Lon: 8},
		{Name: "Hut", Lat: 46.1, Lon: 8.1},
		{Name: "Later", Lat: 47, Lon: 9},
	}
	for _, tc := range []struct {
		name string
		item pluginsystem.TrailImport
		want geoPoint
		ok   bool
	}{
		{"provider start wins over waypoints", pluginsystem.TrailImport{Metadata: provider, Waypoints: waypoints}, geoPoint{46.5, 8.5}, true},
		{"the first valid waypoint", pluginsystem.TrailImport{Waypoints: waypoints}, geoPoint{46.1, 8.1}, true},
		{"an invalid provider start falls to the waypoints", pluginsystem.TrailImport{Metadata: map[string]any{"providerStart": map[string]any{"lat": 95.0, "lon": 8.0}}, Waypoints: waypoints}, geoPoint{46.1, 8.1}, true},
		{"a provider start at 0, 0 is missing", pluginsystem.TrailImport{Metadata: map[string]any{"providerStart": map[string]any{"lat": 0.0, "lon": 0.0}}}, geoPoint{}, false},
		{"nothing to place the trail by", pluginsystem.TrailImport{Waypoints: waypoints[:2]}, geoPoint{}, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			got, ok := tracklessStart(tc.item)
			if ok != tc.ok || got != tc.want {
				t.Fatalf("tracklessStart = %v, %v, want %v, %v", got, ok, tc.want, tc.ok)
			}
		})
	}
}
