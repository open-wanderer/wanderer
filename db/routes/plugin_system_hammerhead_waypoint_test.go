package routes

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"encoding/xml"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"slices"
	"sort"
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
	hammerheadFixtureUser      = "1000.synthetic-user"
	hammerheadFixtureRoute     = "1000.synthetic-route"
	hammerheadFixtureRoutePath = "/v1/users/" + hammerheadFixtureUser + "/routes/" + hammerheadFixtureRoute
	hammerheadFixtureUpload    = "/v1/users/" + hammerheadFixtureUser + "/routes/import/file"
	hammerheadFixturePolyline  = "gwxdHwvseAoK?wQoK_XoK"
	hammerheadFixtureEmail     = "provider-fixture@example.test"
	hammerheadFixturePassword  = "synthetic-dashboard-credential"
)

// Compile the real Hammerhead guest and exercise it with the real backend
// worker and HTTP executor, against a synthetic (not captured Dashboard) API.
func TestHammerheadWaypointWASMIntegration(t *testing.T) {
	tinygo, err := exec.LookPath("tinygo")
	if err != nil {
		if os.Getenv("WANDERER_PLUGIN_SEND_GUEST_TEST") == "1" {
			t.Fatal(err)
		}
		t.Skip("TinyGo is required to compile the Hammerhead guest")
	}
	useTrailSendWorker(t)
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", "0123456789abcdef0123456789abcdef")
	source := filepath.Join("..", "..", "plugins", "hammerhead")
	var manifest pluginsystem.Manifest
	if err := json.Unmarshal(readHammerheadFixtureFile(t, filepath.Join(source, "plugin.json")), &manifest); err != nil {
		t.Fatal(err)
	}
	if err := pluginsystem.ValidateManifest(manifest); err != nil {
		t.Fatal(err)
	}
	if send := pluginsystem.SendCapabilities(manifest); send == nil || send.Protocol != "v2" || !send.Waypoints {
		t.Fatalf("shipping manifest does not advertise waypoint sends: %+v", send)
	}
	// Change only the connector destination in the test manifest. Neither
	// the shipping plugin nor this test makes requests to a real account.
	connector := &manifest.Permissions.Network.Connectors[0]
	connector.FixedBaseURL, connector.Type, connector.ConfigKey = "", pluginsystem.ConnectorTypeConfigured, "api"
	if err := pluginsystem.ValidateManifest(manifest); err != nil {
		t.Fatal(err)
	}
	bundleDir := t.TempDir()
	buildCtx, cancelBuild := context.WithTimeout(t.Context(), 2*time.Minute)
	defer cancelBuild()
	build := exec.CommandContext(buildCtx, tinygo, "build", "-target=wasi", "-scheduler=none", "-no-debug", "-o",
		filepath.Join(bundleDir, manifest.Runtime.Entrypoint), ".")
	build.Dir = source
	build.Env = append(os.Environ(), "GOFLAGS=-mod=readonly -buildvcs=false")
	if out, err := build.CombinedOutput(); err != nil {
		t.Fatalf("build Hammerhead: %v\n%s", err, out)
	}
	storedGPX := readHammerheadFixtureFile(t, filepath.Join(source, "testdata", "waypoint-send.gpx"))

	for _, test := range []struct {
		name, result        string
		points, put, verify bool
		wantCounts          pluginsystem.TrailSendWaypointCounts
	}{
		{name: "route-only", result: "complete"},
		{name: "current-waypoints", result: "complete", points: true, put: true, verify: true,
			wantCounts: pluginsystem.TrailSendWaypointCounts{Requested: 2, Transferred: 2}},
		{name: "put-rejected", result: "partial", points: true, put: true,
			wantCounts: pluginsystem.TrailSendWaypointCounts{Requested: 2, Skipped: 2}},
		{name: "verification-failed", result: "unknown", points: true, put: true, verify: true,
			wantCounts: pluginsystem.TrailSendWaypointCounts{Requested: 2, Unknown: 2}},
	} {
		t.Run(test.name, func(t *testing.T) {
			var mu sync.Mutex
			var requests []string
			var updated []byte
			claims := base64.RawURLEncoding.EncodeToString([]byte(`{"sub":"` + hammerheadFixtureUser + `"}`))
			token := "synthetic-header." + claims + ".synthetic-signature"
			provider := trailSendFixtureProvider(t, func(w http.ResponseWriter, r *http.Request) {
				mu.Lock()
				defer mu.Unlock()
				request := r.Method + " " + r.URL.Path
				requests = append(requests, request)
				if r.URL.Path != "/v1/auth/token" && r.Header.Get("Authorization") != "Bearer "+token {
					t.Error("request did not use host-injected session authorization")
					w.WriteHeader(http.StatusUnauthorized)
					return
				}
				switch request {
				case "POST /v1/auth/token":
					var body map[string]string
					if err := json.NewDecoder(r.Body).Decode(&body); err != nil || body["grant_type"] != "password" ||
						body["username"] != hammerheadFixtureEmail || body["password"] != hammerheadFixturePassword {
						t.Errorf("unexpected synthetic auth payload: %v", err)
						w.WriteHeader(http.StatusForbidden)
						return
					}
					w.Header().Set("Content-Type", "application/json")
					_ = json.NewEncoder(w).Encode(map[string]string{"access_token": token})
				case "POST " + hammerheadFixtureUpload:
					assertHammerheadFixtureUpload(t, r)
					w.Header().Set("Content-Type", "application/json")
					w.WriteHeader(http.StatusCreated)
					_ = json.NewEncoder(w).Encode(map[string]string{"id": hammerheadFixtureRoute})
				case "GET " + hammerheadFixtureRoutePath:
					w.Header().Set("Content-Type", "application/json")
					if updated == nil {
						_, _ = io.WriteString(w, `{"id":"`+hammerheadFixtureRoute+`","routePolyline":"`+hammerheadFixturePolyline+`","pointsOfInterest":[],"source":"file","readOnly":true}`)
					} else if test.result == "unknown" {
						w.WriteHeader(http.StatusServiceUnavailable)
					} else {
						_, _ = w.Write(updated)
					}
				case "PUT " + hammerheadFixtureRoutePath:
					body, err := io.ReadAll(r.Body)
					if err != nil || !assertHammerheadFixturePOIs(t, body) {
						t.Errorf("invalid synthetic PUT: %v", err)
						w.WriteHeader(http.StatusBadRequest)
						return
					}
					if test.verify {
						updated = body
						w.WriteHeader(http.StatusNoContent)
					} else {
						w.WriteHeader(http.StatusUnprocessableEntity)
					}
				default:
					t.Errorf("unexpected synthetic request %s", request)
					w.WriteHeader(http.StatusNotFound)
				}
			})
			fixture, account, trail, pointIDs := newHammerheadSendFixture(t, manifest, bundleDir, provider, storedGPX)
			ctx, cancel := context.WithTimeout(t.Context(), 15*time.Second)
			defer cancel()
			req := pluginSystemTrailSendRequest{PluginID: manifest.ID, TrailID: trail.Id}
			if !test.points {
				assertHammerheadBusyEnvelope(t, ctx, fixture, account, req)
			}
			req.Protocol, req.IncludeWaypoints = "v2", test.points
			result := assertTrailSendOutcome(t, fixture.post(ctx, "/plugins/trail-send", account.token, req), test.result)
			if result.WaypointCounts != test.wantCounts || result.Route.Status != "transferred" ||
				result.RemoteResource == nil || result.RemoteResource.ID != hammerheadFixtureRoute {
				t.Fatalf("unexpected send receipt: %+v", result)
			}
			if test.points {
				ids := make([]string, 0, len(result.WaypointResults))
				for _, point := range result.WaypointResults {
					ids = append(ids, point.ID)
				}
				sort.Strings(ids)
				if !slices.Equal(ids, pointIDs) {
					t.Fatalf("got waypoint ids %v, want %v", ids, pointIDs)
				}
			}
			want := []string{"POST /v1/auth/token", "POST " + hammerheadFixtureUpload, "GET " + hammerheadFixtureRoutePath}
			if test.put {
				want = append(want, "PUT "+hammerheadFixtureRoutePath)
			}
			if test.verify {
				want = append(want, "GET "+hammerheadFixtureRoutePath)
			}
			mu.Lock()
			got := slices.Clone(requests)
			mu.Unlock()
			if !slices.Equal(got, want) {
				t.Fatalf("provider calls: got %v, want %v", got, want)
			}
			if stored, err := util.ReadTrailGPX(fixture.app, trail); err != nil || !bytes.Equal(stored, storedGPX) {
				t.Fatalf("stored GPX changed: %v", err)
			}
		})
	}
}

