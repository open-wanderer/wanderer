package routes

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"
	"github.com/pocketbase/pocketbase/tools/security"

	"pocketbase/pluginsystem"
	"pocketbase/util"
)

const (
	sendFixtureID        = "neutral-send"
	sendFixturePassword  = "neutral-fixture-credential"
	sendFixtureTrackBody = `<trk><trkseg><trkpt lat="47" lon="8"/></trkseg></trk></gpx>`
	sendFixtureGPXStart  = `<gpx xmlns="http://www.topografix.com/GPX/1/1" version="1.1">`
	sendFixtureTrack     = sendFixtureGPXStart + sendFixtureTrackBody
	sendFixtureStoredGPX = sendFixtureGPXStart + `<wpt lat="45" lon="7"><name>Deleted in Wanderer</name></wpt><wpt lat="46" lon="7"><name>Old name</name></wpt>` + sendFixtureTrackBody
	sendFixtureRouteID   = "identity-from-provider"
)

func TestTrailSendWASMIntegration(t *testing.T) {
	// Admission is initialized once per backend process. A separate test
	// process for each configuration exercises the real limits and semaphore.
	if scenario := os.Getenv("WANDERER_TEST_TRAIL_SEND_SCENARIO"); scenario != "" {
		wasm := os.Getenv("WANDERER_TEST_TRAIL_SEND_WASM")
		useTrailSendWorker(t)
		switch scenario {
		case "protocols":
			testTrailSendWASMProtocols(t, wasm)
		case "scheduled", "manual":
			testTrailSendWASMAdmission(t, wasm, scenario)
		default:
			t.Fatalf("unknown fixture scenario: %s", scenario)
		}
		return
	}

	tinygo, err := exec.LookPath("tinygo")
	if err != nil {
		if os.Getenv("WANDERER_PLUGIN_SEND_GUEST_TEST") == "1" {
			t.Fatal(err)
		}
		t.Skip("TinyGo is required to compile the neutral send fixture")
	}
	wasm := filepath.Join(t.TempDir(), "neutral-send.wasm")
	buildCtx, cancel := context.WithTimeout(t.Context(), 2*time.Minute)
	defer cancel()
	build := exec.CommandContext(buildCtx, tinygo, "build", "-target=wasi", "-scheduler=none", "-no-debug", "-o", wasm, ".")
	build.Dir = filepath.Join("..", "pluginsystem", "testdata", "trail_send_guest")
	build.Env = append(os.Environ(), "GOFLAGS=-mod=readonly -buildvcs=false")
	if out, err := build.CombinedOutput(); err != nil {
		t.Fatalf("build neutral fixture: %v\n%s", err, out)
	}
	testBin, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	templateDir := realSchemaTemplate(t)
	pattern := "^" + regexp.QuoteMeta(t.Name()) + "$"
	for _, scenario := range []struct{ name, maxWorkers string }{{"protocols", "1"}, {"scheduled", "1"}, {"manual", "2"}} {
		t.Run(scenario.name, func(t *testing.T) {
			ctx, cancel := context.WithTimeout(t.Context(), 45*time.Second)
			defer cancel()
			test := exec.CommandContext(ctx, testBin, "-test.run="+pattern, "-test.v")
			test.Env = append(os.Environ(),
				"WANDERER_TEST_TRAIL_SEND_SCENARIO="+scenario.name, "WANDERER_TEST_TRAIL_SEND_WASM="+wasm,
				"WANDERER_TEST_TRAIL_SEND_SCHEMA="+templateDir,
				"WANDERER_PLUGIN_WORKER_MAX="+scenario.maxWorkers, "WANDERER_PLUGIN_WORKER_SLOT_TIMEOUT=250ms",
				"WANDERER_PLUGIN_WORKER_SESSION_TIMEOUT=30s", "WANDERER_PLUGIN_WORKER_EXPORT_TIMEOUT=10s",
				"POCKETBASE_PLUGIN_SYNC_MAX_RUNNING=2", "POCKETBASE_PLUGIN_SYNC_COOLDOWN=0s", "POCKETBASE_PLUGIN_SYNC_TIMEOUT=12s",
				"GORACE=atexit_sleep_ms=0")
			if out, err := test.CombinedOutput(); err != nil {
				t.Fatalf("neutral fixture (%s): %v\n%s", scenario.name, err, out)
			} else {
				t.Logf("%s", out)
			}
		})
	}
}

