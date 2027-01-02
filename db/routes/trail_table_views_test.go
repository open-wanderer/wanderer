package routes

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"

	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
)

const viewRecords = "/api/collections/trail_table_views/records"
const viewWrites = "/trail-table-views"
const viewLayout = `{"version":1,"columns":[{"id":"name","visible":true,"width":280},{"id":"distance","visible":false}]}`

func TestTrailTableViewsWidths(t *testing.T) {
	raw, err := os.ReadFile("testdata/trail_table_widths.json")
	if err != nil {
		t.Fatal(err)
	}
	var bounds map[string][2]float64
	if err := json.Unmarshal(raw, &bounds); err != nil || len(bounds) != len(tableWidths) {
		t.Fatalf("unexpected column set: %v, %v", bounds, err)
	}
	for id, width := range tableWidths {
		if bounds[id] != [2]float64{width.min, width.max} {
			t.Errorf("unexpected limits for %s: %v", id, width)
		}
	}
}

func viewBody(name string, isDefault bool, revision int) string {
	extra := ""
	if revision > 0 {
		extra = fmt.Sprintf(`,"revision":%d`, revision)
	}
	return fmt.Sprintf(`{"name":%q,"layout":%s,"is_default":%t%s}`, name, viewLayout, isDefault, extra)
}

func viewUser(t *testing.T, app core.App, name string) (*core.Record, string) {
	t.Helper()
	users, err := app.FindCollectionByNameOrId("users")
	if err != nil {
		t.Fatal(err)
	}
	user := core.NewRecord(users)
	user.SetEmail(name + "@example.com")
	user.Set("username", name)
	user.SetPassword("view-test-password")
	if err := app.Save(user); err != nil {
		t.Fatal(err)
	}
	token, err := user.NewAuthToken()
	if err != nil {
		t.Fatal(err)
	}
	return user, token
}

type viewAPI struct{ http.Handler }

func newViewAPI(t *testing.T, app core.App) viewAPI {
	t.Helper()
	r, err := apis.NewRouter(app)
	if err != nil {
		t.Fatal(err)
	}
	RegisterTrailTableViews(r)
	mux, err := r.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	return viewAPI{mux}
}

func (api viewAPI) request(token, method, path, body string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", token)
	rec := httptest.NewRecorder()
	api.ServeHTTP(rec, req)
	return rec
}

func (api viewAPI) expect(t *testing.T, token, method, path, body string, status int) map[string]any {
	t.Helper()
	rec := api.request(token, method, path, body)
	if rec.Code != status {
		t.Fatalf("%s %s: got %d, want %d: %s", method, path, rec.Code, status, rec.Body)
	}
	var result map[string]any
	if status == 200 {
		if err := json.Unmarshal(rec.Body.Bytes(), &result); err != nil {
			t.Fatal(err)
		}
	}
	return result
}

func TestTrailTableViewsPrivacyAndPersistence(t *testing.T) {
	app := newRemoteRealSchemaApp(t)
	api := newViewAPI(t, app)
	alice, a := viewUser(t, app, "alice")
	bob, b := viewUser(t, app, "bob")
	body := viewBody("  Alps  ", true, 0)
	view := api.expect(t, a, "POST", viewWrites, body, 200)
	if view["name"] != "Alps" || view["user"] != alice.Id || view["revision"] != float64(1) {
		t.Fatalf("unexpected view: %v", view)
	}
	id := view["id"].(string)
	api.expect(t, a, "POST", viewWrites, viewBody("Alps", false, 0), 400)
	replacement := strings.Replace(viewBody("Winter", false, 1), `"width":280`, `"width":390`, 1)
	updated := api.expect(t, a, "PUT", viewWrites+"/"+id, replacement, 200)
	if updated["revision"] != float64(2) || updated["is_default"] != false {
		t.Fatal("clearing the default must advance the revision")
	}
	other := api.expect(t, b, "POST", viewWrites, body, 200)
	api.expect(t, a, "POST", viewWrites, viewBody("Summer", true, 0), 200)
	api.expect(t, a, "POST", viewWrites, viewBody("Autumn", true, 0), 200)
	defaults, err := app.FindRecordsByFilter(tableViews, "is_default = true", "", 0, 0)
	if err != nil || len(defaults) != 2 {
		t.Fatalf("defaults: %v, %v", defaults, err)
	}
	for _, d := range defaults {
		if d.Id != other["id"] && (d.GetString("name") != "Autumn" || d.GetString("user") != alice.Id) {
			t.Fatalf("unexpected default: %s", d.Id)
		}
	}
	for _, token := range []string{"", b} {
		list := api.expect(t, token, "GET", viewRecords, "", 200)
		items := list["items"].([]any)
		if (token == "" && len(items) != 0) || (token == b && (len(items) != 1 || items[0].(map[string]any)["user"] != bob.Id)) {
			t.Fatalf("unexpected list: %v", list)
		}
		api.expect(t, token, "GET", viewRecords+"/"+id, "", 404)
		status := 404
		if token == "" {
			status = 401
			api.expect(t, token, "POST", viewWrites, body, 401)
		}
		api.expect(t, token, "PUT", viewWrites+"/"+id, viewBody("Other", true, 1), status)
		api.expect(t, token, "DELETE", viewWrites+"/"+id+"?revision=1", "", status)
	}
	api.expect(t, a, "POST", viewRecords, body, 403)
	api.expect(t, a, "PATCH", viewRecords+"/"+id, `{"user":"`+bob.Id+`"}`, 403)
	api.expect(t, a, "DELETE", viewRecords+"/"+id, "", 403)
	if err := app.ResetBootstrapState(); err != nil {
		t.Fatal(err)
	}
	if err := app.Bootstrap(); err != nil {
		t.Fatal(err)
	}
	api = newViewAPI(t, app)
	got := api.expect(t, a, "GET", viewRecords+"/"+id, "", 200)
	layout := got["layout"].(map[string]any)
	columns := layout["columns"].([]any)
	if got["name"] != "Winter" || got["is_default"] != false || layout["version"] != float64(1) ||
		columns[0].(map[string]any)["width"] != float64(390) || columns[1].(map[string]any)["visible"] != false {
		t.Fatalf("lost view on restart: %v", got)
	}
	if err := app.Delete(alice); err != nil {
		t.Fatal(err)
	}
	remaining, err := app.FindAllRecords(tableViews)
	if err != nil || len(remaining) != 1 || remaining[0].GetString("user") != bob.Id {
		t.Fatalf("cascade: %v, %v", remaining, err)
	}
}

