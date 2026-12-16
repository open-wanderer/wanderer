package routes

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"net/url"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"pocketbase/hooks"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"
	"github.com/pocketbase/pocketbase/tools/router"
)

const (
	tombstoneOrigin = "https://origin.example"
	tombstoneThird  = "https://third.example"
)

func bindTombstoneHook(app core.App) {
	app.OnRecordCreate("trails", "lists", "comments", "summit_logs").Bind(hooks.RefuseTombstonedHandler())
}

func lockAddress(t *testing.T, app core.App, kind, iri string) {
	t.Helper()
	collection, err := app.FindCollectionByNameOrId("tombstones")
	if err != nil {
		t.Fatal(err)
	}
	row := core.NewRecord(collection)
	row.Set("iri", iri)
	row.Set("kind", kind)
	if err := app.Save(row); err != nil {
		t.Fatal(err)
	}
}

func unlockAddress(t *testing.T, app core.App, iri string) {
	t.Helper()
	row, err := app.FindFirstRecordByData("tombstones", "iri", iri)
	if err != nil {
		t.Fatal(err)
	}
	if err := app.Delete(row); err != nil {
		t.Fatal(err)
	}
}

func storedCount(t *testing.T, app core.App, collection, iri string) int {
	t.Helper()
	rows, err := app.FindAllRecords(collection)
	if err != nil {
		t.Fatal(err)
	}
	count := 0
	for _, row := range rows {
		if row.GetString("iri") == iri {
			count++
		}
	}
	return count
}

func saveTombstoneRecord(t *testing.T, app core.App, collection string, values map[string]any) *core.Record {
	t.Helper()
	return saveRemoteChildRecord(t, app, collection, values)
}

// A server of the test: every request is logged by host and path, and a
// handler decides the answer.
type tombstoneWorld struct {
	t        *testing.T
	app      core.App
	lock     sync.Mutex
	requests []string
	answer   func(*http.Request) (int, map[string]any)
	media    []string
	anna     *core.Record
	carol    *core.Record
}

func newTombstoneWorld(t *testing.T) *tombstoneWorld {
	t.Helper()
	w := &tombstoneWorld{t: t, app: newRemoteRealSchemaApp(t)}
	bindTombstoneHook(w.app)
	transport := remoteSyncTransport{roundTrip: func(request *http.Request) (*http.Response, error) {
		w.lock.Lock()
		w.requests = append(w.requests, request.URL.Host+request.URL.Path)
		answer := w.answer
		w.lock.Unlock()
		status, payload := http.StatusNotFound, map[string]any{"message": "not found"}
		if answer != nil {
			status, payload = answer(request)
		}
		response, err := richTextSyncTransport{payload}.RoundTrip(request)
		if response != nil {
			response.StatusCode = status
		}
		return response, err
	}}
	previousSync, previousComments := newRemoteSyncHTTPClient, newRemoteCommentSyncHTTPClient
	newRemoteSyncHTTPClient = func() *http.Client { return &http.Client{Transport: transport} }
	newRemoteCommentSyncHTTPClient = func() *http.Client { return &http.Client{Transport: transport} }
	previousMedia := fetchRemoteSyncMedia
	fetchRemoteSyncMedia = func(ctx context.Context, url, source, name string, limit int64) (*filesystem.File, func(), error) {
		w.lock.Lock()
		w.media = append(w.media, name)
		w.lock.Unlock()
		return nil, func() {}, errors.New("no media in this test")
	}
	t.Cleanup(func() {
		newRemoteSyncHTTPClient, newRemoteCommentSyncHTTPClient, fetchRemoteSyncMedia = previousSync, previousComments, previousMedia
	})
	w.anna = w.actor("anna", "origin.example")
	w.carol = w.actor("carol", "third.example")
	return w
}

func (w *tombstoneWorld) actor(name, host string) *core.Record {
	w.t.Helper()
	iri := "https://" + host + "/api/v1/activitypub/user/" + name
	return saveTombstoneRecord(w.t, w.app, "activitypub_actors", map[string]any{"username": name, "preferred_username": name, "domain": host,
		"iri": iri, "inbox": iri + "/inbox", "public_key": "test-key", "is_local": false, "last_fetched": time.Now()})
}

// asked counts the requests whose host and path start with prefix.
func (w *tombstoneWorld) asked(prefix string) int {
	w.lock.Lock()
	defer w.lock.Unlock()
	count := 0
	for _, request := range w.requests {
		if strings.HasPrefix(request, prefix) {
			count++
		}
	}
	return count
}

