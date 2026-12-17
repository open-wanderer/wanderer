package gpxsave_test

import (
	"bytes"
	"errors"
	"fmt"
	"math"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"unicode/utf8"

	"pocketbase/gpx"
	"pocketbase/util"
)

func TestCreateMeasuresGpx(t *testing.T) {
	f := newGpxSaveFixture(t)
	input := corpusInput(t, "01-two-point-segment")

	rec := gpxRequest(t, f.handler, f.user, http.MethodPost, "/api/collections/trails/records",
		map[string]string{"name": "Two Point", "author": f.actor.Id}, "Two Point.gpx", input)
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
	}
	t.Logf("200 body: %s", rec.Body.String())
	body := decodeBody(t, rec)

	if got, want := body["distance"].(float64), 134.59240148587796; math.Abs(got-want) > 1e-6 {
		t.Errorf("distance = %v, want %v", got, want)
	}
	if got := body["duration"].(float64); got != 0 {
		t.Errorf("duration = %v, want 0", got)
	}

	res, err := gpx.Parse(bytes.NewReader(input), 25<<20, "")
	if err != nil {
		t.Fatal(err)
	}
	wantPolyline, err := res.Polyline()
	if err != nil {
		t.Fatal(err)
	}
	if got := body["polyline"].(string); got != wantPolyline {
		t.Errorf("polyline = %q, want %q", got, wantPolyline)
	}

	for key, want := range map[string]float64{"min_lat": 47, "max_lat": 47.001, "min_lon": 11, "max_lon": 11.001} {
		if got := body[key].(float64); got != want {
			t.Errorf("%s = %v, want %v", key, got, want)
		}
	}
	if got, want := body["bounding_box_diagonal"].(float64), util.HaversineDistance(47, 11, 47.001, 11.001); got != want {
		t.Errorf("bounding_box_diagonal = %v, want %v", got, want)
	}

	raw := rec.Body.String()
	for _, key := range []string{"__gpx_parsed", "__gpx_derived"} {
		if strings.Contains(raw, key) {
			t.Errorf("response leaks %s", key)
		}
	}
}

func TestTimelessGpxKeepsClientDuration(t *testing.T) {
	t.Run("timeless file keeps the sent duration", func(t *testing.T) {
		f := newGpxSaveFixture(t)
		body := createTrail(t, f, map[string]string{"name": "Planned", "duration": "5400"}, "blob", minimalGpx("", false))
		if got := num(t, body, "duration"); got != 5400 {
			t.Errorf("response duration = %v, want the client's 5400", got)
		}
		if got := num(t, body, "distance"); got <= 0 {
			t.Errorf("distance = %v, want the server-measured value", got)
		}
		stored, err := f.app.FindRecordById("trails", body["id"].(string))
		if err != nil {
			t.Fatal(err)
		}
		if got := stored.GetFloat("duration"); got != 5400 {
			t.Errorf("stored duration = %v, want 5400", got)
		}
	})

	t.Run("a timed file still wins", func(t *testing.T) {
		f := newGpxSaveFixture(t)
		body := createTrail(t, f, map[string]string{"name": "Timed", "duration": "5400"}, "blob", corpusInput(t, "10-realistic-track"))
		if got := num(t, body, "duration"); got != 3432 {
			t.Errorf("duration = %v, want the file's 3432", got)
		}
	})
}