func readHammerheadFixtureFile(t *testing.T, path string) []byte {
	t.Helper()
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	return data
}

func newHammerheadSendFixture(t *testing.T, manifest pluginsystem.Manifest, bundleDir, provider string, gpx []byte) (*trailSendWASMFixture, trailSendAccount, *core.Record, []string) {
	t.Helper()
	app := newRemoteRealSchemaApp(t)
	saveRemoteChildRecord(t, app, "installed_plugins", map[string]any{
		"plugin_id": manifest.ID, "name": manifest.Name, "type": manifest.Type, "version": manifest.Version,
		"runtime": manifest.Runtime.Type, "manifest": manifest, "path": bundleDir, "status": "available",
		"config": map[string]any{"host": map[string]any{"connectors": map[string]any{
			"api": map[string]any{"baseURL": provider, "allowPrivate": true},
		}}},
	})
	users, err := app.FindCollectionByNameOrId("users")
	if err != nil {
		t.Fatal(err)
	}
	user := core.NewRecord(users)
	user.SetEmail("wanderer-fixture@example.test")
	user.SetPassword("local-wanderer-fixture")
	if err := app.Save(user); err != nil {
		t.Fatal(err)
	}
	token, err := user.NewAuthToken()
	if err != nil {
		t.Fatal(err)
	}
	actor := saveRemoteChildRecord(t, app, "activitypub_actors", map[string]any{
		"user": user.Id, "username": "fixture", "preferred_username": "fixture", "domain": "local.example",
		"iri": "https://local.example/users/fixture", "inbox": "https://local.example/users/fixture/inbox", "public_key": "test-key",
	})
	password, err := security.Encrypt([]byte(hammerheadFixturePassword), os.Getenv("POCKETBASE_ENCRYPTION_KEY"))
	if err != nil {
		t.Fatal(err)
	}
	instance := saveRemoteChildRecord(t, app, "plugin_instances", map[string]any{
		"user": user.Id, "plugin_id": manifest.ID, "enabled": true, "status": "configured",
		"auth": map[string]any{"email": hammerheadFixtureEmail, "password": password},
	})
	file, err := filesystem.NewFileFromBytes(gpx, "waypoint-send.gpx")
	if err != nil {
		t.Fatal(err)
	}
	trail := saveRemoteChildRecord(t, app, "trails", map[string]any{"name": "Wegpunkt-Test", "author": actor.Id, "gpx": file})
	waypoint := func(name string, lat, lon float64) *core.Record {
		return saveRemoteChildRecord(t, app, "waypoints", map[string]any{
			"trail": trail.Id, "author": actor.Id, "name": name, "lat": lat, "lon": lon, "icon": "faucet",
		})
	}
	if err := app.Delete(waypoint("Quelle löschen", 48.142, 11.577)); err != nil {
		t.Fatal(err)
	}
	renamed := waypoint("Wasser alt", 48.139, 11.575)
	renamed.Set("name", "Wasser umbenannt")
	if err := app.Save(renamed); err != nil {
		t.Fatal(err)
	}
	created := waypoint("Wasser neu", 48.145, 11.5785)
	ids := []string{renamed.Id, created.Id}
	sort.Strings(ids)

	router, err := apis.NewRouter(app)
	if err != nil {
		t.Fatal(err)
	}
	router.POST("/plugins/trail-send", PluginSystemTrailSend)
	handler, err := router.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	return &trailSendWASMFixture{app: app, handler: handler}, trailSendAccount{token: token, actor: actor, instance: instance}, trail, ids
}

