package trackfile_test

import (
	"compress/gzip"
	"context"
	"encoding/json"
	"errors"
	"io"
	"math"
	"net/http"
	"net/http/httptest"
	"path"
	"slices"
	"sort"
	"strings"
	"testing"
	"time"

	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"

	"pocketbase/gpx"
	_ "pocketbase/migrations"
	"pocketbase/routes"
	"pocketbase/services/dem"
	"pocketbase/services/dem/demtest"
	"pocketbase/services/gpxfile"
	"pocketbase/services/trackfile"
)

// newBackfillApp builds the current schema in a temporary database. Only
// migrations that exclusively configure external Meilisearch indexes are
// excluded. No wanderer hook is bound, so a save leaves track empty and
// track_version 0, the state of a row stored before tracks existed.
func newBackfillApp(t *testing.T) *core.BaseApp {
	t.Helper()
	t.Setenv("ORIGIN", "https://example.com")
	t.Setenv("VALHALLA_URL", "")
	t.Setenv("PUBLIC_VALHALLA_URL", "")
	app := core.NewBaseApp(core.BaseAppConfig{DataDir: t.TempDir()})
	if err := app.Bootstrap(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { app.ResetBootstrapState() })

	migrations := slices.Clone(core.AppMigrations.Items())
	sort.Slice(migrations, func(i, j int) bool {
		return migrations[i].File < migrations[j].File
	})
	for _, migration := range migrations {
		switch migration.File {
		case "1742167033_init_meilisearch.go",
			"1744651602_add_polyline.go",
			"1749831369_update_sortable_attributes.go":
			continue
		}
		if err := app.RunInTransaction(migration.Up); err != nil {
			t.Fatalf("apply %s: %v", migration.File, err)
		}
	}
	return app
}

func saveRecord(t *testing.T, app core.App, collection string, data map[string]any) *core.Record {
	t.Helper()
	col, err := app.FindCollectionByNameOrId(collection)
	if err != nil {
		t.Fatal(err)
	}
	record := core.NewRecord(col)
	record.Load(data)
	if err := app.Save(record); err != nil {
		t.Fatalf("save %s: %v", collection, err)
	}
	return record
}

// newActor stores a local user with its actor.
func newActor(t *testing.T, app core.App) *core.Record {
	t.Helper()
	user := saveRecord(t, app, "users", map[string]any{
		"username": "hiker", "password": "test-password", "email": "hiker@example.com",
	})
	return saveRecord(t, app, "activitypub_actors", map[string]any{
		"username": "hiker", "preferred_username": "hiker", "domain": "example.com",
		"user": user.Id, "is_local": true, "public_key": "test-key",
		"iri": "https://example.com/hiker", "inbox": "https://example.com/hiker/inbox",
	})
}

// saveBacklogRecord stores a record with a gpx file and no wanderer hook, which
// leaves track "" and track_version 0.
func saveBacklogRecord(t *testing.T, app core.App, collection string, data map[string]any, gpxBytes []byte) *core.Record {
	t.Helper()
	file, err := filesystem.NewFileFromBytes(gpxBytes, "walk.gpx")
	if err != nil {
		t.Fatal(err)
	}
	data["gpx"] = file
	record := saveRecord(t, app, collection, data)
	if record.GetString("track") != "" || record.GetInt("track_version") != 0 {
		t.Fatalf("backlog record has track %q version %d", record.GetString("track"), record.GetInt("track_version"))
	}
	return record
}

func saveBacklogTrail(t *testing.T, app core.App, actor *core.Record, name string, withEle bool) *core.Record {
	t.Helper()
	return saveBacklogRecord(t, app, "trails", map[string]any{
		"name": name, "author": actor.Id, "public": true,
	}, minimalGpx(withEle))
}

func minimalGpx(withEle bool) []byte {
	ele := func(v string) string {
		if withEle {
			return "<ele>" + v + "</ele>"
		}
		return ""
	}
	return []byte(`<?xml version="1.0"?><gpx version="1.1" creator="t" xmlns="http://www.topografix.com/GPX/1/1">` +
		`<trk><trkseg><trkpt lat="47.0" lon="11.0">` + ele("100") + `</trkpt><trkpt lat="47.001" lon="11.001">` + ele("130") + `</trkpt></trkseg></trk></gpx>`)
}

// storedTrack returns the track name and version of a record and the decoded
// document when a track is set.
func storedTrack(t *testing.T, app core.App, collection, id string) (string, int, map[string]any) {
	t.Helper()
	record, err := app.FindRecordById(collection, id)
	if err != nil {
		t.Fatal(err)
	}
	name := record.GetString("track")
	version := record.GetInt("track_version")
	if name == "" {
		return name, version, nil
	}
	fsys, err := app.NewFilesystem()
	if err != nil {
		t.Fatal(err)
	}
	defer fsys.Close()
	reader, err := fsys.GetReader(record.BaseFilesPath() + "/" + name)
	if err != nil {
		t.Fatalf("open stored track %s: %v", name, err)
	}
	defer reader.Close()
	gz, err := gzip.NewReader(reader)
	if err != nil {
		t.Fatalf("gunzip stored track: %v", err)
	}
	defer gz.Close()
	var doc map[string]any
	if err := json.NewDecoder(gz).Decode(&doc); err != nil {
		t.Fatalf("decode stored track: %v", err)
	}
	return name, version, doc
}

// trackObjects lists the stored objects under the record's path whose base name
// starts with "track".
func trackObjects(t *testing.T, app core.App, collection, id string) []string {
	t.Helper()
	record, err := app.FindRecordById(collection, id)
	if err != nil {
		t.Fatal(err)
	}
	fsys, err := app.NewFilesystem()
	if err != nil {
		t.Fatal(err)
	}
	defer fsys.Close()
	objects, err := fsys.List(record.BaseFilesPath() + "/")
	if err != nil {
		t.Fatal(err)
	}
	var keys []string
	for _, object := range objects {
		if strings.HasPrefix(path.Base(object.Key), "track") {
			keys = append(keys, object.Key)
		}
	}
	return keys
}

func elevationMarker(doc map[string]any) string {
	marker, _ := doc["wanderer"].(map[string]any)
	s, _ := marker["elevation"].(string)
	return s
}