// TestUnmeasuredFieldsOnUpdate: a replacement file that
// cannot measure duration, gain or loss stores what the same request sent, else 0,
// never the previous track's value.
func TestUnmeasuredFieldsOnUpdate(t *testing.T) {
	fixture := corpusInput(t, "10-realistic-track")
	measured := func(input []byte) *gpx.Result {
		res, err := gpx.Parse(bytes.NewReader(input), 25<<20, "")
		if err != nil {
			t.Fatal(err)
		}
		return res
	}
	fixtureResult := measured(fixture)
	timelessWithEle := minimalGpx("", true)
	timelessResult := measured(timelessWithEle)
	if !timelessResult.HasElevation || timelessResult.DurationMs != 0 {
		t.Fatalf("setup: minimalGpx(\"\", true) must carry elevation and no time, got HasElevation=%v DurationMs=%d", timelessResult.HasElevation, timelessResult.DurationMs)
	}

	// update creates a trail from fixture 10, applies one PATCH and returns the
	// response body and the reloaded record's values.
	update := func(t *testing.T, fields map[string]string, content []byte, times int) (map[string]any, map[string]float64) {
		t.Helper()
		f := newGpxSaveFixture(t)
		created := createTrail(t, f, map[string]string{"name": "Replaced"}, "blob", fixture)
		if num(t, created, "duration") != 3432 || num(t, created, "elevation_gain") <= 0 || num(t, created, "elevation_loss") <= 0 {
			t.Fatalf("setup: created trail has duration/gain/loss %v/%v/%v", created["duration"], created["elevation_gain"], created["elevation_loss"])
		}
		id := created["id"].(string)
		var body map[string]any
		for i := 0; i < times; i++ {
			rec := patchTrail(t, f, id, fields, "blob", content)
			if rec.Code != http.StatusOK {
				t.Fatalf("update %d: status %d, body %s", i, rec.Code, rec.Body.String())
			}
			body = decodeBody(t, rec)
		}
		stored, err := f.app.FindRecordById("trails", id)
		if err != nil {
			t.Fatal(err)
		}
		return body, map[string]float64{
			"duration":       stored.GetFloat("duration"),
			"elevation_gain": stored.GetFloat("elevation_gain"),
			"elevation_loss": stored.GetFloat("elevation_loss"),
		}
	}
	expect := func(t *testing.T, body map[string]any, stored map[string]float64, want map[string]float64) {
		t.Helper()
		for key, w := range want {
			if got := num(t, body, key); !closeTo(got, w, 1e-6) {
				t.Errorf("response %s = %v, want %v", key, got, w)
			}
			if got := stored[key]; !closeTo(got, w, 1e-6) {
				t.Errorf("stored %s = %v, want %v", key, got, w)
			}
		}
	}

	t.Run("timeless file resets an unsent duration", func(t *testing.T) {
		for _, times := range []int{1, 2} {
			body, stored := update(t, map[string]string{}, timelessWithEle, times)
			expect(t, body, stored, map[string]float64{
				"duration":       0,
				"elevation_gain": timelessResult.ElevationGain,
				"elevation_loss": timelessResult.ElevationLoss,
			})
		}
	})

	t.Run("timeless file keeps a sent duration", func(t *testing.T) {
		for _, times := range []int{1, 2} {
			body, stored := update(t, map[string]string{"duration": "6000"}, timelessWithEle, times)
			expect(t, body, stored, map[string]float64{"duration": 6000})
		}
	})

	t.Run("elevation-less file resets unsent gain and loss", func(t *testing.T) {
		body, stored := update(t, map[string]string{}, minimalGpx("", false), 1)
		expect(t, body, stored, map[string]float64{"duration": 0, "elevation_gain": 0, "elevation_loss": 0})
	})

	t.Run("elevation-less file keeps sent gain and loss", func(t *testing.T) {
		body, stored := update(t, map[string]string{"duration": "6000", "elevation_gain": "321.5", "elevation_loss": "123.5"}, minimalGpx("", false), 1)
		expect(t, body, stored, map[string]float64{"duration": 6000, "elevation_gain": 321.5, "elevation_loss": 123.5})
	})

	t.Run("a modifier counts as sent", func(t *testing.T) {
		body, stored := update(t, map[string]string{"duration+": "60"}, minimalGpx("", false), 1)
		expect(t, body, stored, map[string]float64{"duration": 3492})
	})

	t.Run("a measured file still wins", func(t *testing.T) {
		// The trail was created from fixture, and resending the same bytes
		// leaves gpx alone, so the replacement differs by a trailing newline.
		replacement := append(append([]byte(nil), fixture...), '\n')
		body, stored := update(t, map[string]string{"duration": "1", "elevation_gain": "1", "elevation_loss": "1"}, replacement, 1)
		expect(t, body, stored, map[string]float64{
			"duration":       3432,
			"elevation_gain": fixtureResult.ElevationGain,
			"elevation_loss": fixtureResult.ElevationLoss,
		})
	})
}

