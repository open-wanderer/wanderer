package main

import (
	"bytes"
	"context"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"net/http/httputil"
	"net/url"
	"reflect"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"pocketbase/federation"
	"pocketbase/services/trailmerge"
	"pocketbase/suspension"
	"pocketbase/util"

	"github.com/meilisearch/meilisearch-go"
	"github.com/pocketbase/pocketbase"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/logger"
)

// searchWorld is a real Meilisearch holding the documents of a small network:
// x is the author that gets suspended, y writes on and lists x's trails, and
// the viewer can read one private trail of x through a share.
type searchWorld struct {
	t      *testing.T
	f      *recordHooksFixture
	app    *core.BaseApp
	url    string
	direct meilisearch.ServiceManager
	// client is what the backend writes through; it is the direct client
	// unless the world was built behind a proxy.
	client meilisearch.ServiceManager
	proxy  *meiliProxy

	x, y, viewer *core.Record
	xTrails      []*core.Record
	shared       *core.Record
	xLists       []*core.Record
	yList        *core.Record
	tag          *core.Record
	log          *core.Record
}

type searchSnapshot map[string]map[string]map[string]any

// meiliProxy forwards to a Meilisearch and can be switched off, in which case
// it drops every connection.
type meiliProxy struct {
	server   *httptest.Server
	off      atomic.Bool
	requests atomic.Int64
	// delay holds every request back, in nanoseconds.
	delay atomic.Int64
}

func newMeiliProxy(t *testing.T, target string) *meiliProxy {
	t.Helper()
	upstream, err := url.Parse(target)
	if err != nil {
		t.Fatal(err)
	}
	forward := httputil.NewSingleHostReverseProxy(upstream)
	proxy := &meiliProxy{}
	proxy.server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		proxy.requests.Add(1)
		if proxy.off.Load() {
			conn, _, err := w.(http.Hijacker).Hijack()
			if err == nil {
				conn.Close()
			}
			return
		}
		time.Sleep(time.Duration(proxy.delay.Load()))
		forward.ServeHTTP(w, r)
	}))
	t.Cleanup(proxy.server.Close)
	return proxy
}

// newSearchWorld builds the network with trailCount public trails of x,
// indexes it, and binds the event hooks to the client the backend writes
// through. With behindProxy the backend's client goes through a proxy the test
// can switch off.
func newSearchWorld(t *testing.T, trailCount int, behindProxy bool) *searchWorld {
	t.Helper()
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", "fde406459dc1f6ca6f348e1f44a9a2af")
	addr := freeLocalAddr(t)
	direct := startRealMeiliAt(t, addr)
	f := newRecordHooksFixture(t)
	w := &searchWorld{t: t, f: f, app: f.app, url: "http://" + addr, direct: direct, client: direct}

	w.x, w.y, w.viewer = w.account("x"), w.account("y"), w.account("viewer")
	w.tag = f.save("tags", map[string]any{"name": "alpine"})
	for i := 0; i < trailCount; i++ {
		id := core.GenerateDefaultRandomId()
		values := map[string]any{"id": id, "iri": "https://example.com/api/v1/trail/" + id,
			"name": fmt.Sprintf("Ridge %03d", i), "author": w.x.Id, "public": true,
			"lat": 46 + float64(i)/100, "lon": 10 + float64(i)/200, "distance": 1000 + float64(i)*37.5,
			"elevation_gain": 100 + float64(i), "elevation_loss": 90 + float64(i), "duration": 3600 + float64(i)*60}
		if i == 0 {
			values["tags"] = []string{w.tag.Id}
		}
		w.xTrails = append(w.xTrails, f.save("trails", values))
	}
	sharedID := core.GenerateDefaultRandomId()
	w.shared = f.save("trails", map[string]any{"id": sharedID, "iri": "https://example.com/api/v1/trail/" + sharedID,
		"name": "Hidden hut", "author": w.x.Id, "public": false, "lat": 46.5, "lon": 10.5})
	f.save("trail_share", map[string]any{"trail": w.shared.Id, "actor": w.viewer.Id, "permission": "view"})
	for i := 0; i < 3; i++ {
		w.xLists = append(w.xLists, f.save("lists", map[string]any{"name": fmt.Sprintf("Loops %d", i), "author": w.x.Id,
			"public": true, "trails": []string{w.xTrails[2*i].Id, w.xTrails[2*i+1].Id}}))
	}
	var yTrails []string
	for i := 0; i < 3; i++ {
		yTrails = append(yTrails, f.save("trails", map[string]any{"name": fmt.Sprintf("Y walk %d", i), "author": w.y.Id,
			"public": true, "lat": 47 + float64(i)/100, "lon": 11}).Id)
	}
	w.yList = f.save("lists", map[string]any{"name": "Best of", "author": w.y.Id, "public": true,
		"trails": []string{w.xTrails[0].Id, w.xTrails[1].Id, yTrails[0]}})
	w.log = f.save("summit_logs", map[string]any{"trail": w.xTrails[1].Id, "author": w.viewer.Id, "text": "Been there",
		"date": "2026-02-01 00:00:00.000Z"})

	initMeilisearchConfig(direct)
	if _, err := initMeilisearchDocuments(w.app, direct); err != nil {
		t.Fatal(err)
	}
	waitForIdleMeili(t, direct)

	if behindProxy {
		w.proxy = newMeiliProxy(t, w.url)
		w.client = newSearchClient(w.proxy.server.URL, realMeiliKey, 10*time.Second)
	}
	w.bind(w.client)
	return w
}