func TestBackfillWritesBacklogAndRouteServesIt(t *testing.T) {
	app := newBackfillApp(t)
	actor := newActor(t, app)
	trails := []*core.Record{
		saveBacklogTrail(t, app, actor, "one", true),
		saveBacklogTrail(t, app, actor, "two", true),
		saveBacklogTrail(t, app, actor, "no elevation", false),
	}

	stats := trackfile.Backfill(context.Background(), app, trackfile.BackfillOptions{BatchSize: 2})

	if stats != (trackfile.BackfillStats{Written: 3}) {
		t.Fatalf("stats = %+v, want 3 written", stats)
	}
	for _, trail := range trails {
		name, version, doc := storedTrack(t, app, "trails", trail.Id)
		if name == "" || version != gpx.GeoJSONVersion {
			t.Fatalf("trail %s has track %q version %d, want a name and version %d", trail.Id, name, version, gpx.GeoJSONVersion)
		}
		want := "file"
		if trail.GetString("name") == "no elevation" {
			want = "none"
		}
		if got := elevationMarker(doc); got != want {
			t.Errorf("trail %s elevation marker = %q, want %q", trail.GetString("name"), got, want)
		}
	}

	router, err := apis.NewRouter(app)
	if err != nil {
		t.Fatal(err)
	}
	routes.RegisterTrackRoutes(router)
	mux, err := router.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	for _, trail := range trails {
		response := httptest.NewRecorder()
		mux.ServeHTTP(response, httptest.NewRequest(http.MethodGet, "/trail/"+trail.Id+"/track", nil))
		if response.Code != http.StatusOK {
			t.Fatalf("GET track of %s = %d, want 200; body %s", trail.Id, response.Code, response.Body.String())
		}
		if got := response.Header().Get("Content-Type"); got != "application/gzip" {
			t.Errorf("Content-Type = %q, want application/gzip", got)
		}
	}
}

func TestBackfillSummitLogs(t *testing.T) {
	app := newBackfillApp(t)
	actor := newActor(t, app)
	trail := saveBacklogTrail(t, app, actor, "trail", true)
	log := saveBacklogRecord(t, app, "summit_logs", map[string]any{
		"author": actor.Id, "date": "2024-01-01",
	}, minimalGpx(true))

	stats := trackfile.Backfill(context.Background(), app, trackfile.BackfillOptions{BatchSize: 50})

	if stats != (trackfile.BackfillStats{Written: 2}) {
		t.Fatalf("stats = %+v, want 2 written", stats)
	}
	for collection, id := range map[string]string{"trails": trail.Id, "summit_logs": log.Id} {
		if name, version, _ := storedTrack(t, app, collection, id); name == "" || version != 1 {
			t.Errorf("%s %s has track %q version %d, want a name and version 1", collection, id, name, version)
		}
	}
}

func TestBackfillTerminalForUnusableGpx(t *testing.T) {
	app := newBackfillApp(t)
	actor := newActor(t, app)
	truncated := saveBacklogRecord(t, app, "trails", map[string]any{
		"name": "truncated", "author": actor.Id, "public": true,
	}, []byte(`<?xml version="1.0"?><gpx version="1.1"><trk><trkseg><trkpt lat="47.0" lon=`))
	trackless := saveBacklogRecord(t, app, "trails", map[string]any{
		"name": "trackless", "author": actor.Id, "public": true,
	}, []byte(`<?xml version="1.0"?><gpx version="1.1" creator="t" xmlns="http://www.topografix.com/GPX/1/1"><wpt lat="47.0" lon="11.0"/></gpx>`))

	stats := trackfile.Backfill(context.Background(), app, trackfile.BackfillOptions{BatchSize: 50})

	if stats != (trackfile.BackfillStats{Terminal: 2}) {
		t.Fatalf("stats = %+v, want 2 terminal", stats)
	}
	for _, record := range []*core.Record{truncated, trackless} {
		if name, version, _ := storedTrack(t, app, "trails", record.Id); name != "" || version != gpx.GeoJSONVersion {
			t.Errorf("%s has track %q version %d, want no track and version %d", record.GetString("name"), name, version, gpx.GeoJSONVersion)
		}
	}
	if again := trackfile.Backfill(context.Background(), app, trackfile.BackfillOptions{BatchSize: 50}); again != (trackfile.BackfillStats{}) {
		t.Fatalf("second pass stats = %+v, want all zero", again)
	}
}

func TestBackfillSecondPassIsEmpty(t *testing.T) {
	app := newBackfillApp(t)
	actor := newActor(t, app)
	trail := saveBacklogTrail(t, app, actor, "one", true)

	if stats := trackfile.Backfill(context.Background(), app, trackfile.BackfillOptions{BatchSize: 50}); stats.Written != 1 {
		t.Fatalf("first pass stats = %+v, want 1 written", stats)
	}
	nameBefore, _, _ := storedTrack(t, app, "trails", trail.Id)

	if again := trackfile.Backfill(context.Background(), app, trackfile.BackfillOptions{BatchSize: 50}); again != (trackfile.BackfillStats{}) {
		t.Fatalf("second pass stats = %+v, want all zero", again)
	}
	if nameAfter, _, _ := storedTrack(t, app, "trails", trail.Id); nameAfter != nameBefore {
		t.Errorf("track name changed from %q to %q", nameBefore, nameAfter)
	}
}

