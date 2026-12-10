package main

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"slices"
	"strings"
	"sync"
	"testing"

	"pocketbase/util"

	"github.com/meilisearch/meilisearch-go"
	"github.com/pocketbase/pocketbase"
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
)

// remoteBlockSearchRecorder is a Meilisearch stand-in that remembers the
// shares of every document patch it receives.
type remoteBlockSearchRecorder struct {
	mu     sync.Mutex
	shares map[string][]string
}

func (r *remoteBlockSearchRecorder) handler(t *testing.T) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		if req.Method == http.MethodGet {
			w.Write([]byte(`{"uid":1,"status":"succeeded"}`))
			return
		}
		parts := strings.Split(strings.Trim(req.URL.Path, "/"), "/")
		if len(parts) == 3 && parts[0] == "indexes" && parts[2] == "documents" && (req.Method == http.MethodPut || req.Method == http.MethodPost) {
			body, err := io.ReadAll(req.Body)
			if err != nil {
				t.Error(err)
			}
			var documents []struct {
				ID     string   `json:"id"`
				Shares []string `json:"shares"`
			}
			if err := json.Unmarshal(body, &documents); err != nil {
				t.Error(err)
			}
			r.mu.Lock()
			for _, document := range documents {
				if document.Shares != nil {
					r.shares[parts[1]+"/"+document.ID] = document.Shares
				}
			}
			r.mu.Unlock()
		}
		w.WriteHeader(http.StatusAccepted)
		w.Write([]byte(`{"taskUid":1,"status":"enqueued"}`))
	})
}

// last returns the shares of the latest patch of a document; nil when the
// document was never patched.
func (r *remoteBlockSearchRecorder) last(index, id string) []string {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.shares[index+"/"+id]
}

type remoteBlockShareWorld struct {
	f       *recordHooksFixture
	api     *blockAPI
	index   *remoteBlockSearchRecorder
	a, b, c *core.Record
	trail   *core.Record // private, by b
	list    *core.Record // private, by b
	tokenA  string
}

// newRemoteBlockShareWorld binds the event hooks to a recording search server
// and serves the records API. Content created before it is saved without
// hooks, so only the shares and blocks created afterwards reach the index.
func newRemoteBlockShareWorld(t *testing.T) *remoteBlockShareWorld {
	t.Helper()
	f := newRecordHooksFixture(t)
	w := &remoteBlockShareWorld{f: f, index: &remoteBlockSearchRecorder{shares: map[string][]string{}}}
	w.a, w.b, w.c = f.localActor("a"), f.localActor("b"), f.localActor("c")
	w.trail = f.save("trails", map[string]any{"name": "tb", "author": w.b.Id})
	w.list = f.save("lists", map[string]any{"name": "lb", "author": w.b.Id})

	server := httptest.NewServer(w.index.handler(t))
	t.Cleanup(server.Close)
	setupEventHandlers(&pocketbase.PocketBase{App: f.app}, meilisearch.New(server.URL))
	router, err := apis.NewRouter(f.app)
	if err != nil {
		t.Fatal(err)
	}
	mux, err := router.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	w.api = &blockAPI{t: t, f: f, mux: mux}
	w.tokenA = w.api.token(w.a)
	return w
}

// patched returns the shares of the latest search patch of a record.
func (w *remoteBlockShareWorld) patched(index string, record *core.Record) []string {
	return w.index.last(index, record.Id)
}

func (w *remoteBlockShareWorld) share(collection string, record, actor *core.Record) {
	w.f.save(collection+"_share", map[string]any{collection: record.Id, "actor": actor.Id, "permission": "view"})
}

func TestWithoutBlockers(t *testing.T) {
	f := newRecordHooksFixture(t)
	x, r1, r2, r3 := f.localActor("x"), f.localActor("r1"), f.localActor("r2"), f.localActor("r3")
	actors := []string{r1.Id, r2.Id, r3.Id}

	got, err := util.WithoutBlockers(f.app, x.Id, actors)
	if err != nil || !slices.Equal(got, actors) {
		t.Fatalf("without blocks = %v, %v, want %v", got, err, actors)
	}

	f.save("blocks", map[string]any{"blocker": r2.Id, "blocked": x.Id})
	// The reverse direction and other pairs do not count.
	f.save("blocks", map[string]any{"blocker": x.Id, "blocked": r3.Id})
	f.save("blocks", map[string]any{"blocker": r1.Id, "blocked": r3.Id})

	got, err = util.WithoutBlockers(f.app, x.Id, actors)
	if want := []string{r1.Id, r3.Id}; err != nil || !slices.Equal(got, want) {
		t.Fatalf("with a block = %v, %v, want %v", got, err, want)
	}
	if got, err = util.WithoutBlockers(f.app, x.Id, []string{}); err != nil || got == nil || len(got) != 0 {
		t.Fatalf("empty input = %#v, %v, want an empty slice", got, err)
	}
	if got, err = util.WithoutBlockers(f.app, "", actors); err != nil || !slices.Equal(got, actors) {
		t.Fatalf("no author = %v, %v, want the input", got, err)
	}
}

