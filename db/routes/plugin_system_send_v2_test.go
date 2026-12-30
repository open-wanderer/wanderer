package routes

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	pbtests "github.com/pocketbase/pocketbase/tests"
	"github.com/pocketbase/pocketbase/tools/filesystem"
	"github.com/pocketbase/pocketbase/tools/router"

	"pocketbase/pluginsystem"
	"pocketbase/services/pluginhost"
)

func TestStripSendGPXWaypointsPreservesTrackAndUnknownExtensions(t *testing.T) {
	const prefix = `<?xml version="1.0"?><gpx xmlns="http://www.topografix.com/GPX/1/1" xmlns:x="urn:extension"><metadata><name>A &amp; B</name></metadata>`
	const track = `<trk><trkseg><trkpt lat="47.000000" lon="8"><ele>100.0500</ele><extensions><x:wpt>keep me</x:wpt></extensions></trkpt></trkseg><trkseg /></trk><extensions><x:raw a="1"> &amp; </x:raw></extensions></gpx>`
	const removed = `<wpt lat="1" lon="2"><name>outdated</name></wpt><wpt xmlns="" lat="3" lon="4"/>`
	assertStripSendGPX(t, prefix+removed+track, prefix+track)
	for _, invalid := range []string{"", "<xml/>", "<gpx><trk>", "<gpx/><gpx/>", "<gpx/>trailing text"} {
		if _, err := stripSendGPXWaypoints([]byte(invalid)); err == nil {
			t.Fatalf("accepted invalid GPX %q", invalid)
		}
	}
}

const (
	sendLatin1Declaration = "<?xml version='1.0' encoding='ISO-8859-1'?>"
	sendLatin1Prefix      = sendLatin1Declaration + "\r\n" +
		`<gpx xmlns="http://www.topografix.com/GPX/1/1" xmlns:x="urn:extension">` +
		"<metadata><name>Caf\xe9 &amp; Montagne</name></metadata>\r\n"
	sendLatin1Between = "<!-- Apr\xe8s le point -->\r\n"
	sendLatin1Track   = "<trk><name>Cr\xeate &#x1f6b2;</name><trkseg><trkpt lat='47.000' lon='8'>" +
		"<extensions><x:wpt>keep \xe7a</x:wpt></extensions></trkpt></trkseg></trk></gpx>"
	sendLatin1StoredGPX = sendLatin1Prefix + "<wpt lat='45' lon='7'><name>Obsol\xe8te</name></wpt>" +
		sendLatin1Between + "<wpt xmlns='' lat='46' lon='8' note='d\xe9suet'/>" + sendLatin1Track
	sendLatin1WaypointlessGPX = sendLatin1Prefix + sendLatin1Between + sendLatin1Track
)

func TestStripSendGPXWaypointsPreservesLatin1(t *testing.T) {
	for _, encoding := range []string{"ISO-8859-1", "Latin1", "ISO_8859-1", "iso-ir-100", "l1", "IBM819", "CP819", "csISOLatin1"} {
		t.Run(encoding, func(t *testing.T) {
			assertStripSendGPX(t,
				strings.Replace(sendLatin1StoredGPX, "ISO-8859-1", encoding, 1),
				strings.Replace(sendLatin1WaypointlessGPX, "ISO-8859-1", encoding, 1))
		})
	}
}

func TestStripSendGPXWaypointsPreservesUTF8BOM(t *testing.T) {
	const metadata = `<gpx xmlns:x="urn:extension"><metadata><name>Crête 🚲</name></metadata>`
	const removed = `<wpt lat="45" lon="7"><name>Obsolète</name></wpt>`
	const track = `<trk><trkseg><trkpt lat="47.000" lon="8"><extensions><x:wpt>Café</x:wpt></extensions></trkpt></trkseg></trk></gpx>`
	for _, test := range []struct{ name, declaration string }{
		{"no declaration", ""},
		{"no encoding", "<?xml version='1.0'?>\r\n"},
		{"declared UTF-8", "<?xml version='1.0' encoding = 'UTF-8' standalone='yes'?>\r\n"},
		{"processing instruction", "<?xml-stylesheet href='route.xsl'?>\r\n"},
	} {
		t.Run(test.name, func(t *testing.T) {
			prefix := "\uFEFF" + test.declaration + metadata
			assertStripSendGPX(t, prefix+removed+track, prefix+track)
		})
	}
}