// The shim runs the backend's real worker entrypoint, not a substitute for
// WorkerRuntime or the worker RPC.
func TestTrailSendWASMWorkerProcess(t *testing.T) {
	if os.Getenv("WANDERER_TEST_TRAIL_SEND_WORKER") == "1" {
		os.Exit(pluginsystem.RunPluginWorker(t.Context(), os.Stdin, os.Stdout, os.Stderr))
	}
}

func useTrailSendWorker(t *testing.T) {
	t.Helper()
	if bin := os.Getenv("WANDERER_TEST_TRAIL_SEND_WORKER_BIN"); bin != "" {
		t.Setenv("WANDERER_PLUGIN_WORKER_BIN", bin)
		return
	}
	executable, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	quoted := "'" + strings.ReplaceAll(executable, "'", "'\"'\"'") + "'"
	path := filepath.Join(t.TempDir(), "worker")
	if err := os.WriteFile(path, []byte("#!/bin/sh\nexport WANDERER_TEST_TRAIL_SEND_WORKER=1\nexec "+quoted+" -test.run='^TestTrailSendWASMWorkerProcess$'\n"), 0o700); err != nil {
		t.Fatal(err)
	}
	t.Setenv("WANDERER_PLUGIN_WORKER_BIN", path)
}

// The real connector policy never permits loopback. Bind specifically to a
// private address on this host and allow it in the fixture's admin config.
// There is no test override of DNS, policy, or the request/response executor.
func trailSendFixtureProvider(t *testing.T, handler http.HandlerFunc) string {
	t.Helper()
	addresses, err := net.InterfaceAddrs()
	if err != nil {
		t.Fatal(err)
	}
	for _, address := range addresses {
		prefix, err := netip.ParsePrefix(address.String())
		if err != nil || !prefix.Addr().Is4() || !prefix.Addr().IsPrivate() {
			continue
		}
		listener, err := net.Listen("tcp4", net.JoinHostPort(prefix.Addr().String(), "0"))
		if err != nil {
			continue
		}
		server := &httptest.Server{Listener: listener, Config: &http.Server{Handler: handler}}
		server.Start()
		t.Cleanup(server.Close)
		return server.URL
	}
	if os.Getenv("WANDERER_PLUGIN_SEND_GUEST_TEST") == "1" {
		t.Fatal("real connector fixture requires a local private IPv4 address")
	}
	t.Skip("real connector fixture requires a local private IPv4 address")
	return ""
}

type trailSendWASMFixture struct {
	app     core.App
	handler http.Handler
}

