package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"reflect"
	"regexp"
	"strings"
	"testing"

	"pocketbase/routes"
	"pocketbase/suspension"
	"pocketbase/util"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
)

// getObject answers one GET as a decoded JSON object.
func (a *blockAPI) getObject(path, token string) map[string]any {
	a.t.Helper()
	status, raw := a.do(http.MethodGet, path, token, nil)
	if status != http.StatusOK {
		a.t.Fatalf("GET %s = %d: %s", path, status, raw)
	}
	var body map[string]any
	if err := json.Unmarshal(raw, &body); err != nil {
		a.t.Fatal(err)
	}
	return body
}

// blockRow reads the block row of a blocker and a blocked actor.
func blockRow(t *testing.T, f *recordHooksFixture, blocker, blocked *core.Record) map[string]any {
	t.Helper()
	row, err := f.app.FindFirstRecordByFilter("blocks", "blocker = {:a} && blocked = {:b}",
		dbx.Params{"a": blocker.Id, "b": blocked.Id})
	if err != nil {
		t.Fatal(err)
	}
	return map[string]any{"id": row.Id, "created": row.GetDateTime("created").String()}
}

func wantViewerBlock(t *testing.T, what string, body map[string]any, want map[string]any) {
	t.Helper()
	got, present := body["viewer_block"]
	if want == nil {
		if present {
			t.Errorf("%s carries viewer_block %v, want none", what, got)
		}
		return
	}
	if !present || !reflect.DeepEqual(got, want) {
		t.Errorf("%s viewer_block = %v, want %v", what, got, want)
	}
}

func TestViewerBlockTracer(t *testing.T) {
	f := newRecordHooksFixture(t)
	a, b, c := f.localActor("a"), f.localActor("b"), f.localActor("c")
	ta := f.save("trails", map[string]any{"name": "ta", "author": a.Id, "public": true})
	tb := f.save("trails", map[string]any{"name": "tb", "author": b.Id, "public": true})
	api := remoteBlockAPI(t, f)
	tokenA, tokenB, tokenC := api.token(a), api.token(b), api.token(c)

	if status := api.insertBlock(tokenA, a, b); status != http.StatusOK {
		t.Fatalf("a blocks b = %d", status)
	}
	block := blockRow(t, f, a, b)

	recordsPath := "/api/collections/trails/records/"
	remotePath := "/remote/trail/"
	for name, path := range map[string]string{"records API": recordsPath, "remote route": remotePath} {
		wantViewerBlock(t, "a reads tb through the "+name, api.getObject(path+tb.Id, tokenA), block)
		wantViewerBlock(t, "a reads ta through the "+name, api.getObject(path+ta.Id, tokenA), nil)
		for viewer, token := range map[string]string{"b": tokenB, "c": tokenC, "anonymous": ""} {
			wantViewerBlock(t, viewer+" reads tb through the "+name, api.getObject(path+tb.Id, token), nil)
		}
	}

	if status := api.unblock(tokenA, a, b); status != http.StatusNoContent {
		t.Fatalf("a unblocks b = %d", status)
	}
	wantViewerBlock(t, "a reads tb after the unblock", api.getObject(recordsPath+tb.Id, tokenA), nil)
}

// viewerBlockWorld serves the records API, the actor route and the remote
// routes the way the server does, over a network of local accounts a, b and c.
type viewerBlockWorld struct {
	*interactionWorld
	admin string
	// content by the actor that wrote it
	trailB, trailC, listB, listC *core.Record
	logB, logC, logA             *core.Record
	commentB, commentC, commentA *core.Record
}