// account stores a user and a complete local actor for it.
func (w *searchWorld) account(name string) *core.Record {
	w.t.Helper()
	user := w.f.save("users", map[string]any{"email": name + "@example.com", "username": name})
	iri := "https://example.com/api/v1/activitypub/user/" + name
	return w.f.save("activitypub_actors", map[string]any{"user": user.Id, "preferred_username": name, "username": name,
		"iri": iri, "inbox": iri + "/inbox", "public_key": "-----BEGIN PUBLIC KEY-----\ntest\n-----END PUBLIC KEY-----",
		"is_local": true})
}

// bind binds the event hooks to a search client.
func (w *searchWorld) bind(client meilisearch.ServiceManager) {
	w.t.Helper()
	setupEventHandlers(&pocketbase.PocketBase{App: w.app}, client)
	w.t.Cleanup(func() {
		suspension.WaitForIndexing()
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		if err := federation.WaitForDeliveries(ctx); err != nil {
			w.t.Error(err)
		}
	})
}

// snapshot reads every document of the three indexes once the queue is idle.
func (w *searchWorld) snapshot() searchSnapshot {
	w.t.Helper()
	waitForIdleMeili(w.t, w.direct)
	snap := searchSnapshot{}
	for _, index := range []string{"trails", "lists", "actors"} {
		documents := map[string]map[string]any{}
		for offset := int64(0); ; offset += 1000 {
			var result meilisearch.DocumentsResult
			err := w.direct.Index(index).GetDocuments(&meilisearch.DocumentsQuery{Limit: 1000, Offset: offset}, &result)
			if searchIndexNotFound(err) {
				break
			}
			if err != nil {
				w.t.Fatal(err)
			}
			var page []map[string]any
			if err := result.Results.Decode(&page); err != nil {
				w.t.Fatal(err)
			}
			for _, document := range page {
				documents[document["id"].(string)] = document
			}
			if len(page) < 1000 {
				break
			}
		}
		snap[index] = documents
	}
	return snap
}

// xIDs are the ids of every record of x that has a document.
func (w *searchWorld) xIDs() map[string]bool {
	ids := map[string]bool{w.x.Id: true, w.shared.Id: true}
	for _, trail := range w.xTrails {
		ids[trail.Id] = true
	}
	for _, list := range w.xLists {
		ids[list.Id] = true
	}
	return ids
}

// leftOfX lists the documents of x in a snapshot, whatever fields they have.
func (w *searchWorld) leftOfX(snap searchSnapshot) []string {
	ids := w.xIDs()
	var left []string
	for index, documents := range snap {
		for id, document := range documents {
			if ids[id] || document["author"] == w.x.Id {
				left = append(left, index+"/"+id)
			}
		}
	}
	return left
}