func TestBackfillTriggersNoHooks(t *testing.T) {
	app := newBackfillApp(t)
	actor := newActor(t, app)
	trail := saveBacklogTrail(t, app, actor, "one", true)
	log := saveBacklogRecord(t, app, "summit_logs", map[string]any{
		"author": actor.Id, "date": "2024-01-01",
	}, minimalGpx(true))
	records := map[string]string{"trails": trail.Id, "summit_logs": log.Id}

	updatedBefore := map[string]string{}
	for collection, id := range records {
		record, err := app.FindRecordById(collection, id)
		if err != nil {
			t.Fatal(err)
		}
		updatedBefore[collection] = record.GetString("updated")
	}
	activitiesBefore, err := app.CountRecords("activitypub_activities")
	if err != nil {
		t.Fatal(err)
	}

	var recordUpdates, afterSuccess, modelUpdates int
	app.OnRecordUpdate("trails", "summit_logs").BindFunc(func(e *core.RecordEvent) error {
		recordUpdates++
		return e.Next()
	})
	app.OnRecordAfterUpdateSuccess("trails", "summit_logs").BindFunc(func(e *core.RecordEvent) error {
		afterSuccess++
		return e.Next()
	})
	app.OnModelUpdate("trails", "summit_logs").BindFunc(func(e *core.ModelEvent) error {
		modelUpdates++
		return e.Next()
	})

	stats := trackfile.Backfill(context.Background(), app, trackfile.BackfillOptions{BatchSize: 50})

	if stats.Written != 2 {
		t.Fatalf("stats = %+v, want 2 written", stats)
	}
	if recordUpdates != 0 || afterSuccess != 0 || modelUpdates != 0 {
		t.Errorf("hook calls: OnRecordUpdate %d, OnRecordAfterUpdateSuccess %d, OnModelUpdate %d, want 0 each", recordUpdates, afterSuccess, modelUpdates)
	}
	for collection, id := range records {
		record, err := app.FindRecordById(collection, id)
		if err != nil {
			t.Fatal(err)
		}
		if got := record.GetString("updated"); got != updatedBefore[collection] {
			t.Errorf("%s updated changed from %q to %q", collection, updatedBefore[collection], got)
		}
	}
	if activitiesAfter, err := app.CountRecords("activitypub_activities"); err != nil || activitiesAfter != activitiesBefore {
		t.Errorf("activities %d -> %d (err %v), want unchanged", activitiesBefore, activitiesAfter, err)
	}
}

// TestWriteLosesRaceWithoutOrphan: the gpx is replaced after the pass loaded
// the record. The old gpx object is put back in storage because the pass had
// already read it when the replacing save deleted it.
func TestWriteLosesRaceWithoutOrphan(t *testing.T) {
	app := newBackfillApp(t)
	actor := newActor(t, app)
	trail := saveBacklogTrail(t, app, actor, "one", true)

	stale, err := app.FindRecordById("trails", trail.Id)
	if err != nil {
		t.Fatal(err)
	}
	oldGpx := stale.GetString("gpx")
	oldKey := stale.BaseFilesPath() + "/" + oldGpx

	fsys, err := app.NewFilesystem()
	if err != nil {
		t.Fatal(err)
	}
	defer fsys.Close()
	reader, err := fsys.GetReader(oldKey)
	if err != nil {
		t.Fatal(err)
	}
	oldBytes, err := io.ReadAll(reader)
	reader.Close()
	if err != nil {
		t.Fatal(err)
	}

	current, err := app.FindRecordById("trails", trail.Id)
	if err != nil {
		t.Fatal(err)
	}
	replacement, err := filesystem.NewFileFromBytes(minimalGpx(false), "other.gpx")
	if err != nil {
		t.Fatal(err)
	}
	current.Set("gpx", replacement)
	if err := app.Save(current); err != nil {
		t.Fatal(err)
	}
	if current.GetString("gpx") == oldGpx {
		t.Fatal("the replacing save kept the old gpx name")
	}
	file, err := filesystem.NewFileFromBytes(oldBytes, "walk.gpx")
	if err != nil {
		t.Fatal(err)
	}
	if err := fsys.UploadFile(file, oldKey); err != nil {
		t.Fatal(err)
	}

	outcome, err := trackfile.Write(context.Background(), app, stale)

	if err != nil || outcome != trackfile.Skipped {
		t.Fatalf("Write = %v, %v, want Skipped and no error", outcome, err)
	}
	if name, version, _ := storedTrack(t, app, "trails", trail.Id); name != "" || version != 0 {
		t.Errorf("stored track %q version %d, want empty and 0", name, version)
	}
	if keys := trackObjects(t, app, "trails", trail.Id); len(keys) != 0 {
		t.Errorf("track objects left behind: %v", keys)
	}
	if stale.GetString("track") != "" || stale.GetInt("track_version") != 0 {
		t.Errorf("the stale record was mirrored: track %q version %d", stale.GetString("track"), stale.GetInt("track_version"))
	}
}

func TestApplyRebuildsTrackBehindVersion(t *testing.T) {
	app := newBackfillApp(t)
	actor := newActor(t, app)
	trail := saveBacklogTrail(t, app, actor, "one", true)

	stored, err := app.FindRecordById("trails", trail.Id)
	if err != nil {
		t.Fatal(err)
	}
	outcome := trackfile.Apply(app, stored)

	if outcome != trackfile.Written {
		t.Fatalf("Apply = %v, want Written", outcome)
	}
	if len(stored.GetUnsavedFiles("track")) != 1 {
		t.Errorf("pending track files = %d, want 1", len(stored.GetUnsavedFiles("track")))
	}
	if got := stored.GetInt("track_version"); got != gpx.GeoJSONVersion {
		t.Errorf("track_version = %d, want %d", got, gpx.GeoJSONVersion)
	}
}

func TestStaleSaveAfterBackfillKeepsATrack(t *testing.T) {
	app := newBackfillApp(t)
	actor := newActor(t, app)
	trail := saveBacklogTrail(t, app, actor, "one", true)

	stale, err := app.FindRecordById("trails", trail.Id)
	if err != nil {
		t.Fatal(err)
	}
	stats := trackfile.Backfill(context.Background(), app, trackfile.BackfillOptions{BatchSize: 2})
	if stats != (trackfile.BackfillStats{Written: 1}) {
		t.Fatalf("stats = %+v, want 1 written", stats)
	}

	app.OnRecordUpdate("trails", "summit_logs").BindFunc(func(e *core.RecordEvent) error {
		trackfile.Apply(e.App, e.Record)
		return e.Next()
	})
	stale.Set("name", "renamed")
	if err := app.Save(stale); err != nil {
		t.Fatal(err)
	}

	name, version, doc := storedTrack(t, app, "trails", trail.Id)
	if name == "" || version != gpx.GeoJSONVersion || doc == nil {
		t.Fatalf("stored track %q version %d doc %v, want a readable track of version %d", name, version, doc != nil, gpx.GeoJSONVersion)
	}
}

