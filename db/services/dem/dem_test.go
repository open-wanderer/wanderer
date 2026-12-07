package dem

import (
	"bytes"
	"context"
	"fmt"
	"log/slog"
	"math"
	"os"
	"slices"
	"strings"
	"testing"
	"time"

	"pocketbase/gpx"
	"pocketbase/services/dem/demtest"
)

// pointCount of the inline files below, chosen so a chunk size of 3 leaves a
// remainder.
const pointCount = 7

// gpxDoc builds a one-segment file whose point i sits at latitude 47+i/1000. With
// ele true, point i carries height heightOf(i).
func gpxDoc(n int, ele bool) []byte {
	var b strings.Builder
	b.WriteString(`<gpx><trk><trkseg>`)
	for i := 0; i < n; i++ {
		fmt.Fprintf(&b, `<trkpt lat="%.3f" lon="11.000">`, 47+float64(i)/1000)
		if ele {
			fmt.Fprintf(&b, `<ele>%g</ele>`, heightOf(i))
		}
		b.WriteString(`</trkpt>`)
	}
	b.WriteString(`</trkseg></trk></gpx>`)
	return []byte(b.String())
}

func heightOf(i int) float64 { return 100 + float64(i*i%5)*10 + float64(i)*3 }

func parse(t *testing.T, doc []byte) *gpx.Result {
	t.Helper()
	res, err := gpx.Parse(bytes.NewReader(doc), 25<<20, "")
	if err != nil {
		t.Fatal(err)
	}
	return res
}

// indexOf recovers the index of a point from its latitude.
func indexOf(lat float64) int { return int(math.Round((lat - 47) * 1000)) }

func heightByIndex(_ int, lat, _ float64) *float64 {
	h := heightOf(indexOf(lat))
	return &h
}

// useFake starts a fake and points VALHALLA_URL at it.
func useFake(t *testing.T, h demtest.HeightFunc) *demtest.Fake {
	t.Helper()
	fake := demtest.NewFake(t, h)
	t.Setenv("VALHALLA_URL", fake.URL())
	return fake
}

// lower sets a package variable for one test.
func lower[T any](t *testing.T, target *T, value T) {
	t.Helper()
	old := *target
	*target = value
	t.Cleanup(func() { *target = old })
}

func quietLogger() *slog.Logger { return slog.New(slog.NewTextHandler(&bytes.Buffer{}, nil)) }

type recorded struct{ lines bytes.Buffer }

func (r *recorded) logger() *slog.Logger {
	return slog.New(slog.NewTextHandler(&r.lines, &slog.HandlerOptions{Level: slog.LevelDebug}))
}

func TestBaseURL(t *testing.T) {
	cases := []struct {
		name        string
		valhalla    *string
		publicValue *string
		want        string
	}{
		{"both unset", nil, nil, ""},
		{"valhalla empty beats public", ptr(""), ptr("https://public.example"), ""},
		{"public when valhalla unset", nil, ptr("https://public.example"), "https://public.example"},
		{"adds https", ptr("valhalla.example:8002"), nil, "https://valhalla.example:8002"},
		{"keeps http", ptr("http://127.0.0.1:8002"), nil, "http://127.0.0.1:8002"},
		{"keeps scheme case", ptr("HTTP://127.0.0.1:8002"), nil, "HTTP://127.0.0.1:8002"},
		{"strips one trailing slash", ptr("http://127.0.0.1:8002/"), nil, "http://127.0.0.1:8002"},
		{"trims spaces", ptr("  http://127.0.0.1:8002  "), nil, "http://127.0.0.1:8002"},
		{"blank is empty", ptr("   "), nil, ""},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			unset(t, "VALHALLA_URL")
			unset(t, "PUBLIC_VALHALLA_URL")
			if c.valhalla != nil {
				t.Setenv("VALHALLA_URL", *c.valhalla)
			}
			if c.publicValue != nil {
				t.Setenv("PUBLIC_VALHALLA_URL", *c.publicValue)
			}
			if got := baseURL(); got != c.want {
				t.Errorf("baseURL() = %q, want %q", got, c.want)
			}
		})
	}
}

func ptr(s string) *string { return &s }

// unset removes a variable for the test and restores it afterwards.
func unset(t *testing.T, key string) {
	t.Helper()
	t.Setenv(key, "")
	// t.Setenv registered the restore; now remove the variable itself.
	if err := os.Unsetenv(key); err != nil {
		t.Fatal(err)
	}
}