func TestCreateRejectsTruncatedGpx(t *testing.T) {
	f := newGpxSaveFixture(t)
	input := corpusInput(t, "01-two-point-segment")
	before, err := f.app.CountRecords("trails")
	if err != nil {
		t.Fatal(err)
	}

	rec := gpxRequest(t, f.handler, f.user, http.MethodPost, "/api/collections/trails/records",
		map[string]string{"name": "Truncated", "author": f.actor.Id}, "Two Point.gpx", input[:len(input)/2])
	t.Logf("400 body: %s", rec.Body.String())
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
	}

	data, _ := decodeBody(t, rec)["data"].(map[string]any)
	field, _ := data["gpx"].(map[string]any)
	if got := field["code"]; got != "validation_gpx_truncated" {
		t.Errorf("data.gpx.code = %v, want validation_gpx_truncated", got)
	}

	after, err := f.app.CountRecords("trails")
	if err != nil {
		t.Fatal(err)
	}
	if after != before {
		t.Errorf("trails count %d -> %d, want unchanged", before, after)
	}
}

const trailsPath = "/api/collections/trails/records"

func closeTo(got, want, tolerance float64) bool { return math.Abs(got-want) <= tolerance }

// createTrail posts a trail and requires a 200, returning the decoded body.
func createTrail(t *testing.T, f gpxSaveFixture, fields map[string]string, filename string, content []byte) map[string]any {
	t.Helper()
	if _, ok := fields["author"]; !ok {
		fields["author"] = f.actor.Id
	}
	rec := gpxRequest(t, f.handler, f.user, http.MethodPost, trailsPath, fields, filename, content)
	if rec.Code != http.StatusOK {
		t.Fatalf("create: status %d, body %s", rec.Code, rec.Body.String())
	}
	return decodeBody(t, rec)
}

func patchTrail(t *testing.T, f gpxSaveFixture, id string, fields map[string]string, filename string, content []byte) *httptest.ResponseRecorder {
	t.Helper()
	return gpxRequest(t, f.handler, f.user, http.MethodPatch, trailsPath+"/"+id, fields, filename, content)
}

func polylineOf(t *testing.T, input []byte) string {
	t.Helper()
	res, err := gpx.Parse(bytes.NewReader(input), 25<<20, "")
	if err != nil {
		t.Fatal(err)
	}
	encoded, err := res.Polyline()
	if err != nil {
		t.Fatal(err)
	}
	return encoded
}