func TestMissingTrackObjectResetsOnceAndBackfillRebuildsIt(t *testing.T) {
	app := newBackfillApp(t)
	actor := newActor(t, app)
	trail := saveBacklogTrail(t, app, actor, "one", true)
	if stats := trackfile.Backfill(context.Background(), app, trackfile.BackfillOptions{BatchSize: 2}); stats != (trackfile.BackfillStats{Written: 1}) {
		t.Fatalf("stats = %+v, want 1 written", stats)
	}

	record, err := app.FindRecordById("trails", trail.Id)
	if err != nil {
		t.Fatal(err)
	}
	oldName := record.GetString("track")
	fsys, err := app.NewFilesystem()
	if err != nil {
		t.Fatal(err)
	}
	defer fsys.Close()
	if err := fsys.Delete(record.BaseFilesPath() + "/" + oldName); err != nil {
		t.Fatal(err)
	}

	router, err := apis.NewRouter(app)
	if err != nil {
		t.Fatal(err)
	}
	routes.RegisterTrackRoutes(router)
	mux, err := router.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	get := func() int {
		response := httptest.NewRecorder()
		mux.ServeHTTP(response, httptest.NewRequest(http.MethodGet, "/trail/"+trail.Id+"/track", nil))
		return response.Code
	}

	if code := get(); code != http.StatusNotFound {
		t.Fatalf("GET with the object missing = %d, want 404", code)
	}
	if name, version, _ := storedTrack(t, app, "trails", trail.Id); name != "" || version != 0 {
		t.Fatalf("after the first GET track %q version %d, want empty and 0", name, version)
	}
	if reset, err := trackfile.ResetMissing(app, record, oldName); reset || err != nil {
		t.Fatalf("second ResetMissing = %v, %v, want false and no error", reset, err)
	}
	if code := get(); code != http.StatusNotFound {
		t.Fatalf("second GET = %d, want 404", code)
	}
	if name, version, _ := storedTrack(t, app, "trails", trail.Id); name != "" || version != 0 {
		t.Fatalf("after the second GET track %q version %d, want empty and 0", name, version)
	}

	if stats := trackfile.Backfill(context.Background(), app, trackfile.BackfillOptions{BatchSize: 2}); stats != (trackfile.BackfillStats{Written: 1}) {
		t.Fatalf("rebuild stats = %+v, want 1 written", stats)
	}
	if code := get(); code != http.StatusOK {
		t.Fatalf("GET after the rebuild = %d, want 200", code)
	}
}

func TestWriteReplacesOldFormatFile(t *testing.T) {
	app := newBackfillApp(t)
	actor := newActor(t, app)
	trail := saveBacklogTrail(t, app, actor, "one", true)

	record, err := app.FindRecordById("trails", trail.Id)
	if err != nil {
		t.Fatal(err)
	}
	const oldName = "track_old0000000.geojson.gz"
	oldKey := record.BaseFilesPath() + "/" + oldName
	fsys, err := app.NewFilesystem()
	if err != nil {
		t.Fatal(err)
	}
	defer fsys.Close()
	old, err := filesystem.NewFileFromBytes([]byte("old format"), "old.gz")
	if err != nil {
		t.Fatal(err)
	}
	if err := fsys.UploadFile(old, oldKey); err != nil {
		t.Fatal(err)
	}
	if _, err := app.NonconcurrentDB().NewQuery("UPDATE trails SET track = {:name}, track_version = 0 WHERE id = {:id}").
		Bind(map[string]any{"name": oldName, "id": trail.Id}).Execute(); err != nil {
		t.Fatal(err)
	}

	stats := trackfile.Backfill(context.Background(), app, trackfile.BackfillOptions{BatchSize: 50})

	if stats != (trackfile.BackfillStats{Written: 1}) {
		t.Fatalf("stats = %+v, want 1 written", stats)
	}
	name, version, _ := storedTrack(t, app, "trails", trail.Id)
	if name == "" || name == oldName || version != 1 {
		t.Fatalf("track %q version %d, want a new name and version 1", name, version)
	}
	if exists, err := fsys.Exists(oldKey); err != nil || exists {
		t.Errorf("old object still exists (err %v)", err)
	}
	if keys := trackObjects(t, app, "trails", trail.Id); len(keys) != 1 {
		t.Errorf("track objects = %v, want exactly one", keys)
	}
}

func TestWriteFailsOnMissingGpxObject(t *testing.T) {
	app := newBackfillApp(t)
	actor := newActor(t, app)
	trail := saveBacklogTrail(t, app, actor, "one", true)

	record, err := app.FindRecordById("trails", trail.Id)
	if err != nil {
		t.Fatal(err)
	}
	fsys, err := app.NewFilesystem()
	if err != nil {
		t.Fatal(err)
	}
	defer fsys.Close()
	if err := fsys.Delete(record.BaseFilesPath() + "/" + record.GetString("gpx")); err != nil {
		t.Fatal(err)
	}

	outcome, err := trackfile.Write(context.Background(), app, record)

	if outcome != trackfile.Failed || err == nil {
		t.Fatalf("Write = %v, %v, want Failed and an error", outcome, err)
	}
	if name, version, _ := storedTrack(t, app, "trails", trail.Id); name != "" || version != 0 {
		t.Errorf("stored track %q version %d, want empty and 0 so the next start retries", name, version)
	}
	if stats := trackfile.Backfill(context.Background(), app, trackfile.BackfillOptions{BatchSize: 50}); stats != (trackfile.BackfillStats{Failed: 1}) {
		t.Errorf("stats = %+v, want 1 failed", stats)
	}
}

func TestBackfillStopsOnCancelledContext(t *testing.T) {
	app := newBackfillApp(t)
	actor := newActor(t, app)
	trail := saveBacklogTrail(t, app, actor, "one", true)

	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	stats := trackfile.Backfill(ctx, app, trackfile.BackfillOptions{BatchSize: 50})

	if stats != (trackfile.BackfillStats{}) {
		t.Fatalf("stats = %+v, want all zero", stats)
	}
	if name, version, _ := storedTrack(t, app, "trails", trail.Id); name != "" || version != 0 {
		t.Errorf("stored track %q version %d, want empty and 0", name, version)
	}
}

