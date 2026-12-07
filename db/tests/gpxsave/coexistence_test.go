package gpxsave_test

import (
	"bytes"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"testing"
	"time"

	"github.com/meilisearch/meilisearch-go"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"
	"pocketbase/gpx"
	"pocketbase/hooks"
	"pocketbase/services/gpxfile"
)

// startGpxSaveMeili starts a real Meilisearch, so the after-success trail
// hooks run against the search service they run against in production. A
// missing binary skips the test; the phase gate treats a skip as a failure.
func startGpxSaveMeili(t *testing.T) meilisearch.ServiceManager {
	t.Helper()
	binary := os.Getenv("WANDERER_TEST_MEILISEARCH")
	if binary == "" {
		binary = filepath.Join("..", "..", "..", "search", "meilisearch")
	}
	if _, err := os.Stat(binary); err != nil {
		t.Skipf("no Meilisearch binary at %s; set WANDERER_TEST_MEILISEARCH", binary)
	}
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	addr := listener.Addr().String()
	listener.Close()
	const key = "gpx-save-test-master-key-0123456789"
	cmd := exec.Command(binary, "--master-key", key, "--http-addr", addr, "--db-path", filepath.Join(t.TempDir(), "data.ms"), "--no-analytics")
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = cmd.Process.Kill(); _ = cmd.Wait() })
	host := "http://" + addr
	for deadline := time.Now().Add(30 * time.Second); ; time.Sleep(50 * time.Millisecond) {
		response, err := http.Get(host + "/health")
		if err == nil {
			response.Body.Close()
			if response.StatusCode == 200 {
				break
			}
		}
		if time.Now().After(deadline) {
			t.Fatal("Meilisearch did not become ready")
		}
	}
	return meilisearch.New(host, meilisearch.WithAPIKey(key))
}

type coexistenceFixture struct {
	gpxSaveFixture
	remote    *core.Record
	superuser *core.Record
}

// newCoexistenceFixture binds the production trail hooks next to the gpx
// request hooks. The author is a remote actor, which keeps the after-success
// hooks off the federation delivery path, and the requests run as a superuser,
// which bypasses the create rule while the request hooks still run.
func newCoexistenceFixture(t *testing.T) coexistenceFixture {
	t.Helper()
	client := startGpxSaveMeili(t)
	f := newGpxSaveFixture(t)

	remote := saveRecord(t, f.app, "activitypub_actors", map[string]any{
		"username": "remote", "preferred_username": "remote", "domain": "remote.example",
		"is_local": false, "public_key": "test-key",
		"iri": "https://remote.example/remote", "inbox": "https://remote.example/remote/inbox",
	})
	superuser := saveRecord(t, f.app, core.CollectionNameSuperusers, map[string]any{
		"email": "admin@example.com", "password": "test-password",
	})

	f.app.OnRecordCreate("trails").BindFunc(hooks.RoutePlaceholderHandler())
	f.app.OnRecordUpdate("trails").BindFunc(hooks.RoutePlaceholderHandler())
	f.app.OnRecordAfterCreateSuccess("trails").BindFunc(hooks.CreateTrailHandler(client))
	f.app.OnRecordAfterUpdateSuccess("trails").BindFunc(hooks.UpdateTrailHandler(client))

	return coexistenceFixture{gpxSaveFixture: f, remote: remote, superuser: superuser}
}

func (f coexistenceFixture) reload(t *testing.T, id string) *core.Record {
	t.Helper()
	r, err := f.app.FindRecordById("trails", id)
	if err != nil {
		t.Fatal(err)
	}
	return r
}

func (f coexistenceFixture) apiSave(t *testing.T, method, path string, fields map[string]string, filename string, content []byte) *core.Record {
	t.Helper()
	rec := gpxRequest(t, f.handler, f.superuser, method, path, fields, filename, content)
	if rec.Code != http.StatusOK {
		t.Fatalf("%s %s: status %d, body %s", method, path, rec.Code, rec.Body.String())
	}
	id, _ := decodeBody(t, rec)["id"].(string)
	if id == "" {
		t.Fatalf("no id in %s", rec.Body.String())
	}
	return f.reload(t, id)
}