func newTrailSendWASMFixture(t *testing.T, wasm, providerURL string) *trailSendWASMFixture {
	t.Helper()
	templateDir := os.Getenv("WANDERER_TEST_TRAIL_SEND_SCHEMA")
	if templateDir == "" {
		t.Fatal("real-schema fixture template is missing")
	}
	app := newRealSchemaAppFromTemplate(t, templateDir)
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", "0123456789abcdef0123456789abcdef")
	manifest := pluginsystem.Manifest{
		ManifestVersion: "1.0", ID: sendFixtureID, Type: "trails", Name: "Neutral Send", Version: "1.0.0",
		Runtime: pluginsystem.RuntimeManifest{Type: pluginsystem.RuntimeWASM, Entrypoint: filepath.Base(wasm)},
		Capabilities: []pluginsystem.CapabilityManifest{
			{Name: "prepare_trail_send", Version: "v1", Export: "prepare_trail_send_v1"},
			{Name: "prepare_trail_send", Version: "v2", Export: "prepare_trail_send_v2", Supports: &pluginsystem.CapabilitySupport{Waypoints: &struct{}{}}},
			{Name: "list_routes", Version: "v1", Export: "list_routes_v1"},
			{Name: "get_route_detail", Version: "v1", Export: "get_route_detail_v1"},
		},
		Auth: pluginsystem.AuthManifest{Contexts: map[string]pluginsystem.AuthContext{"test_session": {
			Type: pluginsystem.AuthTypeSession, SecretFields: []string{"password"},
			Refresh: &pluginsystem.AuthRefresh{Mode: pluginsystem.AuthRefreshModePlugin, Function: "refresh_session_v1"},
		}}},
		Permissions: pluginsystem.PermissionManifest{
			Network: pluginsystem.NetworkPermissions{Connectors: []pluginsystem.ConnectorTargetPermission{
				{Name: "api", Type: pluginsystem.ConnectorTypeConfigured, ConfigKey: "api", AllowedPathPrefixes: []string{"/v1"}, Auth: []string{"test_session"}},
			}},
			Auth:      []string{"test_session"},
			Uploads:   pluginsystem.UploadPermissions{MaxBytes: 64 << 10, ContentTypes: []string{"multipart/form-data", "application/json"}},
			Downloads: pluginsystem.DownloadPermissions{MaxBytes: 16 << 10, ContentTypes: []string{"application/json"}},
		},
	}
	if err := pluginsystem.ValidateManifest(manifest); err != nil {
		t.Fatal(err)
	}
	saveRemoteChildRecord(t, app, "installed_plugins", map[string]any{
		"plugin_id": manifest.ID, "name": manifest.Name, "type": manifest.Type, "version": manifest.Version,
		"runtime": manifest.Runtime.Type, "manifest": manifest, "path": filepath.Dir(wasm), "status": "available",
		"config": map[string]any{"host": map[string]any{"connectors": map[string]any{
			"api": map[string]any{"baseURL": providerURL, "allowPrivate": true},
		}}},
	})

	router, err := apis.NewRouter(app)
	if err != nil {
		t.Fatal(err)
	}
	router.POST("/plugins/trail-send", PluginSystemTrailSend)
	router.POST("/plugins/sync", PluginSystemSync(nil))
	handler, err := router.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	return &trailSendWASMFixture{app: app, handler: handler}
}

type trailSendAccount struct {
	token    string
	actor    *core.Record
	instance *core.Record
}

func (f *trailSendWASMFixture) account(t *testing.T, name, mode string) trailSendAccount {
	t.Helper()
	users, err := f.app.FindCollectionByNameOrId("users")
	if err != nil {
		t.Fatal(err)
	}
	user := core.NewRecord(users)
	user.SetEmail(name + "@example.test")
	user.SetPassword("neutral-local-user-password")
	if err := f.app.Save(user); err != nil {
		t.Fatal(err)
	}
	token, err := user.NewAuthToken()
	if err != nil {
		t.Fatal(err)
	}
	actor := saveRemoteChildRecord(t, f.app, "activitypub_actors", map[string]any{
		"user": user.Id, "username": name, "preferred_username": name, "domain": "local.example",
		"iri": "https://local.example/users/" + name, "inbox": "https://local.example/users/" + name + "/inbox", "public_key": "test-key",
	})
	encrypted, err := security.Encrypt([]byte(sendFixturePassword), os.Getenv("POCKETBASE_ENCRYPTION_KEY"))
	if err != nil {
		t.Fatal(err)
	}
	instance := saveRemoteChildRecord(t, f.app, "plugin_instances", map[string]any{
		"user": user.Id, "plugin_id": sendFixtureID, "enabled": true, "status": "configured",
		"auth": map[string]any{"password": encrypted}, "state": map[string]any{"sentinel": "state before any sync"},
		// A user-owned connector setting must not replace the admin's grant.
		"config": map[string]any{"plugin": map[string]any{"mode": mode}, "host": map[string]any{"connectors": map[string]any{
			"api": map[string]any{"baseURL": "http://127.0.0.1:1", "allowPrivate": false},
		}}},
	})
	return trailSendAccount{token: token, actor: actor, instance: instance}
}