// TestCorpusTrailCreate is the HTTP-level parity oracle: every corpus file
// uploaded bare saves with the values the TS and Dart suites assert.
func TestCorpusTrailCreate(t *testing.T) {
	f := newGpxSaveFixture(t)
	var withElevation, withoutElevation int

	for _, fx := range loadCorpusFixtures(t) {
		t.Run(fx.dir, func(t *testing.T) {
			res, err := gpx.Parse(bytes.NewReader(fx.input), 25<<20, "")
			noTrack := errors.Is(err, gpx.ErrNoTrack)
			if err != nil && !noTrack {
				t.Fatal(err)
			}
			fields := map[string]string{
				"elevation_gain": "111.5",
				"elevation_loss": "222.5",
			}
			if noTrack {
				// Without a Result there is no name to fall back on, so the
				// client has to send one.
				fields["name"] = "No track"
			}
			body := createTrail(t, f, fields, "blob", fx.input)

			// A file without a measured point has no Result, so the server has
			// no name or start point to read and saves every measured field
			// as zero.
			if noTrack {
				for _, key := range []string{"distance", "duration", "elevation_gain", "elevation_loss"} {
					if got := num(t, body, key); got != 0 {
						t.Errorf("%s = %v, want 0", key, got)
					}
				}
				if got := body["polyline"]; got != "" {
					t.Errorf("polyline = %q, want none", got)
				}
				return
			}

			want := fx.trail
			if want.Name == nil {
				t.Fatal("corpus name is null, the oracle needs a name")
			}
			if got := body["name"]; got != *want.Name {
				t.Errorf("name = %q, want %q", got, *want.Name)
			}
			if got := num(t, body, "lat"); got != want.Lat {
				t.Errorf("lat = %v, want %v", got, want.Lat)
			}
			if got := num(t, body, "lon"); got != want.Lon {
				t.Errorf("lon = %v, want %v", got, want.Lon)
			}
			wantDate := ""
			if want.Date != nil {
				wantDate = *want.Date
			}
			if got := datePrefix(body); got != wantDate {
				t.Errorf("date = %q, want %q", got, wantDate)
			}
			if got := num(t, body, "distance"); !closeTo(got, want.Distance, 1e-6) {
				t.Errorf("distance = %v, want %v", got, want.Distance)
			}
			if got := num(t, body, "duration"); got != want.Duration {
				t.Errorf("duration = %v, want %v", got, want.Duration)
			}
			for key, w := range map[string]float64{
				"min_lat": want.MinLat, "max_lat": want.MaxLat, "min_lon": want.MinLon, "max_lon": want.MaxLon,
			} {
				if got := num(t, body, key); got != w {
					t.Errorf("%s = %v, want %v", key, got, w)
				}
			}
			if got, w := body["polyline"], polylineOf(t, fx.input); got != w {
				t.Errorf("polyline = %q, want %q", got, w)
			}

			wantGain, wantLoss := 111.5, 222.5
			if res.HasElevation {
				withElevation++
				wantGain, wantLoss = want.ElevationGain, want.ElevationLoss
			} else {
				withoutElevation++
			}
			if got := num(t, body, "elevation_gain"); !closeTo(got, wantGain, 1e-6) {
				t.Errorf("elevation_gain = %v, want %v (HasElevation %v)", got, wantGain, res.HasElevation)
			}
			if got := num(t, body, "elevation_loss"); !closeTo(got, wantLoss, 1e-6) {
				t.Errorf("elevation_loss = %v, want %v (HasElevation %v)", got, wantLoss, res.HasElevation)
			}
		})
	}

	if withElevation == 0 || withoutElevation == 0 {
		t.Fatalf("HasElevation branches: true %d, false %d, the corpus must exercise both", withElevation, withoutElevation)
	}
	t.Logf("HasElevation true: %d fixtures, false: %d fixtures", withElevation, withoutElevation)
}

func TestClientValuesWin(t *testing.T) {
	f := newGpxSaveFixture(t)
	input := corpusInput(t, "10-realistic-track")

	t.Run("name date and start", func(t *testing.T) {
		body := createTrail(t, f, map[string]string{
			"name": "Mine", "date": "2020-02-02", "lat": "1.5", "lon": "2.5",
		}, "blob", input)
		if body["name"] != "Mine" {
			t.Errorf("name = %v, want Mine", body["name"])
		}
		if got := datePrefix(body); got != "2020-02-02" {
			t.Errorf("date = %q, want 2020-02-02", got)
		}
		if num(t, body, "lat") != 1.5 || num(t, body, "lon") != 2.5 {
			t.Errorf("start = %v,%v, want 1.5,2.5", body["lat"], body["lon"])
		}
		if got := num(t, body, "min_lat"); got == 1.5 {
			t.Error("geometry must still come from the file, not the client start")
		}
	})

	t.Run("one non-zero coordinate keeps the start", func(t *testing.T) {
		body := createTrail(t, f, map[string]string{"name": "Half", "lat": "5", "lon": "0"}, "blob", input)
		if num(t, body, "lat") != 5 || num(t, body, "lon") != 0 {
			t.Errorf("start = %v,%v, want 5,0", body["lat"], body["lon"])
		}
	})
}