func newViewerBlockWorld(t *testing.T) *viewerBlockWorld {
	t.Helper()
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", "fde406459dc1f6ca6f348e1f44a9a2af")
	f := newRecordHooksFixture(t)
	f.bindHooks()
	router, err := apis.NewRouter(f.app)
	if err != nil {
		t.Fatal(err)
	}
	router.Bind(suspension.Middleware())
	router.Bind(suspension.RefuseHiddenRecords())
	router.GET("/activitypub/actor", routes.ActivitypubActor)
	router.GET("/remote/trail/{id}", routes.RemoteTrailGet)
	router.GET("/remote/trail/{id}/comments", routes.RemoteTrailCommentsList)
	router.GET("/remote/list/{id}", routes.RemoteListGet)
	mux, err := router.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	w := &viewerBlockWorld{interactionWorld: &interactionWorld{t: t, f: f, api: &blockAPI{t: t, f: f, mux: mux}}}
	f.app.OnMailerSend().BindFunc(func(e *core.MailerEvent) error { return nil })
	w.a, w.b, w.c = w.account("a"), w.account("b"), w.account("c")

	w.trailB = w.trail(w.b, "tb")
	w.trailC = w.trail(w.c, "tc")
	w.listB = f.save("lists", map[string]any{"name": "lb", "author": w.b.Id, "public": true, "trails": []string{w.trailC.Id}})
	w.listC = f.save("lists", map[string]any{"name": "lc", "author": w.c.Id, "public": true, "trails": []string{w.trailB.Id, w.trailC.Id}})
	log := func(author *core.Record) *core.Record {
		return f.save("summit_logs", map[string]any{"trail": w.trailC.Id, "author": author.Id, "text": "log " + author.Id})
	}
	comment := func(author *core.Record) *core.Record {
		return f.save("comments", map[string]any{"trail": w.trailC.Id, "author": author.Id, "text": "comment " + author.Id})
	}
	w.logA, w.logB, w.logC = log(w.a), log(w.b), log(w.c)
	w.commentA, w.commentB, w.commentC = comment(w.a), comment(w.b), comment(w.c)

	admin := f.save("_superusers", map[string]any{"email": "root@example.com", "password": "test-password"})
	if w.admin, err = admin.NewAuthToken(); err != nil {
		t.Fatal(err)
	}
	return w
}

// surface is one address that returns records with an author.
type surface struct {
	name, path string
	// every record named here must show up in the answer
	wantIDs []string
	// the surface answers nothing about a blocked author unless it is revealed
	revealOnly bool
}

func (w *viewerBlockWorld) surfaces(reveal bool) []surface {
	suffix := func(path string) string {
		if !reveal {
			return path
		}
		if strings.Contains(path, "?") {
			return path + "&show_blocked=" + w.b.Id
		}
		return path + "?show_blocked=" + w.b.Id
	}
	list := []surface{
		{"trail view", "/api/collections/trails/records/" + w.trailB.Id, []string{w.trailB.Id}, false},
		{"list view", "/api/collections/lists/records/" + w.listB.Id, []string{w.listB.Id}, false},
		{"summit log view", "/api/collections/summit_logs/records/" + w.logB.Id, []string{w.logB.Id}, false},
		{"comment view", "/api/collections/comments/records/" + w.commentB.Id, []string{w.commentB.Id}, false},
		{"actor view", "/api/collections/activitypub_actors/records/" + w.b.Id, []string{w.b.Id}, false},
		{"remote trail", "/remote/trail/" + w.trailB.Id, []string{w.trailB.Id}, false},
		{"actor route", "/activitypub/actor?resource=b", []string{w.b.Id}, false},
		{"profile feed", "/api/collections/profile_feed/records?perPage=100&filter=actor='" + w.b.Id + "'", []string{w.trailB.Id, w.listB.Id}, true},
	}
	reveals := []surface{
		{"expanded summit logs", "/api/collections/trails/records/" + w.trailC.Id + "?expand=summit_logs_via_trail", []string{w.logA.Id, w.logB.Id, w.logC.Id}, false},
		{"remote trail summit logs", "/remote/trail/" + w.trailC.Id + "?expand=summit_logs_via_trail", []string{w.logA.Id, w.logB.Id, w.logC.Id}, false},
		{"remote comments", "/remote/trail/" + w.trailC.Id + "/comments?perPage=50", []string{w.commentA.Id, w.commentB.Id, w.commentC.Id}, false},
		{"remote list trails", "/remote/list/" + w.listC.Id + "?expand=trails", []string{w.trailB.Id, w.trailC.Id}, false},
		{"expanded list trails", "/api/collections/lists/records/" + w.listC.Id + "?expand=trails", []string{w.trailB.Id, w.trailC.Id}, false},
		{"trail list", "/api/collections/trails/records?perPage=50", []string{w.trailB.Id, w.trailC.Id}, false},
	}
	for i := range list {
		list[i].path = suffix(list[i].path)
	}
	if reveal {
		for i := range reveals {
			reveals[i].path = suffix(reveals[i].path)
		}
		list = append(list, reveals...)
	}
	return list
}

