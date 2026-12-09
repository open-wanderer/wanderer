package dem

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"log/slog"
	"math"
	"os"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"pocketbase/gpx"
	"pocketbase/services/dem/demtest"
	"pocketbase/services/slot"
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

// gatedHeights holds every request at its first point until open is called and
// tracks how many requests are in flight at once. It leaves the flight before
// the response is written and Correct frees its slot only after reading that
// response, so the peak can never exceed the number of slot holders.
type gatedHeights struct {
	mu       sync.Mutex
	inFlight int
	peak     int
	arrived  chan struct{}
	gate     chan struct{}
	once     sync.Once
}

func newGatedHeights(calls int) *gatedHeights {
	return &gatedHeights{arrived: make(chan struct{}, calls), gate: make(chan struct{})}
}

func (g *gatedHeights) open() { g.once.Do(func() { close(g.gate) }) }

func (g *gatedHeights) height(index int, lat, lon float64) *float64 {
	if index == 0 {
		g.mu.Lock()
		g.inFlight++
		g.peak = max(g.peak, g.inFlight)
		g.mu.Unlock()
		g.arrived <- struct{}{}
		<-g.gate
	}
	if index == pointCount-1 {
		g.mu.Lock()
		g.inFlight--
		g.mu.Unlock()
	}
	return heightByIndex(index, lat, lon)
}

func (g *gatedHeights) peakInFlight() int {
	g.mu.Lock()
	defer g.mu.Unlock()
	return g.peak
}

func TestCorrectNeverExceedsTheSlotLimit(t *testing.T) {
	const calls, slots = 6, 2
	lower(t, &correctSlots, make(chan struct{}, slots))
	lower(t, &slotWait, 10*time.Second)
	gate := newGatedHeights(calls)
	fake := useFake(t, gate.height)
	// Registered after useFake so it runs before the fake server waits for its handlers.
	t.Cleanup(gate.open)

	results := make([]*gpx.Result, calls)
	for i := range results {
		results[i] = parse(t, gpxDoc(pointCount, false))
	}
	done := make(chan bool, calls)
	var wg sync.WaitGroup
	for _, res := range results {
		wg.Add(1)
		go func() {
			defer wg.Done()
			done <- Correct(context.Background(), quietLogger(), res)
		}()
	}

	for i := 0; i < slots; i++ {
		select {
		case <-gate.arrived:
		case <-time.After(5 * time.Second):
			t.Fatalf("only %d requests reached valhalla, want %d", i, slots)
		}
	}
	select {
	case <-gate.arrived:
		t.Fatal("a third request reached valhalla while every slot was held")
	case <-time.After(200 * time.Millisecond):
	}
	if got := len(correctSlots); got != slots {
		t.Errorf("held slots = %d, want %d", got, slots)
	}

	gate.open()
	wg.Wait()
	close(done)
	for ok := range done {
		if !ok {
			t.Error("Correct = false, want true for every call")
		}
	}
	if got := gate.peakInFlight(); got != slots {
		t.Errorf("peak concurrent requests = %d, want %d", got, slots)
	}
	if got := fake.Requests(); got != calls {
		t.Errorf("valhalla requests = %d, want %d", got, calls)
	}
	if got := len(correctSlots); got != 0 {
		t.Errorf("held slots afterwards = %d, want 0", got)
	}
}

func TestCorrectSkipsWhenNoSlotFrees(t *testing.T) {
	lower(t, &correctSlots, make(chan struct{}, 1))
	lower(t, &slotWait, 50*time.Millisecond)
	fake := useFake(t, heightByIndex)
	correctSlots <- struct{}{}
	res := parse(t, gpxDoc(pointCount, false))
	before := *res
	var log recorded

	start := time.Now()
	ok := Correct(context.Background(), log.logger(), res)
	elapsed := time.Since(start)

	if ok {
		t.Fatal("Correct = true, want false when every slot is held")
	}
	if elapsed < 50*time.Millisecond || elapsed > 2*time.Second {
		t.Errorf("Correct took %v, want about slotWait", elapsed)
	}
	if res.ElevationGain != before.ElevationGain || res.ElevationLoss != before.ElevationLoss ||
		res.HasElevation || res.DEMElevation {
		t.Errorf("result changed: gain %v loss %v has %v dem %v", res.ElevationGain, res.ElevationLoss, res.HasElevation, res.DEMElevation)
	}
	if got := fake.Requests(); got != 0 {
		t.Errorf("valhalla requests = %d, want 0", got)
	}
	if got := len(correctSlots); got != 1 {
		t.Errorf("held slots = %d, want 1: a skipped call must not free a slot it did not take", got)
	}
	out := log.lines.String()
	if got := strings.Count(out, "dem correction skipped"); got != 1 {
		t.Errorf("skip lines = %d, want 1: %q", got, out)
	}
	if !strings.Contains(out, "level=WARN") {
		t.Errorf("skip not logged at warn level: %q", out)
	}
	for _, coordinate := range []string{"47.00", "11.000"} {
		if strings.Contains(out, coordinate) {
			t.Errorf("log contains coordinate %q: %q", coordinate, out)
		}
	}
}

