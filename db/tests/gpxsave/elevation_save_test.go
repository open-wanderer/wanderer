package gpxsave_test

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"reflect"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"

	"pocketbase/gpx"
	"pocketbase/services/dem/demtest"
	"pocketbase/services/elevation"
)

// A save with the request-only field elevation_source stores the numbers, track
// and state the server measures; the gpx itself is never rewritten.

func storedGpxBytes(t *testing.T, f gpxSaveFixture, collection, id string) (name string, content []byte) {
	t.Helper()
	record, err := f.app.FindRecordById(collection, id)
	if err != nil {
		t.Fatal(err)
	}
	name = record.GetString("gpx")
	fsys, err := f.app.NewFilesystem()
	if err != nil {
		t.Fatal(err)
	}
	defer fsys.Close()
	reader, err := fsys.GetReader(record.BaseFilesPath() + "/" + name)
	if err != nil {
		t.Fatal(err)
	}
	defer reader.Close()
	content, err = io.ReadAll(reader)
	if err != nil {
		t.Fatal(err)
	}
	return name, content
}

// trackHeights returns the heights of the first feature of a track document.
func trackHeights(t *testing.T, doc map[string]any) []float64 {
	t.Helper()
	var out []float64
	var walk func(v any)
	walk = func(v any) {
		list, ok := v.([]any)
		if !ok {
			return
		}
		if len(list) >= 3 {
			if _, isNum := list[0].(float64); isNum {
				if h, ok := list[2].(float64); ok {
					out = append(out, h)
				}
				return
			}
		}
		for _, item := range list {
			walk(item)
		}
	}
	features, _ := doc["features"].([]any)
	for _, feature := range features {
		fm, _ := feature.(map[string]any)
		geometry, _ := fm["geometry"].(map[string]any)
		walk(geometry["coordinates"])
	}
	return out
}

// recordSnapshot holds everything a correction may change, including the
// storage keys of the track objects.
type recordSnapshot struct {
	Gain, Loss float64
	Track      string
	Version    int
	Dem, File  bool
	Updated    string
	Objects    []string
}

func takeSnapshot(t *testing.T, f gpxSaveFixture, collection, id string) recordSnapshot {
	t.Helper()
	record, err := f.app.FindRecordById(collection, id)
	if err != nil {
		t.Fatal(err)
	}
	return recordSnapshot{
		Gain:    record.GetFloat("elevation_gain"),
		Loss:    record.GetFloat("elevation_loss"),
		Track:   record.GetString("track"),
		Version: record.GetInt("track_version"),
		Dem:     record.GetBool("elevation_dem"),
		File:    record.GetBool("file_has_elevation"),
		Updated: record.GetString("updated"),
		Objects: trackObjects(t, f.app, collection, id),
	}
}

func requireUnchanged(t *testing.T, f gpxSaveFixture, collection, id string, before recordSnapshot) {
	t.Helper()
	if after := takeSnapshot(t, f, collection, id); !reflect.DeepEqual(before, after) {
		t.Errorf("record changed:\n before %+v\n after  %+v", before, after)
	}
}

func requireMessage(t *testing.T, rec *httptest.ResponseRecorder, status int, code string) {
	t.Helper()
	if rec.Code != status {
		t.Fatalf("status %d, want %d, body %s", rec.Code, status, rec.Body.String())
	}
	if code == "" {
		return
	}
	if got := decodeBody(t, rec)["message"]; got != code {
		t.Errorf("message = %v, want %s", got, code)
	}
}

func secondUser(t *testing.T, f gpxSaveFixture, name string) (user, actor *core.Record) {
	t.Helper()
	user = saveRecord(t, f.app, "users", map[string]any{
		"username": name, "password": "test-password", "email": name + "@example.com",
	})
	actor = saveRecord(t, f.app, "activitypub_actors", map[string]any{
		"username": name, "preferred_username": name, "domain": "example.com",
		"user": user.Id, "is_local": true, "public_key": "test-key",
		"iri": "https://example.com/" + name, "inbox": "https://example.com/" + name + "/inbox",
	})
	return user, actor
}

func remoteActor(t *testing.T, f gpxSaveFixture) *core.Record {
	t.Helper()
	return saveRecord(t, f.app, "activitypub_actors", map[string]any{
		"username": "far", "preferred_username": "far", "domain": "remote.example",
		"is_local": false, "public_key": "test-key",
		"iri": "https://remote.example/far", "inbox": "https://remote.example/far/inbox",
	})
}

func shareTrail(t *testing.T, f gpxSaveFixture, trailID string, actor *core.Record, permission string) {
	t.Helper()
	saveRecord(t, f.app, "trail_share", map[string]any{
		"trail": trailID, "actor": actor.Id, "permission": permission,
	})
}

// remoteTrail saves at model level, as federation ingest does.
func remoteTrail(t *testing.T, f gpxSaveFixture, author *core.Record, public bool) string {
	t.Helper()
	file, err := filesystem.NewFileFromBytes(minimalGpx("Far", true), "far.gpx")
	if err != nil {
		t.Fatal(err)
	}
	return saveRecord(t, f.app, "trails", map[string]any{
		"name": "Far", "author": author.Id, "public": public, "gpx": file,
	}).Id
}

// newCorrectableTrail creates the trail through the API so its track and state
// fields are stored.
func newCorrectableTrail(t *testing.T, f gpxSaveFixture, fields map[string]string) string {
	t.Helper()
	id, _ := createTrail(t, f, fields, "blob", minimalGpx("Walk", true))["id"].(string)
	return id
}

func summitLogOf(t *testing.T, f gpxSaveFixture, trailID string, author *core.Record) string {
	t.Helper()
	file, err := filesystem.NewFileFromBytes(minimalGpx("Log", true), "log.gpx")
	if err != nil {
		t.Fatal(err)
	}
	return saveRecord(t, f.app, "summit_logs", map[string]any{
		"trail": trailID, "author": author.Id, "date": "2024-01-01", "gpx": file,
	}).Id
}