func TestPauseAfter(t *testing.T) {
	opts := trackfile.DefaultBackfillOptions()
	if got := trackfile.PauseAfter(10*time.Millisecond, opts); got != 25*time.Millisecond {
		t.Errorf("pauseAfter(10ms) = %v, want 25ms", got)
	}
	if got := trackfile.PauseAfter(100*time.Millisecond, opts); got != 200*time.Millisecond {
		t.Errorf("pauseAfter(100ms) = %v, want 200ms", got)
	}
}

func TestWriteSetsElevationState(t *testing.T) {
	app := newBackfillApp(t)
	actor := newActor(t, app)

	for _, tc := range []struct {
		name     string
		withEle  bool
		wantFile bool
	}{
		{"with heights", true, true},
		{"without heights", false, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			record := saveBacklogRecord(t, app, "trails", map[string]any{
				"name": tc.name, "author": actor.Id, "public": true,
				"elevation_gain": 812, "elevation_loss": 790,
			}, minimalGpx(tc.withEle))
			outcome, err := trackfile.Write(context.Background(), app, record)
			if err != nil || outcome != trackfile.Written {
				t.Fatalf("Write = %v, %v, want Written", outcome, err)
			}
			for _, r := range []*core.Record{record, mustFind(t, app, "trails", record.Id)} {
				if r.GetBool("elevation_dem") {
					t.Error("elevation_dem = true, want false")
				}
				if got := r.GetBool("file_has_elevation"); got != tc.wantFile {
					t.Errorf("file_has_elevation = %v, want %v", got, tc.wantFile)
				}
				if r.GetFloat("elevation_gain") != 812 || r.GetFloat("elevation_loss") != 790 {
					t.Errorf("gain/loss = %v/%v, want 812/790", r.GetFloat("elevation_gain"), r.GetFloat("elevation_loss"))
				}
			}
		})
	}
}

func TestWriteKeepsTerrainState(t *testing.T) {
	for _, tc := range []struct {
		name       string
		withEle    bool
		wantMarker string
	}{
		{"with heights", true, "file"},
		{"without heights", false, ""},
	} {
		t.Run(tc.name, func(t *testing.T) {
			app := newBackfillApp(t)
			actor := newActor(t, app)
			record := saveBacklogRecord(t, app, "trails", map[string]any{
				"name": "corrected", "author": actor.Id, "public": true,
				"elevation_dem": true, "elevation_gain": 812, "elevation_loss": 790,
				"file_has_elevation": !tc.withEle,
			}, minimalGpx(tc.withEle))
			if tc.withEle {
				// A stored file_has_elevation of false makes Write ask for
				// terrain heights only after reading the file, so Valhalla must
				// be usable; the file's own heights then win without a request.
				fake := useTerrainFake(t, terrainHeights)
				defer func() {
					if got := fake.Requests(); got != 0 {
						t.Errorf("valhalla requests = %d, want 0", got)
					}
				}()
			}

			outcome, err := trackfile.Write(context.Background(), app, record)
			if !tc.withEle {
				// Without Valhalla the terrain heights cannot be restored, so
				// the row waits for the next start untouched.
				if outcome != trackfile.Deferred || !errors.Is(err, dem.ErrNotConfigured) {
					t.Fatalf("Write = %v, %v, want Deferred and dem.ErrNotConfigured", outcome, err)
				}
				if name, version, _ := storedTrack(t, app, "trails", record.Id); name != "" || version != 0 {
					t.Errorf("track %q version %d, want empty and 0", name, version)
				}
				if keys := trackObjects(t, app, "trails", record.Id); len(keys) != 0 {
					t.Errorf("track objects = %v, want none", keys)
				}
				return
			}
			if err != nil || outcome != trackfile.Written {
				t.Fatalf("Write = %v, %v, want Written", outcome, err)
			}
			for _, r := range []*core.Record{record, mustFind(t, app, "trails", record.Id)} {
				if !r.GetBool("elevation_dem") {
					t.Error("elevation_dem = false, want true")
				}
				if r.GetFloat("elevation_gain") != 812 || r.GetFloat("elevation_loss") != 790 {
					t.Errorf("gain/loss = %v/%v, want 812/790", r.GetFloat("elevation_gain"), r.GetFloat("elevation_loss"))
				}
				if got := r.GetBool("file_has_elevation"); got != tc.withEle {
					t.Errorf("file_has_elevation = %v, want %v", got, tc.withEle)
				}
			}
			if _, _, doc := storedTrack(t, app, "trails", record.Id); elevationMarker(doc) != tc.wantMarker {
				t.Errorf("marker = %q, want %q", elevationMarker(doc), tc.wantMarker)
			}
		})
	}
}

func TestWriteSkipsWhenTerrainStateChangesMidPass(t *testing.T) {
	for _, tc := range []struct {
		name     string
		from, to bool
	}{
		{"false to true", false, true},
		{"true to false", true, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			app := newBackfillApp(t)
			actor := newActor(t, app)
			trail := saveBacklogRecord(t, app, "trails", map[string]any{
				"name": "racing", "author": actor.Id, "public": true,
				"elevation_dem": tc.from, "file_has_elevation": true, "elevation_gain": 812, "elevation_loss": 790,
			}, minimalGpx(true))
			stale := mustFind(t, app, "trails", trail.Id)

			if _, err := app.NonconcurrentDB().NewQuery("UPDATE trails SET elevation_dem = {:dem} WHERE id = {:id}").
				Bind(map[string]any{"dem": tc.to, "id": trail.Id}).Execute(); err != nil {
				t.Fatal(err)
			}

			outcome, err := trackfile.Write(context.Background(), app, stale)

			if err != nil || outcome != trackfile.Skipped {
				t.Fatalf("Write = %v, %v, want Skipped and no error", outcome, err)
			}
			current := mustFind(t, app, "trails", trail.Id)
			if current.GetBool("elevation_dem") != tc.to {
				t.Errorf("elevation_dem = %v, want the flipped %v", current.GetBool("elevation_dem"), tc.to)
			}
			if current.GetString("track") != "" || current.GetInt("track_version") != 0 {
				t.Errorf("track %q version %d, want empty and 0", current.GetString("track"), current.GetInt("track_version"))
			}
			if current.GetFloat("elevation_gain") != 812 || current.GetFloat("elevation_loss") != 790 {
				t.Errorf("gain/loss = %v/%v, want 812/790", current.GetFloat("elevation_gain"), current.GetFloat("elevation_loss"))
			}
			if keys := trackObjects(t, app, "trails", trail.Id); len(keys) != 0 {
				t.Errorf("track objects left behind: %v", keys)
			}
		})
	}
}