// A share from the blocked user grants nothing in search: the blocker is not
// among the shares of the trail or list, in the hook patch and in the document
// a rebuild writes. Other recipients stay.
func TestBlockShareIndexExcludesBlocker(t *testing.T) {
	w := newRemoteBlockShareWorld(t)
	if status := w.api.insertBlock(w.tokenA, w.a, w.b); status != http.StatusOK {
		t.Fatalf("a blocks b = %d", status)
	}
	w.share("trail", w.trail, w.a)
	w.share("trail", w.trail, w.c)
	w.share("list", w.list, w.a)

	if got := w.patched("trails", w.trail); !sameIDs(got, w.c.Id) {
		t.Errorf("trail shares patched as %v, want only c", got)
	}
	if got := w.patched("lists", w.list); got == nil || len(got) != 0 {
		t.Errorf("list shares patched as %#v, want an empty list", got)
	}

	trailDoc, err := util.TrailSearchDocument(w.f.app, w.trail)
	if err != nil {
		t.Fatal(err)
	}
	if got, _ := trailDoc["shares"].([]string); !sameIDs(got, w.c.Id) {
		t.Errorf("trail document shares = %v, want only c", got)
	}
	listDoc, err := util.ListSearchDocument(w.f.app, w.list)
	if err != nil {
		t.Fatal(err)
	}
	if got, _ := listDoc["shares"].([]string); len(got) != 0 {
		t.Errorf("list document shares = %v, want none", got)
	}

	docs, errs := util.TrailSearchDocuments(w.f.app, []*core.Record{w.trail})
	if errs[0] != nil {
		t.Fatal(errs[0])
	}
	if got, _ := docs[0]["shares"].([]string); !sameIDs(got, w.c.Id) {
		t.Errorf("batched trail document shares = %v, want only c", got)
	}
	listDocs, errs := util.ListSearchDocuments(w.f.app, []*core.Record{w.list})
	if errs[0] != nil {
		t.Fatal(errs[0])
	}
	if got, _ := listDocs[0]["shares"].([]string); len(got) != 0 {
		t.Errorf("batched list document shares = %v, want none", got)
	}
}

// Unblocking lists the former blocker again among the shares that still exist.
func TestBlockShareIndexResyncOnUnblock(t *testing.T) {
	w := newRemoteBlockShareWorld(t)
	w.api.insertBlock(w.tokenA, w.a, w.b)
	w.share("trail", w.trail, w.a)
	w.share("trail", w.trail, w.c)
	w.share("list", w.list, w.a)
	if got := w.patched("trails", w.trail); !sameIDs(got, w.c.Id) {
		t.Fatalf("trail shares patched as %v while blocked, want only c", got)
	}

	if status := w.api.unblock(w.tokenA, w.a, w.b); status != http.StatusNoContent {
		t.Fatalf("a unblocks b = %d, want 204", status)
	}
	if got := w.patched("trails", w.trail); !sameIDs(got, w.a.Id, w.c.Id) {
		t.Errorf("trail shares patched as %v after unblocking, want a and c", got)
	}
	if got := w.patched("lists", w.list); !sameIDs(got, w.a.Id) {
		t.Errorf("list shares patched as %v after unblocking, want a", got)
	}
}

// A block only affects shares from the blocked user: what c shares with a is
// still indexed with a.
func TestBlockShareIndexOthersUnaffected(t *testing.T) {
	w := newRemoteBlockShareWorld(t)
	trailC := w.f.save("trails", map[string]any{"name": "tc", "author": w.c.Id})
	listC := w.f.save("lists", map[string]any{"name": "lc", "author": w.c.Id})
	w.api.insertBlock(w.tokenA, w.a, w.b)
	w.share("trail", trailC, w.a)
	w.share("list", listC, w.a)
	w.share("trail", w.trail, w.c)

	if got := w.patched("trails", trailC); !sameIDs(got, w.a.Id) {
		t.Errorf("trail of c shares = %v, want a", got)
	}
	if got := w.patched("lists", listC); !sameIDs(got, w.a.Id) {
		t.Errorf("list of c shares = %v, want a", got)
	}
	if got := w.patched("trails", w.trail); !sameIDs(got, w.c.Id) {
		t.Errorf("trail of b shares = %v, want c", got)
	}
}