func TestCorrectAppliesHeightsLikeAFileWithElevation(t *testing.T) {
	fake := useFake(t, heightByIndex)
	res := parse(t, gpxDoc(pointCount, false))
	want := parse(t, gpxDoc(pointCount, true))

	if !Correct(context.Background(), quietLogger(), res) {
		t.Fatal("Correct = false, want true")
	}
	if res.ElevationGain != want.ElevationGain || res.ElevationLoss != want.ElevationLoss {
		t.Errorf("gain/loss = %v/%v, want %v/%v", res.ElevationGain, res.ElevationLoss, want.ElevationGain, want.ElevationLoss)
	}
	if !res.HasElevation || !res.DEMElevation {
		t.Errorf("HasElevation/DEMElevation = %v/%v, want true/true", res.HasElevation, res.DEMElevation)
	}
	if got := fake.PointsPerRequest(); !slices.Equal(got, []int{pointCount}) {
		t.Errorf("points per request = %v, want [%d]", got, pointCount)
	}
}

func TestCorrectMakesNoRequestWhenNotNeeded(t *testing.T) {
	fake := useFake(t, heightByIndex)

	if Correct(context.Background(), quietLogger(), parse(t, gpxDoc(pointCount, true))) {
		t.Error("a file with elevation was corrected")
	}
	if Correct(context.Background(), quietLogger(), &gpx.Result{}) {
		t.Error("a result without points was corrected")
	}
	if Correct(context.Background(), quietLogger(), nil) {
		t.Error("a nil result was corrected")
	}
	t.Setenv("VALHALLA_URL", "")
	if Correct(context.Background(), quietLogger(), parse(t, gpxDoc(pointCount, false))) {
		t.Error("an unconfigured service corrected a file")
	}
	if got := fake.Requests(); got != 0 {
		t.Errorf("valhalla requests = %d, want 0", got)
	}
}

func TestCorrectChunksRequestsInOrder(t *testing.T) {
	lower(t, &chunkSize, 3)
	fake := useFake(t, heightByIndex)
	res := parse(t, gpxDoc(pointCount, false))
	want := parse(t, gpxDoc(pointCount, true))

	if !Correct(context.Background(), quietLogger(), res) {
		t.Fatal("Correct = false, want true")
	}
	if got := fake.PointsPerRequest(); !slices.Equal(got, []int{3, 3, 1}) {
		t.Errorf("points per request = %v, want [3 3 1]", got)
	}
	if res.ElevationGain != want.ElevationGain || res.ElevationLoss != want.ElevationLoss {
		t.Errorf("gain/loss = %v/%v, want %v/%v", res.ElevationGain, res.ElevationLoss, want.ElevationGain, want.ElevationLoss)
	}
}

// TestCorrectLeavesResultUntouchedOnFailure covers every way Valhalla can
// answer unusably. The result must come back exactly as parsed.
func TestCorrectLeavesResultUntouchedOnFailure(t *testing.T) {
	cases := []struct {
		name  string
		setup func(t *testing.T) *demtest.Fake
	}{
		{"status 500", func(t *testing.T) *demtest.Fake { return useFake(t, heightByIndex).Status(500, "boom") }},
		{"status 400 with json error", func(t *testing.T) *demtest.Fake {
			return useFake(t, heightByIndex).Status(400, `{"error_code":171,"error":"No suitable edges near location"}`)
		}},
		{"wrong count", func(t *testing.T) *demtest.Fake { return useFake(t, heightByIndex).WrongCount() }},
		{"all null", func(t *testing.T) *demtest.Fake {
			return useFake(t, func(int, float64, float64) *float64 { return nil })
		}},
		{"body over the cap", func(t *testing.T) *demtest.Fake {
			lower(t, &maxResponseBytes, 1<<10)
			return useFake(t, heightByIndex).OversizeBody(4 << 10)
		}},
		{"hangs past the request deadline", func(t *testing.T) *demtest.Fake {
			lower(t, &requestTimeout, 100*time.Millisecond)
			return useFake(t, heightByIndex).Hang()
		}},
		{"hangs past the total deadline", func(t *testing.T) *demtest.Fake {
			lower(t, &totalTimeout, 100*time.Millisecond)
			return useFake(t, heightByIndex).Hang()
		}},
		{"second chunk fails", func(t *testing.T) *demtest.Fake {
			lower(t, &chunkSize, 3)
			return useFake(t, heightByIndex).Status(500, "boom").After(1)
		}},
		{"second chunk has the wrong count", func(t *testing.T) *demtest.Fake {
			lower(t, &chunkSize, 3)
			return useFake(t, heightByIndex).WrongCount().After(1)
		}},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			c.setup(t)
			res := parse(t, gpxDoc(pointCount, false))
			before := *res

			if Correct(context.Background(), quietLogger(), res) {
				t.Fatal("Correct = true, want false")
			}
			if res.ElevationGain != before.ElevationGain || res.ElevationLoss != before.ElevationLoss ||
				res.HasElevation || res.DEMElevation {
				t.Errorf("result changed: gain %v loss %v has %v dem %v", res.ElevationGain, res.ElevationLoss, res.HasElevation, res.DEMElevation)
			}
		})
	}
}