func TestApplyBoundedSkipsWhenNoSlotFrees(t *testing.T) {
	lower(t, &correctSlots, make(chan struct{}, 1))
	lower(t, &slotWait, 50*time.Millisecond)
	fake := useFake(t, heightByIndex)
	correctSlots <- struct{}{}
	res := parse(t, gpxDoc(pointCount, false))

	err := ApplyBounded(context.Background(), res)

	if !errors.Is(err, slot.ErrNoSlot) {
		t.Fatalf("ApplyBounded = %v, want slot.ErrNoSlot", err)
	}
	if res.HasElevation || res.DEMElevation {
		t.Errorf("result changed: has %v dem %v", res.HasElevation, res.DEMElevation)
	}
	if got := fake.Requests(); got != 0 {
		t.Errorf("valhalla requests = %d, want 0", got)
	}
	if got := len(correctSlots); got != 1 {
		t.Errorf("held slots = %d, want 1: a skipped call must not free a slot it did not take", got)
	}
}

func TestCorrectStopsWaitingWhenTheDeadlineEnds(t *testing.T) {
	cases := []struct {
		name  string
		setup func(t *testing.T) (context.Context, context.CancelFunc)
	}{
		{"caller context ends", func(t *testing.T) (context.Context, context.CancelFunc) {
			return context.WithTimeout(context.Background(), 50*time.Millisecond)
		}},
		{"total deadline passes", func(t *testing.T) (context.Context, context.CancelFunc) {
			lower(t, &totalTimeout, 50*time.Millisecond)
			return context.WithCancel(context.Background())
		}},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			lower(t, &correctSlots, make(chan struct{}, 1))
			lower(t, &slotWait, 10*time.Second)
			fake := useFake(t, heightByIndex)
			correctSlots <- struct{}{}
			ctx, cancel := c.setup(t)
			defer cancel()
			res := parse(t, gpxDoc(pointCount, false))
			before := *res

			start := time.Now()
			ok := Correct(ctx, quietLogger(), res)
			elapsed := time.Since(start)

			if ok {
				t.Fatal("Correct = true, want false")
			}
			if elapsed > 2*time.Second {
				t.Errorf("Correct waited %v, want it to stop with the deadline", elapsed)
			}
			if res.ElevationGain != before.ElevationGain || res.ElevationLoss != before.ElevationLoss ||
				res.HasElevation || res.DEMElevation {
				t.Errorf("result changed: gain %v loss %v has %v dem %v", res.ElevationGain, res.ElevationLoss, res.HasElevation, res.DEMElevation)
			}
			if got := fake.Requests(); got != 0 {
				t.Errorf("valhalla requests = %d, want 0", got)
			}
			if got := len(correctSlots); got != 1 {
				t.Errorf("held slots = %d, want 1", got)
			}
		})
	}
}

// TestCorrectReleasesItsSlotOnEveryPath runs two corrections in a row through
// a single slot. A leaked slot turns the second call into a quick busy skip.
func TestCorrectReleasesItsSlotOnEveryPath(t *testing.T) {
	cases := []struct {
		name  string
		setup func(t *testing.T) *demtest.Fake
		want  bool
	}{
		{"success", func(t *testing.T) *demtest.Fake { return useFake(t, heightByIndex) }, true},
		{"status 500", func(t *testing.T) *demtest.Fake { return useFake(t, heightByIndex).Status(500, "boom") }, false},
		{"hangs past the total deadline", func(t *testing.T) *demtest.Fake {
			lower(t, &totalTimeout, 100*time.Millisecond)
			return useFake(t, heightByIndex).Hang()
		}, false},
		{"unusable heights", func(t *testing.T) *demtest.Fake {
			return useFake(t, func(int, float64, float64) *float64 {
				h := 100.0
				return &h
			})
		}, false},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			lower(t, &correctSlots, make(chan struct{}, 1))
			lower(t, &slotWait, 100*time.Millisecond)
			fake := c.setup(t)

			for call := 1; call <= 2; call++ {
				if got := Correct(context.Background(), quietLogger(), parse(t, gpxDoc(pointCount, false))); got != c.want {
					t.Errorf("call %d: Correct = %v, want %v", call, got, c.want)
				}
				if got := len(correctSlots); got != 0 {
					t.Errorf("call %d: held slots = %d, want 0", call, got)
				}
			}
			if got := fake.Requests(); got != 2 {
				t.Errorf("valhalla requests = %d, want 2", got)
			}
		})
	}
}
func gpxDocHeights(n int, h func(i int) float64) []byte {
	var b strings.Builder
	b.WriteString(`<gpx><trk><trkseg>`)
	for i := 0; i < n; i++ {
		fmt.Fprintf(&b, `<trkpt lat="%.3f" lon="11.000"><ele>%g</ele></trkpt>`, 47+float64(i)/1000, h(i))
	}
	b.WriteString(`</trkseg></trk></gpx>`)
	return []byte(b.String())
}