func TestTrailTableViewsTransactions(t *testing.T) {
	app := newRemoteRealSchemaApp(t)
	api := newViewAPI(t, app)
	_, token := viewUser(t, app, "alice")
	create := func(name string, def bool) string {
		return api.expect(t, token, "POST", viewWrites, viewBody(name, def, 0), 200)["id"].(string)
	}
	first, second, third := create("A", true), create("B", false), create("C", false)
	api.expect(t, token, "PUT", viewWrites+"/"+second, viewBody("C", true, 1), 400)
	if view := api.expect(t, token, "GET", viewRecords+"/"+first, "", 200); view["is_default"] != true || view["revision"] != float64(1) {
		t.Fatal("failed switch changed previous default")
	}
	results := make(chan int, 2)
	for name, id := range map[string]string{"B": second, "C": third} {
		go func() {
			results <- api.request(token, "PUT", viewWrites+"/"+id, viewBody(name, true, 1)).Code
		}()
	}
	if x, y := <-results, <-results; x != 200 || y != 200 {
		t.Fatalf("default changes: %d %d", x, y)
	}
	defaults, err := app.FindRecordsByFilter(tableViews, "is_default = true", "", 0, 0)
	if err != nil || len(defaults) != 1 || defaults[0].Id == first {
		t.Fatalf("defaults: %v, %v", defaults, err)
	}
	path := viewWrites + "/" + first
	api.expect(t, token, "PUT", path, viewBody("Old", true, 1), 409)
	api.expect(t, token, "DELETE", path+"?revision=1", "", 409)
	for _, name := range []string{"New", "Other"} {
		go func() {
			results <- api.request(token, "PUT", path, viewBody(name, false, 2)).Code
		}()
	}
	if x, y := <-results, <-results; !(x == 200 && y == 409 || x == 409 && y == 200) {
		t.Fatalf("concurrent saves: %d %d", x, y)
	}
	api.expect(t, token, "DELETE", path+"?revision=3", "", 204)
	api.expect(t, token, "GET", viewRecords+"/"+first, "", 404)
}

func TestTrailTableViewsValidation(t *testing.T) {
	app := newRemoteRealSchemaApp(t)
	api := newViewAPI(t, app)
	_, token := viewUser(t, app, "alice")
	body := viewBody("Test", false, 0)
	for _, pair := range [][2]string{
		{`"Test"`, `"   "`}, {`"Test"`, `null`}, {`"Test"`, `"` + strings.Repeat("x", 101) + `"`},
		{`"name":`, `"user":"someone","name":`}, {`"version":1`, `"version":2`},
		{`"columns"`, `"sort":"name","columns"`}, {`"width":280`, `"filter":{}`},
		{`"distance"`, `"name"`}, {`"distance"`, `"unknown"`}, {`"name","visible"`, `"tags","visible"`},
		{`true`, `false`}, {`true`, `null`}, {`true`, `"true"`}, {`280`, `127`}, {`280`, `641`},
		{`280`, `200.5`}, {`280`, `null`}, {`280`, `"200"`}, {`"is_default":false`, `"is_default":1`},
	} {
		api.expect(t, token, "POST", viewWrites, strings.Replace(body, pair[0], pair[1], 1), 400)
	}
}

// Unlike strings.Reader, net/http can return the last bytes and EOF together.
// PocketBase rewinds request bodies on EOF.
func TestTrailTableViewsHTTPBody(t *testing.T) {
	app := newRemoteRealSchemaApp(t)
	_, token := viewUser(t, app, "alice")
	server := httptest.NewServer(newViewAPI(t, app))
	defer server.Close()
	body := viewBody("Winter", false, 0)
	for payload, want := range map[string]int{body: 200, body + "{}": 400} {
		req, err := http.NewRequest("POST", server.URL+viewWrites, strings.NewReader(payload))
		if err != nil {
			t.Fatal(err)
		}
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Authorization", token)
		response, err := server.Client().Do(req)
		if err != nil {
			t.Fatal(err)
		}
		response.Body.Close()
		if response.StatusCode != want {
			t.Fatalf("got %d, want %d", response.StatusCode, want)
		}
	}
}