// replaceGpx saves at model level, as a concurrent edit would.
func replaceGpx(t *testing.T, f gpxSaveFixture, collection, id string, content []byte) {
	t.Helper()
	record, err := f.app.FindRecordById(collection, id)
	if err != nil {
		t.Error(err)
		return
	}
	file, err := filesystem.NewFileFromBytes(content, "replaced.gpx")
	if err != nil {
		t.Error(err)
		return
	}
	record.Set("gpx", file)
	if err := f.app.Save(record); err != nil {
		t.Error(err)
	}
}

type slowCorrection struct {
	cancel func()
	done   chan struct{}
	rec    *httptest.ResponseRecorder
}

func startCorrection(t *testing.T, f gpxSaveFixture, id string) *slowCorrection {
	t.Helper()
	raw, err := json.Marshal(map[string]string{"elevation_source": "dem"})
	if err != nil {
		t.Fatal(err)
	}
	token, err := f.user.NewAuthToken()
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	request := httptest.NewRequest(http.MethodPatch, trailsPath+"/"+id, bytes.NewReader(raw)).WithContext(ctx)
	request.Header.Set("Content-Type", "application/json")
	request.Header.Set("Authorization", "Bearer "+token)
	s := &slowCorrection{cancel: cancel, done: make(chan struct{}), rec: httptest.NewRecorder()}
	go func() {
		defer close(s.done)
		f.handler.ServeHTTP(s.rec, request)
	}()
	return s
}

func waitForRequests(t *testing.T, fake *demtest.Fake, n int) {
	t.Helper()
	deadline := time.Now().Add(20 * time.Second)
	for fake.Requests() < n {
		if time.Now().After(deadline) {
			t.Fatalf("valhalla requests = %d, want %d before the deadline", fake.Requests(), n)
		}
		time.Sleep(10 * time.Millisecond)
	}
}

func requireStoredNumbers(t *testing.T, f gpxSaveFixture, collection, id string, gain, loss float64) {
	t.Helper()
	stored, err := f.app.FindRecordById(collection, id)
	if err != nil {
		t.Fatal(err)
	}
	if got := stored.GetFloat("elevation_gain"); got != gain {
		t.Errorf("stored gain = %v, want %v", got, gain)
	}
	if got := stored.GetFloat("elevation_loss"); got != loss {
		t.Errorf("stored loss = %v, want %v", got, loss)
	}
}

func requireTrack(t *testing.T, f gpxSaveFixture, collection, id, marker string, heights ...float64) {
	t.Helper()
	_, _, doc := storedTrack(t, f.app, collection, id)
	if doc == nil {
		t.Fatal("the track must be stored")
	}
	props, _ := doc["wanderer"].(map[string]any)
	if props["elevation"] != marker {
		t.Errorf("wanderer.elevation = %v, want %s", props["elevation"], marker)
	}
	got := trackHeights(t, doc)
	if len(got) != len(heights) {
		t.Fatalf("track heights = %v, want %v", got, heights)
	}
	for i := range heights {
		if got[i] != heights[i] {
			t.Errorf("track heights = %v, want %v", got, heights)
			break
		}
	}
}

func requireGpxUnchanged(t *testing.T, f gpxSaveFixture, collection, id, name string, content []byte) {
	t.Helper()
	afterName, afterBytes := storedGpxBytes(t, f, collection, id)
	if afterName != name {
		t.Errorf("gpx name %q -> %q, want unchanged", name, afterName)
	}
	if !bytes.Equal(afterBytes, content) {
		t.Error("the stored gpx bytes changed")
	}
}

func requireStoredName(t *testing.T, f gpxSaveFixture, id, want string) {
	t.Helper()
	stored, err := f.app.FindRecordById("trails", id)
	if err != nil {
		t.Fatal(err)
	}
	if got := stored.GetString("name"); got != want {
		t.Errorf("name = %q, want %q", got, want)
	}
}

func requireRequests(t *testing.T, fake *demtest.Fake, want int) {
	t.Helper()
	if got := fake.Requests(); got != want {
		t.Errorf("valhalla requests = %d, want %d", got, want)
	}
}

// terrainFake answers 100/160 for the two points of minimalGpx: gain 60, loss 0,
// where the file itself gives 30/0.
func terrainFake(t *testing.T) *demtest.Fake {
	t.Helper()
	fake := demtest.NewFake(t, func(i int, _, _ float64) *float64 {
		h := []float64{100, 160}[i]
		return &h
	})
	t.Setenv("VALHALLA_URL", fake.URL())
	return fake
}

func createWithSource(t *testing.T, f gpxSaveFixture, source, filename string, content []byte) *httptest.ResponseRecorder {
	t.Helper()
	fields := map[string]string{"author": f.actor.Id}
	if source != "" {
		fields["elevation_source"] = source
	}
	return gpxRequest(t, f.handler, f.user, http.MethodPost, trailsPath, fields, filename, content)
}

// saveWithSource always sends the elevation_source field, so "" is sent as an
// empty value.
func saveWithSource(t *testing.T, f gpxSaveFixture, auth *core.Record, collection, id, source string, extra map[string]string) *httptest.ResponseRecorder {
	t.Helper()
	fields := map[string]string{"elevation_source": source}
	for key, value := range extra {
		fields[key] = value
	}
	return gpxRequest(t, f.handler, auth, http.MethodPatch, "/api/collections/"+collection+"/records/"+id, fields, "", nil)
}

func requireStoredUpload(t *testing.T, f gpxSaveFixture, collection, id string, uploaded []byte) {
	t.Helper()
	if _, stored := storedGpxBytes(t, f, collection, id); !bytes.Equal(stored, uploaded) {
		t.Error("the stored gpx bytes differ from the uploaded bytes")
	}
}

// guardProbe records, from inside the write of a save, whether the record's
// guard and both shared slots could be taken at that moment.
type guardProbe struct {
	ran               bool
	guardErr, slotErr error
}

