package pluginsystem

import (
	"encoding/json"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
)

func TestValidateManifestAcceptsHammerheadShape(t *testing.T) {
	manifest := hammerheadManifestForTest()
	if err := ValidateManifest(manifest); err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
}

func TestValidateManifestRejectsUnknownAuthPermission(t *testing.T) {
	manifest := hammerheadManifestForTest()
	manifest.Permissions.Auth = []string{"missing"}

	if err := ValidateManifest(manifest); err == nil {
		t.Fatal("expected error")
	}
}

func TestValidateManifestIgnoresMalformedOptionalMetadata(t *testing.T) {
	manifest := hammerheadManifestForTest()
	manifest.Metadata = map[string]any{
		"information": 42,
		"homepageUrl": "example.com",
		"donationUrl": "example.com/donate",
	}

	if err := ValidateManifest(manifest); err != nil {
		t.Fatalf("optional UI metadata must not prevent plugin loading: %v", err)
	}
}

func TestLoadLocalPluginRequiresRelativeEntrypoint(t *testing.T) {
	dir := t.TempDir()
	manifest := hammerheadManifestForTest()
	manifest.Runtime.Entrypoint = "/tmp/plugin.wasm"
	writeManifest(t, dir, manifest)

	_, err := LoadLocalPlugin(dir)
	if err == nil {
		t.Fatal("expected error")
	}
	if code := pluginSetupErrorCode(err); code != SetupErrorCodeRuntimeEntrypointInvalid {
		t.Fatalf("got setup error code %q, want %q", code, SetupErrorCodeRuntimeEntrypointInvalid)
	}
}

func TestLoadLocalPluginsSkipsMissingPluginDir(t *testing.T) {
	plugins, err := LoadLocalPlugins(filepath.Join(t.TempDir(), "missing"))
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if len(plugins) != 0 {
		t.Fatalf("got %d plugins, want 0", len(plugins))
	}
}

func TestLoadLocalPluginsFindsDirectChildPlugins(t *testing.T) {
	root := t.TempDir()
	writePluginDir(t, root, "hammerhead")
	writePluginDir(t, root, "komoot")

	plugins, err := LoadLocalPlugins(root)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if len(plugins) != 2 {
		t.Fatalf("got %d plugins, want 2", len(plugins))
	}
}

func TestDiscoverLocalPluginsReportsMissingManifest(t *testing.T) {
	root := t.TempDir()
	brokenDir := filepath.Join(root, "komoot")
	if err := os.MkdirAll(brokenDir, 0o700); err != nil {
		t.Fatalf("mkdir plugin dir: %v", err)
	}

	plugins, issues, err := DiscoverLocalPlugins(root)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if len(plugins) != 0 {
		t.Fatalf("got %d plugins, want 0", len(plugins))
	}
	if len(issues) != 1 {
		t.Fatalf("got %d issues, want 1", len(issues))
	}
	if issues[0].ID != "komoot" || issues[0].Name != "komoot" || issues[0].Dir != brokenDir {
		t.Fatalf("unexpected issue: %#v", issues[0])
	}
	if issues[0].SetupErrorCode != SetupErrorCodeManifestMissing {
		t.Fatalf("got setup error code %q, want %q", issues[0].SetupErrorCode, SetupErrorCodeManifestMissing)
	}
	if issues[0].Error == "" || !strings.Contains(issues[0].Error, "plugin.json") {
		t.Fatalf("expected useful plugin.json error, got %#v", issues[0])
	}
	if !strings.Contains(issues[0].Error, brokenDir) {
		t.Fatalf("expected internal diagnostic to retain plugin path, got %q", issues[0].Error)
	}
}

func TestDiscoverLocalPluginsClassifiesInvalidManifest(t *testing.T) {
	root := t.TempDir()
	brokenDir := filepath.Join(root, "komoot")
	if err := os.MkdirAll(brokenDir, 0o700); err != nil {
		t.Fatalf("mkdir plugin dir: %v", err)
	}
	if err := os.WriteFile(filepath.Join(brokenDir, "plugin.json"), []byte("{"), 0o600); err != nil {
		t.Fatalf("write invalid manifest: %v", err)
	}

	_, issues, err := DiscoverLocalPlugins(root)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if len(issues) != 1 {
		t.Fatalf("got %d issues, want 1", len(issues))
	}
	if issues[0].SetupErrorCode != SetupErrorCodeManifestInvalid {
		t.Fatalf("got setup error code %q, want %q", issues[0].SetupErrorCode, SetupErrorCodeManifestInvalid)
	}
}

