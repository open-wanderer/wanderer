package pluginhost

import (
	"reflect"
	"testing"

	"pocketbase/pluginsystem"
)

func TestInstanceConfigOverridesUsesHostAllowlist(t *testing.T) {
	raw := map[string]any{
		"plugin": map[string]any{"url": "https://a.example", "custom": true},
		"host": map[string]any{
			"planned":                     true,
			"completed":                   false,
			"privacy":                     "settings",
			"createSummitLogForCompleted": false,
			"categoryMapping":             map[string]any{},
			"categoryMappingUpdatedAt":    "2026-08-05T00:00:00Z",
			"connectors":                  instanceConnectorConfig(),
			"futureHostOption":            true,
			"merge": map[string]any{
				"enabled":   true,
				"available": false,
				"future":    "blocked",
			},
		},
		"futureTopLevel": map[string]any{"blocked": true},
	}

	got := InstanceConfigOverrides(raw)
	want := map[string]any{
		"plugin": map[string]any{"url": "https://a.example", "custom": true},
		"host": map[string]any{
			"planned":                     true,
			"completed":                   false,
			"privacy":                     "settings",
			"createSummitLogForCompleted": false,
			"categoryMapping":             map[string]any{},
			"categoryMappingUpdatedAt":    "2026-08-05T00:00:00Z",
			"merge":                       map[string]any{"enabled": true},
		},
	}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("projected config mismatch\ngot:  %#v\nwant: %#v", got, want)
	}

	rawPlugin := raw["plugin"].(map[string]any)
	rawPlugin["url"] = "https://b.example"
	if got["plugin"].(map[string]any)["url"] != "https://a.example" {
		t.Fatal("projected plugin config aliases caller-owned config")
	}
}

func TestEffectiveConfigKeepsConnectorPolicyAdministrative(t *testing.T) {
	installed := administrativeConfig("https://a.example", false)
	instance := map[string]any{
		"plugin": map[string]any{"url": "https://b.example"},
		"host": map[string]any{
			"connectors": instanceConnectorConfig(),
			"merge":      map[string]any{"enabled": true, "available": false},
		},
	}

	got := mergeEffectiveConfig(installed, instance)
	if RuntimeConfig(got)["url"] != "https://b.example" {
		t.Fatal("plugin-owned instance setting was not applied")
	}
	host := HostConfig(got)
	merge := host["merge"].(map[string]any)
	if merge["enabled"] != true || merge["available"] != true {
		t.Fatalf("nested merge policy mismatch: %#v", merge)
	}

	plugin := configuredTrailPlugin()
	connector := InstancePolicy(plugin, got).Connectors["api"]
	if connector.BaseURL != "https://a.example" || connector.AllowPrivate {
		t.Fatalf("instance replaced administrative connector target: %#v", connector)
	}
	if connector.TLS.Mode != pluginsystem.TLSModeCustomCA || string(connector.TLS.CABundle) != "admin-ca" {
		t.Fatalf("administrative TLS settings changed: %#v", connector.TLS)
	}
	if len(connector.StorageOrigins) != 1 || connector.StorageOrigins["admin-storage"].BaseURL != "https://a.example" {
		t.Fatalf("instance replaced administrative storage origins: %#v", connector.StorageOrigins)
	}
	if _, ok := connector.StorageOrigins["instance-storage"]; ok {
		t.Fatal("instance storage origin reached runtime policy")
	}
}

