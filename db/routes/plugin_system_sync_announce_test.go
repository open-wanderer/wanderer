package routes

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
	"testing"
	"time"

	"github.com/meilisearch/meilisearch-go"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"

	"pocketbase/hooks"
	"pocketbase/pluginsystem"
)

func TestSyncPluginCapabilityAnnouncesAutoMergedEntry(t *testing.T) {
	app := newRemoteRealSchemaApp(t)
	t.Setenv("ORIGIN", "https://a.example")
	save := func(collection string, values map[string]any) *core.Record {
		t.Helper()
		return saveRemoteChildRecord(t, app, collection, values)
	}
	user := save("users", map[string]any{"username": "walker", "email": "walker@a.example", "password": "test-password"})
	actor := save("activitypub_actors", map[string]any{"user": user.Id, "preferred_username": "walker", "username": "walker", "is_local": true, "domain": "a.example", "iri": "https://a.example/api/v1/activitypub/user/walker", "public_key": "key", "inbox": "https://a.example/inbox"})
	track := `<gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1"><trk><trkseg><trkpt lat="46.5" lon="7.5"/><trkpt lat="46.51" lon="7.52"/></trkseg></trk></gpx>`
	file, err := filesystem.NewFileFromBytes([]byte(track), "route.gpx")
	if err != nil {
		t.Fatal(err)
	}
	target := save("trails", map[string]any{"name": "Ridge", "author": actor.Id, "public": true, "gpx": file, "iri": "https://a.example/api/v1/trail/ridge"})
	instance := save("plugin_instances", map[string]any{"user": user.Id, "plugin_id": "komoot", "enabled": true, "status": "configured"})
	source := pluginsystem.TrailImportSource{Provider: "komoot", ExternalID: "walk-1"}
	started := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)
	session := &pluginSyncRuntimeSession{session: syncLimitTestSession{call: func(_ context.Context, export string, _ []byte) ([]byte, error) {
		if export == "list" {
			return json.Marshal(pluginSystemListOutput{Items: []pluginsystem.TrailSummary{{Source: source}}})
		}
		return json.Marshal(pluginSystemDetailOutput{Item: pluginsystem.TrailImport{Source: source, Name: "Ridge", StartedAt: &started, Track: pluginsystem.Track{Format: "gpx", ContentBase64: base64.StdEncoding.EncodeToString([]byte(track))}}})
	}}}
	search := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusAccepted)
		w.Write([]byte(`{"taskUid":1,"status":"enqueued"}`))
	}))
	t.Cleanup(search.Close)
	var announced []string
	result, err := syncPluginCapability(t.Context(), app, meilisearch.New(search.URL), session, pluginsystem.LocalPlugin{Manifest: pluginsystem.Manifest{ID: "komoot"}}, pluginsystem.CapabilityManifest{Export: "list"}, pluginsystem.CapabilityManifest{Export: "detail"}, instance, actor, nil, nil, map[string]any{"merge": map[string]any{"enabled": true}}, false, false, func(entry *core.Record) { announced = append(announced, entry.Id) })
	if err != nil || result.Imported != 1 {
		t.Fatalf("sync result=%+v error=%v", result, err)
	}
	entries, err := app.FindAllRecords("summit_logs", dbx.HashExp{"trail": target.Id})
	if err != nil {
		t.Fatal(err)
	}
	if len(entries) != 1 || len(announced) != 1 || announced[0] != entries[0].Id {
		t.Fatalf("merged entries=%d announced=%v", len(entries), announced)
	}
	activities, err := app.FindAllRecords("activitypub_activities")
	if err != nil {
		t.Fatal(err)
	}
	if len(activities) != 0 {
		t.Fatalf("sync wrote %d activities directly", len(activities))
	}
}