func TestApplyCorrectsFileWithElevation(t *testing.T) {
	terrain := func(i int) float64 { return 100 + float64(i)*20 }
	fake := useFake(t, func(i int, _, _ float64) *float64 {
		h := terrain(i)
		return &h
	})
	res := parse(t, gpxDoc(pointCount, true))
	want := parse(t, gpxDocHeights(pointCount, terrain))
	if !res.HasElevation || res.DEMElevation {
		t.Fatalf("the file must start with its own heights, HasElevation/DEMElevation = %v/%v", res.HasElevation, res.DEMElevation)
	}
	if res.ElevationGain == want.ElevationGain {
		t.Fatal("the fixture's own gain must differ from the terrain gain")
	}

	if err := Apply(context.Background(), res); err != nil {
		t.Fatalf("Apply = %v, want nil", err)
	}
	if !res.HasElevation || !res.DEMElevation {
		t.Errorf("HasElevation/DEMElevation = %v/%v, want true/true", res.HasElevation, res.DEMElevation)
	}
	if res.ElevationGain != want.ElevationGain || res.ElevationLoss != want.ElevationLoss {
		t.Errorf("gain/loss = %v/%v, want %v/%v", res.ElevationGain, res.ElevationLoss, want.ElevationGain, want.ElevationLoss)
	}
	if got := fake.Requests(); got != 1 {
		t.Errorf("valhalla requests = %d, want 1", got)
	}
}

func TestApplyStopsAtTotalTimeout(t *testing.T) {
	lower(t, &totalTimeout, 200*time.Millisecond)
	lower(t, &requestTimeout, 100*time.Millisecond)
	useFake(t, heightByIndex).Hang()
	res := parse(t, gpxDoc(pointCount, true))
	before := *res

	start := time.Now()
	err := Apply(context.Background(), res)
	elapsed := time.Since(start)

	if err == nil {
		t.Fatal("Apply = nil, want an error against a hanging Valhalla")
	}
	if elapsed > time.Second {
		t.Errorf("Apply took %v, want it bounded below one second", elapsed)
	}
	if res.ElevationGain != before.ElevationGain || res.ElevationLoss != before.ElevationLoss ||
		res.HasElevation != before.HasElevation || res.DEMElevation != before.DEMElevation {
		t.Errorf("result changed: gain %v loss %v has %v dem %v", res.ElevationGain, res.ElevationLoss, res.HasElevation, res.DEMElevation)
	}
}

func TestApplyWithoutConfiguration(t *testing.T) {
	fake := demtest.NewFake(t, heightByIndex)
	unset(t, "PUBLIC_VALHALLA_URL")
	t.Setenv("VALHALLA_URL", "")

	err := Apply(context.Background(), parse(t, gpxDoc(pointCount, false)))
	if !errors.Is(err, ErrNotConfigured) {
		t.Errorf("Apply = %v, want ErrNotConfigured", err)
	}
	if got := fake.Requests(); got != 0 {
		t.Errorf("valhalla requests = %d, want 0", got)
	}
}

func TestApplyWithoutPoints(t *testing.T) {
	useFake(t, heightByIndex)
	if err := Apply(context.Background(), nil); !errors.Is(err, ErrNoPoints) {
		t.Errorf("Apply(nil) = %v, want ErrNoPoints", err)
	}
}

func TestApplyRejectsIdenticalHeights(t *testing.T) {
	useFake(t, func(int, float64, float64) *float64 {
		h := 250.0
		return &h
	})
	res := parse(t, gpxDoc(pointCount, false))
	before := *res

	err := Apply(context.Background(), res)
	if !errors.Is(err, ErrNoUsableHeights) {
		t.Fatalf("Apply = %v, want ErrNoUsableHeights", err)
	}
	if res.HasElevation || res.DEMElevation || res.ElevationGain != before.ElevationGain {
		t.Errorf("result changed: gain %v has %v dem %v", res.ElevationGain, res.HasElevation, res.DEMElevation)
	}
}

// TestApplyAgainstRealValhalla runs only with WANDERER_TEST_VALHALLA_URL set. It
// asserts structure, not heights, because terrain data changes.
func TestApplyAgainstRealValhalla(t *testing.T) {
	url := os.Getenv("WANDERER_TEST_VALHALLA_URL")
	if url == "" {
		t.Skip("WANDERER_TEST_VALHALLA_URL is not set")
	}
	t.Setenv("VALHALLA_URL", url)
	doc := `<gpx><trk><trkseg>` +
		`<trkpt lat="47.27" lon="11.39"/><trkpt lat="47.28" lon="11.40"/><trkpt lat="47.29" lon="11.41"/>` +
		`</trkseg></trk></gpx>`
	res := parse(t, []byte(doc))

	if err := Apply(context.Background(), res); err != nil {
		t.Fatalf("Apply = %v, want nil", err)
	}
	if !res.DEMElevation {
		t.Error("DEMElevation = false, want true")
	}
	for name, v := range map[string]float64{"gain": res.ElevationGain, "loss": res.ElevationLoss} {
		if math.IsNaN(v) || math.IsInf(v, 0) {
			t.Errorf("%s = %v, want a finite number", name, v)
		}
	}
}