// probeGuardAndSlots probes the first update of id only. A guard it is granted
// is released at once, so a later save on the same app is not blocked.
func probeGuardAndSlots(t *testing.T, f gpxSaveFixture, id string) *guardProbe {
	t.Helper()
	p := &guardProbe{}
	f.app.OnRecordUpdate("trails").BindFunc(func(e *core.RecordEvent) error {
		if e.Record.Id != id || p.ran {
			return e.Next()
		}
		p.ran = true
		var release func()
		if release, p.guardErr = elevation.Acquire("trails/" + id); p.guardErr == nil {
			release()
		}
		first, err := elevation.Acquire("")
		if err == nil {
			var second func()
			if second, err = elevation.Acquire(""); err == nil {
				second()
			}
			first()
		}
		p.slotErr = err
		return e.Next()
	})
	return p
}

func requireGuardHeldSlotsFree(t *testing.T, p *guardProbe, id string) {
	t.Helper()
	if !p.ran {
		t.Fatal("the probe in the save never ran")
	}
	if p.guardErr != elevation.ErrInProgress {
		t.Errorf("Acquire for the record during the save = %v, want ErrInProgress", p.guardErr)
	}
	if p.slotErr != nil {
		t.Errorf("both shared slots during the save = %v, want both free", p.slotErr)
	}

	release, err := elevation.Acquire("trails/" + id)
	if err != nil {
		t.Fatalf("Acquire after the save = %v, want a free guard", err)
	}
	release()
	first, err := elevation.Acquire("")
	if err != nil {
		t.Fatalf("a slot stayed taken after the save: %v", err)
	}
	second, err := elevation.Acquire("")
	first()
	if err != nil {
		t.Fatalf("the second slot stayed taken after the save: %v", err)
	}
	second()
}

func TestElevationSaveTracer(t *testing.T) {
	f := newGpxSaveFixture(t)
	created := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Walk", true))
	id, _ := created["id"].(string)
	if got := num(t, created, "elevation_gain"); got != 30 {
		t.Fatalf("file gain = %v, want 30", got)
	}
	fake := terrainFake(t)
	gpxName, gpxBytes := storedGpxBytes(t, f, "trails", id)
	ref, err := gpx.Parse(bytes.NewReader(gpxWithHeights(100, 160)), 25<<20, "")
	if err != nil {
		t.Fatal(err)
	}

	measured := previewGpx(t, f, f.user, "?collection=trails", gpxBytes)
	if measured.Code != http.StatusOK {
		t.Fatalf("preview: status %d, body %s", measured.Code, measured.Body.String())
	}
	previewed := decodeBody(t, measured)
	wantGain, wantLoss := num(t, previewed, "elevation_gain"), num(t, previewed, "elevation_loss")
	if wantGain == 30 {
		t.Fatal("the preview must differ from the file's gain")
	}

	rec := patchTrail(t, f, id, map[string]string{"name": "Renamed", "elevation_source": "dem"}, "", nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("dem: status %d, body %s", rec.Code, rec.Body.String())
	}
	body := decodeBody(t, rec)
	if _, ok := body["elevation_source"]; ok {
		t.Error("the response must not carry elevation_source")
	}
	if gain, loss := num(t, body, "elevation_gain"), num(t, body, "elevation_loss"); gain != wantGain || loss != wantLoss {
		t.Errorf("answer gain/loss = %v/%v, want the preview's %v/%v", gain, loss, wantGain, wantLoss)
	}
	requireStoredName(t, f, id, "Renamed")
	requireStoredNumbers(t, f, "trails", id, wantGain, wantLoss)
	requireStoredNumbers(t, f, "trails", id, ref.ElevationGain, ref.ElevationLoss)
	if _, version, _ := storedTrack(t, f.app, "trails", id); version != gpx.GeoJSONVersion {
		t.Errorf("track_version = %d, want %d", version, gpx.GeoJSONVersion)
	}
	requireTrack(t, f, "trails", id, "dem", 100, 160)
	requireFlags(t, f, "trails", id, true, true)
	requireGpxUnchanged(t, f, "trails", id, gpxName, gpxBytes)
	if keys := trackObjects(t, f.app, "trails", id); len(keys) != 1 {
		t.Errorf("track objects = %v, want exactly one", keys)
	}
	requests := fake.Requests()
	if requests != 2 {
		t.Errorf("valhalla requests = %d, want 2 (the preview and the save)", requests)
	}

	fileMeasured := measureRequest(t, f.handler, f.user, "collection=trails", gpxBytes)
	if fileMeasured.Code != http.StatusOK {
		t.Fatalf("file preview: status %d, body %s", fileMeasured.Code, fileMeasured.Body.String())
	}
	fileBody := decodeBody(t, fileMeasured)
	fileGain, fileLoss := num(t, fileBody, "elevation_gain"), num(t, fileBody, "elevation_loss")
	if got := fake.Requests(); got != requests {
		t.Errorf("valhalla requests = %d, want %d: the file measurement never calls it", got, requests)
	}

	rec = patchTrail(t, f, id, map[string]string{"elevation_source": "file"}, "", nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("file: status %d, body %s", rec.Code, rec.Body.String())
	}
	body = decodeBody(t, rec)
	if gain, loss := num(t, body, "elevation_gain"), num(t, body, "elevation_loss"); gain != 30 || loss != 0 {
		t.Errorf("answer gain/loss = %v/%v, want 30/0", gain, loss)
	}
	requireStoredNumbers(t, f, "trails", id, fileGain, fileLoss)
	requireStoredNumbers(t, f, "trails", id, 30, 0)
	requireTrack(t, f, "trails", id, "file", 100, 130)
	requireFlags(t, f, "trails", id, false, true)
	requireGpxUnchanged(t, f, "trails", id, gpxName, gpxBytes)
	if keys := trackObjects(t, f.app, "trails", id); len(keys) != 1 {
		t.Errorf("track objects = %v, want exactly one", keys)
	}
	if got := fake.Requests(); got != requests {
		t.Errorf("valhalla requests = %d, want %d: the file direction never calls it", got, requests)
	}
}