func parseFixture(t *testing.T, input []byte) (*gpx.Result, string) {
	t.Helper()
	res, err := gpx.Parse(bytes.NewReader(input), 25<<20, "")
	if err != nil {
		t.Fatal(err)
	}
	polyline, err := res.Polyline()
	if err != nil {
		t.Fatal(err)
	}
	return res, polyline
}

func assertStoredGeometry(t *testing.T, r *core.Record, res *gpx.Result, polyline string) {
	t.Helper()
	if got := r.GetString("polyline"); got != polyline {
		t.Errorf("polyline = %q, want %q", got, polyline)
	}
	got := gpx.Bounds{
		MinLat: r.GetFloat("min_lat"), MaxLat: r.GetFloat("max_lat"),
		MinLon: r.GetFloat("min_lon"), MaxLon: r.GetFloat("max_lon"),
	}
	if got != res.Bounds {
		t.Errorf("bounds = %+v, want %+v", got, res.Bounds)
	}
}

func TestApiCreateStoresDbGpxGeometry(t *testing.T) {
	f := newCoexistenceFixture(t)
	input := corpusInput(t, "18-mixed-rte-trk")
	res, polyline := parseFixture(t, input)

	got := f.apiSave(t, http.MethodPost, "/api/collections/trails/records",
		map[string]string{"name": "Mixed", "author": f.remote.Id}, "mixed.gpx", input)

	assertStoredGeometry(t, got, res, polyline)
	if d := got.GetFloat("distance"); d != res.Distance {
		t.Errorf("distance = %v, want %v", d, res.Distance)
	}
}

func TestApiUpdateReplacesStoredGeometry(t *testing.T) {
	f := newCoexistenceFixture(t)
	created := f.apiSave(t, http.MethodPost, "/api/collections/trails/records",
		map[string]string{"name": "Replace", "author": f.remote.Id}, "mixed.gpx", corpusInput(t, "18-mixed-rte-trk"))

	input := corpusInput(t, "17-route-only-promotion")
	res, polyline := parseFixture(t, input)
	if polyline == "" {
		t.Fatal("fixture 17 has no polyline")
	}

	got := f.apiSave(t, http.MethodPatch, "/api/collections/trails/records/"+created.Id,
		map[string]string{}, "route.gpx", input)

	assertStoredGeometry(t, got, res, polyline)
}

func TestApiRemovalClearsStoredPolyline(t *testing.T) {
	f := newCoexistenceFixture(t)
	created := f.apiSave(t, http.MethodPost, "/api/collections/trails/records",
		map[string]string{"name": "Remove", "author": f.remote.Id}, "mixed.gpx", corpusInput(t, "18-mixed-rte-trk"))
	if created.GetString("polyline") == "" {
		t.Fatal("the created trail must start with a polyline")
	}

	got := f.apiSave(t, http.MethodPatch, "/api/collections/trails/records/"+created.Id,
		map[string]string{"gpx": ""}, "", nil)

	if got.GetString("gpx") != "" {
		t.Fatalf("gpx = %q, want removed", got.GetString("gpx"))
	}
	if p := got.GetString("polyline"); p != "" {
		t.Errorf("polyline = %q, want empty", p)
	}
	lat, lon := got.GetFloat("lat"), got.GetFloat("lon")
	for field, want := range map[string]float64{"min_lat": lat, "max_lat": lat, "min_lon": lon, "max_lon": lon, "bounding_box_diagonal": 0} {
		if v := got.GetFloat(field); v != want {
			t.Errorf("%s = %v, want %v", field, v, want)
		}
	}
}