// stamped lists, for every record of an answer that has an author, whether it
// carries viewer_block. An actor counts as its own author.
func stamped(t *testing.T, raw []byte) map[string]any {
	t.Helper()
	var body any
	if err := json.Unmarshal(raw, &body); err != nil {
		t.Fatalf("not JSON: %s", raw)
	}
	found := map[string]any{}
	var walk func(value any)
	walk = func(value any) {
		switch value := value.(type) {
		case []any:
			for _, item := range value {
				walk(item)
			}
		case map[string]any:
			if id, ok := value["id"].(string); ok {
				if author, ok := value["author"].(string); ok {
					found[id+" by "+author] = value["viewer_block"]
				} else if _, ok := value["preferred_username"]; ok {
					found[id+" by "+id] = value["viewer_block"]
				}
			}
			for key, child := range value {
				if key == "author" {
					continue
				}
				walk(child)
			}
		}
	}
	walk(body)
	return found
}

func (w *viewerBlockWorld) checkSurfaces(blocker *core.Record, blockedBy map[string]map[string]any, reveal bool) {
	w.t.Helper()
	token := w.api.token(blocker)
	for _, s := range w.surfaces(reveal) {
		status, raw := w.api.do(http.MethodGet, s.path, token, nil)
		if status != http.StatusOK {
			w.t.Errorf("%s: GET %s = %d: %s", s.name, s.path, status, raw)
			continue
		}
		found := stamped(w.t, raw)
		for _, id := range s.wantIDs {
			if s.revealOnly && !reveal {
				break
			}
			seen := false
			for key := range found {
				if strings.HasPrefix(key, id+" by ") {
					seen = true
				}
			}
			if !seen {
				w.t.Errorf("%s: answer has no record %s: %s", s.name, id, raw)
			}
		}
		for key, got := range found {
			author := key[strings.LastIndex(key, " by ")+4:]
			want := blockedBy[author]
			if want == nil {
				if got != nil {
					w.t.Errorf("%s: %s carries viewer_block %v, want none", s.name, key, got)
				}
				continue
			}
			if !reflect.DeepEqual(got, want) {
				w.t.Errorf("%s: %s viewer_block = %v, want %v", s.name, key, got, want)
			}
		}
	}
}

func TestViewerBlockSurfaces(t *testing.T) {
	w := newViewerBlockWorld(t)
	if status := w.api.insertBlock("", w.a, w.b); status != http.StatusOK {
		t.Fatalf("a blocks b = %d", status)
	}
	blockedBy := map[string]map[string]any{w.b.Id: blockRow(t, w.f, w.a, w.b)}
	for _, reveal := range []bool{false, true} {
		w.checkSurfaces(w.a, blockedBy, reveal)
	}
}