func TestElevationSaveUpload(t *testing.T) {
	f := newGpxSaveFixture(t)

	t.Run("create dem with a file that has heights", func(t *testing.T) {
		fake := terrainFake(t)
		upload := minimalGpx("Walk", true)

		rec := createWithSource(t, f, "dem", "blob", upload)
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		body := decodeBody(t, rec)
		id, _ := body["id"].(string)
		if _, ok := body["elevation_source"]; ok {
			t.Error("the response must not carry elevation_source")
		}
		requireStoredNumbers(t, f, "trails", id, 60, 0)
		requireTrack(t, f, "trails", id, "dem", 100, 160)
		requireFlags(t, f, "trails", id, true, true)
		requireStoredUpload(t, f, "trails", id, upload)
		requireOneRequestOfTwoPoints(t, fake)
	})

	t.Run("create dem with a file without heights equals the automatic rule", func(t *testing.T) {
		terrainFake(t)
		upload := minimalGpx("Flat", false)

		auto := createTrail(t, f, map[string]string{}, "blob", upload)
		rec := createWithSource(t, f, "dem", "blob", upload)
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		id, _ := decodeBody(t, rec)["id"].(string)
		autoID, _ := auto["id"].(string)
		requireStoredNumbers(t, f, "trails", id, 60, 0)
		requireTrack(t, f, "trails", id, "dem", 100, 160)
		requireFlags(t, f, "trails", id, true, false)
		requireFlags(t, f, "trails", autoID, true, false)
		requireStoredNumbers(t, f, "trails", autoID, 60, 0)
		requireStoredUpload(t, f, "trails", id, upload)
	})

	t.Run("update with a new gpx and dem", func(t *testing.T) {
		created := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Walk", true))
		id, _ := created["id"].(string)
		fake := terrainFake(t)
		replacement := gpxWithHeights(50, 70)

		rec := patchTrail(t, f, id, map[string]string{"elevation_source": "dem"}, "blob", replacement)
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		requireStoredNumbers(t, f, "trails", id, 60, 0)
		requireTrack(t, f, "trails", id, "dem", 100, 160)
		requireFlags(t, f, "trails", id, true, true)
		requireStoredUpload(t, f, "trails", id, replacement)
		requireOneRequestOfTwoPoints(t, fake)

		// Without the field a new file's own numbers are stored. Resending
		// the same bytes would leave gpx alone, so this file differs by a
		// trailing newline.
		rec = patchTrail(t, f, id, map[string]string{}, "blob", append(append([]byte(nil), replacement...), '\n'))
		if rec.Code != http.StatusOK {
			t.Fatalf("plain: status %d, body %s", rec.Code, rec.Body.String())
		}
		requireStoredNumbers(t, f, "trails", id, 20, 0)
		requireTrack(t, f, "trails", id, "file", 50, 70)
		requireFlags(t, f, "trails", id, false, true)
		if got := fake.Requests(); got != 1 {
			t.Errorf("valhalla requests = %d, want 1: a plain save of a file with heights asks nobody", got)
		}
	})

	t.Run("create file with a file that has heights", func(t *testing.T) {
		fake := terrainFake(t)
		upload := minimalGpx("Walk", true)

		rec := createWithSource(t, f, "file", "blob", upload)
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		id, _ := decodeBody(t, rec)["id"].(string)
		requireStoredNumbers(t, f, "trails", id, 30, 0)
		requireTrack(t, f, "trails", id, "file", 100, 130)
		requireFlags(t, f, "trails", id, false, true)
		requireStoredUpload(t, f, "trails", id, upload)
		requireRequests(t, fake, 0)
	})

	t.Run("create file with a file without heights", func(t *testing.T) {
		fake := terrainFake(t)
		before := trailCount(t, f.app)

		rec := createWithSource(t, f, "file", "blob", minimalGpx("Flat", false))
		requireMessage(t, rec, http.StatusUnprocessableEntity, "no_file_heights")
		if after := trailCount(t, f.app); after != before {
			t.Errorf("trails %d -> %d, want nothing created", before, after)
		}
		requireRequests(t, fake, 0)
	})

	t.Run("summit log create with dem", func(t *testing.T) {
		terrainFake(t)
		trailID := newOwnedTrail(t, f)
		upload := minimalGpx("Log", true)

		rec := gpxRequest(t, f.handler, f.user, http.MethodPost, summitLogsPath, map[string]string{
			"trail": trailID, "author": f.actor.Id, "date": "2024-01-01", "elevation_source": "dem",
		}, "Log.gpx", upload)
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		id, _ := decodeBody(t, rec)["id"].(string)
		requireStoredNumbers(t, f, "summit_logs", id, 60, 0)
		requireTrack(t, f, "summit_logs", id, "dem", 100, 160)
		requireFlags(t, f, "summit_logs", id, true, true)
		requireStoredUpload(t, f, "summit_logs", id, upload)
	})
}

