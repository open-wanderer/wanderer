package gpxsave_test

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"reflect"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"

	"pocketbase/services/dem/demtest"
)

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

func TestElevationCorrectAccess(t *testing.T) {
	f := newGpxSaveFixture(t)
	other, otherActor := secondUser(t, f, "other")
	newMinimalFake(t)
	post := func(auth *core.Record, body map[string]string) *httptest.ResponseRecorder {
		return elevationRequest(t, f.handler, auth, elevationCorrectPath, body)
	}
	body := func(collection, id, direction string) map[string]string {
		return map[string]string{"collection": collection, "id": id, "direction": direction}
	}

	trailID := newCorrectableTrail(t, f, map[string]string{"public": "false"})
	before := takeSnapshot(t, f, "trails", trailID)

	t.Run("no auth", func(t *testing.T) {
		requireMessage(t, post(nil, body("trails", trailID, "dem")), http.StatusUnauthorized, "")
		requireUnchanged(t, f, "trails", trailID, before)
	})
	t.Run("stranger on a private trail", func(t *testing.T) {
		requireMessage(t, post(other, body("trails", trailID, "dem")), http.StatusNotFound, "")
		requireUnchanged(t, f, "trails", trailID, before)
	})
	t.Run("view share", func(t *testing.T) {
		shareTrail(t, f, trailID, otherActor, "view")
		requireMessage(t, post(other, body("trails", trailID, "dem")), http.StatusNotFound, "")
		requireUnchanged(t, f, "trails", trailID, before)
	})
	t.Run("edit share", func(t *testing.T) {
		shared := newCorrectableTrail(t, f, map[string]string{"public": "false"})
		shareTrail(t, f, shared, otherActor, "edit")
		requireMessage(t, post(other, body("trails", shared, "dem")), http.StatusOK, "")
	})
	t.Run("remote author shared for edit", func(t *testing.T) {
		remote := remoteTrail(t, f, remoteActor(t, f), false)
		shareTrail(t, f, remote, f.actor, "edit")
		requireMessage(t, post(f.user, body("trails", remote, "dem")), http.StatusUnprocessableEntity, "remote_record")
		requireMessage(t, post(f.user, body("trails", remote, "file")), http.StatusUnprocessableEntity, "remote_record")
	})
	t.Run("invalid requests", func(t *testing.T) {
		requireMessage(t, post(f.user, body("trails", trailID[:14], "dem")), http.StatusBadRequest, "invalid_request")
		requireMessage(t, post(f.user, body("lists", trailID, "dem")), http.StatusBadRequest, "invalid_request")
		requireMessage(t, post(f.user, body("trails", trailID, "auto")), http.StatusBadRequest, "invalid_request")
		requireUnchanged(t, f, "trails", trailID, before)
	})
	t.Run("trail without gpx", func(t *testing.T) {
		requireMessage(t, post(f.user, body("trails", newOwnedTrail(t, f), "dem")), http.StatusUnprocessableEntity, "no_gpx")
	})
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

func TestElevationCorrectSummitLogAccess(t *testing.T) {
	f := newGpxSaveFixture(t)
	visitor, visitorActor := secondUser(t, f, "visitor")
	third, _ := secondUser(t, f, "third")
	newMinimalFake(t)
	trailID := newOwnedTrail(t, f)
	logID := summitLogOf(t, f, trailID, visitorActor)
	post := func(auth *core.Record) *httptest.ResponseRecorder {
		return elevationRequest(t, f.handler, auth, elevationCorrectPath,
			map[string]string{"collection": "summit_logs", "id": logID, "direction": "dem"})
	}

	t.Run("third user", func(t *testing.T) {
		before := takeSnapshot(t, f, "summit_logs", logID)
		requireMessage(t, post(third), http.StatusNotFound, "")
		requireUnchanged(t, f, "summit_logs", logID, before)
	})
	t.Run("trail owner corrects a visitor's log", func(t *testing.T) {
		requireMessage(t, post(f.user), http.StatusOK, "")
	})
	t.Run("visitor corrects their own log", func(t *testing.T) {
		requireMessage(t, post(visitor), http.StatusOK, "")
	})
}

func TestElevationStateRules(t *testing.T) {
	f := newGpxSaveFixture(t)
	other, _ := secondUser(t, f, "other")
	asOther := func(collection string, ids ...string) *httptest.ResponseRecorder {
		return elevationRequest(t, f.handler, other, elevationStatePath,
			map[string]any{"collection": collection, "ids": ids})
	}
	recordsOf := func(rec *httptest.ResponseRecorder) map[string]any {
		t.Helper()
		requireMessage(t, rec, http.StatusOK, "")
		records, _ := decodeBody(t, rec)["records"].(map[string]any)
		return records
	}

	private := newCorrectableTrail(t, f, map[string]string{"public": "false"})
	public := newCorrectableTrail(t, f, map[string]string{"public": "true"})
	remote := remoteTrail(t, f, remoteActor(t, f), false)
	shareTrail(t, f, remote, f.actor, "edit")
	noGpx := newOwnedTrail(t, f)
	logID := summitLogOf(t, f, private, f.actor)

	t.Run("a refused and an unknown id are both absent", func(t *testing.T) {
		records := recordsOf(asOther("trails", private, "aaaaaaaaaaaaaaa"))
		if len(records) != 0 {
			t.Errorf("records = %v, want none", records)
		}
	})
	t.Run("a public trail of someone else is not correctable", func(t *testing.T) {
		state, _ := recordsOf(asOther("trails", public))[public].(map[string]any)
		if state == nil {
			t.Fatal("the public trail must be present")
		}
		if state["correctable"] != false || state["terrain"] != false || state["file_heights"] != true {
			t.Errorf("state = %v, want correctable false, terrain false, file_heights true", state)
		}
	})
	t.Run("a remote author is not correctable", func(t *testing.T) {
		rec := elevationRequest(t, f.handler, f.user, elevationStatePath,
			map[string]any{"collection": "trails", "ids": []string{remote}})
		state, _ := recordsOf(rec)[remote].(map[string]any)
		if state == nil || state["correctable"] != false {
			t.Errorf("state = %v, want present and correctable false", state)
		}
	})
	t.Run("a trail without gpx is not correctable", func(t *testing.T) {
		rec := elevationRequest(t, f.handler, f.user, elevationStatePath,
			map[string]any{"collection": "trails", "ids": []string{noGpx, private}})
		records := recordsOf(rec)
		if state, _ := records[noGpx].(map[string]any); state == nil || state["correctable"] != false {
			t.Errorf("trail without gpx: state = %v, want present and correctable false", state)
		}
		if state, _ := records[private].(map[string]any); state == nil || state["correctable"] != true {
			t.Errorf("owned trail: state = %v, want correctable true", state)
		}
	})
	t.Run("a summit log answers under its own collection", func(t *testing.T) {
		rec := elevationRequest(t, f.handler, f.user, elevationStatePath,
			map[string]any{"collection": "summit_logs", "ids": []string{logID}})
		state, _ := recordsOf(rec)[logID].(map[string]any)
		if state == nil || state["correctable"] != true || state["terrain"] != false || state["file_heights"] != true {
			t.Errorf("state = %v, want correctable true, terrain false, file_heights true", state)
		}
	})
	t.Run("invalid requests", func(t *testing.T) {
		ids := make([]string, 101)
		for i := range ids {
			ids[i] = "aaaaaaaaaaaaaaa"
		}
		for name, body := range map[string]map[string]any{
			"101 ids":          {"collection": "trails", "ids": ids},
			"no ids":           {"collection": "trails", "ids": []string{}},
			"a short id":       {"collection": "trails", "ids": []string{"abc"}},
			"another resource": {"collection": "lists", "ids": []string{private}},
		} {
			t.Run(name, func(t *testing.T) {
				requireMessage(t, elevationRequest(t, f.handler, f.user, elevationStatePath, body),
					http.StatusBadRequest, "invalid_request")
			})
		}
		requireMessage(t, elevationRequest(t, f.handler, nil, elevationStatePath,
			map[string]any{"collection": "trails", "ids": []string{private}}), http.StatusUnauthorized, "")
	})
	t.Run("exactly 100 ids are accepted", func(t *testing.T) {
		ids := make([]string, 100)
		for i := range ids {
			ids[i] = "aaaaaaaaaaaaaaa"
		}
		requireMessage(t, elevationRequest(t, f.handler, f.user, elevationStatePath,
			map[string]any{"collection": "trails", "ids": ids}), http.StatusOK, "")
	})
}

func TestElevationCorrectFailureLeavesRecordUnchanged(t *testing.T) {
	f := newGpxSaveFixture(t)
	flat := func(int, float64, float64) *float64 {
		h := 250.0
		return &h
	}
	cases := []struct {
		name   string
		setup  func(t *testing.T)
		status int
		code   string
	}{
		{"status 500", func(t *testing.T) { newMinimalFake(t).Status(500, "boom") }, http.StatusBadGateway, "terrain_failed"},
		{"wrong count", func(t *testing.T) { newMinimalFake(t).WrongCount() }, http.StatusBadGateway, "terrain_failed"},
		{"oversized body", func(t *testing.T) { newMinimalFake(t).OversizeBody(33 << 20) }, http.StatusBadGateway, "terrain_failed"},
		{"redirect", func(t *testing.T) {
			target := demtest.NewFake(t, flat)
			newMinimalFake(t).RedirectTo(target.URL())
		}, http.StatusBadGateway, "terrain_failed"},
		{"not configured", func(t *testing.T) { t.Setenv("VALHALLA_URL", "") }, http.StatusServiceUnavailable, "terrain_unavailable"},
		{"all heights null", func(t *testing.T) {
			t.Setenv("VALHALLA_URL", demtest.NewFake(t, func(int, float64, float64) *float64 { return nil }).URL())
		}, http.StatusUnprocessableEntity, "no_terrain_data"},
		{"all heights identical", func(t *testing.T) {
			t.Setenv("VALHALLA_URL", demtest.NewFake(t, flat).URL())
		}, http.StatusUnprocessableEntity, "no_terrain_data"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			id := newCorrectableTrail(t, f, map[string]string{})
			before := takeSnapshot(t, f, "trails", id)
			c.setup(t)

			requireMessage(t, correct(t, f, "trails", id, "dem"), c.status, c.code)
			requireUnchanged(t, f, "trails", id, before)
		})
	}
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

func TestElevationCorrectRejectsChangedGpx(t *testing.T) {
	f := newGpxSaveFixture(t)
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

	requireMessage(t, correct(t, f, "trails", id, "dem"), http.StatusConflict, "gpx_changed")

	_, stored := storedGpxBytes(t, f, "trails", id)
	if !bytes.Equal(stored, replacement) {
		t.Error("the replacement gpx must stay")
	}
	record, err := f.app.FindRecordById("trails", id)
	if err != nil {
		t.Fatal(err)
	}
	mu.Lock()
	defer mu.Unlock()
	if record.GetFloat("elevation_gain") != gain || record.GetFloat("elevation_loss") != loss {
		t.Errorf("gain/loss = %v/%v, want what the replacement save left, %v/%v",
			record.GetFloat("elevation_gain"), record.GetFloat("elevation_loss"), gain, loss)
	}
	if record.GetFloat("elevation_gain") == 60 {
		t.Error("the correction's terrain gain 60 was stored")
	}
	requireFlags(t, f, "trails", id, false, true)
}

type slowCorrection struct {
	cancel func()
	done   chan struct{}
	rec    *httptest.ResponseRecorder
}

func startCorrection(t *testing.T, f gpxSaveFixture, id string) *slowCorrection {
	t.Helper()
	raw, err := json.Marshal(map[string]string{"collection": "trails", "id": id, "direction": "dem"})
	if err != nil {
		t.Fatal(err)
	}
	token, err := f.user.NewAuthToken()
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	request := httptest.NewRequest(http.MethodPost, elevationCorrectPath, bytes.NewReader(raw)).WithContext(ctx)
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

func TestElevationCorrectBusyAndInFlight(t *testing.T) {
	f := newGpxSaveFixture(t)
	a := newCorrectableTrail(t, f, map[string]string{})
	b := newCorrectableTrail(t, f, map[string]string{})
	c := newCorrectableTrail(t, f, map[string]string{})
	beforeA, beforeB := takeSnapshot(t, f, "trails", a), takeSnapshot(t, f, "trails", b)
	fake := newMinimalFake(t).Hang()

	first := startCorrection(t, f, a)
	defer first.cancel()
	waitForRequests(t, fake, 1)
	requireMessage(t, correct(t, f, "trails", a, "dem"), http.StatusConflict, "correction_in_progress")

	second := startCorrection(t, f, b)
	defer second.cancel()
	waitForRequests(t, fake, 2)
	requireMessage(t, correct(t, f, "trails", c, "dem"), http.StatusServiceUnavailable, "server_busy")
	requireMessage(t, correct(t, f, "trails", c, "file"), http.StatusServiceUnavailable, "server_busy")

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

	if strings.Contains(correct(t, f, "trails", c, "file").Body.String(), "server_busy") {
		t.Error("a slot stayed taken after both corrections ended")
	}
}
