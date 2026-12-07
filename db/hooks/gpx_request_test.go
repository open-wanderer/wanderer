package hooks

import (
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"testing"
	"unicode/utf8"

	"github.com/pocketbase/pocketbase/core"
	"pocketbase/gpx"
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
				apiErr := gpxFieldError(err)
				if apiErr == nil {
					t.Fatal("gpxFieldError returned nil")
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
			if got := gpxFieldError(err); got != nil {
				t.Errorf("gpxFieldError(%v) = %v, want nil", err, got)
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
		if got := gpxFallbackName(row.in); got != row.want {
			t.Errorf("gpxFallbackName(%q) = %q, want %q", row.in, got, row.want)
		}
	}
}

func TestTruncateRunes(t *testing.T) {
	long := strings.Repeat("ä", 6000)
	got := truncateRunes(long, 5000)
	if n := utf8.RuneCountInString(got); n != 5000 {
		t.Errorf("rune count = %d, want 5000", n)
	}
	if !utf8.ValidString(got) {
		t.Error("truncated string is not valid UTF-8")
	}
	if short := "short"; truncateRunes(short, 5000) != short {
		t.Error("a string under the limit must be unchanged")
	}
	if truncateRunes("abc", 3) != "abc" {
		t.Error("a string at the limit must be unchanged")
	}
}

func TestRequestSets(t *testing.T) {
	table := []struct {
		name string
		info *core.RequestInfo
		want bool
	}{
		{"plain key", &core.RequestInfo{Body: map[string]any{"duration": 5400}}, true},
		{"explicit null", &core.RequestInfo{Body: map[string]any{"duration": nil}}, true},
		{"increment modifier", &core.RequestInfo{Body: map[string]any{"duration+": 60}}, true},
		{"decrement modifier", &core.RequestInfo{Body: map[string]any{"duration-": 60}}, true},
		{"unrelated key", &core.RequestInfo{Body: map[string]any{"moving_duration": 5}}, false},
		{"prefix modifier is for arrays only", &core.RequestInfo{Body: map[string]any{"+duration": 1}}, false},
		{"empty body", &core.RequestInfo{Body: map[string]any{}}, false},
		{"nil body", &core.RequestInfo{}, false},
		{"nil info", nil, false},
	}
	for _, row := range table {
		if got := requestSets(row.info, "duration"); got != row.want {
			t.Errorf("%s: requestSets = %v, want %v", row.name, got, row.want)
		}
	}
}