func TestFallbackNameFill(t *testing.T) {
	f := newGpxSaveFixture(t)
	unnamed := minimalGpx("", false)

	t.Run("file name becomes the name", func(t *testing.T) {
		body := createTrail(t, f, map[string]string{}, "Morning Hike.gpx", unnamed)
		if body["name"] != "Morning Hike" {
			t.Errorf("name = %q, want Morning Hike", body["name"])
		}
	})

	t.Run("blob gives no name and fails validation", func(t *testing.T) {
		before := trailCount(t, f.app)
		rec := gpxRequest(t, f.handler, f.user, http.MethodPost, trailsPath,
			map[string]string{"author": f.actor.Id}, "blob", unnamed)
		if rec.Code != http.StatusBadRequest {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		if got := fieldCode(t, rec, "name"); got != "validation_required" {
			t.Errorf("data.name.code = %q, want validation_required", got)
		}
		if after := trailCount(t, f.app); after != before {
			t.Errorf("trails count %d -> %d, want unchanged", before, after)
		}
	})
}

func TestDerivedNameIsCutByRunes(t *testing.T) {
	f := newGpxSaveFixture(t)
	input := minimalGpx(strings.Repeat("ä", 6000), false)

	body := createTrail(t, f, map[string]string{}, "blob", input)
	name, _ := body["name"].(string)
	if n := utf8.RuneCountInString(name); n != 5000 {
		t.Errorf("name has %d runes, want 5000", n)
	}
	if !utf8.ValidString(name) {
		t.Error("name is not valid UTF-8")
	}
}

func TestMovingDurationUntouched(t *testing.T) {
	f := newGpxSaveFixture(t)
	body := createTrail(t, f, map[string]string{"moving_duration": "777"}, "blob", corpusInput(t, "10-realistic-track"))
	if got := num(t, body, "moving_duration"); got != 777 {
		t.Errorf("moving_duration = %v, want the client's 777", got)
	}
	if got := num(t, body, "duration"); got != 3432 {
		t.Errorf("duration = %v, want the file's 3432", got)
	}
}

func TestNoElevationKeepsClientGainLoss(t *testing.T) {
	f := newGpxSaveFixture(t)
	body := createTrail(t, f, map[string]string{"elevation_gain": "111.5", "elevation_loss": "222.5"}, "blob", minimalGpx("Flat", false))
	if num(t, body, "elevation_gain") != 111.5 || num(t, body, "elevation_loss") != 222.5 {
		t.Errorf("gain/loss = %v/%v, want the client's 111.5/222.5", body["elevation_gain"], body["elevation_loss"])
	}
	if num(t, body, "distance") <= 0 {
		t.Error("distance must still be measured from the file")
	}
}

func TestMeasuredFileReplacesSentDistance(t *testing.T) {
	f := newGpxSaveFixture(t)
	input := corpusInput(t, "10-realistic-track")
	res, err := gpx.Parse(bytes.NewReader(input), 25<<20, "")
	if err != nil {
		t.Fatal(err)
	}

	body := createTrail(t, f, map[string]string{"distance": "1"}, "blob", input)

	if got := num(t, body, "distance"); !closeTo(got, res.Distance, 1e-6) || closeTo(got, 1, 1e-6) {
		t.Errorf("distance = %v, want the measured %v", got, res.Distance)
	}
	stored, err := f.app.FindRecordById("trails", body["id"].(string))
	if err != nil {
		t.Fatal(err)
	}
	if got := stored.GetFloat("distance"); !closeTo(got, res.Distance, 1e-6) {
		t.Errorf("stored distance = %v, want the measured %v", got, res.Distance)
	}
}

// Heights that exist but do not count as elevation leave the sent gain and
// loss alone, so the rule is the elevation rule and not the presence of <ele>.
func TestUnusableElevationKeepsClientGainLoss(t *testing.T) {
	const point = `<trkpt lat="%s" lon="8.000000">%s</trkpt>`
	build := func(heights ...string) []byte {
		lats := []string{"47.000000", "47.001000", "47.002000"}
		out := `<?xml version="1.0"?><gpx version="1.1" creator="t"><trk><name>Unusable heights</name><trkseg>`
		for i, h := range heights {
			out += fmt.Sprintf(point, lats[i], h)
		}
		return []byte(out + `</trkseg></trk></gpx>`)
	}
	ele := "<ele>500</ele>"

	for name, input := range map[string][]byte{
		"equal heights":                         build(ele, ele, ele),
		"heights on fewer than half the points": build(ele, "", ""),
	} {
		t.Run(name, func(t *testing.T) {
			res, err := gpx.Parse(bytes.NewReader(input), 25<<20, "")
			if err != nil {
				t.Fatal(err)
			}
			if res.HasElevation {
				t.Fatal("setup: the file must not count as having elevation")
			}

			f := newGpxSaveFixture(t)
			body := createTrail(t, f, map[string]string{"elevation_gain": "111.5", "elevation_loss": "222.5"}, "blob", input)

			if num(t, body, "elevation_gain") != 111.5 || num(t, body, "elevation_loss") != 222.5 {
				t.Errorf("gain/loss = %v/%v, want the client's 111.5/222.5", body["elevation_gain"], body["elevation_loss"])
			}
			if num(t, body, "distance") <= 0 {
				t.Error("distance must still be measured from the file")
			}
		})
	}
}

func TestEditorEmptyRoute(t *testing.T) {
	f := newGpxSaveFixture(t)
	empty := []byte("<gpx><trk><trkseg></trkseg></trk></gpx>")

	body := createTrail(t, f, map[string]string{
		"name": "Emptied", "lat": "47.5", "lon": "11.5",
		"distance": "9", "elevation_gain": "8", "elevation_loss": "7", "duration": "6", "moving_duration": "5",
	}, "blob", empty)

	for _, key := range []string{"distance", "elevation_gain", "elevation_loss", "duration", "bounding_box_diagonal"} {
		if got := num(t, body, key); got != 0 {
			t.Errorf("%s = %v, want 0", key, got)
		}
	}
	if got := num(t, body, "moving_duration"); got != 5 {
		t.Errorf("moving_duration = %v, want the client's 5", got)
	}
	if body["polyline"] != "" {
		t.Errorf("polyline = %q, want empty", body["polyline"])
	}
	if num(t, body, "min_lat") != 47.5 || num(t, body, "max_lat") != 47.5 ||
		num(t, body, "min_lon") != 11.5 || num(t, body, "max_lon") != 11.5 {
		t.Errorf("bbox = %v %v %v %v, want the record's lat/lon", body["min_lat"], body["max_lat"], body["min_lon"], body["max_lon"])
	}
}

func TestUpdateReplacesGpx(t *testing.T) {
	f := newGpxSaveFixture(t)
	first := corpusInput(t, "10-realistic-track")
	second := corpusInput(t, "04-switchback-scramble")

	created := createTrail(t, f, map[string]string{"name": "Keep", "lat": "1.5", "lon": "2.5"}, "blob", first)
	id := created["id"].(string)

	rec := patchTrail(t, f, id, map[string]string{}, "blob", second)
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
	}
	body := decodeBody(t, rec)

	res, err := gpx.Parse(bytes.NewReader(second), 25<<20, "")
	if err != nil {
		t.Fatal(err)
	}
	if got := num(t, body, "distance"); !closeTo(got, res.Distance, 1e-6) {
		t.Errorf("distance = %v, want %v", got, res.Distance)
	}
	if got, want := body["polyline"], polylineOf(t, second); got != want {
		t.Errorf("polyline = %q, want %q", got, want)
	}
	firstRes, err := gpx.Parse(bytes.NewReader(first), 25<<20, "")
	if err != nil {
		t.Fatal(err)
	}
	if firstRes.Start.Lat == res.Start.Lat && firstRes.Start.Lon == res.Start.Lon {
		t.Fatal("setup: both fixtures start at the same point, the test cannot tell the starts apart")
	}
	if body["name"] != "Keep" {
		t.Errorf("name = %v, want the stored Keep", body["name"])
	}
	// The request sent no lat or lon, so the start follows the new file.
	if got := num(t, body, "lat"); !closeTo(got, res.Start.Lat, 1e-9) {
		t.Errorf("lat = %v, want the new file's start %v", got, res.Start.Lat)
	}
	if got := num(t, body, "lon"); !closeTo(got, res.Start.Lon, 1e-9) {
		t.Errorf("lon = %v, want the new file's start %v", got, res.Start.Lon)
	}
	if got := num(t, body, "min_lat"); got != res.Bounds.MinLat {
		t.Errorf("min_lat = %v, want %v", got, res.Bounds.MinLat)
	}
}