func (w *tombstoneWorld) mediaNames() []string {
	w.lock.Lock()
	defer w.lock.Unlock()
	return slices.Clone(w.media)
}

func (w *tombstoneWorld) trailDocument(id string, expand map[string]any) map[string]any {
	expand["author"] = map[string]any{"iri": w.anna.GetString("iri")}
	return map[string]any{"id": id, "iri": tombstoneOrigin + "/api/v1/trail/" + id, "name": "Remote trail", "public": true, "expand": expand}
}

func (w *tombstoneWorld) listDocument(id string) map[string]any {
	return map[string]any{"id": id, "iri": tombstoneOrigin + "/api/v1/list/" + id, "name": "Remote list", "public": true,
		"expand": map[string]any{"author": map[string]any{"iri": w.anna.GetString("iri")}, "trails": []any{}}}
}

// get reads a remote object by its handle and returns the status.
func (w *tombstoneWorld) get(kind, id string) int {
	w.t.Helper()
	e := &core.RequestEvent{App: w.app}
	query := url.Values{"handle": {"@anna@origin.example"}}
	e.Request = httptest.NewRequest(http.MethodGet, "/api/v1/"+kind+"/"+id+"?"+query.Encode(), nil)
	e.Request.RemoteAddr = "203.0.113.7:1234"
	e.Request.SetPathValue("id", id)
	response := httptest.NewRecorder()
	e.Response = response
	handler := RemoteTrailGet
	if kind == "list" {
		handler = RemoteListGet
	}
	status := 0
	if err := handler(e); err != nil {
		var apiErr *router.ApiError
		if !errors.As(err, &apiErr) {
			w.t.Fatal(err)
		}
		status = apiErr.Status
	} else {
		status = response.Code
	}
	iri := tombstoneOrigin + "/api/v1/" + kind + "/" + id
	syncing := &trailSyncing
	if kind == "list" {
		syncing = &listSyncing
	}
	for deadline := time.Now().Add(10 * time.Second); ; time.Sleep(5 * time.Millisecond) {
		if _, running := syncing.Load(iri); !running {
			break
		}
		if time.Now().After(deadline) {
			w.t.Fatal("sync did not finish")
		}
	}
	return status
}

func TestTombstoneOnDemand(t *testing.T) {
	for _, kind := range []string{"trail", "list"} {
		collection := kind + "s"
		id := kind + "-one"
		iri := tombstoneOrigin + "/api/v1/" + kind + "/" + id
		serve := func(w *tombstoneWorld, onDocument func()) {
			w.answer = func(request *http.Request) (int, map[string]any) {
				if request.URL.Path != "/api/v1/"+kind+"/"+id {
					return http.StatusNotFound, map[string]any{"message": "not found"}
				}
				if onDocument != nil {
					onDocument()
				}
				if kind == "list" {
					return http.StatusOK, w.listDocument(id)
				}
				return http.StatusOK, w.trailDocument(id, map[string]any{})
			}
		}

		t.Run(kind+"/locked without a copy", func(t *testing.T) {
			w := newTombstoneWorld(t)
			serve(w, nil)
			lockAddress(t, w.app, kind, iri)
			if status := w.get(kind, id); status != http.StatusNotFound {
				t.Fatalf("status %d, want 404", status)
			}
			if asked := w.asked("origin.example"); asked != 0 {
				t.Fatalf("the origin was asked %d times", asked)
			}
			if storedCount(t, w.app, collection, iri) != 0 {
				t.Fatal("a copy was stored")
			}
		})

		t.Run(kind+"/locked with a stray copy", func(t *testing.T) {
			w := newTombstoneWorld(t)
			serve(w, nil)
			saveTombstoneRecord(t, w.app, collection, map[string]any{"name": "Stray", "iri": iri, "author": w.anna.Id, "public": true,
				"full_sync_completed": true, "needs_full_sync": false})
			lockAddress(t, w.app, kind, iri)
			if status := w.get(kind, id); status != http.StatusNotFound {
				t.Fatalf("status %d, want 404", status)
			}
			if asked := w.asked("origin.example"); asked != 0 {
				t.Fatalf("the origin was asked %d times", asked)
			}
			if storedCount(t, w.app, collection, iri) != 0 {
				t.Fatal("the stray copy was not removed")
			}
		})

		t.Run(kind+"/after the lock is removed", func(t *testing.T) {
			w := newTombstoneWorld(t)
			serve(w, nil)
			lockAddress(t, w.app, kind, iri)
			if status := w.get(kind, id); status != http.StatusNotFound {
				t.Fatalf("locked: status %d, want 404", status)
			}
			unlockAddress(t, w.app, iri)
			if status := w.get(kind, id); status != http.StatusOK {
				t.Fatalf("unlocked: status %d, want 200", status)
			}
			if asked := w.asked("origin.example/api/v1/" + kind); asked != 1 {
				t.Fatalf("the origin was asked %d times, want 1", asked)
			}
			if storedCount(t, w.app, collection, iri) != 1 {
				t.Fatal("the object was not stored again")
			}
		})

		t.Run(kind+"/lock written while the request runs", func(t *testing.T) {
			w := newTombstoneWorld(t)
			serve(w, func() { lockAddress(t, w.app, kind, iri) })
			if status := w.get(kind, id); status != http.StatusNotFound {
				t.Fatalf("status %d, want 404", status)
			}
			if asked := w.asked("origin.example/api/v1/" + kind); asked != 1 {
				t.Fatalf("the origin was asked %d times, want 1", asked)
			}
			if storedCount(t, w.app, collection, iri) != 0 {
				t.Fatal("a copy was stored")
			}
		})
	}
}

