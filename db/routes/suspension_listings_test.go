package routes

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
)

// listingWorld is an app with the real schema, the routes other servers sync
// from, and a few local accounts.
type listingWorld struct {
	t      *testing.T
	app    *core.BaseApp
	mux    http.Handler
	actors map[string]*core.Record
	tokens map[string]string
}

func newListingWorld(t *testing.T, names ...string) *listingWorld {
	t.Helper()
	w := &listingWorld{t: t, app: newRemoteRealSchemaApp(t), actors: map[string]*core.Record{}, tokens: map[string]string{}}
	users, err := w.app.FindCollectionByNameOrId("users")
	if err != nil {
		t.Fatal(err)
	}
	actors, err := w.app.FindCollectionByNameOrId("activitypub_actors")
	if err != nil {
		t.Fatal(err)
	}
	for _, name := range names {
		user := core.NewRecord(users)
		user.Load(map[string]any{"email": name + "@example.com", "username": name})
		if err := w.app.SaveNoValidate(user); err != nil {
			t.Fatal(err)
		}
		actor := core.NewRecord(actors)
		actor.Load(map[string]any{"user": user.Id, "preferred_username": name, "username": name, "is_local": true,
			"iri": "https://local.example/api/v1/activitypub/user/" + name})
		if err := w.app.SaveNoValidate(actor); err != nil {
			t.Fatal(err)
		}
		w.actors[name] = actor
		if w.tokens[name], err = user.NewAuthToken(); err != nil {
			t.Fatal(err)
		}
	}
	router, err := apis.NewRouter(w.app)
	if err != nil {
		t.Fatal(err)
	}
	router.GET("/remote/trail/{id}", RemoteTrailGet)
	router.GET("/remote/list/{id}", RemoteListGet)
	if w.mux, err = router.BuildMux(); err != nil {
		t.Fatal(err)
	}
	return w
}

func (w *listingWorld) save(collection string, values map[string]any) *core.Record {
	w.t.Helper()
	col, err := w.app.FindCollectionByNameOrId(collection)
	if err != nil {
		w.t.Fatal(err)
	}
	record := core.NewRecord(col)
	record.Load(values)
	if err := w.app.SaveNoValidate(record); err != nil {
		w.t.Fatal(collection, err)
	}
	return record
}

// hide writes the two suspension fields of an actor straight to the table.
func (w *listingWorld) hide(name string, suspended, origin bool) {
	w.t.Helper()
	at := ""
	if suspended {
		at = time.Now().UTC().Format("2006-01-02 15:04:05.000Z")
	}
	if _, err := w.app.DB().NewQuery("UPDATE activitypub_actors SET suspended_at = {:at}, origin_suspended = {:origin} WHERE id = {:id}").
		Bind(dbx.Params{"at": at, "origin": origin, "id": w.actors[name].Id}).Execute(); err != nil {
		w.t.Fatal(err)
	}
}

func (w *listingWorld) get(path, viewer string) (int, map[string]any) {
	w.t.Helper()
	request := httptest.NewRequest(http.MethodGet, path, nil)
	if token := w.tokens[viewer]; token != "" {
		request.Header.Set("Authorization", token)
	}
	response := httptest.NewRecorder()
	w.mux.ServeHTTP(response, request)
	var body map[string]any
	json.Unmarshal(response.Body.Bytes(), &body)
	return response.Code, body
}

// expandIDs returns the ids of one expanded relation and whether the key is
// there at all.
func expandIDs(body map[string]any, key string) ([]string, bool) {
	expand, _ := body["expand"].(map[string]any)
	items, present := expand[key]
	if !present {
		return nil, false
	}
	ids := []string{}
	list, _ := items.([]any)
	for _, item := range list {
		record, _ := item.(map[string]any)
		id, _ := record["id"].(string)
		ids = append(ids, id)
	}
	return ids, true
}