// storeNonRequest saves a trail the way federation ingest and the importer do:
// app.Save, so the model and after-success hooks run and no request hook does.
func (f coexistenceFixture) storeNonRequest(t *testing.T, content []byte, distance float64) *core.Record {
	t.Helper()
	col, err := f.app.FindCollectionByNameOrId("trails")
	if err != nil {
		t.Fatal(err)
	}
	record := core.NewRecord(col)
	record.Set("name", "Federated")
	record.Set("author", f.remote.Id)
	record.Set("lat", 1)
	record.Set("lon", 2)
	record.Set("distance", distance)
	file, err := filesystem.NewFileFromBytes(content, "federated.gpx")
	if err != nil {
		t.Fatal(err)
	}
	record.Set("gpx", file)
	if err := f.app.Save(record); err != nil {
		t.Fatalf("a non-request save must succeed, got %v", err)
	}
	return f.reload(t, record.Id)
}

func TestNonRequestSaveComputesPolyline(t *testing.T) {
	f := newCoexistenceFixture(t)
	input := corpusInput(t, "17-route-only-promotion")
	res, polyline := parseFixture(t, input)

	got := f.storeNonRequest(t, input, 999)

	assertStoredGeometry(t, got, res, polyline)
	if d := got.GetFloat("distance"); d != 999 {
		t.Errorf("distance = %v, want the origin's 999", d)
	}
}

func TestNonRequestSaveToleratesBadGpx(t *testing.T) {
	f := newCoexistenceFixture(t)
	input := corpusInput(t, "01-two-point-segment")

	got := f.storeNonRequest(t, input[:len(input)/2], 999)

	if got.Id == "" {
		t.Fatal("the trail must exist")
	}
	if p := got.GetString("polyline"); p != "" {
		t.Errorf("polyline = %q, want empty", p)
	}
	assertDefaultGeometry(t, got)
}

// assertDefaultGeometry checks the geometry of a trail stored at lat 1, lon 2
// whose file could not be used: no polyline, the box collapsed onto lat/lon.
func assertDefaultGeometry(t *testing.T, r *core.Record) {
	t.Helper()
	if p := r.GetString("polyline"); p != "" {
		t.Errorf("polyline = %q, want empty", p)
	}
	for field, want := range map[string]float64{
		"min_lat": 1, "max_lat": 1, "min_lon": 2, "max_lon": 2, "bounding_box_diagonal": 0,
	} {
		if v := r.GetFloat(field); v != want {
			t.Errorf("%s = %v, want %v", field, v, want)
		}
	}
}

// A federated or imported update whose new gpx cannot be parsed must not leave
// the previous file's polyline and bbox behind (D-06a).
func TestNonRequestUpdateWithUnusableGpxResetsGeometry(t *testing.T) {
	f := newCoexistenceFixture(t)
	stored := f.storeNonRequest(t, corpusInput(t, "17-route-only-promotion"), 999)
	if stored.GetString("polyline") == "" {
		t.Fatal("the stored trail must start with a polyline")
	}

	truncated := corpusInput(t, "01-two-point-segment")
	file, err := filesystem.NewFileFromBytes(truncated[:len(truncated)/2], "replaced.gpx")
	if err != nil {
		t.Fatal(err)
	}
	stored.Set("gpx", file)
	if err := f.app.Save(stored); err != nil {
		t.Fatalf("a non-request update must succeed, got %v", err)
	}

	got := f.reload(t, stored.Id)
	assertDefaultGeometry(t, got)
	if d := got.GetFloat("distance"); d != 999 {
		t.Errorf("distance = %v, want the origin's 999", d)
	}
}

// The skip only works when the request hook's marker survives to the
// after-success hooks, and only API saves carry it.
func TestMarkerReachesAfterSuccessHooksOfApiSavesOnly(t *testing.T) {
	f := newCoexistenceFixture(t)
	var derived []bool
	f.app.OnRecordAfterCreateSuccess("trails").BindFunc(func(e *core.RecordEvent) error {
		derived = append(derived, gpxfile.IsDerived(e.Record))
		return e.Next()
	})

	input := corpusInput(t, "17-route-only-promotion")
	f.apiSave(t, http.MethodPost, "/api/collections/trails/records",
		map[string]string{"name": "Api", "author": f.remote.Id}, "route.gpx", input)
	f.storeNonRequest(t, input, 1)

	if len(derived) != 2 || !derived[0] || derived[1] {
		t.Fatalf("marker seen by after-success hooks = %v, want [true false]", derived)
	}
}