// Whoever did not block b gets the very bytes they got before a blocked b.
func TestViewerBlockBytesUnchanged(t *testing.T) {
	w := newViewerBlockWorld(t)
	viewers := map[string]string{"b": w.api.token(w.b), "c": w.api.token(w.c), "anonymous": "", "superuser": w.admin}
	read := func() map[string][]byte {
		answers := map[string][]byte{}
		for _, reveal := range []bool{false, true} {
			for _, s := range w.surfaces(reveal) {
				for viewer, token := range viewers {
					if viewer == "superuser" && strings.HasPrefix(s.path, "/activitypub/actor") {
						continue
					}
					status, raw := w.api.do(http.MethodGet, s.path, token, nil)
					if status != http.StatusOK {
						t.Fatalf("%s as %s: %d: %s", s.path, viewer, status, raw)
					}
					answers[viewer+" "+s.path] = raw
				}
			}
		}
		return answers
	}
	// A read of the actor route saves the actor, which moves its last_fetched
	// and updated times in every answer that shows the actor.
	lastFetched := regexp.MustCompile(`"last_fetched":"[^"]*"`)
	actorUpdated := regexp.MustCompile(`"updated":"[^"]*"(,"user":"[^"]*","username":"b")`)
	normalize := func(raw []byte) []byte {
		raw = lastFetched.ReplaceAll(raw, []byte(`"last_fetched":""`))
		return actorUpdated.ReplaceAll(raw, []byte(`"updated":""$1`))
	}
	before := read()
	w.api.insertBlock("", w.a, w.b)
	after := read()
	for key, want := range before {
		if !bytes.Equal(normalize(after[key]), normalize(want)) {
			x, y := normalize(want), normalize(after[key])
			i := 0
			for i < len(x) && i < len(y) && x[i] == y[i] {
				i++
			}
			t.Errorf("%s changed after a blocked b at %d:\nbefore %s\nafter  %s", key, i, x[max(0, i-80):min(len(x), i+80)], y[max(0, i-80):min(len(y), i+80)])
		}
		if strings.Contains(string(after[key]), "viewer_block") {
			t.Errorf("%s carries viewer_block", key)
		}
	}
}

// In a mutual block each side sees only its own block row.
func TestViewerBlockMutual(t *testing.T) {
	w := newViewerBlockWorld(t)
	w.api.insertBlock("", w.a, w.b)
	w.api.insertBlock("", w.b, w.a)
	ownA, ownB := blockRow(t, w.f, w.a, w.b), blockRow(t, w.f, w.b, w.a)
	trailA := w.trail(w.a, "ta")

	wantViewerBlock(t, "a reads the trail of b", w.api.getObject("/api/collections/trails/records/"+w.trailB.Id, w.api.token(w.a)), ownA)
	wantViewerBlock(t, "b reads the trail of a", w.api.getObject("/api/collections/trails/records/"+trailA.Id, w.api.token(w.b)), ownB)
	wantViewerBlock(t, "a reads their own trail", w.api.getObject("/api/collections/trails/records/"+trailA.Id, w.api.token(w.a)), nil)
	wantViewerBlock(t, "b reads their own trail", w.api.getObject("/api/collections/trails/records/"+w.trailB.Id, w.api.token(w.b)), nil)
}

func TestViewerBlockEmpty(t *testing.T) {
	w := newViewerBlockWorld(t)
	path := "/api/collections/trails/records/" + w.trailB.Id
	wantViewerBlock(t, "c without blocks", w.api.getObject(path, w.api.token(w.c)), nil)
	wantViewerBlock(t, "anonymous", w.api.getObject(path, ""), nil)
	wantViewerBlock(t, "superuser", w.api.getObject(path, w.admin), nil)

	// A database that has not run the blocks migration yet has no blocks.
	if _, err := w.f.app.DB().NewQuery("DROP TABLE blocks").Execute(); err != nil {
		t.Fatal(err)
	}
	user, err := w.f.app.FindRecordById("users", w.a.GetString("user"))
	if err != nil {
		t.Fatal(err)
	}
	info := &core.RequestInfo{Auth: user}
	if blocks, err := util.ViewerBlocks(w.f.app, info); err != nil || len(blocks) != 0 {
		t.Errorf("ViewerBlocks without a blocks table = %v, %v, want no blocks and no error", blocks, err)
	}
	record := w.trailB.Clone()
	if err := util.StampViewerBlock(w.f.app, &core.RequestInfo{Auth: user}, record, w.b.Id); err != nil {
		t.Fatal(err)
	}
	if encoded, _ := json.Marshal(record); strings.Contains(string(encoded), "viewer_block") {
		t.Errorf("record without a blocks table carries viewer_block: %s", encoded)
	}
}