// A locked summit log or comment is left out and costs no download or request,
// and the free ones next to it are stored.
func TestTombstoneChildren(t *testing.T) {
	t.Run("summit logs", func(t *testing.T) {
		w := newTombstoneWorld(t)
		trailIRI := tombstoneOrigin + "/api/v1/trail/parent"
		parent := saveTombstoneRecord(t, w.app, "trails", map[string]any{"name": "Copy", "iri": trailIRI, "author": w.anna.Id, "public": true, "needs_full_sync": true})
		freeIRI, lockedIRI := tombstoneOrigin+"/api/v1/summit-log/free", tombstoneOrigin+"/api/v1/summit-log/locked"
		lockAddress(t, w.app, "summit_log", lockedIRI)
		w.answer = func(request *http.Request) (int, map[string]any) {
			return http.StatusOK, w.trailDocument("parent", map[string]any{"summit_logs_via_trail": []any{
				map[string]any{"id": "free", "iri": freeIRI, "text": "Free log", "photos": []any{"free.png"}},
				map[string]any{"id": "locked", "iri": lockedIRI, "text": "Locked log", "photos": []any{"locked.png"}},
			}})
		}
		synced, err := performFullSync(w.app, t.Context(), nil, parent)
		if err != nil {
			t.Fatal(err)
		}
		if !synced.GetBool("full_sync_completed") || synced.GetBool("needs_full_sync") {
			t.Fatalf("the parent sync is incomplete: completed=%v needs=%v", synced.GetBool("full_sync_completed"), synced.GetBool("needs_full_sync"))
		}
		if storedCount(t, w.app, "summit_logs", freeIRI) != 1 || storedCount(t, w.app, "summit_logs", lockedIRI) != 0 {
			t.Fatalf("stored free=%d locked=%d, want 1 and 0", storedCount(t, w.app, "summit_logs", freeIRI), storedCount(t, w.app, "summit_logs", lockedIRI))
		}
		if media := w.mediaNames(); slices.Contains(media, "locked.png") || !slices.Contains(media, "free.png") {
			t.Fatalf("files requested: %v, want free.png and not locked.png", media)
		}
		if asked := w.asked("origin.example"); asked != 1 {
			t.Fatalf("the origin was asked %d times, want once for the trail", asked)
		}
		if asked := w.asked("third.example"); asked != 0 {
			t.Fatalf("the third server was asked %d times", asked)
		}
	})

	t.Run("comments", func(t *testing.T) {
		w := newTombstoneWorld(t)
		trailIRI := tombstoneOrigin + "/api/v1/trail/parent"
		trail := saveTombstoneRecord(t, w.app, "trails", map[string]any{"name": "Copy", "iri": trailIRI, "author": w.anna.Id, "public": true})
		freeIRI, lockedIRI := tombstoneOrigin+"/api/v1/comment/free", tombstoneOrigin+"/api/v1/comment/locked"
		referencedLocked := tombstoneThird + "/api/v1/comment/referenced-locked"
		referencedFree := tombstoneThird + "/api/v1/comment/referenced-free"
		omittedLocked := tombstoneThird + "/api/v1/comment/omitted-locked"
		omittedFree := tombstoneThird + "/api/v1/comment/omitted-free"
		for _, iri := range []string{omittedLocked, omittedFree} {
			saveTombstoneRecord(t, w.app, "comments", map[string]any{"iri": iri, "trail": trail.Id, "author": w.carol.Id, "text": "Stored"})
		}
		for _, iri := range []string{lockedIRI, referencedLocked, omittedLocked} {
			lockAddress(t, w.app, "comment", iri)
		}
		w.answer = func(request *http.Request) (int, map[string]any) {
			if request.URL.Host == "origin.example" {
				return http.StatusOK, map[string]any{"items": []any{
					map[string]any{"iri": freeIRI, "text": "Free comment"},
					map[string]any{"iri": lockedIRI, "text": "Locked comment"},
					map[string]any{"iri": referencedLocked},
					map[string]any{"iri": referencedFree},
				}}
			}
			return http.StatusGone, map[string]any{"message": "gone"}
		}
		e := &core.RequestEvent{App: w.app}
		e.Request = httptest.NewRequest(http.MethodGet, "/remote/trail/"+trail.Id+"/comments", nil)
		e.Response = httptest.NewRecorder()
		if err := syncRemoteComments(e, trail); err != nil {
			t.Fatal(err)
		}
		if storedCount(t, w.app, "comments", freeIRI) != 1 || storedCount(t, w.app, "comments", lockedIRI) != 0 {
			t.Fatal("the free comment was not stored alone")
		}
		if asked := w.asked("origin.example"); asked != 1 {
			t.Fatalf("the origin was asked %d times, want once for the comment list", asked)
		}
		if got := w.asked("third.example/api/v1/comment/referenced-locked") + w.asked("third.example/api/v1/comment/omitted-locked"); got != 0 {
			t.Fatalf("the third server was asked %d times for a locked comment", got)
		}
		if w.asked("third.example/api/v1/comment/referenced-free") != 1 || w.asked("third.example/api/v1/comment/omitted-free") != 1 {
			t.Fatalf("free comments of the third server were not asked once each: %v", w.requests)
		}
	})
}