func TestSuspensionTrailChildren(t *testing.T) {
	w := newListingWorld(t, "owner", "hidden", "visitor")
	trail := w.save("trails", map[string]any{"name": "trail", "author": w.actors["owner"].Id, "public": true})
	bare := w.save("trails", map[string]any{"name": "bare", "author": w.actors["owner"].Id, "public": true})
	visibleLog := w.save("summit_logs", map[string]any{"trail": trail.Id, "author": w.actors["owner"].Id, "text": "visible"})
	hiddenLog := w.save("summit_logs", map[string]any{"trail": trail.Id, "author": w.actors["hidden"].Id, "text": "hidden"})
	w.save("waypoints", map[string]any{"trail": trail.Id, "name": "waypoint"})

	const origin = "https://local.example"
	expand := "expand=summit_logs_via_trail,waypoints_via_trail"
	path := "/remote/trail/" + trail.Id + "?" + expand
	syncQuery := remoteTrailSyncQuery(&url.URL{RawQuery: "allow_partial=1&" + expand}).Encode()

	logs := func(label, path, viewer string, wantKey bool, want ...string) {
		t.Helper()
		status, body := w.get(path, viewer)
		if status != http.StatusOK {
			t.Fatalf("%s: GET %s = %d", label, path, status)
		}
		got, present := expandIDs(body, "summit_logs_via_trail")
		if present != wantKey || (wantKey && !slices.Equal(sortedCopy(got), sortedCopy(want))) {
			t.Errorf("%s: summit logs %v (key there %v), want %v (key there %v)", label, got, present, want, wantKey)
		}
		if body["expand"] != nil {
			if _, hasWaypoints := expandIDs(body, "waypoints_via_trail"); !hasWaypoints {
				t.Errorf("%s: the waypoints are missing from the expand", label)
			}
		}
		// What a syncing server reads: a missing key is unknown and keeps every
		// stored log, a present one is complete.
		ids := remoteTrailChildIDs(w.app, body, origin, "summit_logs_via_trail", "summit_logs")
		if (ids == nil) == wantKey {
			t.Errorf("%s: the receiver reads the list as known = %v, want %v", label, ids != nil, !wantKey)
		}
	}

	both := []string{visibleLog.Id, hiddenLog.Id}
	logs("before, anonymous", path, "", true, both...)

	for _, state := range []struct {
		name              string
		suspended, origin bool
	}{{"suspended", true, false}, {"origin_suspended", false, true}} {
		w.hide("hidden", state.suspended, state.origin)
		logs(state.name+", anonymous", path, "", false)
		logs(state.name+", anonymous with fields", path+"&fields=id,expand.summit_logs_via_trail.id,expand.waypoints_via_trail.id", "", false)
		logs(state.name+", the request of a sync", "/remote/trail/"+trail.Id+"?"+syncQuery, "", false)
		logs(state.name+", signed in", path, "visitor", true, visibleLog.Id)
		logs(state.name+", anonymous asking for a partial list", path+"&allow_partial=1", "", true, visibleLog.Id)

		status, body := w.get("/remote/trail/"+bare.Id+"?"+expand, "")
		if got, present := expandIDs(body, "summit_logs_via_trail"); status != http.StatusOK || !present || len(got) != 0 {
			t.Errorf("%s: a trail without logs answers %d with %v (key there %v), want the empty key", state.name, status, got, present)
		}
	}

	if strings.Contains(syncQuery, "allow_partial") {
		t.Errorf("the request of a sync carries allow_partial: %s", syncQuery)
	}

	w.hide("hidden", false, false)
	logs("after lifting, anonymous", path, "", true, both...)
	logs("after lifting, the request of a sync", "/remote/trail/"+trail.Id+"?"+syncQuery, "", true, both...)
}

func sortedCopy(ids []string) []string {
	out := slices.Clone(ids)
	slices.Sort(out)
	return out
}