func assertHammerheadBusyEnvelope(t *testing.T, ctx context.Context, fixture *trailSendWASMFixture, account trailSendAccount, req pluginSystemTrailSendRequest) {
	t.Helper()
	unlock, ok := pluginsystem.TryLockInstance(account.instance.Id)
	if !ok {
		t.Fatal("cannot reserve fixture instance")
	}
	defer unlock()
	for _, protocol := range []string{"", "v2"} {
		req.Protocol = protocol
		got := fixture.post(ctx, "/plugins/trail-send", account.token, req)
		var response struct {
			Data struct {
				Operation struct {
					Code string `json:"code"`
				} `json:"operation"`
			} `json:"data"`
		}
		if err := json.Unmarshal(got.Body.Bytes(), &response); got.Code != http.StatusConflict || err != nil ||
			response.Data.Operation.Code != "plugin_instance_busy" {
			t.Fatalf("busy shape for %q: %d %s", protocol, got.Code, got.Body)
		}
	}
}

func assertHammerheadFixtureUpload(t *testing.T, r *http.Request) {
	t.Helper()
	file, _, err := r.FormFile("file")
	if err != nil {
		t.Errorf("expected multipart GPX: %v", err)
		return
	}
	defer file.Close()
	var gpx struct {
		XMLName   xml.Name   `xml:"http://www.topografix.com/GPX/1/1 gpx"`
		Waypoints []struct{} `xml:"wpt"`
		Points    []struct {
			Lat float64 `xml:"lat,attr"`
			Lon float64 `xml:"lon,attr"`
		} `xml:"trk>trkseg>trkpt"`
	}
	if err := xml.NewDecoder(file).Decode(&gpx); err != nil || len(gpx.Waypoints) != 0 || len(gpx.Points) != 4 ||
		gpx.Points[0].Lat != 48.137 || gpx.Points[3].Lon != 11.579 {
		t.Errorf("uploaded GPX did not preserve the track and remove stale wpt elements: %+v (%v)", gpx, err)
	}
}