// TestUpdateStartFollowsTheRequest: a replacement file moves
// lat and lon to its own start unless this request sent lat or lon.
func TestUpdateStartFollowsTheRequest(t *testing.T) {
	f := newGpxSaveFixture(t)
	first := corpusInput(t, "10-realistic-track")
	second := corpusInput(t, "04-switchback-scramble")

	firstRes, err := gpx.Parse(bytes.NewReader(first), 25<<20, "")
	if err != nil {
		t.Fatal(err)
	}
	secondRes, err := gpx.Parse(bytes.NewReader(second), 25<<20, "")
	if err != nil {
		t.Fatal(err)
	}
	if firstRes.Start.Lat == secondRes.Start.Lat && firstRes.Start.Lon == secondRes.Start.Lon {
		t.Fatal("setup: both fixtures start at the same point, the test cannot tell the starts apart")
	}

	create := func(t *testing.T, name string) map[string]any {
		t.Helper()
		return createTrail(t, f, map[string]string{"name": name}, "blob", first)
	}
	patch := func(t *testing.T, id string, fields map[string]string, filename string, content []byte) map[string]any {
		t.Helper()
		rec := patchTrail(t, f, id, fields, filename, content)
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		return decodeBody(t, rec)
	}

	t.Run("sent start is kept", func(t *testing.T) {
		id := create(t, "Sent start")["id"].(string)
		body := patch(t, id, map[string]string{"lat": "3.5", "lon": "4.5"}, "blob", second)
		if num(t, body, "lat") != 3.5 || num(t, body, "lon") != 4.5 {
			t.Errorf("start = %v,%v, want the sent 3.5,4.5", body["lat"], body["lon"])
		}
		if got := num(t, body, "min_lat"); got != secondRes.Bounds.MinLat {
			t.Errorf("min_lat = %v, want %v (geometry still from the file)", got, secondRes.Bounds.MinLat)
		}
	})

	t.Run("one sent coordinate keeps both", func(t *testing.T) {
		created := create(t, "Half sent")
		body := patch(t, created["id"].(string), map[string]string{"lat": "3.5"}, "blob", second)
		if num(t, body, "lat") != 3.5 {
			t.Errorf("lat = %v, want the sent 3.5", body["lat"])
		}
		if got, want := num(t, body, "lon"), num(t, created, "lon"); got != want {
			t.Errorf("lon = %v, want the stored %v (the file sets neither)", got, want)
		}
	})

	t.Run("sent 0, 0 counts as not sent", func(t *testing.T) {
		id := create(t, "Sent zero")["id"].(string)
		body := patch(t, id, map[string]string{"lat": "0", "lon": "0"}, "blob", second)
		if got := num(t, body, "lat"); !closeTo(got, secondRes.Start.Lat, 1e-9) {
			t.Errorf("lat = %v, want the new file's start %v", got, secondRes.Start.Lat)
		}
		if got := num(t, body, "lon"); !closeTo(got, secondRes.Start.Lon, 1e-9) {
			t.Errorf("lon = %v, want the new file's start %v", got, secondRes.Start.Lon)
		}
	})

	t.Run("no gpx part leaves the start", func(t *testing.T) {
		created := create(t, "No file")
		body := patch(t, created["id"].(string), map[string]string{"name": "Renamed"}, "", nil)
		if body["name"] != "Renamed" {
			t.Errorf("name = %v, want Renamed", body["name"])
		}
		if num(t, body, "lat") != num(t, created, "lat") || num(t, body, "lon") != num(t, created, "lon") {
			t.Errorf("start = %v,%v, want the created %v,%v", body["lat"], body["lon"], created["lat"], created["lon"])
		}
	})
}