func TestStoredInstanceConfigDoesNotFreezeAdminConnector(t *testing.T) {
	oldAdmin := administrativeConfig("https://a.example", false)
	current := map[string]any{
		"plugin": map[string]any{"url": "https://b.example"},
		"host": map[string]any{
			"connectors": instanceConnectorConfig(),
		},
	}

	stored := MergeInstanceConfigDefaults(oldAdmin, current)
	if connectors := HostConfig(stored)["connectors"]; connectors != nil {
		t.Fatalf("connector snapshot persisted in instance config: %#v", connectors)
	}

	newAdmin := administrativeConfig("https://b.example", true)
	effective := mergeEffectiveConfig(newAdmin, stored)
	connector := InstancePolicy(configuredTrailPlugin(), effective).Connectors["api"]
	if connector.BaseURL != "https://b.example" || !connector.AllowPrivate {
		t.Fatalf("updated administrative connector did not take effect: %#v", connector)
	}
}

func TestWaypointSendChoiceOnlyComesFromInstanceHost(t *testing.T) {
	defaults := administrativeConfig("https://a.example", false)
	HostConfig(defaults)[sendWaypointsKey] = true
	tests := []struct {
		name string
		host any
		want any
	}{
		{"missing", nil, nil},
		{"other host settings", map[string]any{"planned": false}, nil},
		{"wrong host type", []any{map[string]any{sendWaypointsKey: true}}, nil},
		{"string", map[string]any{sendWaypointsKey: "true"}, nil},
		{"number", map[string]any{sendWaypointsKey: 1}, nil},
		{"object", map[string]any{sendWaypointsKey: map[string]any{"enabled": true}}, nil},
		{"off", map[string]any{sendWaypointsKey: false}, false},
		{"on", map[string]any{sendWaypointsKey: true}, true},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			current := map[string]any{"host": test.host, sendWaypointsKey: true}
			for _, config := range []map[string]any{
				InstanceConfigOverrides(current),
				MergeInstanceConfigDefaults(defaults, current),
				mergeEffectiveConfig(defaults, current),
			} {
				if got := HostConfig(config)[sendWaypointsKey]; got != test.want {
					t.Fatalf("waypoint setting = %#v, want %#v", got, test.want)
				}
				if _, ok := RuntimeConfig(config)[sendWaypointsKey]; ok {
					t.Fatal("host preference leaked into runtime config")
				}
			}
			if HostConfig(defaults)[sendWaypointsKey] != true {
				t.Fatal("projection modified the original defaults")
			}
		})
	}
}

func administrativeConfig(baseURL string, allowPrivate bool) map[string]any {
	return map[string]any{
		"plugin": map[string]any{"url": "https://a.example"},
		"host": map[string]any{
			"merge": map[string]any{"available": true, "enabled": false},
			"connectors": map[string]any{
				"provider": map[string]any{
					"baseURL":      baseURL,
					"allowPrivate": allowPrivate,
					"tls": map[string]any{
						"mode":     pluginsystem.TLSModeCustomCA,
						"caBundle": "admin-ca",
					},
					"storageOrigins": map[string]any{
						"admin-storage": map[string]any{
							"baseURL": "https://a.example",
						},
					},
				},
			},
		},
	}
}

func instanceConnectorConfig() map[string]any {
	return map[string]any{
		"provider": map[string]any{
			"baseURL":      "https://b.example",
			"allowPrivate": true,
			"tls":          map[string]any{"mode": pluginsystem.TLSModeCustomCA, "caBundle": "instance-ca"},
			"storageOrigins": map[string]any{
				"instance-storage": map[string]any{
					"baseURL":      "https://b.example",
					"allowPrivate": true,
				},
			},
		},
	}
}

func configuredTrailPlugin() pluginsystem.LocalPlugin {
	return pluginsystem.LocalPlugin{Manifest: pluginsystem.Manifest{
		Permissions: pluginsystem.PermissionManifest{
			Network: pluginsystem.NetworkPermissions{
				Connectors: []pluginsystem.ConnectorTargetPermission{{
					Name:                     "api",
					Type:                     pluginsystem.ConnectorTypeConfigured,
					ConfigKey:                "provider",
					AllowedPathPrefixes:      []string{"/api"},
					SupportsStorageRedirects: true,
					SupportsCustomTLS:        true,
				}},
			},
		},
	}}
}
