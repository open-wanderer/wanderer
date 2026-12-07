package gpxmeasure

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"strings"
	"testing"
	"unicode/utf8"

	"github.com/pocketbase/pocketbase/core"
	"pocketbase/gpx"
	"pocketbase/services/dem/demtest"
)

type gpxErrorBody struct {
	Status  int
	Message string
	Data    map[string]struct{ Code, Message string }
}

func TestGpxFieldError(t *testing.T) {
	table := []struct {
		sentinel error
		code     string
		message  string
	}{
		{gpx.ErrTruncated, "validation_gpx_truncated", "The GPX file is incomplete."},
		{gpx.ErrMalformed, "validation_gpx_malformed", "The GPX file could not be read."},
		{gpx.ErrTooLarge, "validation_gpx_too_large", "The GPX file is too large."},
		{gpx.ErrTooComplex, "validation_gpx_too_complex", "The GPX track is too complex to process."},
	}

	for _, row := range table {
		for name, err := range map[string]error{
			"bare":    row.sentinel,
			"wrapped": fmt.Errorf("x: %w", row.sentinel),
		} {
			t.Run(row.code+"/"+name, func(t *testing.T) {
				apiErr := FieldError(err)
				if apiErr == nil {
					t.Fatal("FieldError returned nil")
				}
				raw, jsonErr := json.Marshal(apiErr)
				if jsonErr != nil {
					t.Fatal(jsonErr)
				}
				var body gpxErrorBody
				if jsonErr := json.Unmarshal(raw, &body); jsonErr != nil {
					t.Fatal(jsonErr)
				}
				if body.Status != 400 {
					t.Errorf("status = %d, want 400", body.Status)
				}
				field, ok := body.Data["gpx"]
				if !ok || len(body.Data) != 1 {
					t.Fatalf("data = %v, want exactly the gpx field", body.Data)
				}
				if field.Code != row.code || field.Message != row.message {
					t.Errorf("data.gpx = %+v, want code %q message %q", field, row.code, row.message)
				}
				if strings.Contains(string(raw), "gpx:") || strings.Contains(string(raw), "line ") {
					t.Errorf("body %s carries parser text", raw)
				}
			})
		}
	}

	for name, err := range map[string]error{
		"ErrNoTrack": gpx.ErrNoTrack,
		"nil":        nil,
		"I/O error":  errors.New("disk on fire"),
	} {
		t.Run("passes "+name, func(t *testing.T) {
			if got := FieldError(err); got != nil {
				t.Errorf("FieldError(%v) = %v, want nil", err, got)
			}
		})
	}
}

func TestGpxFallbackName(t *testing.T) {
	table := []struct{ in, want string }{
		{"Morning Hike.gpx", "Morning Hike"},
		{`C:\x\track.gpx`, "track"},
		{"dir/sub/Run.GPX", "Run"},
		{"noext", "noext"},
		{"  Spaced .gpx", "Spaced"},
		{"blob", ""},
		{"BLOB", ""},
		{"", ""},
		{".gpx", ""},
	}
	for _, row := range table {
		if got := FallbackName(row.in); got != row.want {
			t.Errorf("FallbackName(%q) = %q, want %q", row.in, got, row.want)
		}
	}
}

func TestTruncateRunes(t *testing.T) {
	long := strings.Repeat("ä", 6000)
	got := TruncateRunes(long, 5000)
	if n := utf8.RuneCountInString(got); n != 5000 {
		t.Errorf("rune count = %d, want 5000", n)
	}
	if !utf8.ValidString(got) {
		t.Error("truncated string is not valid UTF-8")
	}
	if short := "short"; TruncateRunes(short, 5000) != short {
		t.Error("a string under the limit must be unchanged")
	}
	if TruncateRunes("abc", 3) != "abc" {
		t.Error("a string at the limit must be unchanged")
	}
}

const timedGpx = `<?xml version="1.0"?><gpx version="1.1" creator="t" xmlns="http://www.topografix.com/GPX/1/1">` +
	`<metadata><name>%s</name><desc>About</desc></metadata><wpt lat="47.0005" lon="11.0005"><name>Hut</name></wpt>` +
	`<trk><trkseg>` +
	`<trkpt lat="47.0" lon="11.0">%s<time>2024-05-01T08:00:00Z</time></trkpt>` +
	`<trkpt lat="47.001" lon="11.001">%s<time>2024-05-01T08:10:00Z</time></trkpt>` +
	`</trkseg></trk></gpx>`

const timelessGpx = `<?xml version="1.0"?><gpx version="1.1" creator="t" xmlns="http://www.topografix.com/GPX/1/1">` +
	`<trk><name>Plain</name><trkseg>` +
	`<trkpt lat="47.0" lon="11.0"><ele>100</ele></trkpt>` +
	`<trkpt lat="47.001" lon="11.001"><ele>130</ele></trkpt>` +
	`</trkseg></trk></gpx>`

func parse(t *testing.T, doc string) *gpx.Result {
	t.Helper()
	res, err := gpx.Parse(strings.NewReader(doc), 1<<20, "")
	if err != nil {
		t.Fatal(err)
	}
	return res
}

func nameCollection(max int) *core.Collection {
	c := core.NewBaseCollection("trails")
	c.Fields.Add(&core.TextField{Name: "name", Max: max})
	return c
}