func TestSuspensionListTrails(t *testing.T) {
	w := newListingWorld(t, "owner", "other", "hidden", "visitor")
	trail := func(name, author string) *core.Record {
		return w.save("trails", map[string]any{"name": name, "author": w.actors[author].Id, "public": true})
	}
	t1, t2, t3, t4 := trail("t1", "owner"), trail("t2", "hidden"), trail("t3", "other"), trail("t4", "owner")
	list := w.save("lists", map[string]any{"name": "list", "author": w.actors["owner"].Id, "public": true,
		"trails": []string{t1.Id, t2.Id, t3.Id, t4.Id}})
	allHidden := w.save("lists", map[string]any{"name": "all hidden", "author": w.actors["owner"].Id, "public": true,
		"trails": []string{t2.Id}})

	viewers := map[string]string{"anonymous": "", "signed in": "visitor", "the request of a sync": ""}
	paths := func(listID string) map[string]string {
		out := map[string]string{
			"anonymous":             "/remote/list/" + listID + "?expand=trails",
			"signed in":             "/remote/list/" + listID + "?expand=trails",
			"the request of a sync": "/remote/list/" + listID + "?" + remoteListSyncQuery(&url.URL{RawQuery: "allow_partial=1"}).Encode(),
		}
		return out
	}

	snapshot := func(listID string) map[string]string {
		out := map[string]string{}
		for name, path := range paths(listID) {
			status, body := w.get(path, viewers[name])
			if status != http.StatusOK {
				t.Fatalf("%s: GET %s = %d", name, path, status)
			}
			raw, _ := json.Marshal(body)
			out[name] = string(raw)
		}
		return out
	}

	before := snapshot(list.Id)
	for name, raw := range before {
		var body map[string]any
		json.Unmarshal([]byte(raw), &body)
		if got, _ := expandIDs(body, "trails"); !slices.Equal(got, []string{t1.Id, t2.Id, t3.Id, t4.Id}) {
			t.Fatalf("%s: the list shows %v before the suspension, want all four", name, got)
		}
	}
	beforeEmpty := snapshot(allHidden.Id)

	for _, state := range []struct {
		name              string
		suspended, origin bool
	}{{"suspended", true, false}, {"origin_suspended", false, true}} {
		w.hide("hidden", state.suspended, state.origin)
		for name, path := range paths(list.Id) {
			status, body := w.get(path, viewers[name])
			got, present := expandIDs(body, "trails")
			if status != http.StatusOK || !present || !slices.Equal(got, []string{t1.Id, t3.Id, t4.Id}) {
				t.Errorf("%s, %s: %d with %v (key there %v), want the other three in their order", state.name, name, status, got, present)
			}
		}
		for name, path := range paths(allHidden.Id) {
			status, body := w.get(path, viewers[name])
			if _, present := expandIDs(body, "trails"); status != http.StatusOK || present {
				t.Errorf("%s, %s: a list of hidden trails answers %d (key there %v), want 200 without the key", state.name, name, status, present)
			}
		}
	}

	w.hide("hidden", false, false)
	for name, raw := range snapshot(list.Id) {
		if raw != before[name] {
			t.Errorf("after lifting, %s: the list differs from before", name)
		}
	}
	for name, raw := range snapshot(allHidden.Id) {
		if raw != beforeEmpty[name] {
			t.Errorf("after lifting, %s: the list of hidden trails differs from before", name)
		}
	}
}

func idsOf(t *testing.T, app core.App, collection string) []string {
	t.Helper()
	rows, err := app.FindAllRecords(collection)
	if err != nil {
		t.Fatal(err)
	}
	ids := make([]string, 0, len(rows))
	for _, row := range rows {
		ids = append(ids, row.Id)
	}
	slices.Sort(ids)
	return ids
}

