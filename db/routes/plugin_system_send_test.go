package routes

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"maps"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"strings"
	"testing"

	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"

	"pocketbase/pluginsystem"
)

const trailSendTestGPX = `<?xml version="1.0" encoding="UTF-8"?>
<gpx version="1.1" creator="wanderer-test" xmlns="http://www.topografix.com/GPX/1/1">
<trk><name>Lunch Loop</name><trkseg><trkpt lat="0" lon="0"/><trkpt lat="0.001" lon="0.001"/></trkseg></trk>
</gpx>`

func TestPluginSystemTrailSendPassesTrailIDToPlugin(t *testing.T) {
	// Non-empty instance auth is only readable when an encryption key is set.
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", strings.Repeat("k", 32))
	f := newPluginInstanceFixture(t)
	installHammerheadForTrailSend(t, f.app)
	save := func(record *core.Record) {
		t.Helper()
		if err := f.app.Save(record); err != nil {
			t.Fatal(err)
		}
	}

	users := core.NewAuthCollection("plugin_send_users")
	actors := core.NewBaseCollection("activitypub_actors")
	actors.Fields.Add(&core.TextField{Name: "user"})
	trails := core.NewBaseCollection("trails")
	trails.Fields.Add(&core.TextField{Name: "name"}, &core.TextField{Name: "author"},
		&core.BoolField{Name: "public"}, &core.FileField{Name: "gpx", MaxSelect: 1, MaxSize: 1 << 20})
	// PocketBase IDs are 15 lowercase letters and digits by default. This
	// fixture accepts "trail-123" so the request can use that exact ID.
	idField := trails.Fields.GetByName("id").(*core.TextField)
	idField.Min = len("trail-123")
	idField.Max = len("trail-123")
	idField.Pattern = `^[a-z0-9-]+$`
	idField.AutogeneratePattern = ""
	for _, collection := range []*core.Collection{users, actors, trails} {
		if err := f.app.Save(collection); err != nil {
			t.Fatal(err)
		}
	}
	user := core.NewRecord(users)
	user.SetEmail("owner@example.com")
	user.SetPassword("test-plugin-send-password")
	save(user)
	token, err := user.NewAuthToken()
	if err != nil {
		t.Fatal(err)
	}
	actor := core.NewRecord(actors)
	actor.Set("user", user.Id)
	save(actor)
	gpx, err := filesystem.NewFileFromBytes([]byte(trailSendTestGPX), "lunch-loop.gpx")
	if err != nil {
		t.Fatal(err)
	}
	trail := core.NewRecord(trails) // Private and owned by the user.
	trail.Id = "trail-123"
	trail.Set("name", "Lunch Loop")
	trail.Set("author", actor.Id)
	trail.Set("gpx", gpx)
	save(trail)
	instance := core.NewRecord(f.instances)
	instance.Set("user", user.Id)
	instance.Set("plugin_id", "hammerhead")
	instance.Set("enabled", true)
	instance.Set("config", map[string]any{"plugin": map[string]any{"after": "2026-01-01"}})
	instance.Set("auth", map[string]any{"email": "rider@example.com"})
	save(instance)

	var exports []string
	var input []byte
	original := pluginRuntimeFor
	pluginRuntimeFor = func(pluginsystem.LocalPlugin) (pluginsystem.Runtime, error) {
		return &reopenTestRuntime{session: syncLimitTestSession{call: func(_ context.Context, export string, data []byte) ([]byte, error) {
			exports = append(exports, export)
			input = data
			// An empty plan stops the handler before any provider request.
			return []byte(`{}`), nil
		}}}, nil
	}
	t.Cleanup(func() { pluginRuntimeFor = original })

	router, err := apis.NewRouter(f.app)
	if err != nil {
		t.Fatal(err)
	}
	router.POST("/api/plugins/trail-send", PluginSystemTrailSend)
	handler, err := router.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	body, _ := json.Marshal(pluginSystemTrailSendRequest{PluginID: "hammerhead", TrailID: trail.Id})
	req := httptest.NewRequest(http.MethodPost, "/api/plugins/trail-send", bytes.NewReader(body))
	req.Header.Set("Authorization", token)
	req.Header.Set("Content-Type", "application/json")
	response := httptest.NewRecorder()
	handler.ServeHTTP(response, req)

	if response.Code != http.StatusBadRequest || !strings.Contains(response.Body.String(), "empty send request") {
		t.Fatalf("response %d %s, want the rejection of the empty plan", response.Code, response.Body)
	}
	if len(exports) != 1 || exports[0] != "prepare_trail_send_v1" {
		t.Fatalf("plugin calls = %v, want one prepare_trail_send_v1", exports)
	}

	var fields map[string]json.RawMessage
	if err := json.Unmarshal(input, &fields); err != nil {
		t.Fatal(err)
	}
	if got, want := slices.Sorted(maps.Keys(fields)), []string{"auth", "config", "instance", "name", "trail", "trailId"}; !slices.Equal(got, want) {
		t.Fatalf("input fields = %v, want %v", got, want)
	}
	var sent pluginSystemTrailSendInput
	if err := json.Unmarshal(input, &sent); err != nil {
		t.Fatal(err)
	}
	if sent.TrailID != "trail-123" {
		t.Errorf("trailId = %q, want trail-123", sent.TrailID)
	}
	if want := (pluginsystem.InstanceRef{ID: instance.Id, PluginID: "hammerhead"}); sent.Instance != want {
		t.Errorf("instance = %+v, want %+v", sent.Instance, want)
	}
	if !reflect.DeepEqual(sent.Auth, map[string]any{"email": "rider@example.com"}) {
		t.Errorf("auth changed (fields %v)", slices.Sorted(maps.Keys(sent.Auth)))
	}
	if !reflect.DeepEqual(sent.Config, map[string]any{"after": "2026-01-01"}) {
		t.Errorf("config = %v, want the instance's plugin settings", sent.Config)
	}
	if sent.Name != "Lunch Loop" {
		t.Errorf("name = %q, want Lunch Loop", sent.Name)
	}
	wantGPX := base64.StdEncoding.EncodeToString([]byte(trailSendTestGPX))
	if sent.Trail.Format != "gpx" || sent.Trail.ContentBase64 != wantGPX {
		t.Errorf("trail = %q with %d base64 bytes, want gpx with %d", sent.Trail.Format, len(sent.Trail.ContentBase64), len(wantGPX))
	}
}