// A list stores its free trails and neither stores nor asks for a locked one,
// whether it belongs to the list's origin or to a third server.
func TestTombstoneListTrails(t *testing.T) {
	f := newListViewFixture(t)
	bindTombstoneHook(f.app)
	own := func(id string) map[string]any {
		return map[string]any{"id": id, "iri": "https://origin.example/api/v1/trail/" + id, "name": "Own " + id, "public": true,
			"expand": map[string]any{"author": map[string]any{"iri": "https://origin.example/api/v1/activitypub/user/anna"}}}
	}
	free, locked := f.trail("free", "Third free"), f.trail("locked", "Third locked")
	f.list(own("own-free"), own("own-locked"), free, locked)
	lockAddress(t, f.app, "trail", "https://origin.example/api/v1/trail/own-locked")
	lockAddress(t, f.app, "trail", "https://trail.example/api/v1/trail/locked")

	trails := f.view()
	if names := listTrailNames(trails); !slices.Equal(names, []string{"Own own-free", "Third free"}) {
		t.Fatalf("list trails = %v", names)
	}
	f.lock.Lock()
	requests := slices.Clone(f.requests)
	f.lock.Unlock()
	thirdAsked := []string{}
	for _, request := range requests {
		if strings.HasPrefix(request, "trail.example/api/v1/trail/") {
			thirdAsked = append(thirdAsked, request)
		}
	}
	originAsked := 0
	for _, request := range requests {
		if strings.HasPrefix(request, "origin.example/") {
			originAsked++
		}
	}
	if originAsked != 1 {
		t.Fatalf("the origin was asked %d times, want once for the list", originAsked)
	}
	if !slices.Equal(thirdAsked, []string{"trail.example/api/v1/trail/free"}) {
		t.Fatalf("the third server was asked for %v, want only the free trail", thirdAsked)
	}
	for _, iri := range []string{"https://origin.example/api/v1/trail/own-locked", "https://trail.example/api/v1/trail/locked"} {
		if storedCount(t, f.app, "trails", iri) != 0 {
			t.Fatalf("%s was stored", iri)
		}
	}
}