func TestBackfillKeepsTerrainCorrectionAfterRestoreRepair(t *testing.T) {
	for _, tc := range []struct {
		name       string
		withEle    bool
		wantMarker string
	}{
		{"with heights", true, "file"},
		{"without heights", false, ""},
	} {
		t.Run(tc.name, func(t *testing.T) {
			app := newBackfillApp(t)
			actor := newActor(t, app)
			backlog := saveBacklogTrail(t, app, actor, "corrected", tc.withEle)

			res, err := gpx.Parse(strings.NewReader(string(minimalGpx(true))), 25<<20, "")
			if err != nil {
				t.Fatal(err)
			}
			res.DEMElevation = true
			corrected := mustFind(t, app, "trails", backlog.Id)
			if outcome := trackfile.Replace(corrected, res, tc.withEle); outcome != trackfile.Written {
				t.Fatalf("Replace = %v, want Written", outcome)
			}
			corrected.Set("elevation_gain", 812)
			corrected.Set("elevation_loss", 790)
			if err := app.Save(corrected); err != nil {
				t.Fatal(err)
			}
			oldName, _, doc := storedTrack(t, app, "trails", corrected.Id)
			if elevationMarker(doc) != "dem" || !mustFind(t, app, "trails", corrected.Id).GetBool("elevation_dem") {
				t.Fatalf("setup: marker %q, want a terrain-corrected record", elevationMarker(doc))
			}

			plain := saveBacklogTrail(t, app, actor, "plain", true)
			if _, err := app.NonconcurrentDB().NewQuery("UPDATE trails SET track_version = 0").Execute(); err != nil {
				t.Fatal(err)
			}

			stats := trackfile.Backfill(context.Background(), app, trackfile.BackfillOptions{BatchSize: 50})
			want := trackfile.BackfillStats{Written: 2}
			if !tc.withEle {
				want = trackfile.BackfillStats{Written: 1, Deferred: 1}
			}
			if stats != want {
				t.Fatalf("stats = %+v, want %+v", stats, want)
			}

			r := mustFind(t, app, "trails", corrected.Id)
			if !r.GetBool("elevation_dem") {
				t.Error("elevation_dem = false, want true")
			}
			if r.GetFloat("elevation_gain") != 812 || r.GetFloat("elevation_loss") != 790 {
				t.Errorf("gain/loss = %v/%v, want 812/790", r.GetFloat("elevation_gain"), r.GetFloat("elevation_loss"))
			}
			name, version, doc := storedTrack(t, app, "trails", corrected.Id)
			if !tc.withEle {
				// Valhalla is not configured, so the row keeps its terrain
				// track for the next start.
				if name != oldName || version != 0 {
					t.Errorf("track %q version %d, want the old %q and version 0", name, version, oldName)
				}
				return
			}
			if version != gpx.GeoJSONVersion || name == "" || name == oldName {
				t.Errorf("track %q version %d, want a new name and version %d", name, version, gpx.GeoJSONVersion)
			}
			if got := elevationMarker(doc); got != tc.wantMarker {
				t.Errorf("marker = %q, want %q", got, tc.wantMarker)
			}
			if got := r.GetBool("file_has_elevation"); got != tc.withEle {
				t.Errorf("file_has_elevation = %v, want %v", got, tc.withEle)
			}
			if keys := trackObjects(t, app, "trails", corrected.Id); len(keys) != 1 {
				t.Errorf("track objects = %v, want exactly one", keys)
			}

			p := mustFind(t, app, "trails", plain.Id)
			if p.GetBool("elevation_dem") || !p.GetBool("file_has_elevation") {
				t.Errorf("uncorrected row: elevation_dem %v, file_has_elevation %v, want false and true", p.GetBool("elevation_dem"), p.GetBool("file_has_elevation"))
			}
		})
	}
}

func mustFind(t *testing.T, app core.App, collection, id string) *core.Record {
	t.Helper()
	record, err := app.FindRecordById(collection, id)
	if err != nil {
		t.Fatal(err)
	}
	return record
}

func TestApplyStoresFileHeightsFromTheOverride(t *testing.T) {
	app := newBackfillApp(t)
	yes, no := true, false

	for _, tc := range []struct {
		name         string
		dem          bool
		override     *bool
		wantDem      bool
		wantFileHigh bool
	}{
		{"file heights, no override", false, nil, false, true},
		{"terrain heights, no override", true, nil, true, false},
		{"terrain heights, override true", true, &yes, true, true},
		{"terrain heights, override false", true, &no, true, false},
		{"file heights, override false", false, &no, false, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			res, err := gpx.Parse(strings.NewReader(string(minimalGpx(true))), 25<<20, "")
			if err != nil {
				t.Fatal(err)
			}
			res.DEMElevation = tc.dem

			collection, err := app.FindCollectionByNameOrId("trails")
			if err != nil {
				t.Fatal(err)
			}
			record := core.NewRecord(collection)
			file, err := filesystem.NewFileFromBytes(minimalGpx(true), "walk.gpx")
			if err != nil {
				t.Fatal(err)
			}
			record.Set("gpx", file)
			gpxfile.Stash(record, &gpxfile.Parsed{Result: res, FileHeights: tc.override})

			if outcome := trackfile.Apply(app, record); outcome != trackfile.Written {
				t.Fatalf("Apply = %v, want Written", outcome)
			}
			if got := record.GetBool("elevation_dem"); got != tc.wantDem {
				t.Errorf("elevation_dem = %v, want %v", got, tc.wantDem)
			}
			if got := record.GetBool("file_has_elevation"); got != tc.wantFileHigh {
				t.Errorf("file_has_elevation = %v, want %v", got, tc.wantFileHigh)
			}
		})
	}
}