func TestUpdateIsIdempotent(t *testing.T) {
	f := newGpxSaveFixture(t)
	input := corpusInput(t, "10-realistic-track")
	created := createTrail(t, f, map[string]string{"name": "Twice"}, "blob", input)
	id := created["id"].(string)

	keys := []string{"distance", "duration", "polyline", "min_lat", "max_lat", "min_lon", "max_lon", "bounding_box_diagonal"}
	var bodies [2]map[string]any
	for i := range bodies {
		rec := patchTrail(t, f, id, map[string]string{}, "blob", input)
		if rec.Code != http.StatusOK {
			t.Fatalf("update %d: status %d, body %s", i, rec.Code, rec.Body.String())
		}
		bodies[i] = decodeBody(t, rec)
	}
	for _, key := range keys {
		if bodies[0][key] != bodies[1][key] {
			t.Errorf("%s differs between two identical uploads: %v vs %v", key, bodies[0][key], bodies[1][key])
		}
	}

	rec := patchTrail(t, f, id, map[string]string{"distance": "5"}, "", nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
	}
	body := decodeBody(t, rec)
	if got := num(t, body, "distance"); got != 5 {
		t.Errorf("distance = %v, want the client's 5 (no gpx, no derivation)", got)
	}
	if body["polyline"] != bodies[1]["polyline"] {
		t.Error("an update that leaves gpx alone must not touch the polyline")
	}
}