func TestDiscoverLocalPluginsClassifiesMissingRuntimeEntrypoint(t *testing.T) {
	root := t.TempDir()
	brokenDir := filepath.Join(root, "komoot")
	if err := os.MkdirAll(brokenDir, 0o700); err != nil {
		t.Fatalf("mkdir plugin dir: %v", err)
	}
	manifest := hammerheadManifestForTest()
	manifest.ID = "komoot"
	manifest.Name = "komoot"
	writeManifest(t, brokenDir, manifest)

	_, issues, err := DiscoverLocalPlugins(root)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if len(issues) != 1 {
		t.Fatalf("got %d issues, want 1", len(issues))
	}
	if issues[0].SetupErrorCode != SetupErrorCodeRuntimeEntrypointMissing {
		t.Fatalf("got setup error code %q, want %q", issues[0].SetupErrorCode, SetupErrorCodeRuntimeEntrypointMissing)
	}
}

func TestLoadLocalPluginsIgnoresMissingManifestForCompatibility(t *testing.T) {
	root := t.TempDir()
	if err := os.MkdirAll(filepath.Join(root, "komoot"), 0o700); err != nil {
		t.Fatalf("mkdir plugin dir: %v", err)
	}

	plugins, err := LoadLocalPlugins(root)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if len(plugins) != 0 {
		t.Fatalf("got %d plugins, want 0", len(plugins))
	}
}

func TestDiscoverLocalPluginsSkipsUnsupportedPluginTypes(t *testing.T) {
	root := t.TempDir()
	writePluginDir(t, root, "hammerhead")

	assetsDir := filepath.Join(root, "immich")
	if err := os.MkdirAll(assetsDir, 0o700); err != nil {
		t.Fatalf("mkdir plugin dir: %v", err)
	}
	manifest := hammerheadManifestForTest()
	manifest.ID = "immich"
	manifest.Name = "Immich"
	manifest.Type = "assets"
	writeManifest(t, assetsDir, manifest)
	if err := os.WriteFile(filepath.Join(assetsDir, "plugin.wasm"), []byte("wasm"), 0o600); err != nil {
		t.Fatalf("write wasm: %v", err)
	}

	plugins, issues, err := DiscoverLocalPlugins(root)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if len(issues) != 0 {
		t.Fatalf("unsupported plugin type was reported as an issue: %#v", issues)
	}
	if len(plugins) != 1 {
		t.Fatalf("got %d plugins, want 1", len(plugins))
	}
	if plugins[0].Manifest.ID != "hammerhead" {
		t.Fatalf("got plugin %q, want hammerhead", plugins[0].Manifest.ID)
	}
}

func TestLoadLocalPluginsDoesNotSearchRecursively(t *testing.T) {
	root := t.TempDir()
	writePluginDir(t, filepath.Join(root, "nested"), "hammerhead")

	plugins, err := LoadLocalPlugins(root)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if len(plugins) != 0 {
		t.Fatalf("got %d plugins, want 0", len(plugins))
	}
}

func hammerheadManifestForTest() Manifest {
	return Manifest{
		ManifestVersion: ManifestVersion,
		ID:              "hammerhead",
		Type:            PluginTypeTrails,
		Name:            "Hammerhead",
		Version:         "0.1.0",
		Runtime: RuntimeManifest{
			Type:       RuntimeWASM,
			Entrypoint: "plugin.wasm",
		},
		Capabilities: []CapabilityManifest{
			{Name: "prepare_trail_send", Version: "v1", Export: "prepare_trail_send_v1"},
		},
		Auth: AuthManifest{
			Contexts: map[string]AuthContext{
				"provider_session": {
					Type:         AuthTypeSession,
					SecretFields: []string{"email", "password"},
					Refresh: &AuthRefresh{
						Mode:     AuthRefreshModePlugin,
						Function: "refresh_session_v1",
					},
				},
			},
		},
		Permissions: PermissionManifest{
			Network: NetworkPermissions{
				Connectors: []ConnectorTargetPermission{{
					Name:                "api",
					Type:                ConnectorTypePublicAPI,
					FixedBaseURL:        "https://dashboard.hammerhead.io",
					AllowedPathPrefixes: []string{"/v1"},
					Auth:                []string{"provider_session"},
				}},
			},
			Auth: []string{"provider_session"},
			Uploads: UploadPermissions{
				MaxBytes:     10 << 20,
				ContentTypes: []string{"application/gpx+xml", "application/xml"},
			},
		},
	}
}

func writeManifest(t *testing.T, dir string, manifest Manifest) {
	t.Helper()
	data := []byte(`{
		"manifestVersion": "1.0",
		"id": "` + manifest.ID + `",
		"type": "` + manifest.Type + `",
		"name": "` + manifest.Name + `",
		"version": "` + manifest.Version + `",
		"runtime": {
			"type": "` + manifest.Runtime.Type + `",
			"entrypoint": "` + manifest.Runtime.Entrypoint + `"
		},
		"capabilities": [
			{"name": "prepare_trail_send", "version": "v1", "export": "prepare_trail_send_v1"}
		]
	}`)
	if err := os.WriteFile(filepath.Join(dir, "plugin.json"), data, 0o600); err != nil {
		t.Fatalf("write manifest: %v", err)
	}
}