func TestStripSendGPXWaypointsPreservesASCII(t *testing.T) {
	for _, test := range []struct{ name, attribute string }{
		{"US-ASCII", "encoding='US-ASCII'"},
		{"ASCII alias", "encoding = 'Ascii'"},
	} {
		t.Run(test.name, func(t *testing.T) {
			prefix := "<?xml version='1.0' " + test.attribute + "?>\r\n" +
				`<gpx xmlns:x="urn:extension"><metadata><name>Caf&#233;</name></metadata>`
			const removed = `<wpt lat="45" lon="7"><name>Obsol&#232;te</name></wpt>`
			const track = `<trk><extensions><x:wpt>Cr&#234;te</x:wpt></extensions></trk></gpx>`
			assertStripSendGPX(t, prefix+removed+track, prefix+track)
		})
	}
}

func TestStripSendGPXWaypointsPreservesWindows1252(t *testing.T) {
	const prefix = "<?xml version='1.0' encoding='Windows-1252'?>\r\n" +
		"<gpx xmlns:x='urn:extension'><metadata><name>Caf\xe9 \x80</name></metadata>"
	const first = "<wpt lat='45' lon='7'><name>L\x92ancien caf\xe9</name></wpt>"
	const between = "<!-- \x96 chemin \xe0 suivre -->\r\n"
	const second = "<wpt xmlns='' lat='46' lon='8' note='\x83\x85'/>"
	const track = "<trk><extensions><x:wpt>Cr\xeate \x97 keep</x:wpt></extensions></trk></gpx>"
	assertStripSendGPX(t, prefix+first+between+second+track, prefix+between+track)
}

func assertStripSendGPX(t *testing.T, stored, want string) {
	t.Helper()
	input := []byte(stored)
	got, err := stripSendGPXWaypoints(input)
	if err != nil {
		t.Fatal(err)
	}
	if string(got) != want {
		t.Fatalf("non-waypoint bytes changed: got %q, want %q", got, want)
	}
	if string(input) != stored {
		t.Fatal("stored GPX buffer was modified")
	}
	unchanged, err := stripSendGPXWaypoints(got)
	if err != nil || !bytes.Equal(got, unchanged) {
		t.Fatalf("stripping again changed the waypoint-free GPX: %q, %v", unchanged, err)
	}
}

func TestStripSendGPXWaypointsRejectsInvalidEncodingOrEntity(t *testing.T) {
	for _, test := range []struct{ name, gpx, wantError string }{
		{"unsupported", `<?xml version="1.0" encoding="UTF-16"?><gpx/>`, "unsupported GPX encoding"},
		{"conflicting BOM", "\uFEFF" + sendLatin1Declaration + `<gpx/>`, "BOM conflicts"},
		{"conflicting BOM with spaced declaration", "\uFEFF<?xml version='1.0' encoding = 'US-ASCII'?><gpx/>", "BOM conflicts"},
		{"duplicate encoding", "\uFEFF<?xml version='1.0' encoding='UTF-8' encoding='US-ASCII'?><gpx/>", "invalid GPX XML declaration"},
		{"two leading BOMs", "\uFEFF\uFEFF<gpx/>", "multiple UTF-8 BOMs"},
		{"misplaced BOM", " \uFEFF<gpx/>", "text outside GPX"},
		{"non-ASCII bytes", "<?xml version='1.0' encoding='US-ASCII'?><gpx><!-- caf\xe9 --></gpx>", "non-ASCII byte"},
		{"undefined Windows-1252 byte", "<?xml version='1.0' encoding='windows-1252'?><gpx><wpt>\x81</wpt></gpx>", "undefined Windows-1252 byte"},
		{"late", `<gpx>` + sendLatin1Declaration + `<wpt/></gpx>`, "not at the start"},
		{
			"declared entity",
			sendLatin1Declaration + `<!DOCTYPE gpx [<!ENTITY note "not resolved">]><gpx><wpt><name>&note;</name></wpt></gpx>`,
			"invalid character entity",
		},
	} {
		t.Run(test.name, func(t *testing.T) {
			if output, err := stripSendGPXWaypoints([]byte(test.gpx)); err == nil || !strings.Contains(err.Error(), test.wantError) {
				t.Fatalf("got %q, %v; want error containing %q", output, err, test.wantError)
			}
		})
	}
}

