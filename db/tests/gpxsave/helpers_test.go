package gpxsave_test

import (
	"bytes"
	"compress/gzip"
	"encoding/json"
	"fmt"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"os"
	"path"
	"path/filepath"
	"slices"
	"sort"
	"strings"
	"testing"

	"pocketbase/hooks"
	_ "pocketbase/migrations"
	"pocketbase/routes"

	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
)

// newGpxSaveApp builds the current schema in a temporary database.
// Only migrations that exclusively configure external Meilisearch indexes are
// excluded; all schema and data migrations are applied.
func newGpxSaveApp(t *testing.T) *core.BaseApp {
	t.Helper()
	t.Setenv("ORIGIN", "https://example.com")
	// No gpxsave test may reach a real Valhalla; DEM tests point VALHALLA_URL
	// at a fake.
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
			// These migrations change only the external search indexes.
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

type gpxSaveFixture struct {
	app         *core.BaseApp
	handler     http.Handler
	user, actor *core.Record
}

// newGpxSaveFixture creates a user with a local actor and a router that has
// the production gpx request hooks bound.
func newGpxSaveFixture(t *testing.T) gpxSaveFixture {
	t.Helper()
	app := newGpxSaveApp(t)
	user := saveRecord(t, app, "users", map[string]any{
		"username": "hiker", "password": "test-password", "email": "hiker@example.com",
	})
	actor := saveRecord(t, app, "activitypub_actors", map[string]any{
		"username": "hiker", "preferred_username": "hiker", "domain": "example.com",
		"user": user.Id, "is_local": true, "public_key": "test-key",
		"iri": "https://example.com/hiker", "inbox": "https://example.com/hiker/inbox",
	})

	hooks.BindGpxRequestHooks(app)
	hooks.BindTrackHooks(app)

	router, err := apis.NewRouter(app)
	if err != nil {
		t.Fatal(err)
	}
	routes.RegisterGpxMeasure(router)
	routes.RegisterElevation(router)
	mux, err := router.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	return gpxSaveFixture{app: app, handler: mux, user: user, actor: actor}
}

// gpxRequest sends a multipart request, with a gpx file part when filename is
// not empty.
func gpxRequest(t *testing.T, handler http.Handler, auth *core.Record, method, path string, fields map[string]string, filename string, content []byte) *httptest.ResponseRecorder {
	t.Helper()
	var data bytes.Buffer
	writer := multipart.NewWriter(&data)
	for key, value := range fields {
		if err := writer.WriteField(key, value); err != nil {
			t.Fatal(err)
		}
	}
	if filename != "" {
		part, err := writer.CreateFormFile("gpx", filename)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := part.Write(content); err != nil {
			t.Fatal(err)
		}
	}
	if err := writer.Close(); err != nil {
		t.Fatal(err)
	}

	request := httptest.NewRequest(method, path, &data)
	request.Header.Set("Content-Type", writer.FormDataContentType())
	if auth != nil {
		token, err := auth.NewAuthToken()
		if err != nil {
			t.Fatal(err)
		}
		request.Header.Set("Authorization", "Bearer "+token)
	}
	response := httptest.NewRecorder()
	handler.ServeHTTP(response, request)
	return response
}

// corpusInput reads one fixture of the shared GPX corpus by directory name.
func corpusInput(t *testing.T, dir string) []byte {
	t.Helper()
	input, err := os.ReadFile(filepath.Join("..", "..", "..", "fixtures", "gpx-corpus", dir, "input.gpx"))
	if err != nil {
		t.Fatal(err)
	}
	return input
}

func decodeBody(t *testing.T, rec *httptest.ResponseRecorder) map[string]any {
	t.Helper()
	var body map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("decode body %q: %v", rec.Body.String(), err)
	}
	return body
}

// corpusTrail is the trail block of a corpus expected.json. Name and date are
// pointers because the corpus spells "no date" as null.
type corpusTrail struct {
	Name          *string `json:"name"`
	Lat           float64 `json:"lat"`
	Lon           float64 `json:"lon"`
	Date          *string `json:"date"`
	Distance      float64 `json:"distance"`
	ElevationGain float64 `json:"elevationGain"`
	ElevationLoss float64 `json:"elevationLoss"`
	Duration      float64 `json:"duration"`
	MinLat        float64 `json:"minLat"`
	MaxLat        float64 `json:"maxLat"`
	MinLon        float64 `json:"minLon"`
	MaxLon        float64 `json:"maxLon"`
}

type corpusFixture struct {
	dir   string
	input []byte
	trail corpusTrail
}

// loadCorpusFixtures reads every fixture of the shared GPX corpus and fails
// when the corpus has shrunk below 19 fixtures.
func loadCorpusFixtures(t *testing.T) []corpusFixture {
	t.Helper()
	root := filepath.Join("..", "..", "..", "fixtures", "gpx-corpus")
	entries, err := os.ReadDir(root)
	if err != nil {
		t.Fatal(err)
	}
	var fixtures []corpusFixture
	for _, entry := range entries {
		if !entry.IsDir() {
			continue
		}
		raw, err := os.ReadFile(filepath.Join(root, entry.Name(), "expected.json"))
		if err != nil {
			t.Fatal(err)
		}
		var expected struct {
			Trail corpusTrail `json:"trail"`
		}
		if err := json.Unmarshal(raw, &expected); err != nil {
			t.Fatalf("%s: %v", entry.Name(), err)
		}
		fixtures = append(fixtures, corpusFixture{
			dir:   entry.Name(),
			input: corpusInput(t, entry.Name()),
			trail: expected.Trail,
		})
	}
	if len(fixtures) < 19 {
		t.Fatalf("corpus has %d fixtures, want at least 19", len(fixtures))
	}
	return fixtures
}