func assertHammerheadFixturePOIs(t *testing.T, body []byte) bool {
	t.Helper()
	var route struct {
		ID       string          `json:"id"`
		Polyline string          `json:"routePolyline"`
		ReadOnly json.RawMessage `json:"readOnly"`
		POIs     []struct {
			ID       string `json:"id"`
			Type     string `json:"type"`
			Name     string `json:"name"`
			SourceID string `json:"sourceId"`
			Notify   bool   `json:"notify"`
			Global   bool   `json:"global"`
			Location struct {
				Lat float64 `json:"lat"`
				Lng float64 `json:"lng"`
			} `json:"location"`
		} `json:"pointsOfInterest"`
	}
	if err := json.Unmarshal(body, &route); err != nil || route.ID != hammerheadFixtureRoute ||
		route.Polyline != hammerheadFixturePolyline || len(route.POIs) != 2 || len(route.ReadOnly) != 0 {
		t.Errorf("unexpected PUT document: %s (%v)", body, err)
		return false
	}
	uuid5 := regexp.MustCompile(`^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$`)
	want := map[string][2]float64{"Wasser neu": {48.145, 11.5785}, "Wasser umbenannt": {48.139, 11.575}}
	for _, poi := range route.POIs {
		if !uuid5.MatchString(poi.ID) || poi.Type != "water" || poi.SourceID != hammerheadFixtureRoute || poi.Global || !poi.Notify ||
			want[poi.Name] != [2]float64{poi.Location.Lat, poi.Location.Lng} {
			t.Errorf("unexpected POI in PUT: %+v", poi)
			return false
		}
		delete(want, poi.Name)
	}
	return route.POIs[0].ID != route.POIs[1].ID
}