// A refused terrain step writes nothing, not even the other fields of the same
// request.
func TestElevationSaveRefusals(t *testing.T) {
	f := newGpxSaveFixture(t)
	flat := func(int, float64, float64) *float64 {
		h := 250.0
		return &h
	}
	cases := []struct {
		name   string
		setup  func(t *testing.T) *demtest.Fake
		status int
		code   string
	}{
		{"valhalla fails", func(t *testing.T) *demtest.Fake { return newMinimalFake(t).Status(500, "boom") }, http.StatusBadGateway, "terrain_failed"},
		{"wrong count", func(t *testing.T) *demtest.Fake { return newMinimalFake(t).WrongCount() }, http.StatusBadGateway, "terrain_failed"},
		{"oversized body", func(t *testing.T) *demtest.Fake { return newMinimalFake(t).OversizeBody(33 << 20) }, http.StatusBadGateway, "terrain_failed"},
		{"redirect", func(t *testing.T) *demtest.Fake {
			target := demtest.NewFake(t, flat)
			return newMinimalFake(t).RedirectTo(target.URL())
		}, http.StatusBadGateway, "terrain_failed"},
		{"not configured", func(t *testing.T) *demtest.Fake {
			fake := newMinimalFake(t)
			t.Setenv("VALHALLA_URL", "")
			return fake
		}, http.StatusServiceUnavailable, "terrain_unavailable"},
		{"all heights null", func(t *testing.T) *demtest.Fake {
			fake := demtest.NewFake(t, func(int, float64, float64) *float64 { return nil })
			t.Setenv("VALHALLA_URL", fake.URL())
			return fake
		}, http.StatusUnprocessableEntity, "no_terrain_data"},
		{"all heights identical", func(t *testing.T) *demtest.Fake {
			fake := demtest.NewFake(t, flat)
			t.Setenv("VALHALLA_URL", fake.URL())
			return fake
		}, http.StatusUnprocessableEntity, "no_terrain_data"},
	}
	for _, c := range cases {
		t.Run("update, "+c.name, func(t *testing.T) {
			id := newCorrectableTrail(t, f, map[string]string{})
			before := takeSnapshot(t, f, "trails", id)
			gpxName, gpxBytes := storedGpxBytes(t, f, "trails", id)
			fake := c.setup(t)

			rec := saveWithSource(t, f, f.user, "trails", id, "dem", map[string]string{"name": "Not stored"})
			requireMessage(t, rec, c.status, c.code)
			requireUnchanged(t, f, "trails", id, before)
			requireGpxUnchanged(t, f, "trails", id, gpxName, gpxBytes)
			stored, err := f.app.FindRecordById("trails", id)
			if err != nil {
				t.Fatal(err)
			}
			if got := stored.GetString("name"); got == "Not stored" {
				t.Error("the name of the refused request was stored")
			}
			if c.code == "terrain_unavailable" {
				requireRequests(t, fake, 0)
			}
		})
		t.Run("create, "+c.name, func(t *testing.T) {
			c.setup(t)
			before := trailCount(t, f.app)

			requireMessage(t, createWithSource(t, f, "dem", "blob", minimalGpx("Walk", true)), c.status, c.code)
			if after := trailCount(t, f.app); after != before {
				t.Errorf("trails %d -> %d, want nothing created", before, after)
			}
		})
	}

	t.Run("a file without heights has nothing to restore", func(t *testing.T) {
		fake := newMinimalFake(t)
		id, _ := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Flat", false))["id"].(string)
		requireFlags(t, f, "trails", id, true, false)
		before := takeSnapshot(t, f, "trails", id)
		requests := fake.Requests()

		requireMessage(t, saveWithSource(t, f, f.user, "trails", id, "file", map[string]string{"name": "Not stored"}),
			http.StatusUnprocessableEntity, "no_file_heights")
		requireUnchanged(t, f, "trails", id, before)
		requireRequests(t, fake, requests)
	})

	t.Run("a trail without a gpx", func(t *testing.T) {
		fake := newMinimalFake(t)
		id := newOwnedTrail(t, f)

		requireMessage(t, saveWithSource(t, f, f.user, "trails", id, "dem", nil), http.StatusUnprocessableEntity, "no_gpx")
		requireMessage(t, saveWithSource(t, f, f.user, "trails", id, "file", nil), http.StatusUnprocessableEntity, "no_gpx")
		requireRequests(t, fake, 0)
	})

	t.Run("a request that removes the gpx", func(t *testing.T) {
		fake := newMinimalFake(t)
		id := newCorrectableTrail(t, f, map[string]string{})
		before := takeSnapshot(t, f, "trails", id)

		rec := saveWithSource(t, f, f.user, "trails", id, "dem", map[string]string{"gpx": ""})
		requireMessage(t, rec, http.StatusUnprocessableEntity, "no_gpx")
		requireUnchanged(t, f, "trails", id, before)
		requireRequests(t, fake, 0)
	})

	t.Run("an unknown value", func(t *testing.T) {
		fake := newMinimalFake(t)
		id := newCorrectableTrail(t, f, map[string]string{})
		before := takeSnapshot(t, f, "trails", id)
		count := trailCount(t, f.app)

		for _, value := range []string{"terrain", "auto"} {
			requireMessage(t, saveWithSource(t, f, f.user, "trails", id, value, nil), http.StatusBadRequest, "invalid_request")
			requireUnchanged(t, f, "trails", id, before)
			requireMessage(t, createWithSource(t, f, value, "blob", minimalGpx("Walk", true)), http.StatusBadRequest, "invalid_request")
			if after := trailCount(t, f.app); after != count {
				t.Errorf("%s: trails %d -> %d, want nothing created", value, count, after)
			}
		}
		requireRequests(t, fake, 0)
	})

	t.Run("dem inside a batch", func(t *testing.T) {
		f.app.Settings().Batch.Enabled = true
		f.app.Settings().Batch.MaxRequests = 10
		f.app.Settings().Batch.Timeout = 10
		fake := newMinimalFake(t)
		before := trailCount(t, f.app)

		rec := batchRequest(t, f, map[string]any{
			"name": "Batch Dem", "author": f.actor.Id, "elevation_source": "dem",
		}, minimalGpx("", true))
		if rec.Code != http.StatusBadRequest {
			t.Fatalf("status %d, want 400, body %s", rec.Code, rec.Body.String())
		}
		if !strings.Contains(rec.Body.String(), "invalid_request") {
			t.Errorf("body %s, want the invalid_request of the failed sub-request", rec.Body.String())
		}
		if after := trailCount(t, f.app); after != before {
			t.Errorf("trails %d -> %d, want nothing created", before, after)
		}
		if got := fake.Requests(); got != 0 {
			t.Errorf("valhalla requests = %d, want 0 inside a batch transaction", got)
		}
	})
}