func (w *searchWorld) requireNoneOfX(snap searchSnapshot) {
	w.t.Helper()
	if left := w.leftOfX(snap); len(left) != 0 {
		w.t.Fatalf("%d documents of the suspended author are still indexed, for example %s", len(left), left[0])
	}
}

// requireOthersUnchanged compares every document that does not belong to x,
// except the ones named, with the earlier snapshot.
func (w *searchWorld) requireOthersUnchanged(before, after searchSnapshot, except ...string) {
	w.t.Helper()
	ids := w.xIDs()
	for _, id := range except {
		ids[id] = true
	}
	for index := range before {
		for id, document := range before[index] {
			if ids[id] || document["author"] == w.x.Id {
				continue
			}
			if !reflect.DeepEqual(after[index][id], document) {
				w.t.Errorf("%s/%s = %v; want it as it was: %v", index, id, after[index][id], document)
			}
		}
		for id := range after[index] {
			if _, existed := before[index][id]; !existed {
				w.t.Errorf("%s/%s appeared", index, id)
			}
		}
	}
}

// searchAs searches an index the way the website does, with a tenant token
// that carries the rules of the actor.
func (w *searchWorld) searchAs(actor *core.Record, index string) []map[string]any {
	w.t.Helper()
	waitForIdleMeili(w.t, w.direct)
	filter := "public = true OR author = " + actor.Id + " OR shares = " + actor.Id
	token, err := util.GenerateMeilisearchToken(map[string]any{
		"lists":  map[string]string{"filter": filter},
		"trails": map[string]string{"filter": filter},
	}, w.direct)
	if err != nil {
		w.t.Fatal(err)
	}
	client := meilisearch.New(w.url, meilisearch.WithAPIKey(token))
	response, err := client.Index(index).Search("", &meilisearch.SearchRequest{Limit: 1000})
	if err != nil {
		w.t.Fatal(err)
	}
	var hits []map[string]any
	if err := response.Hits.Decode(&hits); err != nil {
		w.t.Fatal(err)
	}
	return hits
}

func (w *searchWorld) suspend() {
	w.t.Helper()
	result, err := suspension.Suspend(w.app, w.x.Id, 0)
	if err != nil || result.Outcome != suspension.OutcomeSuspended {
		w.t.Fatalf("Suspend = %+v, %v", result, err)
	}
	suspension.WaitForIndexing()
}

func (w *searchWorld) lift() {
	w.t.Helper()
	result, err := suspension.Unsuspend(w.app, w.x.Id)
	if err != nil || result.Outcome != suspension.OutcomeUnsuspended {
		w.t.Fatalf("Unsuspend = %+v, %v", result, err)
	}
	suspension.WaitForIndexing()
}

func TestRealMeiliSuspension(t *testing.T) {
	w := newSearchWorld(t, 250, false)
	before := w.snapshot()
	if len(before["trails"]) != 250+1+3 || len(before["lists"]) != 4 {
		t.Fatalf("%d trails and %d lists indexed, want 254 and 4", len(before["trails"]), len(before["lists"]))
	}
	if list := before["lists"][w.yList.Id]; list["trails"] != float64(3) {
		t.Fatalf("the list of y counts %v trails, want 3", list["trails"])
	}
	shared := false
	for _, hit := range w.searchAs(w.viewer, "trails") {
		shared = shared || hit["id"] == w.shared.Id
	}
	if !shared {
		t.Fatal("the viewer does not find the private trail that was shared with them")
	}

	w.suspend()
	after := w.snapshot()
	w.requireNoneOfX(after)
	for _, index := range []string{"trails", "lists"} {
		for _, hit := range w.searchAs(w.viewer, index) {
			if hit["author"] == w.x.Id {
				t.Errorf("the viewer finds %s %v of the suspended author", index, hit["id"])
			}
		}
	}
	if got := after["lists"][w.yList.Id]["trails"]; got != float64(1) {
		t.Errorf("the list of y counts %v trails, want 1: two trails of the suspended author left it", got)
	}
	w.requireOthersUnchanged(before, after, w.yList.Id)

	w.lift()
	if restored := w.snapshot(); !reflect.DeepEqual(restored, before) {
		for index := range before {
			for id, document := range before[index] {
				if !reflect.DeepEqual(restored[index][id], document) {
					t.Errorf("%s/%s = %v after lifting; want %v", index, id, restored[index][id], document)
					break
				}
			}
			if len(restored[index]) != len(before[index]) {
				t.Errorf("%d %s after lifting, want %d", len(restored[index]), index, len(before[index]))
			}
		}
	}
}