func TestFromResult(t *testing.T) {
	t.Run("ErrNoTrack gives zeros, source none and an empty waypoint list", func(t *testing.T) {
		m := FromResult(nil, nameCollection(0))
		if m.ElevationSource != SourceNone || m.PointCount != 0 || m.Distance != 0 || m.HasDuration {
			t.Errorf("zero value expected, got %+v", m)
		}
		raw, err := json.Marshal(m)
		if err != nil {
			t.Fatal(err)
		}
		if !strings.Contains(string(raw), `"waypoints":[]`) {
			t.Errorf("waypoints must encode as [], got %s", raw)
		}
	})

	t.Run("timeless file has no duration", func(t *testing.T) {
		m := FromResult(parse(t, timelessGpx), nameCollection(0))
		if m.HasDuration || m.Duration != 0 {
			t.Errorf("HasDuration %v Duration %v, want false and 0", m.HasDuration, m.Duration)
		}
		if m.ElevationSource != SourceFile || !m.HasElevation || m.ElevationGain != 30 {
			t.Errorf("elevation = %+v, want file source and gain 30", m)
		}
		if m.Name != "Plain" || m.Date != "" {
			t.Errorf("name %q date %q, want Plain and empty", m.Name, m.Date)
		}
	})

	t.Run("timed file without elevation reports zero gain and source none", func(t *testing.T) {
		m := FromResult(parse(t, fmt.Sprintf(timedGpx, "Ride", "", "")), nameCollection(0))
		if !m.HasDuration || m.Duration != 600 {
			t.Errorf("HasDuration %v Duration %v, want true and 600", m.HasDuration, m.Duration)
		}
		if m.HasElevation || m.ElevationGain != 0 || m.ElevationLoss != 0 || m.ElevationSource != SourceNone {
			t.Errorf("elevation = %+v, want none and zeros", m)
		}
		if m.Date != "2024-05-01" || m.Description != "About" {
			t.Errorf("date %q description %q", m.Date, m.Description)
		}
		if len(m.Waypoints) != 1 || m.Waypoints[0].Name != "Hut" {
			t.Errorf("waypoints = %+v, want the Hut", m.Waypoints)
		}
		if m.PointCount != 2 || m.Lat != 47.0 || m.Lon != 11.0 || m.BoundingBoxDiagonal <= 0 {
			t.Errorf("geometry = %+v", m)
		}
	})

	t.Run("DEM-corrected result reports source dem", func(t *testing.T) {
		res := parse(t, fmt.Sprintf(timedGpx, "Ride", "", ""))
		if err := res.ApplyElevations([]float64{100, 130}); err != nil {
			t.Fatal(err)
		}
		m := FromResult(res, nameCollection(0))
		if m.ElevationSource != SourceDEM || m.ElevationGain != 30 {
			t.Errorf("source %q gain %v, want dem and 30", m.ElevationSource, m.ElevationGain)
		}
	})

	t.Run("a name over the limit is cut by code points", func(t *testing.T) {
		m := FromResult(parse(t, fmt.Sprintf(timedGpx, strings.Repeat("ä", 20), "", "")), nameCollection(5))
		if got := utf8.RuneCountInString(m.Name); got != 5 || !utf8.ValidString(m.Name) {
			t.Errorf("name %q has %d runes, want 5 valid ones", m.Name, got)
		}
	})
}

// TestMeasureAppliesDemOnlyWhenAsked: withDEM false never
// reaches Valhalla and leaves the file's own numbers, withDEM true makes the one
// request and reports the DEM numbers.
func TestMeasureAppliesDemOnlyWhenAsked(t *testing.T) {
	ctx := context.Background()
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	noEle := fmt.Sprintf(timedGpx, "Ride", "", "")
	newFake := func(t *testing.T) *demtest.Fake {
		t.Helper()
		heights := []float64{100, 130}
		fake := demtest.NewFake(t, func(i int, _, _ float64) *float64 {
			h := heights[i]
			return &h
		})
		t.Setenv("VALHALLA_URL", fake.URL())
		t.Setenv("PUBLIC_VALHALLA_URL", "")
		return fake
	}

	t.Run("without DEM", func(t *testing.T) {
		fake := newFake(t)
		m := Measure(ctx, logger, parse(t, noEle), nameCollection(0), false)
		if m.ElevationSource != SourceNone || m.HasElevation || m.ElevationGain != 0 {
			t.Errorf("elevation = %+v, want none, no elevation and gain 0", m)
		}
		if got := fake.Requests(); got != 0 {
			t.Errorf("valhalla requests = %d, want 0", got)
		}
	})

	t.Run("with DEM", func(t *testing.T) {
		fake := newFake(t)
		m := Measure(ctx, logger, parse(t, noEle), nameCollection(0), true)
		if m.ElevationSource != SourceDEM || m.ElevationGain != 30 {
			t.Errorf("source %q gain %v, want dem and 30", m.ElevationSource, m.ElevationGain)
		}
		if got := fake.Requests(); got != 1 {
			t.Errorf("valhalla requests = %d, want 1", got)
		}
	})

	t.Run("no track", func(t *testing.T) {
		fake := newFake(t)
		m := Measure(ctx, logger, nil, nameCollection(0), true)
		if m.ElevationSource != SourceNone || m.PointCount != 0 || m.Distance != 0 {
			t.Errorf("measurement = %+v, want the zero value with source none", m)
		}
		if got := fake.Requests(); got != 0 {
			t.Errorf("valhalla requests = %d, want 0", got)
		}
	})
}

func TestNameMax(t *testing.T) {
	if got := NameMax(nameCollection(30)); got != 30 {
		t.Errorf("NameMax = %d, want 30", got)
	}
	if got := NameMax(nameCollection(0)); got != defaultNameMax {
		t.Errorf("NameMax = %d, want the default", got)
	}
	if got := NameMax(core.NewBaseCollection("x")); got != defaultNameMax {
		t.Errorf("NameMax without a name field = %d, want the default", got)
	}
}