func writePluginDir(t *testing.T, root string, id string) {
	t.Helper()
	dir := filepath.Join(root, id)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		t.Fatalf("mkdir plugin dir: %v", err)
	}
	manifest := hammerheadManifestForTest()
	manifest.ID = id
	manifest.Name = id
	writeManifest(t, dir, manifest)
	if err := os.WriteFile(filepath.Join(dir, "plugin.wasm"), []byte("wasm"), 0o600); err != nil {
		t.Fatalf("write wasm: %v", err)
	}
}

func TestSendCapabilitySharedFixtures(t *testing.T) {
	data, err := os.ReadFile(filepath.Join("..", "..", "plugins", "sdk", "manifestcheck", "testdata", "send_capabilities.json"))
	if err != nil {
		t.Fatal(err)
	}
	var fixtures []struct {
		Name     string
		Valid    bool
		Manifest json.RawMessage
	}
	if err := json.Unmarshal(data, &fixtures); err != nil {
		t.Fatal(err)
	}
	for _, fixture := range fixtures {
		t.Run(fixture.Name, func(t *testing.T) {
			manifest := hammerheadManifestForTest()
			err := json.Unmarshal(fixture.Manifest, &manifest)
			if err == nil {
				err = ValidateManifest(manifest)
			}
			if (err == nil) != fixture.Valid {
				t.Fatalf("valid=%t, error=%v", fixture.Valid, err)
			}
		})
	}
}

func TestSendCapabilitiesNegotiation(t *testing.T) {
	v1 := CapabilityManifest{Name: "prepare_trail_send", Version: "v1", Export: "send_v1"}
	v2 := CapabilityManifest{Name: "prepare_trail_send", Version: "v2", Export: "send_v2"}
	withWaypoints := v2
	withWaypoints.Supports = &CapabilitySupport{Waypoints: &struct{}{}}
	cases := []struct {
		name         string
		capabilities []CapabilityManifest
		authContexts int
		protocol     string
		waypoints    bool
	}{
		{name: "no_send"},
		{name: "legacy", capabilities: []CapabilityManifest{v1}, authContexts: 1, protocol: "v1"},
		{name: "v2_route_only", capabilities: []CapabilityManifest{v2}, protocol: "v2"},
		{name: "v2_single_context", capabilities: []CapabilityManifest{withWaypoints}, authContexts: 1, protocol: "v2", waypoints: true},
		{name: "v2_preferred_after_v1", capabilities: []CapabilityManifest{v1, withWaypoints}, authContexts: 1, protocol: "v2", waypoints: true},
		{name: "v2_preferred_before_v1", capabilities: []CapabilityManifest{withWaypoints, v1}, authContexts: 1, protocol: "v2", waypoints: true},
		{name: "ambiguous_v2", capabilities: []CapabilityManifest{withWaypoints}, authContexts: 2},
		{name: "ambiguous_legacy_fallback", capabilities: []CapabilityManifest{withWaypoints, v1}, authContexts: 2, protocol: "v1"},
	}
	for _, test := range cases {
		t.Run(test.name, func(t *testing.T) {
			manifest := Manifest{Capabilities: test.capabilities, Auth: AuthManifest{Contexts: map[string]AuthContext{}}}
			for index := 0; index < test.authContexts; index++ {
				manifest.Auth.Contexts[string(rune('a'+index))] = AuthContext{}
			}
			got := SendCapabilities(manifest)
			if test.protocol == "" {
				if got != nil {
					t.Fatalf("unexpected capability: %#v", got)
				}
				return
			}
			if got == nil || got.Protocol != test.protocol || got.Waypoints != test.waypoints {
				t.Fatalf("got %#v, want %s / waypoints=%t", got, test.protocol, test.waypoints)
			}
		})
	}
}

func TestTrailSendV2SharedWire(t *testing.T) {
	data, err := os.ReadFile(filepath.Join("..", "..", "plugins", "sdk", "manifestcheck", "testdata", "send_v2_wire.json"))
	if err != nil {
		t.Fatal(err)
	}
	var fixture struct {
		Input  json.RawMessage
		Output json.RawMessage
	}
	if err := json.Unmarshal(data, &fixture); err != nil {
		t.Fatal(err)
	}
	var input TrailSendV2Input
	var output TrailSendV2Output
	if err := json.Unmarshal(fixture.Input, &input); err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal(fixture.Output, &output); err != nil {
		t.Fatal(err)
	}
	for _, pair := range []struct {
		name     string
		value    any
		expected json.RawMessage
	}{{"input", input, fixture.Input}, {"output", output, fixture.Output}} {
		t.Run(pair.name, func(t *testing.T) {
			got, err := json.Marshal(pair.value)
			if err != nil {
				t.Fatal(err)
			}
			var gotJSON, expectedJSON any
			if err := json.Unmarshal(got, &gotJSON); err != nil {
				t.Fatal(err)
			}
			if err := json.Unmarshal(pair.expected, &expectedJSON); err != nil {
				t.Fatal(err)
			}
			if !reflect.DeepEqual(gotJSON, expectedJSON) {
				t.Fatalf("wire payload changed: got %s, want %s", got, pair.expected)
			}
		})
	}
}