func TestRealMeiliSuspensionWriters(t *testing.T) {
	w := newSearchWorld(t, 30, false)
	w.suspend()
	w.requireNoneOfX(w.snapshot())

	run := func(name string, write func(t *testing.T)) {
		t.Run(name, func(t *testing.T) {
			// What an earlier writer left behind is not this one's doing.
			ids := make([]string, 0, len(w.xIDs()))
			for id := range w.xIDs() {
				ids = append(ids, id)
			}
			for _, index := range []string{"trails", "lists", "actors"} {
				if _, err := w.direct.Index(index).DeleteDocuments(ids, nil); err != nil {
					t.Fatal(err)
				}
			}
			write(t)
			suspension.WaitForIndexing()
			if left := w.leftOfX(w.snapshot()); len(left) != 0 {
				t.Fatalf("%d documents of the suspended author came back, for example %s", len(left), left[0])
			}
		})
	}
	reload := func(t *testing.T, record *core.Record) *core.Record {
		t.Helper()
		current, err := w.app.FindRecordById(record.Collection(), record.Id)
		if err != nil {
			t.Fatal(err)
		}
		return current
	}

	run("a trail is edited", func(t *testing.T) {
		trail := reload(t, w.xTrails[3])
		trail.Set("name", "edited")
		if err := w.app.SaveNoValidate(trail); err != nil {
			t.Fatal(err)
		}
	})
	run("a list is edited", func(t *testing.T) {
		list := reload(t, w.xLists[1])
		list.Set("name", "edited")
		if err := w.app.SaveNoValidate(list); err != nil {
			t.Fatal(err)
		}
	})
	run("a like is added and removed", func(t *testing.T) {
		like := w.f.save("trail_like", map[string]any{"trail": w.xTrails[4].Id, "actor": w.y.Id})
		if err := w.app.Delete(like); err != nil {
			t.Fatal(err)
		}
	})
	run("a share is changed", func(t *testing.T) {
		share := w.f.save("trail_share", map[string]any{"trail": w.shared.Id, "actor": w.y.Id, "permission": "view"})
		share.Set("permission", "edit")
		if err := w.app.SaveNoValidate(share); err != nil {
			t.Fatal(err)
		}
		if err := w.app.Delete(share); err != nil {
			t.Fatal(err)
		}
	})
	run("a tag is renamed", func(t *testing.T) {
		tag := reload(t, w.tag)
		tag.Set("name", "glacier")
		if err := w.app.SaveNoValidate(tag); err != nil {
			t.Fatal(err)
		}
	})
	run("a summit log of the trail goes", func(t *testing.T) {
		if err := w.app.Delete(reload(t, w.log)); err != nil {
			t.Fatal(err)
		}
	})
	run("the user changes the avatar", func(t *testing.T) {
		user := reload(t, mustFind(t, w.app, "users", w.x.GetString("user")))
		user.Set("avatar", "face.png")
		if err := w.app.SaveNoValidate(user); err != nil {
			t.Fatal(err)
		}
	})
	run("the actor row is updated", func(t *testing.T) {
		actor := reload(t, w.x)
		actor.Set("summary", "a new summary")
		if err := w.app.SaveNoValidate(actor); err != nil {
			t.Fatal(err)
		}
	})
	run("trails are merged", func(t *testing.T) {
		actor := reload(t, w.x)
		settings := trailmerge.MergeSettings{SummitLog: true}
		if err := trailmerge.Merge(w.app, w.client, context.Background(), actor, w.xTrails[6].Id, w.xTrails[7].Id, settings); err != nil {
			t.Fatal(err)
		}
	})
	run("the nightly repair runs", func(t *testing.T) {
		if err := repairSearchIndexes(w.app, w.client); err != nil {
			t.Fatal(err)
		}
	})
}