// Saves without an effective elevation intent store what a plain save stores.
func TestElevationSaveNoOps(t *testing.T) {
	f := newGpxSaveFixture(t)

	t.Run("a corrected record keeps its terrain numbers on a repeated dem and a plain update", func(t *testing.T) {
		id := newCorrectableTrail(t, f, map[string]string{})
		fake := terrainFake(t)
		requireMessage(t, saveWithSource(t, f, f.user, "trails", id, "dem", nil), http.StatusOK, "")
		requests := fake.Requests()

		rec := saveWithSource(t, f, f.user, "trails", id, "dem", map[string]string{
			"name": "Renamed", "elevation_gain": "1", "elevation_loss": "2",
		})
		if rec.Code != http.StatusOK {
			t.Fatalf("repeated dem: status %d, body %s", rec.Code, rec.Body.String())
		}
		requireStoredName(t, f, id, "Renamed")
		requireStoredNumbers(t, f, "trails", id, 60, 0)
		requireFlags(t, f, "trails", id, true, true)
		requireRequests(t, fake, requests)

		rec = patchTrail(t, f, id, map[string]string{
			"name": "Renamed again", "elevation_gain": "1", "elevation_loss": "2",
		}, "", nil)
		if rec.Code != http.StatusOK {
			t.Fatalf("plain update: status %d, body %s", rec.Code, rec.Body.String())
		}
		requireStoredName(t, f, id, "Renamed again")
		requireStoredNumbers(t, f, "trails", id, 60, 0)
		requireFlags(t, f, "trails", id, true, true)
		requireRequests(t, fake, requests)
	})

	t.Run("file on a record not marked dem", func(t *testing.T) {
		id := newCorrectableTrail(t, f, map[string]string{})
		fake := terrainFake(t)

		rec := saveWithSource(t, f, f.user, "trails", id, "file", map[string]string{"elevation_gain": "77"})
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		// What a plain save of an uncorrected record stores: the client's number.
		requireStoredNumbers(t, f, "trails", id, 77, 0)
		requireTrack(t, f, "trails", id, "file", 100, 130)
		requireFlags(t, f, "trails", id, false, true)
		requireRequests(t, fake, 0)

		plain := newCorrectableTrail(t, f, map[string]string{})
		t.Setenv("VALHALLA_URL", "")
		rec = saveWithSource(t, f, f.user, "trails", plain, "file", nil)
		if rec.Code != http.StatusOK {
			t.Fatalf("without valhalla: status %d, body %s", rec.Code, rec.Body.String())
		}
		if got := num(t, decodeBody(t, rec), "elevation_gain"); got != 30 {
			t.Errorf("answer gain = %v, want 30", got)
		}
		requireFlags(t, f, "trails", plain, false, true)
	})

	t.Run("no intent: an absent or an empty value", func(t *testing.T) {
		id := newCorrectableTrail(t, f, map[string]string{})
		fake := terrainFake(t)

		requireMessage(t, patchTrail(t, f, id, map[string]string{"elevation_gain": "77"}, "", nil), http.StatusOK, "")
		requireStoredNumbers(t, f, "trails", id, 77, 0)
		requireFlags(t, f, "trails", id, false, true)

		requireMessage(t, saveWithSource(t, f, f.user, "trails", id, "", map[string]string{"elevation_gain": "78"}), http.StatusOK, "")
		requireStoredNumbers(t, f, "trails", id, 78, 0)
		requireFlags(t, f, "trails", id, false, true)
		requireRequests(t, fake, 0)
	})

	t.Run("a plain save leaves the behind track of a corrected record without file heights to the backfill", func(t *testing.T) {
		fake := terrainFake(t)
		id, _ := createTrail(t, f, map[string]string{}, "blob", minimalGpx("Flat", false))["id"].(string)
		requireFlags(t, f, "trails", id, true, false)
		requireTrack(t, f, "trails", id, "dem", 100, 160)
		if _, err := f.app.NonconcurrentDB().NewQuery("UPDATE trails SET track_version = 0 WHERE id = {:id}").
			Bind(dbx.Params{"id": id}).Execute(); err != nil {
			t.Fatal(err)
		}
		before := takeSnapshot(t, f, "trails", id)
		requests := fake.Requests()

		requireMessage(t, patchTrail(t, f, id, map[string]string{"name": "Renamed"}, "", nil), http.StatusOK, "")
		requireStoredName(t, f, id, "Renamed")
		// The save itself moves updated; everything the backfill owns must not move.
		after := takeSnapshot(t, f, "trails", id)
		after.Updated = before.Updated
		if !reflect.DeepEqual(before, after) {
			t.Errorf("record changed:\n before %+v\n after  %+v", before, after)
		}
		requireRequests(t, fake, requests)
	})
}