// A list on another server that lacks a hidden trail costs that server one
// entry of a relation and no row, and the entry returns with the first
// refresh after the suspension is lifted.
func TestSuspensionListTrailsReceived(t *testing.T) {
	for _, hosting := range []string{"origin", "third"} {
		t.Run("trail b hosted by the "+hosting+" server", func(t *testing.T) {
			w := newTombstoneWorld(t)
			host, author := tombstoneOrigin, w.anna
			if hosting == "third" {
				host, author = tombstoneThird, w.carol
			}
			trailIRI := func(host, id string) string { return host + "/api/v1/trail/" + id }
			const listID = "list-one"
			listIRI := tombstoneOrigin + "/api/v1/list/" + listID

			trails := map[string]*core.Record{}
			for id, copyOf := range map[string]struct {
				host   string
				author *core.Record
			}{"a": {tombstoneOrigin, w.anna}, "b": {host, author}, "c": {tombstoneOrigin, w.anna}} {
				trails[id] = saveTombstoneRecord(t, w.app, "trails", map[string]any{"name": id, "iri": trailIRI(copyOf.host, id),
					"author": copyOf.author.Id, "public": true, "full_sync_completed": true, "needs_full_sync": false})
			}
			list := saveTombstoneRecord(t, w.app, "lists", map[string]any{"name": "Copy", "iri": listIRI, "author": w.anna.Id, "public": true,
				"full_sync_completed": true, "needs_full_sync": false, "trails": []string{trails["a"].Id, trails["b"].Id, trails["c"].Id}})

			users, err := w.app.FindCollectionByNameOrId("users")
			if err != nil {
				t.Fatal(err)
			}
			user := core.NewRecord(users)
			user.Load(map[string]any{"email": "local@example.com", "username": "local"})
			if err := w.app.SaveNoValidate(user); err != nil {
				t.Fatal(err)
			}
			actors, err := w.app.FindCollectionByNameOrId("activitypub_actors")
			if err != nil {
				t.Fatal(err)
			}
			local := core.NewRecord(actors)
			local.Load(map[string]any{"user": user.Id, "preferred_username": "local", "username": "local", "is_local": true,
				"iri": "https://local.example/api/v1/activitypub/user/local"})
			if err := w.app.SaveNoValidate(local); err != nil {
				t.Fatal(err)
			}
			for collection, values := range map[string]map[string]any{
				"comments":    {"trail": trails["b"].Id, "author": local.Id, "text": "a comment of a local user"},
				"trail_like":  {"trail": trails["b"].Id, "actor": local.Id},
				"summit_logs": {"trail": trails["b"].Id, "author": local.Id, "text": "a log of a local user"},
			} {
				col, err := w.app.FindCollectionByNameOrId(collection)
				if err != nil {
					t.Fatal(err)
				}
				record := core.NewRecord(col)
				record.Load(values)
				if err := w.app.SaveNoValidate(record); err != nil {
					t.Fatal(collection, err)
				}
			}

			collections := []string{"trails", "comments", "trail_like", "summit_logs"}
			rows := func() map[string][]string {
				out := map[string][]string{}
				for _, collection := range collections {
					out[collection] = idsOf(t, w.app, collection)
				}
				return out
			}
			before := rows()
			for _, collection := range collections {
				if len(before[collection]) == 0 {
					t.Fatalf("the world has no %s", collection)
				}
			}
			requireRows := func(label string) {
				t.Helper()
				for _, collection := range collections {
					if got := idsOf(t, w.app, collection); !slices.Equal(got, before[collection]) {
						t.Fatalf("%s: %s are %v, want %v", label, collection, got, before[collection])
					}
				}
				if row, err := w.app.FindRecordById("trails", trails["b"].Id); err != nil || row.GetString("iri") != trailIRI(host, "b") {
					t.Fatalf("%s: the row of trail b changed: %v", label, err)
				}
			}
			relation := func() []string {
				t.Helper()
				stored, err := w.app.FindRecordById("lists", list.Id)
				if err != nil {
					t.Fatal(err)
				}
				ids := stored.GetStringSlice("trails")
				slices.Sort(ids)
				return ids
			}
			sorted := func(names ...string) []string {
				ids := make([]string, 0, len(names))
				for _, name := range names {
					ids = append(ids, trails[name].Id)
				}
				slices.Sort(ids)
				return ids
			}

			entry := func(host, id string, author *core.Record) map[string]any {
				return map[string]any{"id": id, "iri": trailIRI(host, id), "name": id, "public": true,
					"expand": map[string]any{"author": map[string]any{"iri": author.GetString("iri")}}}
			}
			entries := []any{}
			withKey := true
			setEntries := func(names ...string) {
				entries = nil
				for _, name := range names {
					switch name {
					case "b":
						entries = append(entries, entry(host, "b", author))
					default:
						entries = append(entries, entry(tombstoneOrigin, name, w.anna))
					}
				}
			}
			w.answer = func(request *http.Request) (int, map[string]any) {
				switch request.URL.Host + request.URL.Path {
				case "origin.example/api/v1/list/" + listID:
					expand := map[string]any{"author": map[string]any{"iri": w.anna.GetString("iri")}}
					if withKey {
						expand["trails"] = entries
					}
					return http.StatusOK, map[string]any{"id": listID, "iri": listIRI, "name": "Remote list", "public": true, "expand": expand}
				case strings.TrimPrefix(trailIRI(host, "b"), "https://"):
					return http.StatusOK, entry(host, "b", author)
				}
				return http.StatusNotFound, map[string]any{"message": "not found"}
			}
			refresh := func() {
				t.Helper()
				stored, err := w.app.FindRecordById("lists", list.Id)
				if err != nil {
					t.Fatal(err)
				}
				if _, err := performFullListSync(w.app, t.Context(), nil, stored); err != nil {
					t.Fatal(err)
				}
			}

			setEntries("a", "c")
			refresh()
			if got := relation(); !slices.Equal(got, sorted("a", "c")) {
				t.Fatalf("a refresh without trail b leaves the relation %v, want a and c", got)
			}
			requireRows("a refresh without trail b")

			withKey = false
			refresh()
			if got := relation(); !slices.Equal(got, sorted("a", "c")) {
				t.Fatalf("a refresh without the key leaves the relation %v, want it as it was", got)
			}
			requireRows("a refresh without the key trails")

			withKey = true
			setEntries("a", "b", "c")
			stale := time.Now().Add(-3 * time.Hour).UTC().Format("2006-01-02 15:04:05.000Z")
			if _, err := w.app.DB().NewQuery("UPDATE lists SET updated = {:updated} WHERE id = {:id}").
				Bind(dbx.Params{"updated": stale, "id": list.Id}).Execute(); err != nil {
				t.Fatal(err)
			}
			if status := w.get("list", listID); status != http.StatusOK {
				t.Fatalf("opening the stale copy answers %d, want 200", status)
			}
			if got := relation(); !slices.Equal(got, sorted("a", "b", "c")) {
				t.Fatalf("the first refresh after lifting leaves the relation %v, want a, b and c", got)
			}
			requireRows("the refresh after lifting")
		})
	}
}