func mustFind(t *testing.T, app core.App, collection, id string) *core.Record {
	t.Helper()
	record, err := app.FindRecordById(collection, id)
	if err != nil {
		t.Fatal(err)
	}
	return record
}

func TestSuspensionSearchRepair(t *testing.T) {
	w := newSearchWorld(t, 30, false)
	before := w.snapshot()
	w.suspend()
	w.requireNoneOfX(w.snapshot())

	t.Run("documents of a hidden author are removed", func(t *testing.T) {
		// A write that was queued before the suspension lands afterwards.
		var documents []map[string]any
		for _, trail := range w.xTrails[:5] {
			documents = append(documents, before["trails"][trail.Id])
		}
		if _, err := w.direct.Index("trails").AddDocuments(documents, util.SearchWriteOptions); err != nil {
			t.Fatal(err)
		}
		if _, err := w.direct.Index("actors").AddDocuments([]map[string]any{before["actors"][w.x.Id]}, util.SearchWriteOptions); err != nil {
			t.Fatal(err)
		}
		if len(w.leftOfX(w.snapshot())) != 6 {
			t.Fatalf("the documents were not put back: %v", w.leftOfX(w.snapshot()))
		}
		if err := repairSearchIndexes(w.app, w.direct); err != nil {
			t.Fatal(err)
		}
		w.requireNoneOfX(w.snapshot())
	})

	t.Run("a lift that no background job followed is completed", func(t *testing.T) {
		// The state changes without the hooks, as it does when the backend
		// stops between the commit and the work that follows.
		setSuspension(t, w.app, w.x, false, false)
		if err := repairSearchIndexes(w.app, w.direct); err != nil {
			t.Fatal(err)
		}
		if restored := w.snapshot(); !reflect.DeepEqual(restored, before) {
			for index := range before {
				for id, document := range before[index] {
					if !reflect.DeepEqual(restored[index][id], document) {
						t.Errorf("%s/%s = %v; want %v", index, id, restored[index][id], document)
					}
				}
			}
		}
	})
}

// refusedSearch returns the address of a server that is not listening.
func refusedSearch(t *testing.T) string {
	t.Helper()
	server := httptest.NewServer(http.NotFoundHandler())
	address := server.URL
	server.Close()
	return address
}

// silentSearch returns the address of a server that accepts connections and
// never answers.
func silentSearch(t *testing.T) string {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	var mu sync.Mutex
	var conns []net.Conn
	go func() {
		for {
			conn, err := listener.Accept()
			if err != nil {
				return
			}
			mu.Lock()
			conns = append(conns, conn)
			mu.Unlock()
		}
	}()
	t.Cleanup(func() {
		listener.Close()
		mu.Lock()
		defer mu.Unlock()
		for _, conn := range conns {
			conn.Close()
		}
	})
	return "http://" + listener.Addr().String()
}

// loggedText returns what the app logged so far.
func loggedText(t *testing.T, app core.App) string {
	t.Helper()
	handler, ok := app.Logger().Handler().(*logger.BatchHandler)
	if !ok {
		t.Fatalf("logger handler is %T", app.Logger().Handler())
	}
	if err := handler.WriteAll(context.Background()); err != nil {
		t.Fatal(err)
	}
	var logs []*core.Log
	if err := app.LogQuery().All(&logs); err != nil {
		t.Fatal(err)
	}
	var text bytes.Buffer
	for _, log := range logs {
		fmt.Fprintf(&text, "%s %v\n", log.Message, log.Data)
	}
	return text.String()
}