func newSendInstanceCollection(t *testing.T, app core.App) *core.Collection {
	t.Helper()
	instances := core.NewBaseCollection("plugin_instances")
	instances.Fields.Add(&core.TextField{Name: "user"}, &core.TextField{Name: "plugin_id"}, &core.BoolField{Name: "enabled"}, &core.JSONField{Name: "auth"}, &core.JSONField{Name: "config"})
	if err := app.Save(instances); err != nil {
		t.Fatal(err)
	}
	return instances
}

func TestTrailSendV2PreflightRejectsUnsupportedAndUnauthorisedRequests(t *testing.T) {
	app, err := pbtests.NewTestApp(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer app.Cleanup()
	users := core.NewAuthCollection("send_test_users")
	if err := app.Save(users); err != nil {
		t.Fatal(err)
	}
	owner := core.NewRecord(users)
	owner.SetEmail("send@example.test")
	owner.SetPassword("send-test-password")
	if err := app.Save(owner); err != nil {
		t.Fatal(err)
	}
	instance := core.NewRecord(newSendInstanceCollection(t, app))
	instance.Set("user", owner.Id)
	instance.Set("plugin_id", "neutral-send")
	instance.Set("enabled", true)
	if err := app.Save(instance); err != nil {
		t.Fatal(err)
	}
	installed := core.NewBaseCollection("installed_plugins")
	installed.Fields.Add(&core.TextField{Name: "plugin_id"}, &core.TextField{Name: "path"}, &core.JSONField{Name: "manifest"}, &core.JSONField{Name: "config"})
	if err := app.Save(installed); err != nil {
		t.Fatal(err)
	}
	directory := t.TempDir()
	if err := os.WriteFile(filepath.Join(directory, "plugin.wasm"), []byte("\x00asm\x01\x00\x00\x00"), 0600); err != nil {
		t.Fatal(err)
	}
	manifest := pluginsystem.Manifest{ManifestVersion: "1.0", ID: "neutral-send", Type: "trails", Name: "Neutral", Version: "1", Runtime: pluginsystem.RuntimeManifest{Type: "wasm", Entrypoint: "plugin.wasm"}, Capabilities: []pluginsystem.CapabilityManifest{{Name: "prepare_trail_send", Version: "v2", Export: "prepare_trail_send_v2"}}}
	pluginRecord := core.NewRecord(installed)
	pluginRecord.Set("plugin_id", manifest.ID)
	pluginRecord.Set("path", directory)
	pluginRecord.Set("manifest", manifest)
	if err := app.Save(pluginRecord); err != nil {
		t.Fatal(err)
	}
	trails := core.NewBaseCollection("trails")
	trails.Fields.Add(&core.BoolField{Name: "public"}, &core.TextField{Name: "author"}, &core.FileField{Name: "gpx", MaxSelect: 1})
	if err := app.Save(trails); err != nil {
		t.Fatal(err)
	}
	privateTrail := core.NewRecord(trails)
	if err := app.Save(privateTrail); err != nil {
		t.Fatal(err)
	}

	request := func(body map[string]any, auth *core.Record) *router.ApiError {
		t.Helper()
		data, err := json.Marshal(body)
		if err != nil {
			t.Fatal(err)
		}
		e := &core.RequestEvent{App: app, Auth: auth}
		e.Request = httptest.NewRequest("POST", "/plugins/trail-send", bytes.NewReader(data))
		e.Request.Header.Set("Content-Type", "application/json")
		e.Response = httptest.NewRecorder()
		err = PluginSystemTrailSend(e)
		var apiError *router.ApiError
		if !errors.As(err, &apiError) {
			t.Fatalf("expected preflight rejection, got %v", err)
		}
		return apiError
	}
	input := map[string]any{"pluginId": manifest.ID, "trailId": privateTrail.Id, "protocol": "v2", "includeWaypoints": true}
	if got := request(input, nil); got.Status != 401 {
		t.Fatalf("unauthenticated status: %+v", got)
	}
	for _, test := range []struct{ protocol, message string }{
		{"v3", "unsupported send protocol"},
		{"", "waypoints require send protocol v2"},
		{"v1", "waypoints require send protocol v2"},
	} {
		t.Run("invalid-protocol-"+test.protocol, func(t *testing.T) {
			if test.protocol == "" {
				delete(input, "protocol")
			} else {
				input["protocol"] = test.protocol
			}
			got := request(input, owner)
			if got.Status != 400 || !strings.EqualFold(strings.TrimSuffix(got.Message, "."), test.message) {
				t.Fatalf("want specific protocol rejection %q, got %+v", test.message, got)
			}
		})
	}
	input["protocol"] = "v2"
	if got := request(input, owner); got.Status != 400 || !strings.Contains(strings.ToLower(got.Message), "feature_not_supported") {
		t.Fatalf("missing support not rejected first: %+v", got)
	}
	delete(input, "protocol")
	delete(input, "includeWaypoints")
	if got := request(input, owner); got.Status != 400 {
		t.Fatalf("old host must not dispatch v2: %+v", got)
	}
	manifest.Capabilities[0].Supports = &pluginsystem.CapabilitySupport{Waypoints: &struct{}{}}
	pluginRecord.Set("manifest", manifest)
	if err := app.Save(pluginRecord); err != nil {
		t.Fatal(err)
	}
	input["protocol"] = "v2"
	input["includeWaypoints"] = true
	if got := request(input, owner); got.Status != 403 {
		t.Fatalf("private trail access was bypassed: %+v", got)
	}
	manifest.Auth.Contexts = map[string]pluginsystem.AuthContext{"one": {Type: "bearer", SecretField: "one"}, "two": {Type: "bearer", SecretField: "two"}}
	pluginRecord.Set("manifest", manifest)
	if err := app.Save(pluginRecord); err != nil {
		t.Fatal(err)
	}
	ambiguous := request(input, owner)
	if ambiguous.Status != 400 || !strings.Contains(strings.ToLower(ambiguous.Message), "send auth context is ambiguous") {
		t.Fatalf("ambiguous auth was not rejected: %+v", ambiguous)
	}

	expectPreflightCode := func(got *router.ApiError, want string) {
		t.Helper()
		operation, _ := got.Data["operation"].(map[string]any)
		if got.Status != 400 || operation["code"] != want {
			t.Fatalf("expected stable preflight code %q, got %+v (data %v)", want, got, got.Data)
		}
	}
	expectPreflightCode(ambiguous, "send_auth_unavailable")

	manifest.Auth.Contexts = nil
	manifest.Capabilities = append(manifest.Capabilities, pluginsystem.CapabilityManifest{
		Name: "prepare_trail_send", Version: "v1", Export: "prepare_trail_send_v1",
	})
	pluginRecord.Set("manifest", manifest)
	if err := app.Save(pluginRecord); err != nil {
		t.Fatal(err)
	}
	privateTrail.Set("public", true)
	if err := app.Save(privateTrail); err != nil {
		t.Fatal(err)
	}
	delete(input, "includeWaypoints")
	expectPreflightCode(request(input, owner), "send_gpx_missing")
	delete(input, "protocol")
	expectPreflightCode(request(input, owner), "send_gpx_missing")

	setGPX := func(contents string) {
		t.Helper()
		gpx, err := filesystem.NewFileFromBytes([]byte(contents), "fixture.gpx")
		if err != nil {
			t.Fatal(err)
		}
		privateTrail.Set("gpx", gpx)
		if err := app.Save(privateTrail); err != nil {
			t.Fatal(err)
		}
	}
	input["protocol"] = "v2"
	setGPX(`<gpx><trk></gpx>`)
	expectPreflightCode(request(input, owner), "send_gpx_invalid")
	setGPX(`<?xml version="1.0" encoding="UTF-16"?><gpx/>`)
	expectPreflightCode(request(input, owner), "send_gpx_invalid")
	const validGPX = `<gpx><trk><trkseg><trkpt lat="47" lon="8"/></trkseg></trk></gpx>`
	setGPX(validGPX)
	newSendWaypointCollection(t, app)
	insertSendFixturePoint(t, app, privateTrail.Id, "budgetfixture01", 47, "<")
	// The only reachable downstream outcome in this fixture is runtime failure:
	// it cannot start a worker or contact a provider.
	t.Setenv("WANDERER_PLUGIN_WORKER_BIN", filepath.Join(directory, "missing-worker"))
	input["includeWaypoints"] = true
	expectPreflightCode(request(input, owner), "send_runtime_unavailable")
	// JSON escaping expands this field beyond the real input budget. The
	// request must be rejected before even trying to reach the runtime.
	if _, err := app.DB().Update("waypoints", dbx.Params{
		"description": strings.Repeat("<", pluginsystem.TrailSendMaxInputBytes/6+1),
	}, dbx.HashExp{"id": "budgetfixture01"}).Execute(); err != nil {
		t.Fatal(err)
	}
	expectPreflightCode(request(input, owner), "send_input_too_large")
	if _, err := app.DB().Update("waypoints", dbx.Params{
		"description": "ordinary description", "lat": 91,
	}, dbx.HashExp{"id": "budgetfixture01"}).Execute(); err != nil {
		t.Fatal(err)
	}
	if got := request(input, owner); got.Status != 400 ||
		!strings.EqualFold(strings.TrimSuffix(got.Message, "."), "invalid send waypoints") || got.Data["operation"] != nil {
		t.Fatalf("invalid coordinates must not be treated as a budget failure: %+v", got)
	}
	setGPX(`<gpx><trk></gpx>`)
	expectPreflightCode(request(input, owner), "send_gpx_invalid")
	setGPX(validGPX)
	input["includeWaypoints"] = false
	expectPreflightCode(request(input, owner), "send_runtime_unavailable")
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", "")
	instance.Set("auth", map[string]string{"token": "local-fixture"})
	if err := app.Save(instance); err != nil {
		t.Fatal(err)
	}
	expectPreflightCode(request(input, owner), "send_auth_unavailable")
	instance.Set("enabled", false)
	if err := app.Save(instance); err != nil {
		t.Fatal(err)
	}
	expectPreflightCode(request(input, owner), "plugin_instance_unavailable")
	delete(input, "protocol")
	expectPreflightCode(request(input, owner), "plugin_instance_unavailable")
}

func TestTrailSendWaypointsReadCurrentRouteRecords(t *testing.T) {
	app, err := pbtests.NewTestApp(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer app.Cleanup()
	collection := newSendWaypointCollection(t, app)
	point := core.NewRecord(collection)
	point.Set("trail", "selected")
	point.Set("name", "Old name")
	point.Set("lat", 47.0)
	point.Set("lon", 8.0)
	if err := app.Save(point); err != nil {
		t.Fatal(err)
	}
	foreign := core.NewRecord(collection)
	foreign.Set("trail", "other")
	foreign.Set("name", "Private other trail")
	if err := app.Save(foreign); err != nil {
		t.Fatal(err)
	}
	point.Set("name", "Current water stop")
	point.Set("lat", 48.0)
	if err := app.Save(point); err != nil {
		t.Fatal(err)
	}
	read := func(trailID string, include bool) ([]pluginsystem.TrailSendWaypoint, error) {
		input := pluginsystem.TrailSendV2Input{Requested: pluginsystem.TrailSendRequested{Waypoints: include}}
		err := loadTrailSendWaypoints(t.Context(), app, trailID, &input)
		return input.Waypoints, err
	}
	points, err := read("selected", true)
	if err != nil || len(points) != 1 || points[0].Name != "Current water stop" || points[0].Lat != 48 {
		t.Fatalf("wrong current waypoints: %+v %v", points, err)
	}
	if err := app.Delete(point); err != nil {
		t.Fatal(err)
	}
	points, err = read("selected", true)
	if err != nil || len(points) != 0 {
		t.Fatalf("deleted waypoint sent: %+v %v", points, err)
	}
	if points, err := read("other", false); err != nil || points == nil || len(points) != 0 {
		t.Fatal("unrequested waypoints loaded")
	}
}

func TestTrailSendGuardStopsChangedConnectionAndTrailAccess(t *testing.T) {
	for _, change := range []string{"access_token", "refresh_token", "revocation", "disabled", "owner", "plugin", "config", "trail_access", "deleted"} {
		t.Run(change, func(t *testing.T) {
			app, err := pbtests.NewTestApp(t.TempDir())
			if err != nil {
				t.Fatal(err)
			}
			defer app.Cleanup()
			instance := core.NewRecord(newSendInstanceCollection(t, app))
			instance.Set("user", "owner")
			instance.Set("plugin_id", "neutral-send")
			instance.Set("enabled", true)
			instance.Set("auth", map[string]any{"accessToken": "old-access", "refreshToken": "old-refresh"})
			instance.Set("config", map[string]any{"plugin": map[string]any{"mode": "original"}})
			if err := app.Save(instance); err != nil {
				t.Fatal(err)
			}
			trails := core.NewBaseCollection("trails")
			trails.Fields.Add(&core.BoolField{Name: "public"})
			if err := app.Save(trails); err != nil {
				t.Fatal(err)
			}
			trail := core.NewRecord(trails)
			trail.Set("public", true)
			if err := app.Save(trail); err != nil {
				t.Fatal(err)
			}
			guard := newTrailSendGuard(app, instance, "neutral-send", trail.Id, "owner", "", pluginhost.EffectiveConfig(app, "neutral-send", instance))
			if err := guard(context.Background()); err != nil {
				t.Fatalf("unchanged connection was rejected: %v", err)
			}
			switch change {
			case "access_token":
				instance.Set("auth", map[string]any{"accessToken": "new-access", "refreshToken": "old-refresh"})
			case "refresh_token":
				instance.Set("auth", map[string]any{"accessToken": "old-access", "refreshToken": "new-refresh"})
			case "revocation":
				instance.Set("auth", map[string]any{})
			case "disabled":
				instance.Set("enabled", false)
			case "owner":
				instance.Set("user", "other")
			case "plugin":
				instance.Set("plugin_id", "other-plugin")
			case "config":
				instance.Set("config", map[string]any{"plugin": map[string]any{"mode": "changed"}})
			case "trail_access":
				trail.Set("public", false)
				if err := app.Save(trail); err != nil {
					t.Fatal(err)
				}
			case "deleted":
				if err := app.Delete(instance); err != nil {
					t.Fatal(err)
				}
			}
			if change != "deleted" {
				if err := app.Save(instance); err != nil {
					t.Fatal(err)
				}
			}
			if err := guard(context.Background()); err == nil {
				t.Fatal("changed connection or access was accepted")
			}
		})
	}
}