func (f *trailSendWASMFixture) trail(t *testing.T, author *core.Record, public bool, storedGPX string) *core.Record {
	t.Helper()
	gpx, err := filesystem.NewFileFromBytes([]byte(storedGPX), "route.gpx")
	if err != nil {
		t.Fatal(err)
	}
	return saveRemoteChildRecord(t, f.app, "trails", map[string]any{"name": "Route for device", "gpx": gpx, "author": author.Id, "public": public})
}

func (f *trailSendWASMFixture) post(ctx context.Context, path, token string, body any) *httptest.ResponseRecorder {
	data, _ := json.Marshal(body)
	req := httptest.NewRequestWithContext(ctx, http.MethodPost, path, bytes.NewReader(data))
	req.Header.Set("Authorization", token)
	req.Header.Set("Content-Type", "application/json")
	response := httptest.NewRecorder()
	f.handler.ServeHTTP(response, req)
	return response
}

func (f *trailSendWASMFixture) send(ctx context.Context, account trailSendAccount, trail *core.Record, protocol string, points bool) *httptest.ResponseRecorder {
	return f.post(ctx, "/plugins/trail-send", account.token, pluginSystemTrailSendRequest{
		PluginID: sendFixtureID, TrailID: trail.Id, Protocol: protocol, IncludeWaypoints: points,
	})
}

func (f *trailSendWASMFixture) instance(t *testing.T, account trailSendAccount) *core.Record {
	t.Helper()
	instance, err := f.app.FindRecordById("plugin_instances", account.instance.Id)
	if err != nil {
		t.Fatal(err)
	}
	return instance
}