func TestPluginSystemTrailSendInputTrailIDJSON(t *testing.T) {
	for _, trailID := range []string{"trail-123", ""} {
		t.Run("trailId="+trailID, func(t *testing.T) {
			input := pluginSystemTrailSendInput{
				Instance: pluginsystem.InstanceRef{ID: "instance-1", PluginID: "hammerhead"},
				Auth:     map[string]any{"email": "rider@example.com"},
				Config:   map[string]any{"after": "2026-01-01"},
				TrailID:  trailID,
				Name:     "Lunch Loop",
				Trail:    pluginsystem.Track{Format: "gpx", ContentBase64: "PGdweC8+"},
			}
			payload, err := json.Marshal(input)
			if err != nil {
				t.Fatal(err)
			}
			var fields map[string]json.RawMessage
			if err := json.Unmarshal(payload, &fields); err != nil {
				t.Fatal(err)
			}
			value, present := fields["trailId"]
			if trailID == "" {
				if present {
					t.Fatalf("an empty trail id must be omitted, got %s", value)
				}
			} else if string(value) != `"`+trailID+`"` {
				t.Fatalf("trailId = %s, want %q", value, trailID)
			}
			for _, key := range []string{"instance", "auth", "config", "name", "trail"} {
				if _, ok := fields[key]; !ok {
					t.Errorf("%s missing from the input", key)
				}
			}
			var decoded pluginSystemTrailSendInput
			if err := json.Unmarshal(payload, &decoded); err != nil {
				t.Fatal(err)
			}
			if !reflect.DeepEqual(decoded, input) {
				t.Fatal("round trip changed the plugin input")
			}
		})
	}
}

// installHammerheadForTrailSend registers the shipped manifest with a stub
// entrypoint. The fake runtime above means the entrypoint is never executed.
func installHammerheadForTrailSend(t *testing.T, app core.App) {
	t.Helper()
	manifestData, err := os.ReadFile(filepath.Join("..", "..", "plugins", "hammerhead", "plugin.json"))
	if err != nil {
		t.Fatal(err)
	}
	var manifest pluginsystem.Manifest
	if err := json.Unmarshal(manifestData, &manifest); err != nil {
		t.Fatal(err)
	}
	installed := core.NewBaseCollection("installed_plugins")
	installed.Fields.Add(&core.TextField{Name: "plugin_id"}, &core.TextField{Name: "path"},
		&core.JSONField{Name: "manifest"}, &core.JSONField{Name: "config"})
	if err := app.Save(installed); err != nil {
		t.Fatal(err)
	}
	pluginDir := t.TempDir()
	if err := os.WriteFile(filepath.Join(pluginDir, manifest.Runtime.Entrypoint), []byte("\x00asm\x01\x00\x00\x00"), 0600); err != nil {
		t.Fatal(err)
	}
	record := core.NewRecord(installed)
	record.Set("plugin_id", manifest.ID)
	record.Set("path", pluginDir)
	record.Set("manifest", manifest)
	if err := app.Save(record); err != nil {
		t.Fatal(err)
	}
}