func TestUnchangedGpxKeepsStoredValues(t *testing.T) {
	f := newGpxSaveFixture(t)
	input := corpusInput(t, "10-realistic-track")
	created := createTrail(t, f, map[string]string{"name": "Stored"}, "blob", input)
	id := created["id"].(string)

	rec := patchTrail(t, f, id, map[string]string{"distance": "5", "elevation_gain": "1234", "duration": "77"}, "", nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
	}
	stored := decodeBody(t, rec)

	rec = patchTrail(t, f, id, map[string]string{"name": "Renamed"}, "track.gpx", input)
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
	}
	body := decodeBody(t, rec)
	if body["name"] != "Renamed" {
		t.Errorf("name = %v, want Renamed", body["name"])
	}
	for key, want := range map[string]float64{"distance": 5, "elevation_gain": 1234, "duration": 77} {
		if got := num(t, body, key); got != want {
			t.Errorf("%s = %v, want the stored %v", key, got, want)
		}
	}
	if body["gpx"] != stored["gpx"] {
		t.Errorf("gpx = %v, want the stored file %v", body["gpx"], stored["gpx"])
	}
	if body["polyline"] != stored["polyline"] {
		t.Error("an unchanged gpx must not touch the polyline")
	}

	changed := append([]byte(nil), input...)
	changed = append(changed, '\n')
	rec = patchTrail(t, f, id, map[string]string{}, "track.gpx", changed)
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
	}
	body = decodeBody(t, rec)
	if got := num(t, body, "distance"); got == 5 {
		t.Error("a changed gpx must be measured again")
	}
	if body["gpx"] == stored["gpx"] {
		t.Error("a changed gpx must replace the stored file")
	}
}

func TestRemovalResetsGeometry(t *testing.T) {
	f := newGpxSaveFixture(t)
	created := createTrail(t, f, map[string]string{"name": "Removed", "lat": "47.5", "lon": "11.5"}, "blob", corpusInput(t, "10-realistic-track"))
	id := created["id"].(string)
	if created["polyline"] == "" {
		t.Fatal("setup: the created trail has no polyline")
	}

	rec := patchTrail(t, f, id, map[string]string{"gpx": ""}, "", nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
	}
	body := decodeBody(t, rec)

	if body["gpx"] != "" {
		t.Fatalf("gpx = %v, the removal did not clear the file", body["gpx"])
	}
	if body["polyline"] != "" {
		t.Errorf("polyline = %q, want empty", body["polyline"])
	}
	if num(t, body, "min_lat") != 47.5 || num(t, body, "max_lat") != 47.5 ||
		num(t, body, "min_lon") != 11.5 || num(t, body, "max_lon") != 11.5 {
		t.Errorf("bbox = %v %v %v %v, want the record's lat/lon", body["min_lat"], body["max_lat"], body["min_lon"], body["max_lon"])
	}
	if got := num(t, body, "bounding_box_diagonal"); got != 0 {
		t.Errorf("bounding_box_diagonal = %v, want 0", got)
	}
	for _, key := range []string{"distance", "elevation_gain", "elevation_loss", "duration"} {
		if body[key] != created[key] {
			t.Errorf("%s changed from %v to %v, removal leaves metrics untouched", key, created[key], body[key])
		}
	}
}