// trackHeights returns the third coordinate of every position of a decoded
// track, or NaN for a position without one.
func trackHeights(t *testing.T, doc map[string]any) []float64 {
	t.Helper()
	features, _ := doc["features"].([]any)
	var out []float64
	for _, feature := range features {
		f, _ := feature.(map[string]any)
		geometry, _ := f["geometry"].(map[string]any)
		positions, _ := geometry["coordinates"].([]any)
		for _, position := range positions {
			p, _ := position.([]any)
			if len(p) < 3 {
				out = append(out, math.NaN())
				continue
			}
			h, _ := p[2].(float64)
			out = append(out, h)
		}
	}
	return out
}

// terrainHeights answers 100 for the first point and 160 for the second, so a
// restored track is told apart from the file's 100 and 130.
func terrainHeights(index int, _, _ float64) *float64 {
	h := 100 + 60*float64(index)
	return &h
}

// useTerrainFake starts a fake Valhalla and points VALHALLA_URL at it.
func useTerrainFake(t *testing.T, heights demtest.HeightFunc) *demtest.Fake {
	t.Helper()
	fake := demtest.NewFake(t, heights)
	t.Setenv("VALHALLA_URL", fake.URL())
	return fake
}

// saveCorrectedTrail stores a terrain-corrected trail the way a correction
// leaves it: elevation_dem set, a dem track built from heights 100 and 130,
// gain and loss 812 and 790, and file_has_elevation from the file. Its
// track_version is then reset to 0, as a restore repair or a format bump does.
// It returns the record and the name of its previous track.
func saveCorrectedTrail(t *testing.T, app core.App, actor *core.Record, name string, withEle bool) (*core.Record, string) {
	t.Helper()
	backlog := saveBacklogTrail(t, app, actor, name, withEle)
	res, err := gpx.Parse(strings.NewReader(string(minimalGpx(true))), 25<<20, "")
	if err != nil {
		t.Fatal(err)
	}
	res.DEMElevation = true
	corrected := mustFind(t, app, "trails", backlog.Id)
	if outcome := trackfile.Replace(corrected, res, withEle); outcome != trackfile.Written {
		t.Fatalf("Replace = %v, want Written", outcome)
	}
	corrected.Set("elevation_gain", 812)
	corrected.Set("elevation_loss", 790)
	if err := app.Save(corrected); err != nil {
		t.Fatal(err)
	}
	oldName, _, doc := storedTrack(t, app, "trails", corrected.Id)
	if elevationMarker(doc) != "dem" || !mustFind(t, app, "trails", corrected.Id).GetBool("elevation_dem") {
		t.Fatalf("setup: marker %q, want a terrain-corrected record", elevationMarker(doc))
	}
	if _, err := app.NonconcurrentDB().NewQuery("UPDATE trails SET track_version = 0 WHERE id = {:id}").
		Bind(map[string]any{"id": corrected.Id}).Execute(); err != nil {
		t.Fatal(err)
	}
	return mustFind(t, app, "trails", corrected.Id), oldName
}

func TestBackfillRestoresTerrainTrack(t *testing.T) {
	app := newBackfillApp(t)
	actor := newActor(t, app)
	fake := useTerrainFake(t, terrainHeights)
	corrected, oldName := saveCorrectedTrail(t, app, actor, "corrected", false)
	plain := saveBacklogTrail(t, app, actor, "plain", true)

	stats := trackfile.Backfill(context.Background(), app, trackfile.BackfillOptions{BatchSize: 50})

	if stats != (trackfile.BackfillStats{Written: 2}) {
		t.Fatalf("stats = %+v, want 2 written", stats)
	}
	r := mustFind(t, app, "trails", corrected.Id)
	if !r.GetBool("elevation_dem") {
		t.Error("elevation_dem = false, want true")
	}
	if r.GetBool("file_has_elevation") {
		t.Error("file_has_elevation = true, want false")
	}
	if r.GetFloat("elevation_gain") != 812 || r.GetFloat("elevation_loss") != 790 {
		t.Errorf("gain/loss = %v/%v, want 812/790", r.GetFloat("elevation_gain"), r.GetFloat("elevation_loss"))
	}
	name, version, doc := storedTrack(t, app, "trails", corrected.Id)
	if name == "" || name == oldName || version != gpx.GeoJSONVersion {
		t.Errorf("track %q version %d, want a new name and version %d", name, version, gpx.GeoJSONVersion)
	}
	if got := elevationMarker(doc); got != "dem" {
		t.Errorf("marker = %q, want dem", got)
	}
	if got := trackHeights(t, doc); !slices.Equal(got, []float64{100, 160}) {
		t.Errorf("track heights = %v, want [100 160]", got)
	}
	if keys := trackObjects(t, app, "trails", corrected.Id); len(keys) != 1 {
		t.Errorf("track objects = %v, want exactly one", keys)
	}
	if got := fake.Requests(); got != 1 {
		t.Errorf("valhalla requests = %d, want 1", got)
	}
	if _, _, doc := storedTrack(t, app, "trails", plain.Id); elevationMarker(doc) != "file" {
		t.Errorf("plain row marker = %q, want file", elevationMarker(doc))
	}
}

func TestWriteFileFlagForOverCapTrack(t *testing.T) {
	app := newBackfillApp(t)
	actor := newActor(t, app)
	trackfile.StubNewTrackFile(t, func(*gpx.Result) (*filesystem.File, error) {
		return nil, gpx.ErrGeoJSONTooLarge
	})
	record := saveBacklogTrail(t, app, actor, "huge", true)

	outcome, err := trackfile.Write(context.Background(), app, record)

	if err != nil || outcome != trackfile.Terminal {
		t.Fatalf("Write = %v, %v, want Terminal and no error", outcome, err)
	}
	for _, r := range []*core.Record{record, mustFind(t, app, "trails", record.Id)} {
		if r.GetString("track") != "" || r.GetInt("track_version") != gpx.GeoJSONVersion {
			t.Errorf("track %q version %d, want empty and %d", r.GetString("track"), r.GetInt("track_version"), gpx.GeoJSONVersion)
		}
		if !r.GetBool("file_has_elevation") {
			t.Error("file_has_elevation = false, want true")
		}
	}
}