// A lookup that cannot run fails the request for the signed-in viewer instead
// of answering as if nothing were blocked.
func TestViewerBlockLookupFailure(t *testing.T) {
	w := newViewerBlockWorld(t)
	w.api.insertBlock("", w.a, w.b)
	tokenA := w.api.token(w.a)
	paths := map[string]string{
		"trail view":  "/api/collections/trails/records/" + w.trailB.Id,
		"trail list":  "/api/collections/trails/records?perPage=50",
		"actor route": "/activitypub/actor?resource=b",
	}
	for name, path := range paths {
		if status := w.api.status(http.MethodGet, path, tokenA, nil); status != http.StatusOK {
			t.Fatalf("%s before the failure = %d", name, status)
		}
	}

	if _, err := w.f.app.DB().NewQuery("ALTER TABLE blocks RENAME COLUMN created TO renamed").Execute(); err != nil {
		t.Fatal(err)
	}
	for name, path := range paths {
		status, raw := w.api.do(http.MethodGet, path, tokenA, nil)
		if status < 500 {
			t.Errorf("%s with a failing lookup = %d, want a server error: %s", name, status, raw)
		}
		if strings.Contains(string(raw), "viewer_block") {
			t.Errorf("%s answered with a field while the lookup failed: %s", name, raw)
		}
	}
	// A viewer who is not signed in has no blocks to look up.
	if status := w.api.status(http.MethodGet, paths["trail view"], "", nil); status != http.StatusOK {
		t.Errorf("anonymous trail view with a failing lookup = %d, want 200", status)
	}
}

// A viewer_block in a request body is not a field of the record.
func TestViewerBlockNotWritable(t *testing.T) {
	w := newViewerBlockWorld(t)
	tokenA := w.api.token(w.a)
	forged := map[string]any{"id": "forged", "created": "2020-01-01 00:00:00.000Z"}

	status, raw := w.api.do(http.MethodPost, "/api/collections/trails/records", tokenA,
		map[string]any{"name": "written", "author": w.a.Id, "public": true, "viewer_block": forged})
	if status != http.StatusOK {
		t.Fatalf("create = %d: %s", status, raw)
	}
	var created struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal(raw, &created); err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(raw), "viewer_block") {
		t.Errorf("create echoed viewer_block: %s", raw)
	}

	status, raw = w.api.do(http.MethodPatch, "/api/collections/trails/records/"+created.ID, tokenA,
		map[string]any{"name": "renamed", "viewer_block": forged})
	if status != http.StatusOK {
		t.Fatalf("update = %d: %s", status, raw)
	}
	if strings.Contains(string(raw), "viewer_block") {
		t.Errorf("update echoed viewer_block: %s", raw)
	}

	stored, err := w.f.app.FindRecordById("trails", created.ID)
	if err != nil {
		t.Fatal(err)
	}
	if encoded, _ := json.Marshal(stored.WithCustomData(true)); strings.Contains(string(encoded), "viewer_block") {
		t.Errorf("stored trail carries viewer_block: %s", encoded)
	}
	wantViewerBlock(t, "a reads the trail afterwards", w.api.getObject("/api/collections/trails/records/"+created.ID, tokenA), nil)
}

// A suspended account answers with its handle only; no menu is shown there.
func TestViewerBlockSuspendedActor(t *testing.T) {
	w := newViewerBlockWorld(t)
	w.api.insertBlock("", w.a, w.b)
	setSuspension(t, w.f.app, w.b, true, false)
	tokenA := w.api.token(w.a)

	for name, path := range map[string]string{
		"actor view":  "/api/collections/activitypub_actors/records/" + w.b.Id,
		"actor route": "/activitypub/actor?resource=b",
	} {
		status, raw := w.api.do(http.MethodGet, path, tokenA, nil)
		if status != http.StatusOK {
			t.Fatalf("%s = %d: %s", name, status, raw)
		}
		if !strings.Contains(string(raw), `"suspended":true`) {
			t.Fatalf("%s is not the redacted answer: %s", name, raw)
		}
		if strings.Contains(string(raw), "viewer_block") {
			t.Errorf("%s of a suspended account carries viewer_block: %s", name, raw)
		}
	}
}