func trailCount(t *testing.T, app core.App) int64 {
	t.Helper()
	return collectionCount(t, app, "trails")
}

func collectionCount(t *testing.T, app core.App, collection string) int64 {
	t.Helper()
	n, err := app.CountRecords(collection)
	if err != nil {
		t.Fatal(err)
	}
	return n
}

// num reads a JSON number from a decoded response body.
func num(t *testing.T, body map[string]any, key string) float64 {
	t.Helper()
	v, ok := body[key].(float64)
	if !ok {
		t.Fatalf("body[%q] = %v (%T), want a number", key, body[key], body[key])
	}
	return v
}

// datePrefix returns the first 10 characters of a PocketBase date, which comes
// back as "YYYY-MM-DD 00:00:00.000Z", or "" for an unset date.
func datePrefix(body map[string]any) string {
	s, _ := body["date"].(string)
	if len(s) > 10 {
		return s[:10]
	}
	return s
}

// fieldCode returns data.<field>.code of a 400 body.
func fieldCode(t *testing.T, rec *httptest.ResponseRecorder, field string) string {
	t.Helper()
	var body map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatal(err)
	}
	data, _ := body["data"].(map[string]any)
	f, _ := data[field].(map[string]any)
	code, _ := f["code"].(string)
	return code
}

// minimalGpx builds a one-track file with two points and the given metadata name.
func minimalGpx(name string, withEle bool) []byte {
	ele := func(v string) string {
		if withEle {
			return "<ele>" + v + "</ele>"
		}
		return ""
	}
	var b strings.Builder
	b.WriteString(`<?xml version="1.0"?><gpx version="1.1" creator="t" xmlns="http://www.topografix.com/GPX/1/1">`)
	if name != "" {
		b.WriteString("<metadata><name>" + name + "</name></metadata>")
	}
	b.WriteString(`<trk><trkseg><trkpt lat="47.0" lon="11.0">` + ele("100") + `</trkpt><trkpt lat="47.001" lon="11.001">` + ele("130") + `</trkpt></trkseg></trk></gpx>`)
	return []byte(b.String())
}

// measureRequest sends a raw GPX body to POST /gpx/measure.
func measureRequest(t *testing.T, handler http.Handler, auth *core.Record, query string, content []byte) *httptest.ResponseRecorder {
	t.Helper()
	request := httptest.NewRequest(http.MethodPost, "/gpx/measure?"+query, bytes.NewReader(content))
	request.Header.Set("Content-Type", "application/gpx+xml")
	if auth != nil {
		token, err := auth.NewAuthToken()
		if err != nil {
			t.Fatal(err)
		}
		request.Header.Set("Authorization", "Bearer "+token)
	}
	response := httptest.NewRecorder()
	handler.ServeHTTP(response, request)
	return response
}

func elevationRequest(t *testing.T, handler http.Handler, auth *core.Record, path string, body any) *httptest.ResponseRecorder {
	t.Helper()
	return jsonRequestAs(t, handler, auth, http.MethodPost, path, body)
}

func jsonRequestAs(t *testing.T, handler http.Handler, auth *core.Record, method, path string, body any) *httptest.ResponseRecorder {
	t.Helper()
	raw, err := json.Marshal(body)
	if err != nil {
		t.Fatal(err)
	}
	request := httptest.NewRequest(method, path, bytes.NewReader(raw))
	request.Header.Set("Content-Type", "application/json")
	if auth != nil {
		token, err := auth.NewAuthToken()
		if err != nil {
			t.Fatal(err)
		}
		request.Header.Set("Authorization", "Bearer "+token)
	}
	response := httptest.NewRecorder()
	handler.ServeHTTP(response, request)
	return response
}

// gpxWithHeights builds a track at the minimalGpx coordinates (47.0/11.0, then
// 0.001 steps) with one <ele> per height.
func gpxWithHeights(heights ...float64) []byte {
	var b strings.Builder
	b.WriteString(`<?xml version="1.0"?><gpx version="1.1" creator="t" xmlns="http://www.topografix.com/GPX/1/1"><trk><trkseg>`)
	for i, h := range heights {
		fmt.Fprintf(&b, `<trkpt lat="%.3f" lon="%.3f"><ele>%v</ele></trkpt>`, 47.0+0.001*float64(i), 11.0+0.001*float64(i), h)
	}
	b.WriteString(`</trkseg></trk></gpx>`)
	return []byte(b.String())
}

// storedTrack reloads the record and returns its track file name, its
// track_version and the decoded GeoJSON document. doc is nil when the record
// has no track file.
func storedTrack(t *testing.T, app core.App, collection, id string) (name string, version int, doc map[string]any) {
	t.Helper()
	record, err := app.FindRecordById(collection, id)
	if err != nil {
		t.Fatal(err)
	}
	name = record.GetString("track")
	version = record.GetInt("track_version")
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
	if err := json.NewDecoder(gz).Decode(&doc); err != nil {
		t.Fatalf("decode stored track: %v", err)
	}
	return name, version, doc
}

// trackObjects lists the storage keys of the record whose base name starts with
// "track".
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