func TestBackfillDefersTerrainRowsWhenValhallaFails(t *testing.T) {
	app := newBackfillApp(t)
	actor := newActor(t, app)
	failing := useTerrainFake(t, terrainHeights).Status(http.StatusInternalServerError, "boom")
	first, firstOld := saveCorrectedTrail(t, app, actor, "first", false)
	second, secondOld := saveCorrectedTrail(t, app, actor, "second", false)
	saveBacklogTrail(t, app, actor, "plain", true)
	corrected := map[string]string{first.Id: firstOld, second.Id: secondOld}

	stats := trackfile.Backfill(context.Background(), app, trackfile.BackfillOptions{BatchSize: 50})

	if stats != (trackfile.BackfillStats{Written: 1, Deferred: 2}) {
		t.Fatalf("stats = %+v, want 1 written and 2 deferred", stats)
	}
	if got := failing.Requests(); got != 1 {
		t.Errorf("valhalla requests = %d, want 1: the pass stops asking after the first failure", got)
	}
	for id, oldName := range corrected {
		if name, version, _ := storedTrack(t, app, "trails", id); name != oldName || version != 0 {
			t.Errorf("%s: track %q version %d, want the old %q and version 0", id, name, version, oldName)
		}
		if keys := trackObjects(t, app, "trails", id); len(keys) != 1 || path.Base(keys[0]) != oldName {
			t.Errorf("%s: track objects = %v, want only %q", id, keys, oldName)
		}
	}

	useTerrainFake(t, terrainHeights)
	again := trackfile.Backfill(context.Background(), app, trackfile.BackfillOptions{BatchSize: 50})

	if again != (trackfile.BackfillStats{Written: 2}) {
		t.Fatalf("second pass stats = %+v, want 2 written", again)
	}
	for id := range corrected {
		r := mustFind(t, app, "trails", id)
		if !r.GetBool("elevation_dem") {
			t.Errorf("%s: elevation_dem = false, want true", id)
		}
		if r.GetFloat("elevation_gain") != 812 || r.GetFloat("elevation_loss") != 790 {
			t.Errorf("%s: gain/loss = %v/%v, want 812/790", id, r.GetFloat("elevation_gain"), r.GetFloat("elevation_loss"))
		}
		if _, version, doc := storedTrack(t, app, "trails", id); version != gpx.GeoJSONVersion || elevationMarker(doc) != "dem" {
			t.Errorf("%s: version %d marker %q, want %d and dem", id, version, elevationMarker(doc), gpx.GeoJSONVersion)
		}
	}
}

func TestBackfillDefersTerrainRowsWithoutValhalla(t *testing.T) {
	app := newBackfillApp(t)
	actor := newActor(t, app)
	heightless, oldName := saveCorrectedTrail(t, app, actor, "heightless", false)
	withHeights, _ := saveCorrectedTrail(t, app, actor, "with heights", true)

	// A row that is read would fail on the missing object; a deferred one is
	// never read.
	fsys, err := app.NewFilesystem()
	if err != nil {
		t.Fatal(err)
	}
	defer fsys.Close()
	if err := fsys.Delete(heightless.BaseFilesPath() + "/" + heightless.GetString("gpx")); err != nil {
		t.Fatal(err)
	}

	stats := trackfile.Backfill(context.Background(), app, trackfile.BackfillOptions{BatchSize: 50})

	if stats != (trackfile.BackfillStats{Written: 1, Deferred: 1}) {
		t.Fatalf("stats = %+v, want 1 written and 1 deferred", stats)
	}
	if name, version, _ := storedTrack(t, app, "trails", heightless.Id); name != oldName || version != 0 {
		t.Errorf("track %q version %d, want the old %q and version 0", name, version, oldName)
	}
	r := mustFind(t, app, "trails", withHeights.Id)
	if !r.GetBool("elevation_dem") {
		t.Error("row with file heights: elevation_dem = false, want true")
	}
	if _, version, doc := storedTrack(t, app, "trails", withHeights.Id); version != gpx.GeoJSONVersion || elevationMarker(doc) != "file" {
		t.Errorf("row with file heights: version %d marker %q, want %d and file", version, elevationMarker(doc), gpx.GeoJSONVersion)
	}

	if again := trackfile.Backfill(context.Background(), app, trackfile.BackfillOptions{BatchSize: 50}); again != (trackfile.BackfillStats{Deferred: 1}) {
		t.Fatalf("second pass stats = %+v, want 1 deferred", again)
	}
}

func TestBackfillWritesFileTrackWhenTerrainHasNoData(t *testing.T) {
	app := newBackfillApp(t)
	actor := newActor(t, app)
	fake := useTerrainFake(t, func(int, float64, float64) *float64 { return nil })
	corrected, _ := saveCorrectedTrail(t, app, actor, "corrected", false)

	stats := trackfile.Backfill(context.Background(), app, trackfile.BackfillOptions{BatchSize: 50})

	if stats != (trackfile.BackfillStats{Written: 1}) {
		t.Fatalf("stats = %+v, want 1 written", stats)
	}
	if got := fake.Requests(); got != 1 {
		t.Errorf("valhalla requests = %d, want 1", got)
	}
	r := mustFind(t, app, "trails", corrected.Id)
	if !r.GetBool("elevation_dem") {
		t.Error("elevation_dem = false, want true")
	}
	if r.GetFloat("elevation_gain") != 812 || r.GetFloat("elevation_loss") != 790 {
		t.Errorf("gain/loss = %v/%v, want 812/790", r.GetFloat("elevation_gain"), r.GetFloat("elevation_loss"))
	}
	if _, version, doc := storedTrack(t, app, "trails", corrected.Id); version != gpx.GeoJSONVersion || elevationMarker(doc) != "none" {
		t.Errorf("version %d marker %q, want %d and none", version, elevationMarker(doc), gpx.GeoJSONVersion)
	}
	if again := trackfile.Backfill(context.Background(), app, trackfile.BackfillOptions{BatchSize: 50}); again != (trackfile.BackfillStats{}) {
		t.Fatalf("second pass stats = %+v, want all zero", again)
	}
}