// TestCorrectRejectsHeightsWithoutUsableElevation: heights Valhalla answers
// that would leave the result without usable elevation by the parser's
// rule are unusable as a whole, so Correct reports false and the result comes
// back as parsed.
func TestCorrectRejectsHeightsWithoutUsableElevation(t *testing.T) {
	cases := []struct {
		name   string
		height demtest.HeightFunc
	}{
		{"flat", func(int, float64, float64) *float64 {
			h := 100.0
			return &h
		}},
		{"mostly null", func(_ int, lat, _ float64) *float64 {
			if i := indexOf(lat); i <= 3 {
				return nil
			}
			return heightByIndex(0, lat, 0)
		}},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			fake := useFake(t, c.height)
			res := parse(t, gpxDoc(pointCount, false))
			before := *res

			if Correct(context.Background(), quietLogger(), res) {
				t.Fatal("Correct = true, want false")
			}
			if got := fake.Requests(); got != 1 {
				t.Errorf("valhalla requests = %d, want 1", got)
			}
			if res.ElevationGain != before.ElevationGain || res.ElevationLoss != before.ElevationLoss ||
				res.HasElevation || res.DEMElevation {
				t.Errorf("result changed: gain %v loss %v has %v dem %v", res.ElevationGain, res.ElevationLoss, res.HasElevation, res.DEMElevation)
			}
		})
	}
}

func TestCorrectDoesNotFollowRedirects(t *testing.T) {
	target := demtest.NewFake(t, heightByIndex)
	redirecting := useFake(t, heightByIndex).RedirectTo(target.URL())
	res := parse(t, gpxDoc(pointCount, false))

	if Correct(context.Background(), quietLogger(), res) {
		t.Fatal("Correct = true, want false for a redirect")
	}
	if got := target.Requests(); got != 0 {
		t.Errorf("redirect target received %d requests, want 0", got)
	}
	if got := redirecting.Requests(); got != 1 {
		t.Errorf("redirecting fake received %d requests, want 1", got)
	}
}

func TestCorrectStopsWhenContextIsCanceled(t *testing.T) {
	fake := useFake(t, heightByIndex)
	ctx, cancel := context.WithCancel(context.Background())
	cancel()

	if Correct(ctx, quietLogger(), parse(t, gpxDoc(pointCount, false))) {
		t.Fatal("Correct = true, want false for a canceled context")
	}
	if got := fake.Requests(); got != 0 {
		t.Errorf("valhalla requests = %d, want 0", got)
	}
}

func TestCorrectRejectsUnusableBaseURL(t *testing.T) {
	for _, value := range []string{"http://", "http://[::1"} {
		t.Run(value, func(t *testing.T) {
			t.Setenv("VALHALLA_URL", value)
			var log recorded
			if Correct(context.Background(), log.logger(), parse(t, gpxDoc(pointCount, false))) {
				t.Fatal("Correct = true, want false")
			}
			if !strings.Contains(log.lines.String(), "level=WARN") {
				t.Errorf("no warning logged: %q", log.lines.String())
			}
		})
	}
}

func TestCorrectWarnsWithoutCoordinates(t *testing.T) {
	useFake(t, heightByIndex).Status(500, "boom")
	var log recorded

	Correct(context.Background(), log.logger(), parse(t, gpxDoc(pointCount, false)))

	out := log.lines.String()
	if !strings.Contains(out, "level=WARN") || !strings.Contains(out, "dem correction skipped") {
		t.Fatalf("want a warning, got %q", out)
	}
	for _, coordinate := range []string{"47.00", "11.000"} {
		if strings.Contains(out, coordinate) {
			t.Errorf("log contains coordinate %q: %q", coordinate, out)
		}
	}
}

func TestHeightsPostsOnlyToTheFixedPath(t *testing.T) {
	fake := useFake(t, heightByIndex)
	got, err := heights(context.Background(), fake.URL(), []gpx.LatLon{{Lat: 47, Lon: 11}, {Lat: 47.001, Lon: 11}})
	if err != nil {
		t.Fatal(err)
	}
	if len(got) != 2 || got[0] != heightOf(0) || got[1] != heightOf(1) {
		t.Errorf("heights = %v, want [%v %v]", got, heightOf(0), heightOf(1))
	}
}

func TestHeightsNullBecomesNaN(t *testing.T) {
	fake := useFake(t, func(i int, _, _ float64) *float64 {
		if i == 1 {
			return nil
		}
		h := 100.0
		return &h
	})
	got, err := heights(context.Background(), fake.URL(), []gpx.LatLon{{Lat: 47, Lon: 11}, {Lat: 47.001, Lon: 11}})
	if err != nil {
		t.Fatal(err)
	}
	if got[0] != 100 || !math.IsNaN(got[1]) {
		t.Errorf("heights = %v, want [100 NaN]", got)
	}
}
