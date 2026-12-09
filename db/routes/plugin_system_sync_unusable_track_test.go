package routes

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"math"
	"strings"
	"testing"

	"pocketbase/gpx"
	"pocketbase/plugins/importer"
	"pocketbase/pluginsystem"

	"github.com/pocketbase/pocketbase/core"
)

const unusableTrackSampleGPX = `<?xml version="1.0" encoding="UTF-8"?>
<gpx version="1.1" creator="test">
  <trk><trkseg>
    <trkpt lat="46.000000" lon="8.000000"><ele>100</ele><time>2026-01-01T10:00:00Z</time></trkpt>
    <trkpt lat="46.001000" lon="8.001000"><ele>120</ele><time>2026-01-01T10:10:00Z</time></trkpt>
  </trkseg></trk>
</gpx>`

// unusableTrackSyncFixture is a real-schema app with one user, its local actor
// and one plugin instance, so a sync can import into the real trails schema.
type unusableTrackSyncFixture struct {
	app      *core.BaseApp
	actor    *core.Record
	instance *core.Record
	// waypointsByID are the plugin waypoints the detail output carries per id.
	waypointsByID map[string][]pluginsystem.Waypoint
}

func newUnusableTrackSyncFixture(t *testing.T) *unusableTrackSyncFixture {
	t.Helper()
	app := newRemoteRealSchemaApp(t)
	user := saveRemoteChildRecord(t, app, "users", map[string]any{
		"username": "importer", "password": "test-password", "email": "importer@example.com",
	})
	actor := saveRemoteChildRecord(t, app, "activitypub_actors", map[string]any{
		"username": "importer", "preferred_username": "importer", "domain": "local.example",
		"user": user.Id, "is_local": true, "public_key": "test-key",
		"iri": "https://local.example/importer", "inbox": "https://local.example/importer/inbox",
	})
	instance := saveRemoteChildRecord(t, app, "plugin_instances", map[string]any{
		"user": user.Id, "plugin_id": "test-plugin", "enabled": true, "status": "configured",
	})
	return &unusableTrackSyncFixture{app: app, actor: actor, instance: instance}
}

// freshInstance returns a stored copy of the plugin instance, as a new sync run
// would read it.
func (f *unusableTrackSyncFixture) freshInstance(t *testing.T) *core.Record {
	t.Helper()
	record, err := f.app.FindRecordById("plugin_instances", f.instance.Id)
	if err != nil {
		t.Fatal(err)
	}
	return record
}

// sync runs one capability sync over the items, whose detail output carries the
// GPX registered for each external id. detailCalls counts detail fetches per id.
func (f *unusableTrackSyncFixture) sync(t *testing.T, ids []string, gpxByID map[string]string, detailCalls map[string]int) (*capabilitySyncResult, error) {
	t.Helper()
	items := make([]pluginsystem.TrailSummary, 0, len(ids))
	for _, id := range ids {
		items = append(items, pluginsystem.TrailSummary{Source: pluginsystem.TrailImportSource{Provider: "test-plugin", ExternalID: id}})
	}
	list, err := json.Marshal(pluginSystemListOutput{Items: items})
	if err != nil {
		t.Fatal(err)
	}
	session := syncLimitTestSession{call: func(_ context.Context, export string, data []byte) ([]byte, error) {
		if export == "list_routes_v1" {
			return list, nil
		}
		var input pluginSystemDetailInput
		if err := json.Unmarshal(data, &input); err != nil {
			t.Fatal(err)
		}
		id := input.Summary.Source.ExternalID
		detailCalls[id]++
		return json.Marshal(pluginSystemDetailOutput{Item: pluginsystem.TrailImport{
			Name:      "Synced " + id,
			Source:    input.Summary.Source,
			Waypoints: f.waypointsByID[id],
			Track: pluginsystem.Track{
				Format:        "gpx",
				ContentBase64: base64.StdEncoding.EncodeToString([]byte(gpxByID[id])),
			},
		}})
	}}
	return syncPluginCapability(t.Context(), f.app, nil, &pluginSyncRuntimeSession{session: session},
		pluginsystem.LocalPlugin{Manifest: pluginsystem.Manifest{ID: "test-plugin"}},
		pluginsystem.CapabilityManifest{Export: "list_routes_v1"},
		pluginsystem.CapabilityManifest{Export: "get_route_detail_v1"},
		f.freshInstance(t), f.actor, nil, nil, nil, false, false)
}

func (f *unusableTrackSyncFixture) count(t *testing.T, collection string) int64 {
	t.Helper()
	n, err := f.app.CountRecords(collection)
	if err != nil {
		t.Fatal(err)
	}
	return n
}