func TestSuspensionSearchDown(t *testing.T) {
	for name, address := range map[string]func(*testing.T) string{
		"a search server that refuses connections": refusedSearch,
		"a search server that never answers":       silentSearch,
	} {
		t.Run(name, func(t *testing.T) {
			t.Setenv("POCKETBASE_ENCRYPTION_KEY", "fde406459dc1f6ca6f348e1f44a9a2af")
			f := newRecordHooksFixture(t)
			f.app.Settings().Logs.MaxDays = 7
			x := f.localActor("x")
			trail := f.save("trails", map[string]any{"name": "Ridge", "author": x.Id, "public": true})
			f.save("lists", map[string]any{"name": "Loop", "author": x.Id, "public": true, "trails": []string{trail.Id}})
			w := &searchWorld{t: t, f: f, app: f.app, x: x}
			w.bind(newSearchClient(address(t), realMeiliKey, 3*time.Second))

			start := time.Now()
			result, err := suspension.Suspend(f.app, x.Id, 0)
			if err != nil || result.Outcome != suspension.OutcomeSuspended {
				t.Fatalf("Suspend = %+v, %v", result, err)
			}
			if took := time.Since(start); took > 10*time.Second {
				t.Errorf("Suspend took %s with no answer from search", took)
			}
			if row := mustFind(t, f.app, "activitypub_actors", x.Id); row.GetDateTime("suspended_at").IsZero() {
				t.Error("the suspension was undone")
			}
			if text := loggedText(t, f.app); !strings.Contains(text, x.Id) {
				t.Errorf("no log entry names the actor %s:\n%s", x.Id, text)
			}

			start = time.Now()
			result, err = suspension.Unsuspend(f.app, x.Id)
			if err != nil || result.Outcome != suspension.OutcomeUnsuspended {
				t.Fatalf("Unsuspend = %+v, %v", result, err)
			}
			if took := time.Since(start); took > 10*time.Second {
				t.Errorf("Unsuspend took %s with no answer from search", took)
			}
			if row := mustFind(t, f.app, "activitypub_actors", x.Id); !row.GetDateTime("suspended_at").IsZero() {
				t.Error("the lift was undone")
			}
			suspension.WaitForIndexing()
			if text := loggedText(t, f.app); !strings.Contains(text, "restore documents") {
				t.Errorf("no log entry about the documents that could not be restored:\n%s", text)
			}
		})
	}
}