func TestElevationSaveInFlight(t *testing.T) {
	f := newGpxSaveFixture(t)

	t.Run("busy and in flight", func(t *testing.T) {
		a := newCorrectableTrail(t, f, map[string]string{})
		b := newCorrectableTrail(t, f, map[string]string{})
		c := newCorrectableTrail(t, f, map[string]string{})
		beforeA, beforeB, beforeC := takeSnapshot(t, f, "trails", a), takeSnapshot(t, f, "trails", b), takeSnapshot(t, f, "trails", c)
		fake := newMinimalFake(t).Hang()

		first := startCorrection(t, f, a)
		defer first.cancel()
		waitForRequests(t, fake, 1)
		requireMessage(t, saveWithSource(t, f, f.user, "trails", a, "dem", map[string]string{"name": "Not stored"}),
			http.StatusConflict, "correction_in_progress")
		requireUnchanged(t, f, "trails", a, beforeA)

		second := startCorrection(t, f, b)
		defer second.cancel()
		waitForRequests(t, fake, 2)
		requireMessage(t, saveWithSource(t, f, f.user, "trails", c, "dem", map[string]string{"name": "Not stored"}),
			http.StatusServiceUnavailable, "server_busy")
		requireMessage(t, createWithSource(t, f, "dem", "blob", minimalGpx("Walk", true)),
			http.StatusServiceUnavailable, "server_busy")
		requireUnchanged(t, f, "trails", c, beforeC)

		// A server without terrain data says so before it says it is busy.
		t.Setenv("VALHALLA_URL", "")
		requireMessage(t, saveWithSource(t, f, f.user, "trails", c, "dem", nil), http.StatusServiceUnavailable, "terrain_unavailable")

		first.cancel()
		second.cancel()
		for _, s := range []*slowCorrection{first, second} {
			select {
			case <-s.done:
			case <-time.After(20 * time.Second):
				t.Fatal("a canceled correction did not end")
			}
			if s.rec.Code == http.StatusOK {
				t.Errorf("a canceled correction answered 200, body %s", s.rec.Body.String())
			}
		}
		requireUnchanged(t, f, "trails", a, beforeA)
		requireUnchanged(t, f, "trails", b, beforeB)

		release, err := elevation.Acquire("")
		if err != nil {
			t.Fatalf("a slot stayed taken after both corrections ended: %v", err)
		}
		release()

		// The file direction needs no Valhalla, so it shows that the slots are free.
		rec := saveWithSource(t, f, f.user, "trails", a, "file", nil)
		if rec.Code != http.StatusOK {
			t.Errorf("a slot stayed taken after both corrections ended: status %d, body %s", rec.Code, rec.Body.String())
		}
	})

	t.Run("a gpx replaced during the terrain step", func(t *testing.T) {
		id := newCorrectableTrail(t, f, map[string]string{})
		replacement := gpxWithHeights(10, 40)

		var once sync.Once
		var mu sync.Mutex
		var gain, loss float64
		fake := demtest.NewFake(t, func(i int, _, _ float64) *float64 {
			once.Do(func() {
				replaceGpx(t, f, "trails", id, replacement)
				saved, err := f.app.FindRecordById("trails", id)
				if err != nil {
					t.Error(err)
					return
				}
				mu.Lock()
				gain, loss = saved.GetFloat("elevation_gain"), saved.GetFloat("elevation_loss")
				mu.Unlock()
			})
			h := []float64{100, 160}[i]
			return &h
		})
		t.Setenv("VALHALLA_URL", fake.URL())

		requireMessage(t, saveWithSource(t, f, f.user, "trails", id, "dem", map[string]string{"name": "Not stored"}),
			http.StatusConflict, "gpx_changed")

		_, stored := storedGpxBytes(t, f, "trails", id)
		if !bytes.Equal(stored, replacement) {
			t.Error("the replacement gpx must stay")
		}
		record, err := f.app.FindRecordById("trails", id)
		if err != nil {
			t.Fatal(err)
		}
		if record.GetString("name") == "Not stored" {
			t.Error("the refused save wrote its other fields")
		}
		mu.Lock()
		if record.GetFloat("elevation_gain") != gain || record.GetFloat("elevation_loss") != loss {
			t.Errorf("gain/loss = %v/%v, want what the replacement save left, %v/%v",
				record.GetFloat("elevation_gain"), record.GetFloat("elevation_loss"), gain, loss)
		}
		mu.Unlock()
		if record.GetFloat("elevation_gain") == 60 {
			t.Error("the terrain gain of the old file was stored next to the new file")
		}
		requireFlags(t, f, "trails", id, false, true)

		release, err := elevation.Acquire("trails/" + id)
		if err != nil {
			t.Fatalf("Acquire after the refused save = %v, want a free guard", err)
		}
		release()
	})

	t.Run("a stored-gpx save holds the guard, not the slots", func(t *testing.T) {
		id := newCorrectableTrail(t, f, map[string]string{})
		newMinimalFake(t)
		p := probeGuardAndSlots(t, f, id)

		if rec := saveWithSource(t, f, f.user, "trails", id, "dem", nil); rec.Code != http.StatusOK {
			t.Fatalf("staged save: status %d, body %s", rec.Code, rec.Body.String())
		}
		requireGuardHeldSlotsFree(t, p, id)
	})

	t.Run("an upload save holds the guard, not the slots", func(t *testing.T) {
		id := newCorrectableTrail(t, f, map[string]string{})
		newMinimalFake(t)
		p := probeGuardAndSlots(t, f, id)

		rec := gpxRequest(t, f.handler, f.user, http.MethodPatch, trailsPath+"/"+id,
			map[string]string{"elevation_source": "dem"}, "blob", minimalGpx("Walk", true))
		if rec.Code != http.StatusOK {
			t.Fatalf("upload save: status %d, body %s", rec.Code, rec.Body.String())
		}
		requireGuardHeldSlotsFree(t, p, id)
	})
}