func TestPluginSyncEntrypointsEnqueueAutoMergedEntry(t *testing.T) {
	for _, entrypoint := range []string{"manual", "scheduled"} {
		t.Run(entrypoint, func(t *testing.T) {
			f := newPluginSyncIntegrationFixture(t, map[string]any{"merge": map[string]any{"enabled": true}})
			if entrypoint == "scheduled" {
				t.Chdir(f.pluginRoot)
				if dir := pluginsystem.PluginDir(); dir != filepath.Join("data", "plugins") {
					t.Fatalf("scheduled sync would not use the temporary plugin bundle: %s", dir)
				}
			}
			file, err := filesystem.NewFileFromBytes([]byte(pluginSyncIntegrationGPX), "route.gpx")
			if err != nil {
				t.Fatal(err)
			}
			target := saveRemoteChildRecord(t, f.app, "trails", map[string]any{
				"name": "Ridge", "author": f.actor.Id, "public": true, "gpx": file, "iri": "https://local.example/api/v1/trail/ridge",
			})
			item := pluginSyncIntegrationItem("walk-1", "Ridge")
			providerErr := errors.New("test provider failure")
			fail, detailCalls := true, 0
			usePluginSyncIntegrationRuntime(t, syncLimitTestSession{call: func(_ context.Context, export string, _ []byte) ([]byte, error) {
				switch export {
				case "list_routes_v1":
					if !pluginsystem.InstanceBusy(f.instance.Id) {
						t.Error("plugin ran without its instance reservation")
					}
					release, _, err := f.limiter.startManual("other-instance", "other-user")
					if release != nil {
						release()
					}
					if !errors.Is(err, errPluginSyncBusy) {
						t.Errorf("running sync did not reserve the shared slot: %v", err)
					}
					if fail {
						return nil, providerErr
					}
					return json.Marshal(pluginSystemListOutput{Items: []pluginsystem.TrailSummary{{Source: item.Source}}})
				case "get_route_detail_v1":
					detailCalls++
					return json.Marshal(pluginSystemDetailOutput{Item: item})
				default:
					return nil, errors.New("unexpected export " + export)
				}
			}})

			var announced []string
			announce := func(entry *core.Record) {
				if entry.Collection().Name != "summit_logs" || entry.GetString("author") != f.actor.Id || entry.GetString("trail") != target.Id {
					t.Errorf("announced incorrect object: %v", entry.PublicExport())
				}
				announced = append(announced, entry.Id)
				f.updates.EnqueueCreate(entry)
			}
			run := func(want error) {
				t.Helper()
				if entrypoint == "manual" {
					f.manualSync(t, announce)
				} else {
					err := PluginSystemSyncConfigured(t.Context(), f.app, f.search, announce)
					if !errors.Is(err, want) {
						t.Fatalf("scheduled sync error = %v, want %v", err, want)
					}
					f.requireReleased(t)
				}
			}
			run(providerErr)
			if instance := f.storedInstance(t); len(pluginsystem.JSONMapFromRecord(instance, "last_error")) == 0 {
				t.Fatal("provider error was not stored")
			}
			if detailCalls != 0 || len(announced) != 0 {
				t.Fatalf("failed sync: detail calls = %d, announcements = %v", detailCalls, announced)
			}
			fail = false
			run(nil)
			run(nil) // the same provider item is already imported

			logs, err := f.app.FindAllRecords("summit_logs", dbx.HashExp{"trail": target.Id})
			if err != nil || len(logs) != 1 || detailCalls != 1 || !slices.Equal(announced, []string{logs[0].Id}) {
				t.Fatalf("merged logs = %v, error = %v, detail calls = %d, announcements = %v", logs, err, detailCalls, announced)
			}
			if n := len(f.activities(t)); n != 0 {
				t.Fatalf("merge wrote %d activities directly instead of enqueuing", n)
			}
			object := f.flushOneCreate(t)
			if object["inReplyTo"] != target.GetString("iri") {
				t.Fatalf("Create did not describe a summit log on the merge target: %v", object)
			}
		})
	}
}

const pluginSyncIntegrationGPX = `<gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1"><trk><trkseg><trkpt lat="46.5" lon="7.5"/><trkpt lat="46.51" lon="7.52"/></trkseg></trk></gpx>`

func pluginSyncIntegrationItem(id, name string) pluginsystem.TrailImport {
	started := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)
	return pluginsystem.TrailImport{
		Source: pluginsystem.TrailImportSource{Provider: "sync-fixture", ExternalID: id}, Name: name, StartedAt: &started,
		Track: pluginsystem.Track{Format: "gpx", ContentBase64: base64.StdEncoding.EncodeToString([]byte(pluginSyncIntegrationGPX))},
	}
}

type pluginSyncIntegrationFixture struct {
	app        *core.BaseApp
	actor      *core.Record
	instance   *core.Record
	token      string
	pluginRoot string
	search     meilisearch.ServiceManager
	updates    *hooks.FederationUpdates
	limiter    *pluginSyncLimiter
}