func TestSuspensionSearchCatchUp(t *testing.T) {
	t.Run("the search server did not answer", func(t *testing.T) {
		w := newSearchWorld(t, 30, true)
		before := w.snapshot()
		w.proxy.off.Store(true)
		w.suspend()
		if len(w.leftOfX(w.snapshot())) == 0 {
			t.Fatal("the documents are gone although search was down")
		}
		if err := suspension.SweepSearch(w.app, w.client); err == nil {
			t.Error("a sweep while search is down returned no error")
		}
		w.proxy.off.Store(false)
		if err := suspension.SweepSearch(w.app, w.client); err != nil {
			t.Fatal(err)
		}
		after := w.snapshot()
		w.requireNoneOfX(after)
		w.requireOthersUnchanged(before, after)
	})

	t.Run("the backend stopped after the commit", func(t *testing.T) {
		w := newSearchWorld(t, 30, true)
		before := w.snapshot()
		setSuspension(t, w.app, w.x, true, false)
		if err := suspension.SweepSearch(w.app, w.client); err != nil {
			t.Fatal(err)
		}
		after := w.snapshot()
		w.requireNoneOfX(after)
		w.requireOthersUnchanged(before, after)
	})

	t.Run("an old document is put back after the removal", func(t *testing.T) {
		w := newSearchWorld(t, 30, true)
		before := w.snapshot()
		w.suspend()
		w.requireNoneOfX(w.snapshot())
		var documents, lists []map[string]any
		for _, trail := range w.xTrails[:5] {
			documents = append(documents, before["trails"][trail.Id])
		}
		for _, list := range w.xLists[:2] {
			lists = append(lists, before["lists"][list.Id])
		}
		if _, err := w.direct.Index("trails").AddDocuments(documents, util.SearchWriteOptions); err != nil {
			t.Fatal(err)
		}
		if _, err := w.direct.Index("lists").AddDocuments(lists, util.SearchWriteOptions); err != nil {
			t.Fatal(err)
		}
		if _, err := w.direct.Index("actors").AddDocuments([]map[string]any{before["actors"][w.x.Id]}, util.SearchWriteOptions); err != nil {
			t.Fatal(err)
		}
		if len(w.leftOfX(w.snapshot())) != 8 {
			t.Fatalf("the documents were not put back: %v", w.leftOfX(w.snapshot()))
		}
		if err := suspension.SweepSearch(w.app, w.client); err != nil {
			t.Fatal(err)
		}
		w.requireNoneOfX(w.snapshot())
	})

	t.Run("a sweep with nothing to do sends nothing", func(t *testing.T) {
		w := newSearchWorld(t, 30, true)
		requests := w.proxy.requests.Load()
		if err := suspension.SweepSearch(w.app, w.client); err != nil {
			t.Fatal(err)
		}
		if got := w.proxy.requests.Load(); got != requests {
			t.Errorf("a sweep without hidden accounts sent %d requests", got-requests)
		}

		w.suspend()
		waitForIdleMeili(t, w.direct)
		queued := func() int64 {
			tasks, err := w.direct.GetTasks(&meilisearch.TasksQuery{Limit: 1})
			if err != nil {
				t.Fatal(err)
			}
			return tasks.Total
		}
		tasks := queued()
		for i := 0; i < 3; i++ {
			if err := suspension.SweepSearch(w.app, w.client); err != nil {
				t.Fatal(err)
			}
		}
		if got := queued(); got != tasks {
			t.Errorf("sweeps that found nothing added %d tasks to the queue", got-tasks)
		}
	})

	t.Run("sweeps while the account is lifted leave the restored documents alone", func(t *testing.T) {
		w := newSearchWorld(t, 150, true)
		before := w.snapshot()
		w.suspend()
		w.requireNoneOfX(w.snapshot())

		// Slow requests keep a sweep that read the account as hidden busy
		// while the lift goes through.
		w.proxy.delay.Store(int64(250 * time.Millisecond))
		stop := make(chan struct{})
		var sweeps sync.WaitGroup
		var failed atomic.Value
		for i := 0; i < 3; i++ {
			sweeps.Add(1)
			go func() {
				defer sweeps.Done()
				for {
					select {
					case <-stop:
						return
					default:
					}
					if err := suspension.SweepSearch(w.app, w.client); err != nil {
						failed.Store(err)
						return
					}
				}
			}()
		}
		time.Sleep(350 * time.Millisecond)
		if _, err := suspension.Unsuspend(w.app, w.x.Id); err != nil {
			t.Fatal(err)
		}
		suspension.WaitForIndexing()
		close(stop)
		sweeps.Wait()
		w.proxy.delay.Store(0)
		if err, _ := failed.Load().(error); err != nil {
			t.Fatal(err)
		}
		if restored := w.snapshot(); !reflect.DeepEqual(restored, before) {
			t.Errorf("%d trails and %d lists after lifting; want %d and %d", len(restored["trails"]), len(restored["lists"]),
				len(before["trails"]), len(before["lists"]))
		}
	})

	t.Run("suspending again while documents are restored", func(t *testing.T) {
		w := newSearchWorld(t, 150, true)
		w.suspend()
		for i := 0; i < 4; i++ {
			if _, err := suspension.Unsuspend(w.app, w.x.Id); err != nil {
				t.Fatal(err)
			}
			if _, err := suspension.Suspend(w.app, w.x.Id, 0); err != nil {
				t.Fatal(err)
			}
		}
		suspension.WaitForIndexing()
		w.requireNoneOfX(w.snapshot())
	})

	t.Run("the sweep runs every five minutes", func(t *testing.T) {
		app := newRealSchemaApp(t)
		registerCronJobs(app, newSearchClient("http://127.0.0.1:1", realMeiliKey, time.Second))
		for _, job := range app.Cron().Jobs() {
			if job.Id() == "suspension-search" {
				if job.Expression() != "*/5 * * * *" {
					t.Errorf("schedule = %q, want */5 * * * *", job.Expression())
				}
				return
			}
		}
		t.Error("no cron job suspension-search")
	})
}