func TestElevationSaveAccess(t *testing.T) {
	f := newGpxSaveFixture(t)
	other, otherActor := secondUser(t, f, "other")
	visitor, visitorActor := secondUser(t, f, "visitor")
	third, _ := secondUser(t, f, "third")
	superuser := saveRecord(t, f.app, "_superusers", map[string]any{
		"email": "admin@example.com", "password": "test-password",
	})
	far := remoteActor(t, f)
	fake := newMinimalFake(t)
	trailID := newOwnedTrail(t, f)

	t.Run("a superuser on a remote trail", func(t *testing.T) {
		requests := fake.Requests()
		remote := remoteTrail(t, f, far, true)
		before := takeSnapshot(t, f, "trails", remote)

		requireMessage(t, saveWithSource(t, f, superuser, "trails", remote, "dem", map[string]string{"name": "Not stored"}),
			http.StatusUnprocessableEntity, "remote_record")
		requireMessage(t, saveWithSource(t, f, superuser, "trails", remote, "file", nil),
			http.StatusUnprocessableEntity, "remote_record")
		requireUnchanged(t, f, "trails", remote, before)
		requireRequests(t, fake, requests)
	})

	t.Run("a remote trail shared for edit with a local user", func(t *testing.T) {
		requests := fake.Requests()
		remote := remoteTrail(t, f, far, false)
		shareTrail(t, f, remote, f.actor, "edit")
		before := takeSnapshot(t, f, "trails", remote)

		requireMessage(t, saveWithSource(t, f, f.user, "trails", remote, "dem", nil), http.StatusUnprocessableEntity, "remote_record")
		requireMessage(t, saveWithSource(t, f, f.user, "trails", remote, "file", nil), http.StatusUnprocessableEntity, "remote_record")
		requireUnchanged(t, f, "trails", remote, before)
		requireRequests(t, fake, requests)
	})

	t.Run("another user on a private trail", func(t *testing.T) {
		requests := fake.Requests()
		id := newCorrectableTrail(t, f, map[string]string{"public": "false"})
		before := takeSnapshot(t, f, "trails", id)

		requireMessage(t, saveWithSource(t, f, other, "trails", id, "dem", nil), http.StatusNotFound, "")
		requireUnchanged(t, f, "trails", id, before)
		requireRequests(t, fake, requests)
	})

	t.Run("a view share", func(t *testing.T) {
		requests := fake.Requests()
		id := newCorrectableTrail(t, f, map[string]string{"public": "false"})
		shareTrail(t, f, id, otherActor, "view")
		before := takeSnapshot(t, f, "trails", id)

		requireMessage(t, saveWithSource(t, f, other, "trails", id, "dem", nil), http.StatusNotFound, "")
		requireUnchanged(t, f, "trails", id, before)
		requireRequests(t, fake, requests)
	})

	t.Run("an edit share", func(t *testing.T) {
		id := newCorrectableTrail(t, f, map[string]string{"public": "false"})
		shareTrail(t, f, id, otherActor, "edit")

		requireMessage(t, saveWithSource(t, f, other, "trails", id, "dem", nil), http.StatusOK, "")
		requireFlags(t, f, "trails", id, true, true)
	})

	t.Run("no auth", func(t *testing.T) {
		requests := fake.Requests()
		for _, public := range []string{"false", "true"} {
			id := newCorrectableTrail(t, f, map[string]string{"public": public})
			before := takeSnapshot(t, f, "trails", id)

			rec := saveWithSource(t, f, nil, "trails", id, "dem", nil)
			if rec.Code != http.StatusNotFound && rec.Code != http.StatusUnauthorized {
				t.Errorf("public=%s: status %d, want the update rule's refusal", public, rec.Code)
			}
			requireUnchanged(t, f, "trails", id, before)
		}
		requireRequests(t, fake, requests)
	})

	t.Run("summit log: a third user", func(t *testing.T) {
		requests := fake.Requests()
		logID := summitLogOf(t, f, trailID, visitorActor)
		before := takeSnapshot(t, f, "summit_logs", logID)

		requireMessage(t, saveWithSource(t, f, third, "summit_logs", logID, "dem", nil), http.StatusNotFound, "")
		requireUnchanged(t, f, "summit_logs", logID, before)
		requireRequests(t, fake, requests)
	})

	t.Run("summit log: the owner of the trail", func(t *testing.T) {
		logID := summitLogOf(t, f, trailID, visitorActor)
		requireMessage(t, saveWithSource(t, f, f.user, "summit_logs", logID, "dem", nil), http.StatusOK, "")
	})

	t.Run("summit log: the author of the log", func(t *testing.T) {
		logID := summitLogOf(t, f, trailID, visitorActor)
		requireMessage(t, saveWithSource(t, f, visitor, "summit_logs", logID, "dem", nil), http.StatusOK, "")
	})
}

func TestElevationSaveJSONAndSummitLog(t *testing.T) {
	f := newGpxSaveFixture(t)

	t.Run("a JSON update body", func(t *testing.T) {
		id := newCorrectableTrail(t, f, map[string]string{})
		fake := terrainFake(t)
		path := trailsPath + "/" + id

		rec := jsonRequestAs(t, f.handler, f.user, http.MethodPatch, path, map[string]any{
			"name": "Json", "elevation_source": "dem",
		})
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d, body %s", rec.Code, rec.Body.String())
		}
		requireStoredNumbers(t, f, "trails", id, 60, 0)
		requireTrack(t, f, "trails", id, "dem", 100, 160)
		requireFlags(t, f, "trails", id, true, true)
		requireRequests(t, fake, 1)

		rec = jsonRequestAs(t, f.handler, f.user, http.MethodPatch, path, map[string]any{"elevation_source": "bogus"})
		requireMessage(t, rec, http.StatusBadRequest, "invalid_request")
		rec = jsonRequestAs(t, f.handler, f.user, http.MethodPatch, path, map[string]any{"elevation_source": 5})
		requireMessage(t, rec, http.StatusBadRequest, "invalid_request")
		requireFlags(t, f, "trails", id, true, true)
	})

	t.Run("a summit log restores the file numbers", func(t *testing.T) {
		trailID := newOwnedTrail(t, f)
		upload := minimalGpx("Log", true)
		created := gpxRequest(t, f.handler, f.user, http.MethodPost, summitLogsPath, map[string]string{
			"trail": trailID, "author": f.actor.Id, "date": "2024-01-01",
		}, "Log.gpx", upload)
		if created.Code != http.StatusOK {
			t.Fatalf("create: status %d, body %s", created.Code, created.Body.String())
		}
		id, _ := decodeBody(t, created)["id"].(string)
		requireFlags(t, f, "summit_logs", id, false, true)
		fake := terrainFake(t)
		gpxName, gpxBytes := storedGpxBytes(t, f, "summit_logs", id)

		rec := jsonRequestAs(t, f.handler, f.user, http.MethodPatch, summitLogsPath+"/"+id,
			map[string]string{"elevation_source": "dem"})
		if rec.Code != http.StatusOK {
			t.Fatalf("dem: status %d, body %s", rec.Code, rec.Body.String())
		}
		requireStoredNumbers(t, f, "summit_logs", id, 60, 0)
		requireFlags(t, f, "summit_logs", id, true, true)

		rec = saveWithSource(t, f, f.user, "summit_logs", id, "file", nil)
		if rec.Code != http.StatusOK {
			t.Fatalf("file: status %d, body %s", rec.Code, rec.Body.String())
		}
		requireStoredNumbers(t, f, "summit_logs", id, 30, 0)
		requireTrack(t, f, "summit_logs", id, "file", 100, 130)
		requireFlags(t, f, "summit_logs", id, false, true)
		requireGpxUnchanged(t, f, "summit_logs", id, gpxName, gpxBytes)
		if got := fake.Requests(); got != 1 {
			t.Errorf("valhalla requests = %d, want 1 (only the dem save)", got)
		}
	})
}