func newPluginSyncIntegrationFixture(t *testing.T, hostConfig map[string]any) *pluginSyncIntegrationFixture {
	t.Helper()
	app := newRemoteRealSchemaApp(t)
	user := saveRemoteChildRecord(t, app, "users", map[string]any{
		"username": "walker", "email": "walker@local.example", "password": "test-password",
	})
	actorIRI := "https://local.example/api/v1/activitypub/user/walker"
	actor := saveRemoteChildRecord(t, app, "activitypub_actors", map[string]any{
		"user": user.Id, "username": "walker", "preferred_username": "walker", "is_local": true,
		"domain": "local.example", "iri": actorIRI, "public_key": "test-key",
		"inbox": actorIRI + "/inbox", "followers": actorIRI + "/followers",
	})
	token, err := user.NewAuthToken()
	if err != nil {
		t.Fatal(err)
	}
	manifest := pluginsystem.Manifest{
		ManifestVersion: pluginsystem.ManifestVersion, ID: "sync-fixture", Type: pluginsystem.PluginTypeTrails, Name: "Sync fixture", Version: "1.0",
		Runtime: pluginsystem.RuntimeManifest{Type: pluginsystem.RuntimeWASM, Entrypoint: "plugin.wasm"},
		Capabilities: []pluginsystem.CapabilityManifest{
			{Name: "list_routes", Version: "v1", Export: "list_routes_v1"},
			{Name: "get_route_detail", Version: "v1", Export: "get_route_detail_v1"},
		},
		HostConfig: hostConfig,
	}
	data, err := json.Marshal(manifest)
	if err != nil {
		t.Fatal(err)
	}
	root := t.TempDir()
	pluginsDir := filepath.Join(root, "data", "plugins")
	dir := filepath.Join(pluginsDir, manifest.ID)
	if err := os.MkdirAll(dir, 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "plugin.json"), data, 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, manifest.Runtime.Entrypoint), []byte("\x00asm\x01\x00\x00\x00"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := pluginsystem.NewManager(app, pluginsDir).SyncInstalledPlugins(t.Context()); err != nil {
		t.Fatal(err)
	}
	instance := saveRemoteChildRecord(t, app, "plugin_instances", map[string]any{
		"user": user.Id, "plugin_id": manifest.ID, "enabled": true, "status": "configured",
	})
	search := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusAccepted)
		w.Write([]byte(`{"taskUid":1,"status":"enqueued"}`))
	}))
	t.Cleanup(search.Close)
	updates := hooks.NewFederationUpdates(app)
	t.Cleanup(func() {
		if err := app.OnTerminate().Trigger(&core.TerminateEvent{App: app}); err != nil {
			t.Error(err)
		}
	})
	limiter := newPluginSyncLimiter(0, 1)
	usePluginSyncLimiter(t, limiter)
	return &pluginSyncIntegrationFixture{
		app: app, actor: actor, instance: instance, token: token, pluginRoot: root,
		search: meilisearch.New(search.URL), updates: updates, limiter: limiter,
	}
}

func usePluginSyncIntegrationRuntime(t *testing.T, session pluginsystem.RuntimeSession) {
	t.Helper()
	original := pluginRuntimeFor
	pluginRuntimeFor = func(pluginsystem.LocalPlugin) (pluginsystem.Runtime, error) {
		return &reopenTestRuntime{session: session}, nil
	}
	t.Cleanup(func() { pluginRuntimeFor = original })
}

func (f *pluginSyncIntegrationFixture) manualSync(t *testing.T, announce func(*core.Record)) {
	t.Helper()
	router, err := apis.NewRouter(f.app)
	if err != nil {
		t.Fatal(err)
	}
	router.POST("/plugins/sync", PluginSystemSync(f.search, announce))
	handler, err := router.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	body, err := json.Marshal(pluginSyncRequest{InstanceID: f.instance.Id})
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(t.Context())
	defer cancel()
	req := httptest.NewRequestWithContext(ctx, http.MethodPost, "/plugins/sync", bytes.NewReader(body))
	req.Header.Set("Authorization", f.token)
	req.Header.Set("Content-Type", "application/json")
	response := httptest.NewRecorder()
	handler.ServeHTTP(response, req)
	cancel()
	if response.Code != http.StatusAccepted {
		t.Fatalf("manual sync status = %d: %s", response.Code, response.Body.String())
	}
	f.requireReleased(t)
}

func (f *pluginSyncIntegrationFixture) requireReleased(t *testing.T) {
	t.Helper()
	f.limiter.mu.Lock()
	running, freed := f.limiter.running, f.limiter.freed
	f.limiter.mu.Unlock()
	if running > 0 {
		select {
		case <-freed:
		case <-time.After(8 * time.Second):
			t.Fatal("sync leaked its slot")
		}
	}
	f.limiter.mu.Lock()
	running = f.limiter.running
	f.limiter.mu.Unlock()
	if running != 0 || pluginsystem.InstanceBusy(f.instance.Id) {
		t.Fatalf("sync leaked a reservation (running=%d)", running)
	}
}

func (f *pluginSyncIntegrationFixture) storedInstance(t *testing.T) *core.Record {
	t.Helper()
	instance, err := f.app.FindRecordById("plugin_instances", f.instance.Id)
	if err != nil {
		t.Fatal(err)
	}
	return instance
}

func (f *pluginSyncIntegrationFixture) activities(t *testing.T) []*core.Record {
	t.Helper()
	activities, err := f.app.FindAllRecords("activitypub_activities")
	if err != nil {
		t.Fatal(err)
	}
	return activities
}

func (f *pluginSyncIntegrationFixture) flushOneCreate(t *testing.T) map[string]any {
	t.Helper()
	if err := f.app.OnTerminate().Trigger(&core.TerminateEvent{App: f.app}); err != nil {
		t.Fatal(err)
	}
	activities := f.activities(t)
	if len(activities) != 1 || activities[0].GetString("type") != "Create" || activities[0].GetString("actor") != f.actor.GetString("iri") {
		t.Fatalf("activities after queue flush = %v; want one Create by the importing actor", activities)
	}
	// The ActivityPub serializer emits a singleton audience as a string.
	var cc string
	if err := activities[0].UnmarshalJSONField("cc", &cc); err != nil || cc != f.actor.GetString("followers") {
		t.Fatalf("unexpected Create audience: cc=%q, error=%v", cc, err)
	}
	var object map[string]any
	if err := activities[0].UnmarshalJSONField("object", &object); err != nil {
		t.Fatal(err)
	}
	return object
}