func trailSendFixtureSession(t *testing.T, w http.ResponseWriter, r *http.Request) {
	t.Helper()
	var input struct {
		Instance pluginsystem.InstanceRef `json:"instance"`
		Auth     map[string]any           `json:"auth"`
	}
	if err := json.NewDecoder(r.Body).Decode(&input); err != nil || input.Auth["password"] != sendFixturePassword || input.Instance.ID == "" {
		t.Errorf("bad fixture session input: %v", err)
		w.WriteHeader(http.StatusForbidden)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(map[string]string{"token": "fixture-" + input.Instance.ID})
}

func assertTrailSendUpload(t *testing.T, r *http.Request, track, instanceID string) {
	t.Helper()
	if r.Method != http.MethodPost || r.Header.Get("Authorization") != "Bearer fixture-"+instanceID {
		t.Errorf("upload method/auth mismatch: %s %q", r.Method, r.Header.Get("Authorization"))
	}
	file, _, err := r.FormFile("file")
	if err != nil {
		t.Errorf("expected multipart GPX: %v", err)
		return
	}
	defer file.Close()
	if data, err := io.ReadAll(file); err != nil || string(data) != track {
		t.Errorf("wrong uploaded GPX: %q (%v)", data, err)
	}
}

func testTrailSendWASMProtocols(t *testing.T, wasm string) {
	for _, test := range []struct {
		name, protocol, mode, result string
		include, latin1, bom         bool
		uploadStatus, updateStatus   int
	}{
		{name: "implicit-legacy", uploadStatus: 201},
		{name: "explicit-legacy", protocol: "v1", uploadStatus: 201, latin1: true},
		{name: "route-only", protocol: "v2", uploadStatus: 201, result: "complete"},
		{name: "current-waypoints", protocol: "v2", uploadStatus: 201, updateStatus: 204, include: true, result: "complete"},
		{name: "utf8-bom-route-only", protocol: "v2", bom: true, uploadStatus: 201, result: "complete"},
		{name: "utf8-bom-waypoints", protocol: "v2", bom: true, uploadStatus: 201, updateStatus: 204, include: true, result: "complete"},
		{name: "latin1-waypoints", protocol: "v2", uploadStatus: 201, updateStatus: 204, include: true, latin1: true, result: "complete"},
		{name: "upload-rejected-before-http", protocol: "v2", mode: "reject_upload_locally", include: true, result: "failed"},
		{name: "failure-after-upload", protocol: "v2", uploadStatus: 201, updateStatus: 422, include: true, result: "partial"},
		{name: "contradictory-final-after-upload", protocol: "v2", mode: "contradict_rejected_update", uploadStatus: 201, updateStatus: 422, include: true, result: "unknown"},
		{name: "retry-after-rejected-update", protocol: "v2", mode: "retry_rejected_update", uploadStatus: 201, updateStatus: 422, include: true, result: "unknown"},
		{name: "worker-trap-after-upload", protocol: "v2", mode: "trap_after_upload", uploadStatus: 201, include: true, result: "unknown"},
		{name: "no-mutation-redirect", protocol: "v2", uploadStatus: 307, include: true, result: "unknown"},
	} {
		t.Run(test.name, func(t *testing.T) {
			storedGPX, sendGPX := sendFixtureStoredGPX, sendFixtureTrack
			if test.latin1 {
				storedGPX, sendGPX = sendLatin1StoredGPX, sendLatin1WaypointlessGPX
			}
			if test.bom {
				storedGPX, sendGPX = "\uFEFF"+storedGPX, "\uFEFF"+sendGPX
			}
			if test.protocol != "v2" {
				sendGPX = storedGPX
			}
			var account trailSendAccount
			var trail, point *core.Record
			var mu sync.Mutex
			var requests []string
			ready := make(chan struct{})
			markReady := sync.OnceFunc(func() { close(ready) })
			defer markReady()
			provider := trailSendFixtureProvider(t, func(w http.ResponseWriter, r *http.Request) {
				<-ready
				mu.Lock()
				requests = append(requests, r.Method+" "+r.URL.Path)
				mu.Unlock()
				switch r.URL.Path {
				case "/v1/session":
					trailSendFixtureSession(t, w, r)
				case "/v1/routes", "/v1/legacy-routes":
					if test.uploadStatus == 0 {
						t.Error("unexpected upload")
						w.WriteHeader(http.StatusBadRequest)
						return
					}
					assertTrailSendUpload(t, r, sendGPX, account.instance.Id)
					if r.URL.Path == "/v1/legacy-routes" && r.Header.Get("X-Fixture-Trail-Id") != trail.Id {
						t.Error("v1 guest did not receive the local trail ID")
					}
					if test.uploadStatus == http.StatusTemporaryRedirect {
						w.Header().Set("Location", "/v1/redirected")
					}
					w.Header().Set("Content-Type", "application/json")
					w.Header().Set("Set-Cookie", "secret-session=not-for-guest")
					w.WriteHeader(test.uploadStatus)
					_, _ = io.WriteString(w, `{"id":"`+sendFixtureRouteID+`"}`)
				case "/v1/routes/" + sendFixtureRouteID:
					if test.updateStatus == 0 {
						t.Error("unexpected update")
						w.WriteHeader(http.StatusBadRequest)
						return
					}
					if r.Method != http.MethodPut || r.Header.Get("Authorization") != "Bearer fixture-"+account.instance.Id {
						t.Errorf("update method/auth mismatch: %s %q", r.Method, r.Header.Get("Authorization"))
					}
					var body struct {
						Waypoints []pluginsystem.TrailSendWaypoint `json:"waypoints"`
					}
					if err := json.NewDecoder(r.Body).Decode(&body); err != nil || len(body.Waypoints) != 1 ||
						body.Waypoints[0] != (pluginsystem.TrailSendWaypoint{ID: point.Id, Name: "Current water stop", Description: "Edited description", Lat: 47.2, Lon: 8.1, Icon: "water"}) {
						t.Errorf("wrong current waypoint payload: %+v (%v)", body, err)
					}
					w.WriteHeader(test.updateStatus)
				default:
					t.Errorf("unexpected outbound request: %s %s", r.Method, r.URL.Path)
					w.WriteHeader(http.StatusBadRequest)
				}
			})
			fixture := newTrailSendWASMFixture(t, wasm, provider)
			account = fixture.account(t, "owner", test.mode)
			trail = fixture.trail(t, account.actor, false, storedGPX)
			deleted := saveRemoteChildRecord(t, fixture.app, "waypoints", map[string]any{"trail": trail.Id, "author": account.actor.Id, "name": "Deleted in Wanderer", "lat": 45, "lon": 7})
			point = saveRemoteChildRecord(t, fixture.app, "waypoints", map[string]any{"trail": trail.Id, "author": account.actor.Id, "name": "Old name", "lat": 46, "lon": 7})
			if err := fixture.app.Delete(deleted); err != nil {
				t.Fatal(err)
			}
			point.Load(map[string]any{"name": "Current water stop", "description": "Edited description", "lat": 47.2, "lon": 8.1, "icon": "water"})
			if err := fixture.app.Save(point); err != nil {
				t.Fatal(err)
			}
			markReady()

			ctx, cancel := context.WithTimeout(t.Context(), 8*time.Second)
			defer cancel()
			response := fixture.send(ctx, account, trail, test.protocol, test.include)
			result := assertTrailSendOutcome(t, response, test.result)
			if test.result == "complete" || test.result == "partial" || test.updateStatus != 0 {
				if result.Route.Status != "transferred" || result.RemoteResource == nil || result.RemoteResource.ID != sendFixtureRouteID {
					t.Fatalf("confirmed route was lost: %+v", result)
				}
			}
			wantCounts := pluginsystem.TrailSendWaypointCounts{}
			if test.include {
				wantCounts.Requested = 1
				switch test.result {
				case "complete":
					wantCounts.Transferred = 1
				case "partial", "failed":
					wantCounts.Skipped = 1
				case "unknown":
					wantCounts.Unknown = 1
				}
				if len(result.WaypointResults) != 1 || result.WaypointResults[0].ID != point.Id {
					t.Fatalf("wrong result identities: %+v", result)
				}
			}
			if result.WaypointCounts != wantCounts {
				t.Fatalf("waypoint counts = %+v, want %+v", result.WaypointCounts, wantCounts)
			}
			wantUpload := "/v1/routes"
			if test.protocol != "v2" {
				wantUpload = "/v1/legacy-routes"
			}
			want := []string{"POST /v1/session"}
			if test.uploadStatus != 0 {
				want = append(want, "POST "+wantUpload)
			}
			if test.updateStatus != 0 {
				want = append(want, "PUT /v1/routes/"+sendFixtureRouteID)
			}
			mu.Lock()
			got := slices.Clone(requests)
			mu.Unlock()
			if !slices.Equal(got, want) {
				t.Fatalf("provider calls = %v, want %v", got, want)
			}
			if stored, err := util.ReadTrailGPX(fixture.app, trail); err != nil || string(stored) != storedGPX {
				t.Fatalf("stored GPX was changed: %v", err)
			}
			assertTrailSendInstanceUnchanged(t, fixture, account)
		})
	}
}

func assertTrailSendOutcome(t *testing.T, response *httptest.ResponseRecorder, status string) pluginsystem.TrailSendResult {
	t.Helper()
	var body struct {
		OK     bool                         `json:"ok"`
		Result pluginsystem.TrailSendResult `json:"result"`
	}
	if response.Code != http.StatusOK || json.Unmarshal(response.Body.Bytes(), &body) != nil ||
		body.OK != (status == "" || status == "complete") || body.Result.Status != status {
		t.Fatalf("want send status %q, got HTTP %d: %.1024s", status, response.Code, response.Body)
	}
	if strings.Contains(response.Body.String(), "secret-session") || strings.Contains(response.Body.String(), sendFixturePassword) {
		t.Fatal("send result exposed fixture credentials or provider headers")
	}
	return body.Result
}

func assertTrailSendInstanceUnchanged(t *testing.T, fixture *trailSendWASMFixture, account trailSendAccount) {
	t.Helper()
	stored := fixture.instance(t, account)
	for _, field := range []string{"auth", "config", "state", "status", "last_error", "last_sync_at", "retry_not_before"} {
		if stored.GetString(field) != account.instance.GetString(field) {
			t.Errorf("send changed stored %s", field)
		}
	}
}

func testTrailSendWASMAdmission(t *testing.T, wasm, scenario string) {
	manual := scenario == "manual"
	syncEntered, syncGate := make(chan string, 2), make(chan struct{})
	uploadEntered, uploadGate := make(chan struct{}, 1), make(chan struct{})
	var syncing, sending trailSendAccount
	ready := make(chan struct{})
	markReady := sync.OnceFunc(func() { close(ready) })
	defer markReady()
	provider := trailSendFixtureProvider(t, func(w http.ResponseWriter, r *http.Request) {
		<-ready
		switch r.URL.Path {
		case "/v1/session":
			trailSendFixtureSession(t, w, r)
		case "/v1/list":
			var list pluginSystemListInput
			if err := json.NewDecoder(r.Body).Decode(&list); err != nil || list.Instance.ID != syncing.instance.Id ||
				list.Auth["password"] != sendFixturePassword || list.Options["mode"] != "sync-only" || list.Limits.MaxItems != defaultPluginSyncBatchLimit {
				t.Errorf("bad sync input: %v", err)
				w.WriteHeader(http.StatusBadRequest)
				return
			}
			cursor, _ := list.State["cursor"].(string)
			select {
			case syncEntered <- cursor:
			case <-r.Context().Done():
				return
			}
			select {
			case <-syncGate:
			case <-r.Context().Done():
				return
			}
			out := pluginSystemListOutput{}
			if cursor == "" {
				out.HasMore, out.State = true, map[string]any{"cursor": "next"}
			}
			w.Header().Set("Content-Type", "application/json")
			_ = json.NewEncoder(w).Encode(out)
		case "/v1/routes":
			assertTrailSendUpload(t, r, sendFixtureTrack, sending.instance.Id)
			select {
			case uploadEntered <- struct{}{}:
			case <-r.Context().Done():
				return
			}
			select {
			case <-uploadGate:
			case <-r.Context().Done():
				return
			}
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(http.StatusCreated)
			_, _ = io.WriteString(w, `{"id":"`+sendFixtureRouteID+`"}`)
		default:
			t.Errorf("unexpected request during admission: %s %s", r.Method, r.URL.Path)
			w.WriteHeader(http.StatusBadRequest)
		}
	})
	fixture := newTrailSendWASMFixture(t, wasm, provider)
	syncing = fixture.account(t, "syncing", "sync-only")
	sending = fixture.account(t, "sending", "")
	queued := fixture.account(t, "queued", "")
	trail := fixture.trail(t, syncing.actor, true, sendFixtureStoredGPX)
	plugin, err := localPlugin(fixture.app, sendFixtureID)
	if err != nil {
		t.Fatal(err)
	}
	markReady()

	ctx, cancel := context.WithTimeout(t.Context(), 12*time.Second)
	syncNow := func(account trailSendAccount) *httptest.ResponseRecorder {
		return fixture.post(ctx, "/plugins/sync", account.token, pluginSyncRequest{InstanceID: account.instance.Id})
	}
	releaseSync := sync.OnceFunc(func() { close(syncGate) })
	releaseUpload := sync.OnceFunc(func() { close(uploadGate) })
	var jobs sync.WaitGroup
	defer func() {
		cancel()
		releaseSync()
		releaseUpload()
		jobs.Wait()
		// The production manual endpoint starts its own background goroutine.
		// Join via its instance lock before the app's DB cleanup, even on failure.
		cleanup, finish := context.WithTimeout(context.Background(), 15*time.Second)
		defer finish()
		waitForSendFixtureUnlock(t, cleanup, syncing.instance.Id)
	}()
	syncDone := make(chan error, 1)
	if manual {
		if response := syncNow(syncing); response.Code != http.StatusAccepted {
			t.Fatalf("manual sync did not start: %d %s", response.Code, response.Body)
		}
	} else {
		if response := syncNow(syncing); response.Code != http.StatusForbidden {
			t.Fatalf("one worker must keep manual sync disabled: %d %s", response.Code, response.Body)
		}
		jobs.Go(func() {
			_, skipped, err := syncPluginInstanceLocked(ctx, fixture.app, nil, plugin, syncing.instance.Id)
			if skipped {
				t.Error("scheduled sync unexpectedly skipped")
			}
			syncDone <- err
		})
	}
	if cursor := awaitTrailSendFixture(t, ctx, syncEntered); cursor != "" {
		t.Fatalf("sync resumed from stale cursor %q", cursor)
	}
	if fixture.instance(t, syncing).GetString("status") != "syncing" {
		t.Fatal("sync lost its status before the worker was released")
	}
	for _, protocol := range []string{"", "v2"} {
		response := fixture.send(ctx, syncing, trail, protocol, false)
		if response.Code != http.StatusConflict || !strings.Contains(response.Body.String(), "plugin_instance_busy") {
			t.Fatalf("send %q overlapped the same instance: %d %s", protocol, response.Code, response.Body)
		}
	}

	sendDone := make(chan *httptest.ResponseRecorder, 1)
	startSend := func() {
		jobs.Go(func() { sendDone <- fixture.send(ctx, sending, trail, "v2", false) })
		awaitTrailSendFixture(t, ctx, uploadEntered)
	}
	if manual {
		// Manual sync leaves one worker available. A different connection
		// can send while the first connection still owns its sync worker.
		startSend()
	}
	waitStart := time.Now()
	response := fixture.send(ctx, queued, trail, "v2", false)
	waited := time.Since(waitStart)
	if response.Code != http.StatusBadRequest || !strings.Contains(strings.ToLower(response.Body.String()), "plugin runtime is unavailable") ||
		!strings.Contains(response.Body.String(), `"code":"send_runtime_unavailable"`) ||
		waited < 200*time.Millisecond || waited > 2*time.Second || pluginsystem.InstanceBusy(queued.instance.Id) {
		t.Fatalf("interactive slot wait did not end cleanly: %v, %d %s", waited, response.Code, response.Body)
	}
	assertTrailSendInstanceUnchanged(t, fixture, queued)
	releaseSync()
	if cursor := awaitTrailSendFixture(t, ctx, syncEntered); cursor != "next" {
		t.Fatalf("sync did not keep its page state: %q", cursor)
	}
	if !manual {
		if err := awaitTrailSendFixture(t, ctx, syncDone); err != nil {
			t.Fatal(err)
		}
		startSend()
	}
	waitForSendFixtureUnlock(t, ctx, syncing.instance.Id)
	synced := fixture.instance(t, syncing)
	if synced.GetString("status") != "configured" || synced.GetDateTime("last_sync_at").IsZero() ||
		synced.GetString("auth") != syncing.instance.GetString("auth") || len(pluginsystem.JSONMapFromRecord(synced, "state")) != 0 {
		t.Fatal("sync did not finish normally or its credentials/state were trampled")
	}

	if manual {
		response := syncNow(sending)
		if response.Code != http.StatusConflict || !strings.Contains(response.Body.String(), "plugin_instance_busy") {
			t.Fatalf("manual sync overlapped a send: %d %s", response.Code, response.Body)
		}
	}
	if _, skipped, err := syncPluginInstanceLocked(ctx, fixture.app, nil, plugin, sending.instance.Id); err != nil || !skipped {
		t.Fatalf("scheduled sync overlapped a send: skipped=%v err=%v", skipped, err)
	}
	releaseUpload()
	assertTrailSendOutcome(t, awaitTrailSendFixture(t, ctx, sendDone), "complete")
	if pluginsystem.InstanceBusy(sending.instance.Id) {
		t.Fatal("send did not release its instance lock")
	}
	assertTrailSendInstanceUnchanged(t, fixture, sending)
}

func waitForSendFixtureUnlock(t *testing.T, ctx context.Context, id string) {
	t.Helper()
	tick := time.NewTicker(10 * time.Millisecond)
	defer tick.Stop()
	for pluginsystem.InstanceBusy(id) {
		select {
		case <-ctx.Done():
			t.Fatal("sync did not release its instance lock")
		case <-tick.C:
		}
	}
}

func awaitTrailSendFixture[T any](t *testing.T, ctx context.Context, ch <-chan T) T {
	t.Helper()
	select {
	case value := <-ch:
		return value
	case <-ctx.Done():
		t.Fatalf("timed out waiting for neutral fixture: %v", ctx.Err())
		var zero T
		return zero
	}
}