func TestSyncSkipsUnusableTrackAndImportsTheRest(t *testing.T) {
	f := newUnusableTrackSyncFixture(t)
	gpxByID := map[string]string{
		"bad":  unusableTrackSampleGPX[:len(unusableTrackSampleGPX)/2],
		"good": unusableTrackSampleGPX,
	}
	detailCalls := map[string]int{}

	result, err := f.sync(t, []string{"bad", "good"}, gpxByID, detailCalls)
	if err != nil {
		t.Fatalf("an unusable track aborted the sync: %v", err)
	}
	if result.Skipped != 1 || result.Imported != 1 {
		t.Fatalf("first sync = %+v, want Skipped 1 and Imported 1", result)
	}
	if got := f.count(t, "trails"); got != 1 {
		t.Fatalf("trails = %d, want 1", got)
	}
	if got := f.count(t, "trail_external_reference"); got != 1 {
		t.Fatalf("trail_external_reference = %d, want 1", got)
	}
	trails, err := f.app.FindRecordsByFilter("trails", "1=1", "", 10, 0)
	if err != nil || len(trails) != 1 {
		t.Fatalf("trails lookup: %d, %v", len(trails), err)
	}
	trail := trails[0]
	if trail.GetString("name") != "Synced good" {
		t.Fatalf("name = %q, want the good item's", trail.GetString("name"))
	}
	if trail.GetFloat("duration") != 600 {
		t.Fatalf("duration = %v, want 600", trail.GetFloat("duration"))
	}
	want, err := gpx.Parse(strings.NewReader(unusableTrackSampleGPX), 25<<20, "")
	if err != nil {
		t.Fatal(err)
	}
	if math.Abs(trail.GetFloat("distance")-want.Distance) > 1e-9 {
		t.Fatalf("distance = %v, want db/gpx's %v", trail.GetFloat("distance"), want.Distance)
	}

	// The bad item left nothing behind, so the next sync fetches it again.
	result, err = f.sync(t, []string{"bad", "good"}, gpxByID, detailCalls)
	if err != nil {
		t.Fatalf("second sync: %v", err)
	}
	if result.Imported != 0 || result.Skipped != 2 {
		t.Fatalf("second sync = %+v, want Imported 0 and Skipped 2", result)
	}
	if detailCalls["bad"] != 2 || detailCalls["good"] != 1 {
		t.Fatalf("detail calls = %v, want bad 2 and good 1", detailCalls)
	}
	if got := f.count(t, "trails"); got != 1 {
		t.Fatalf("trails after the second sync = %d, want 1", got)
	}
	if got := f.count(t, "trail_external_reference"); got != 1 {
		t.Fatalf("trail_external_reference after the second sync = %d, want 1", got)
	}
}

const waypointOnlyGPX = `<?xml version="1.0" encoding="UTF-8"?>
<gpx version="1.1" creator="test"><wpt lat="46.5" lon="8.5"><name>Hut</name></wpt></gpx>`

// TestSyncImportsWaypointOnlyTrackOnce pins that a GPX without a track point
// imports with zero metrics and no polyline once a waypoint places it, and that
// the next sync skips it without fetching its detail again. Without anything to
// place it by, the item is skipped and fetched again.
func TestSyncImportsWaypointOnlyTrackOnce(t *testing.T) {
	f := newUnusableTrackSyncFixture(t)
	f.waypointsByID = map[string][]pluginsystem.Waypoint{
		"hut": {{Name: "Hut", Lat: 46.5, Lon: 8.5}},
	}
	gpxByID := map[string]string{"hut": waypointOnlyGPX, "nowhere": waypointOnlyGPX}
	detailCalls := map[string]int{}

	result, err := f.sync(t, []string{"hut", "nowhere"}, gpxByID, detailCalls)
	if err != nil {
		t.Fatalf("first sync: %v", err)
	}
	if result.Imported != 1 || result.Skipped != 1 {
		t.Fatalf("first sync = %+v, want Imported 1 and Skipped 1", result)
	}
	trails, err := f.app.FindRecordsByFilter("trails", "1=1", "", 10, 0)
	if err != nil || len(trails) != 1 {
		t.Fatalf("trails lookup: %d, %v", len(trails), err)
	}
	trail := trails[0]
	for _, field := range []string{"distance", "duration", "elevation_gain", "elevation_loss"} {
		if got := trail.GetFloat(field); got != 0 {
			t.Errorf("%s = %v, want 0", field, got)
		}
	}
	if got := trail.GetString("polyline"); got != "" {
		t.Errorf("polyline = %q, want none", got)
	}
	if trail.GetFloat("lat") != 46.5 || trail.GetFloat("lon") != 8.5 {
		t.Errorf("start = %v, %v, want the waypoint 46.5, 8.5", trail.GetFloat("lat"), trail.GetFloat("lon"))
	}
	if got := f.count(t, "trail_external_reference"); got != 1 {
		t.Fatalf("trail_external_reference = %d, want 1", got)
	}

	result, err = f.sync(t, []string{"hut", "nowhere"}, gpxByID, detailCalls)
	if err != nil {
		t.Fatalf("second sync: %v", err)
	}
	if result.Imported != 0 || result.Skipped != 2 {
		t.Fatalf("second sync = %+v, want Imported 0 and Skipped 2", result)
	}
	if detailCalls["hut"] != 1 || detailCalls["nowhere"] != 2 {
		t.Fatalf("detail calls = %v, want hut 1 and nowhere 2", detailCalls)
	}
	if got := f.count(t, "trails"); got != 1 {
		t.Fatalf("trails after the second sync = %d, want 1", got)
	}
}

func TestSyncAbortsWhenTheTrailSaveFails(t *testing.T) {
	f := newUnusableTrackSyncFixture(t)
	f.app.OnRecordCreate("trails").BindFunc(func(e *core.RecordEvent) error {
		return errors.New("boom")
	})

	_, err := f.sync(t, []string{"good"}, map[string]string{"good": unusableTrackSampleGPX}, map[string]int{})
	if err == nil {
		t.Fatal("a failing trail save was skipped instead of aborting the sync")
	}
	if errors.Is(err, importer.ErrUnusableTrack) {
		t.Fatalf("an app fault carries ErrUnusableTrack: %v", err)
	}
	if !strings.Contains(err.Error(), "boom") {
		t.Fatalf("the sync failed for another reason than the save hook: %v", err)
	}
	if got := f.count(t, "trails"); got != 0 {
		t.Fatalf("trails = %d, want 0", got)
	}
}
