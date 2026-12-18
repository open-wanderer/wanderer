package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"slices"
	"sort"
	"strings"
	"testing"

	"pocketbase/tests/testschema"
	"time"

	"pocketbase/util"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
)

type blockAPI struct {
	t   *testing.T
	f   *recordHooksFixture
	mux http.Handler
}

// newBlockAPI binds the event hooks and serves the real records API. Content
// created before it is saved without hooks, so no feed or index side effects
// get in the way of the rule under test.
func newBlockAPI(t *testing.T, f *recordHooksFixture) *blockAPI {
	t.Helper()
	f.bindHooks()
	router, err := apis.NewRouter(f.app)
	if err != nil {
		t.Fatal(err)
	}
	mux, err := router.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	return &blockAPI{t: t, f: f, mux: mux}
}

// token returns an auth token for the user behind an actor; a nil actor is the
// anonymous viewer, whose token is empty.
func (a *blockAPI) token(actor *core.Record) string {
	a.t.Helper()
	if actor == nil {
		return ""
	}
	user, err := a.f.app.FindRecordById("users", actor.GetString("user"))
	if err != nil {
		a.t.Fatal(err)
	}
	token, err := user.NewAuthToken()
	if err != nil {
		a.t.Fatal(err)
	}
	return token
}

func (a *blockAPI) do(method, path, token string, body any) (int, []byte) {
	a.t.Helper()
	var payload []byte
	if body != nil {
		var err error
		if payload, err = json.Marshal(body); err != nil {
			a.t.Fatal(err)
		}
	}
	request := httptest.NewRequest(method, path, bytes.NewReader(payload))
	if body != nil {
		request.Header.Set("Content-Type", "application/json")
	}
	if token != "" {
		request.Header.Set("Authorization", token)
	}
	response := httptest.NewRecorder()
	a.mux.ServeHTTP(response, request)
	return response.Code, response.Body.Bytes()
}

func (a *blockAPI) status(method, path, token string, body any) int {
	a.t.Helper()
	status, _ := a.do(method, path, token, body)
	return status
}

// items returns the rows of a records list in response order and its totalItems.
func (a *blockAPI) items(path, token string) ([]map[string]any, int) {
	a.t.Helper()
	status, raw := a.do(http.MethodGet, path, token, nil)
	if status != http.StatusOK {
		a.t.Fatalf("GET %s = %d: %s", path, status, raw)
	}
	var body struct {
		TotalItems int              `json:"totalItems"`
		Items      []map[string]any `json:"items"`
	}
	if err := json.Unmarshal(raw, &body); err != nil {
		a.t.Fatal(err)
	}
	return body.Items, body.TotalItems
}

// list returns the ids of a records list in response order and its totalItems.
func (a *blockAPI) list(path, token string) ([]string, int) {
	a.t.Helper()
	items, total := a.items(path, token)
	ids := make([]string, 0, len(items))
	for _, item := range items {
		ids = append(ids, fmt.Sprint(item["id"]))
	}
	return ids, total
}

// expanded returns the ids of one expand field of a single record.
func (a *blockAPI) expanded(path, token, field string) []string {
	a.t.Helper()
	status, raw := a.do(http.MethodGet, path, token, nil)
	if status != http.StatusOK {
		a.t.Fatalf("GET %s = %d: %s", path, status, raw)
	}
	var body struct {
		Expand map[string]json.RawMessage `json:"expand"`
	}
	if err := json.Unmarshal(raw, &body); err != nil {
		a.t.Fatal(err)
	}
	ids := []string{}
	value, ok := body.Expand[field]
	if !ok {
		return ids
	}
	var many []struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal(value, &many); err != nil {
		var one struct {
			ID string `json:"id"`
		}
		if err := json.Unmarshal(value, &one); err != nil {
			a.t.Fatal(err)
		}
		return append(ids, one.ID)
	}
	for _, item := range many {
		ids = append(ids, item.ID)
	}
	return ids
}

func (a *blockAPI) block(token string, blocker, blocked *core.Record) int {
	a.t.Helper()
	return a.status(http.MethodPost, "/api/collections/blocks/records", token,
		map[string]string{"blocker": blocker.Id, "blocked": blocked.Id})
}

// insertBlock stores a block row without the create request hook. The hook
// removes the shares between the two actors, and the rule tests need those
// shares to stay so they can show that the rules void them on their own, as
// they must for a share that outlives or follows a block.
func (a *blockAPI) insertBlock(_ string, blocker, blocked *core.Record) int {
	a.t.Helper()
	a.f.save("blocks", map[string]any{"blocker": blocker.Id, "blocked": blocked.Id})
	return http.StatusOK
}

func (a *blockAPI) unblock(token string, blocker, blocked *core.Record) int {
	a.t.Helper()
	row, err := a.f.app.FindFirstRecordByFilter("blocks", "blocker = {:a} && blocked = {:b}",
		dbx.Params{"a": blocker.Id, "b": blocked.Id})
	if err != nil {
		a.t.Fatal(err)
	}
	return a.status(http.MethodDelete, "/api/collections/blocks/records/"+row.Id, token, nil)
}

func (a *blockAPI) countBlocks() int {
	a.t.Helper()
	count, err := a.f.app.CountRecords("blocks")
	if err != nil {
		a.t.Fatal(err)
	}
	return int(count)
}

func sameIDs(got []string, want ...string) bool {
	got, want = slices.Clone(got), slices.Clone(want)
	slices.Sort(got)
	slices.Sort(want)
	return slices.Equal(got, want)
}

func TestBlockTracer(t *testing.T) {
	f := newRecordHooksFixture(t)
	a, b := f.localActor("a"), f.localActor("b")
	ta := f.save("trails", map[string]any{"name": "ta", "author": a.Id, "public": true})
	tb := f.save("trails", map[string]any{"name": "tb", "author": b.Id, "public": true})
	api := newBlockAPI(t, f)
	tokenA, tokenB := api.token(a), api.token(b)

	if status := api.block(tokenA, a, b); status != http.StatusOK {
		t.Fatalf("a blocks b = %d", status)
	}

	const trails = "/api/collections/trails/records?perPage=50"
	if ids, total := api.list(trails, tokenA); !sameIDs(ids, ta.Id) || total != 1 {
		t.Fatalf("a lists %v total %d, want only ta", ids, total)
	}
	for name, token := range map[string]string{"b": tokenB, "anonymous": ""} {
		if ids, total := api.list(trails, token); !sameIDs(ids, ta.Id, tb.Id) || total != 2 {
			t.Fatalf("%s lists %v total %d, want both trails", name, ids, total)
		}
	}
	if status := api.status(http.MethodGet, "/api/collections/trails/records/"+tb.Id, tokenA, nil); status != http.StatusOK {
		t.Fatalf("a opens tb directly = %d, want 200", status)
	}

	if status := api.block(tokenB, a, b); status != http.StatusBadRequest {
		t.Fatalf("b creates a block as a = %d, want 400", status)
	}
	if status := api.block("", a, b); status != http.StatusBadRequest {
		t.Fatalf("anonymous creates a block = %d, want 400", status)
	}
	if api.countBlocks() != 1 {
		t.Fatalf("blocks = %d, want 1", api.countBlocks())
	}

	if status := api.unblock(tokenB, a, b); status == http.StatusNoContent {
		t.Fatal("b deleted a's block")
	}
	if status := api.unblock(tokenA, a, b); status != http.StatusNoContent {
		t.Fatalf("a deletes the block = %d, want 204", status)
	}
	if ids, total := api.list(trails, tokenA); !sameIDs(ids, ta.Id, tb.Id) || total != 2 {
		t.Fatalf("a lists %v total %d after unblocking, want both trails", ids, total)
	}
}

// blockWorld is a small network: local actors a, b, c, remote actors r and r2,
// and public content from each of a, b, c and r.
type blockWorld struct {
	t      *testing.T
	f      *recordHooksFixture
	api    *blockAPI
	actors map[string]*core.Record
	tokens map[string]string
	// author maps a collection and a row key to the actor whose content it is.
	author map[string]map[string]string

	trail, list           map[string]*core.Record // public, by owner
	privTrail, privList   map[string]*core.Record // private, by owner, shared with a
	logs, comments, likes map[string]*core.Record // by author, on trail c
	waypoint              *core.Record            // on private trail b (shared content only)
	secret                *core.Record            // private trail of b, shared with nobody
}

var (
	blockNames    = []string{"a", "b", "c", "r"}
	blockViewers  = []string{"a", "b", "c", "anon"}
	blockSurfaces = []string{"trails", "lists", "summit_logs", "comments", "trail_like", "profile_feed", "trail_share", "list_share"}
)

// newBlockWorld builds the content. With shared, private trail and list of b
// also carry a waypoint, a summit log, a comment and a like and are shared with
// c as well; those rows would complicate the plain truth table.
func newBlockWorld(t *testing.T, shared bool) *blockWorld {
	t.Helper()
	f := newRecordHooksFixture(t)
	w := &blockWorld{
		t: t, f: f, actors: map[string]*core.Record{}, tokens: map[string]string{},
		author: map[string]map[string]string{},
		trail:  map[string]*core.Record{}, list: map[string]*core.Record{},
		privTrail: map[string]*core.Record{}, privList: map[string]*core.Record{},
		logs: map[string]*core.Record{}, comments: map[string]*core.Record{}, likes: map[string]*core.Record{},
	}
	for _, surface := range blockSurfaces {
		w.author[surface] = map[string]string{}
	}
	for _, name := range []string{"a", "b", "c"} {
		w.actors[name] = f.localActor(name)
	}
	for _, name := range []string{"r", "r2"} {
		w.actors[name] = f.save("activitypub_actors", map[string]any{"preferred_username": name,
			"iri": "https://remote.example/users/" + name, "is_local": false})
	}

	for _, name := range blockNames {
		actor := w.actors[name]
		w.trail[name] = f.save("trails", map[string]any{"name": "t" + name, "author": actor.Id, "public": true})
		w.author["trails"][w.trail[name].Id] = actor.Id
		w.author["profile_feed"]["trail:"+w.trail[name].Id] = actor.Id
	}
	for _, name := range blockNames {
		actor := w.actors[name]
		// Every list holds the local trails of a, b and c.
		w.list[name] = f.save("lists", map[string]any{"name": "l" + name, "author": actor.Id, "public": true,
			"trails": []string{w.trail["a"].Id, w.trail["b"].Id, w.trail["c"].Id}})
		w.author["lists"][w.list[name].Id] = actor.Id
		w.author["profile_feed"]["list:"+w.list[name].Id] = actor.Id
	}
	for _, name := range blockNames {
		actor := w.actors[name]
		w.logs[name] = f.save("summit_logs", map[string]any{"trail": w.trail["c"].Id, "author": actor.Id, "text": "log " + name})
		w.author["summit_logs"][w.logs[name].Id] = actor.Id
		w.comments[name] = f.save("comments", map[string]any{"trail": w.trail["c"].Id, "author": actor.Id, "text": "comment " + name})
		w.author["comments"][w.comments[name].Id] = actor.Id
		w.likes[name] = f.save("trail_like", map[string]any{"trail": w.trail["c"].Id, "actor": actor.Id})
		w.author["trail_like"][w.likes[name].Id] = actor.Id
	}
	for _, name := range []string{"b", "c"} {
		owner := w.actors[name]
		w.privTrail[name] = f.save("trails", map[string]any{"name": "pt" + name, "author": owner.Id})
		w.author["trails"][w.privTrail[name].Id] = owner.Id
		share := f.save("trail_share", map[string]any{"trail": w.privTrail[name].Id, "actor": w.actors["a"].Id, "permission": "view"})
		w.author["trail_share"][share.Id] = owner.Id
		w.privList[name] = f.save("lists", map[string]any{"name": "pl" + name, "author": owner.Id})
		w.author["lists"][w.privList[name].Id] = owner.Id
		listShare := f.save("list_share", map[string]any{"list": w.privList[name].Id, "actor": w.actors["a"].Id, "permission": "view"})
		w.author["list_share"][listShare.Id] = owner.Id
	}
	w.secret = f.save("trails", map[string]any{"name": "secret", "author": w.actors["b"].Id})
	w.author["trails"][w.secret.Id] = w.actors["b"].Id
	if shared {
		pb := w.privTrail["b"]
		w.waypoint = f.save("waypoints", map[string]any{"trail": pb.Id, "name": "wp"})
		w.logs["pb"] = f.save("summit_logs", map[string]any{"trail": pb.Id, "author": w.actors["c"].Id, "text": "log on pb"})
		w.comments["pb"] = f.save("comments", map[string]any{"trail": pb.Id, "author": w.actors["c"].Id, "text": "comment on pb"})
		w.likes["pb"] = f.save("trail_like", map[string]any{"trail": pb.Id, "actor": w.actors["c"].Id})
		f.save("trail_share", map[string]any{"trail": pb.Id, "actor": w.actors["c"].Id, "permission": "view"})
		f.save("list_share", map[string]any{"list": w.privList["b"].Id, "actor": w.actors["c"].Id, "permission": "view"})
	}

	w.api = newBlockAPI(t, f)
	for _, name := range []string{"a", "b", "c"} {
		w.tokens[name] = w.api.token(w.actors[name])
	}
	w.tokens["anon"] = ""
	return w
}

type blockView struct {
	keys  []string
	total int
}

type blockSnapshot map[string]map[string]blockView

func blockKey(surface string, item map[string]any) string {
	if surface == "profile_feed" {
		return fmt.Sprintf("%v:%v", item["type"], item["item"])
	}
	return fmt.Sprint(item["id"])
}

// snapshot lists every surface as every viewer.
func (w *blockWorld) snapshot() blockSnapshot {
	w.t.Helper()
	snap := blockSnapshot{}
	for _, viewer := range blockViewers {
		snap[viewer] = map[string]blockView{}
		for _, surface := range blockSurfaces {
			items, total := w.api.items("/api/collections/"+surface+"/records?perPage=200", w.tokens[viewer])
			keys := make([]string, 0, len(items))
			for _, item := range items {
				keys = append(keys, blockKey(surface, item))
			}
			sort.Strings(keys)
			snap[viewer][surface] = blockView{keys: keys, total: total}
		}
	}
	return snap
}

// check compares a snapshot with the baseline minus the content of the actors
// each viewer hides.
func (w *blockWorld) check(baseline, got blockSnapshot, hidden map[string][]string) {
	w.t.Helper()
	for _, viewer := range blockViewers {
		var hide []string
		for _, name := range hidden[viewer] {
			hide = append(hide, w.actors[name].Id)
		}
		for _, surface := range blockSurfaces {
			var want []string
			for _, key := range baseline[viewer][surface].keys {
				author, known := w.author[surface][key]
				if !known {
					w.t.Fatalf("%s row %s has no recorded author", surface, key)
				}
				if !slices.Contains(hide, author) {
					want = append(want, key)
				}
			}
			view := got[viewer][surface]
			if !slices.Equal(view.keys, want) || view.total != len(want) {
				w.t.Errorf("viewer %s, %s: got %v (total %d), want %v", viewer, surface, view.keys, view.total, want)
			}
		}
	}
}

// requireHideable fails unless the viewer's baseline holds content of the
// named actors on each surface, so that hiding it is observable.
func (w *blockWorld) requireHideable(baseline blockSnapshot, viewer string, names []string, surfaces ...string) {
	w.t.Helper()
	for _, surface := range surfaces {
		found := false
		for _, key := range baseline[viewer][surface].keys {
			for _, name := range names {
				if w.author[surface][key] == w.actors[name].Id {
					found = true
				}
			}
		}
		if !found {
			w.t.Fatalf("viewer %s sees no content of %v on %s before the block", viewer, names, surface)
		}
	}
}

func TestBlockRuleTruthTable(t *testing.T) {
	w := newBlockWorld(t, false)
	baseline := w.snapshot()
	w.requireHideable(baseline, "a", []string{"b", "r"}, blockSurfaces...)
	for _, surface := range []string{"trails", "lists", "summit_logs", "comments", "trail_like", "profile_feed"} {
		if len(baseline["anon"][surface].keys) == 0 {
			t.Fatalf("anonymous baseline for %s is empty, the table would prove nothing", surface)
		}
	}

	a, b, r, r2 := w.actors["a"], w.actors["b"], w.actors["r"], w.actors["r2"]
	for _, blocked := range []*core.Record{b, r} {
		if status := w.api.insertBlock(w.tokens["a"], a, blocked); status != http.StatusOK {
			t.Fatalf("a blocks %s = %d", blocked.GetString("preferred_username"), status)
		}
	}
	// A remote blocker has no user and no cache row; it must change nothing.
	w.f.save("blocks", map[string]any{"blocker": r2.Id, "blocked": b.Id})

	w.check(baseline, w.snapshot(), map[string][]string{"a": {"b", "r"}})

	// Only the blocker can see a block row, and the cache is not reachable.
	for viewer, want := range map[string]int{"a": 2, "b": 0, "c": 0, "anon": 0} {
		items, total := w.api.items("/api/collections/blocks/records?perPage=50", w.tokens[viewer])
		if len(items) != want || total != want {
			t.Errorf("viewer %s sees %d block rows (total %d), want %d", viewer, len(items), total, want)
		}
	}
	for _, viewer := range blockViewers {
		if status := w.api.status(http.MethodGet, "/api/collections/user_blocked_actors/records", w.tokens[viewer], nil); status == http.StatusOK {
			t.Errorf("viewer %s listed user_blocked_actors", viewer)
		}
	}
	for _, test := range []struct {
		filter  string
		viewers []string
	}{
		{"author.user.user_blocked_actors_via_user.actors ~ '" + b.Id + "'", blockViewers},
		{"author.blocks_via_blocked.blocker = '" + a.Id + "'", []string{"b", "c", "anon"}},
		{"author.blocks_via_blocked.blocked = '" + b.Id + "'", []string{"b", "c", "anon"}},
	} {
		for _, viewer := range test.viewers {
			items, _ := w.api.itemsOrNone("/api/collections/trails/records?perPage=50&filter="+urlEscape(test.filter), w.tokens[viewer])
			if len(items) > 0 {
				t.Errorf("viewer %s probed blocks with %q and got %d rows", viewer, test.filter, len(items))
			}
		}
	}
}

// itemsOrNone is items for requests that may be refused: a non-200 answer is
// an empty result.
func (a *blockAPI) itemsOrNone(path, token string) ([]map[string]any, int) {
	a.t.Helper()
	status, raw := a.do(http.MethodGet, path, token, nil)
	if status != http.StatusOK {
		return nil, 0
	}
	var body struct {
		TotalItems int              `json:"totalItems"`
		Items      []map[string]any `json:"items"`
	}
	if err := json.Unmarshal(raw, &body); err != nil {
		a.t.Fatal(err)
	}
	return body.Items, body.TotalItems
}

func urlEscape(value string) string {
	return strings.NewReplacer(" ", "%20", "'", "%27", "~", "%7E").Replace(value)
}

func TestBlockExpandClause(t *testing.T) {
	w := newBlockWorld(t, false)
	a, b, r := w.actors["a"], w.actors["b"], w.actors["r"]
	if status := w.api.insertBlock(w.tokens["a"], a, b); status != http.StatusOK {
		t.Fatalf("a blocks b = %d", status)
	}
	if status := w.api.insertBlock(w.tokens["a"], a, r); status != http.StatusOK {
		t.Fatalf("a blocks r = %d", status)
	}
	ta, tb, tc := w.trail["a"], w.trail["b"], w.trail["c"]
	la, lb := w.list["a"], w.list["b"]

	listPath := "/api/collections/lists/records/" + la.Id + "?expand=trails"
	if got := w.api.expanded(listPath, w.tokens["a"], "trails"); !sameIDs(got, ta.Id, tc.Id) {
		t.Errorf("a expands list trails to %v, want ta and tc", got)
	}
	if got := w.api.expanded(listPath+"&show_blocked="+b.Id, w.tokens["a"], "trails"); !sameIDs(got, ta.Id, tb.Id, tc.Id) {
		t.Errorf("a revealing b expands list trails to %v, want ta, tb and tc", got)
	}
	// Anything but the id of a blocked author reveals nothing.
	for name, value := range map[string]string{"missing": "", "empty": "&show_blocked=", "one": "&show_blocked=1", "zero": "&show_blocked=0",
		"other actor": "&show_blocked=" + w.actors["c"].Id, "blocked actor without a trail in the list": "&show_blocked=" + r.Id} {
		if got := w.api.expanded(listPath+value, w.tokens["a"], "trails"); !sameIDs(got, ta.Id, tc.Id) {
			t.Errorf("a with show_blocked %s expands list trails to %v, want ta and tc", name, got)
		}
	}
	for _, viewer := range []string{"b", "c", "anon"} {
		if got := w.api.expanded(listPath, w.tokens[viewer], "trails"); !sameIDs(got, ta.Id, tb.Id, tc.Id) {
			t.Errorf("viewer %s expands list trails to %v, want all three", viewer, got)
		}
	}

	trailPath := "/api/collections/trails/records/" + tc.Id + "?expand=summit_logs_via_trail,comments_via_trail"
	for field, entries := range map[string]map[string]*core.Record{"summit_logs_via_trail": w.logs, "comments_via_trail": w.comments} {
		got := w.api.expanded(trailPath, w.tokens["a"], field)
		if !sameIDs(got, entries["a"].Id, entries["c"].Id) {
			t.Errorf("a expands %s to %v, want the entries of a and c", field, got)
		}
		// Revealing one blocked author leaves the other blocked author hidden.
		got = w.api.expanded(trailPath+"&show_blocked="+b.Id, w.tokens["a"], field)
		if !sameIDs(got, entries["a"].Id, entries["b"].Id, entries["c"].Id) {
			t.Errorf("a revealing b expands %s to %v, want the entries of a, b and c", field, got)
		}
		got = w.api.expanded(trailPath+"&show_blocked="+r.Id, w.tokens["a"], field)
		if !sameIDs(got, entries["a"].Id, entries["c"].Id, entries["r"].Id) {
			t.Errorf("a revealing r expands %s to %v, want the entries of a, c and r", field, got)
		}
		for name, value := range map[string]string{"empty": "&show_blocked=", "one": "&show_blocked=1", "zero": "&show_blocked=0",
			"other actor": "&show_blocked=" + w.actors["c"].Id} {
			got = w.api.expanded(trailPath+value, w.tokens["a"], field)
			if !sameIDs(got, entries["a"].Id, entries["c"].Id) {
				t.Errorf("a with show_blocked %s expands %s to %v, want the entries of a and c", name, field, got)
			}
		}
		for _, viewer := range []string{"b", "c", "anon"} {
			got = w.api.expanded(trailPath, w.tokens[viewer], field)
			if !sameIDs(got, entries["a"].Id, entries["b"].Id, entries["c"].Id, entries["r"].Id) {
				t.Errorf("viewer %s expands %s to %v, want all four", viewer, field, got)
			}
		}
	}

	// A direct view is never filtered, only list surfaces and expansions are.
	for _, path := range []string{
		"/api/collections/trails/records/" + tb.Id,
		"/api/collections/lists/records/" + lb.Id,
		"/api/collections/summit_logs/records/" + w.logs["b"].Id,
		"/api/collections/comments/records/" + w.comments["b"].Id,
	} {
		if status := w.api.status(http.MethodGet, path, w.tokens["a"], nil); status != http.StatusOK {
			t.Errorf("a opens %s = %d, want 200", path, status)
		}
	}
}

// Revealing one blocked author lifts the block for that author only: the other
// blocked author's rows stay out of every list surface and expansion.
func TestBlockRevealIsPerAuthor(t *testing.T) {
	w := newBlockWorld(t, false)
	a, b, c := w.actors["a"], w.actors["b"], w.actors["c"]
	w.api.insertBlock(w.tokens["a"], a, b)
	w.api.insertBlock(w.tokens["a"], a, c)

	for _, surface := range []struct {
		collection, field string
		rows              map[string]*core.Record
	}{
		{"trails", "author", w.trail},
		{"lists", "author", w.list},
		{"summit_logs", "author", w.logs},
		{"comments", "author", w.comments},
		{"trail_like", "actor", w.likes},
	} {
		base := "/api/collections/" + surface.collection + "/records?perPage=200&filter=" +
			urlEscape(fmt.Sprintf("%s='%s' || %s='%s'", surface.field, b.Id, surface.field, c.Id))
		if ids, total := w.api.list(base, w.tokens["a"]); len(ids) != 0 || total != 0 {
			t.Errorf("%s: a lists %v (total %d), want neither b nor c", surface.collection, ids, total)
		}
		if ids, total := w.api.list(base+"&show_blocked="+b.Id, w.tokens["a"]); !sameIDs(ids, surface.rows["b"].Id) || total != 1 {
			t.Errorf("%s: a revealing b lists %v (total %d), want only the row of b", surface.collection, ids, total)
		}
		if ids, total := w.api.list(base+"&show_blocked="+c.Id, w.tokens["a"]); !sameIDs(ids, surface.rows["c"].Id) || total != 1 {
			t.Errorf("%s: a revealing c lists %v (total %d), want only the row of c", surface.collection, ids, total)
		}
	}

	feed := "/api/collections/profile_feed/records?perPage=200&filter=" + urlEscape(fmt.Sprintf("actor='%s' || actor='%s'", b.Id, c.Id))
	if items, _ := w.api.items(feed+"&show_blocked="+b.Id, w.tokens["a"]); len(items) != 2 {
		t.Errorf("profile_feed revealing b returned %d rows, want the trail and list of b", len(items))
	}

	tc := w.trail["c"]
	expandPath := "/api/collections/trails/records/" + tc.Id + "?expand=summit_logs_via_trail,comments_via_trail&show_blocked=" + b.Id
	for field, entries := range map[string]map[string]*core.Record{"summit_logs_via_trail": w.logs, "comments_via_trail": w.comments} {
		if got := w.api.expanded(expandPath, w.tokens["a"], field); !sameIDs(got, entries["a"].Id, entries["b"].Id, entries["r"].Id) {
			t.Errorf("a revealing b expands %s to %v, want the entries of a, b and r", field, got)
		}
	}
	listPath := "/api/collections/lists/records/" + w.list["a"].Id + "?expand=trails&show_blocked=" + b.Id
	if got := w.api.expanded(listPath, w.tokens["a"], "trails"); !sameIDs(got, w.trail["a"].Id, w.trail["b"].Id) {
		t.Errorf("a revealing b expands list trails to %v, want the trails of a and b", got)
	}
}

func TestBlockListBypass(t *testing.T) {
	w := newBlockWorld(t, false)
	a, b := w.actors["a"], w.actors["b"]
	if status := w.api.insertBlock(w.tokens["a"], a, b); status != http.StatusOK {
		t.Fatalf("a blocks b = %d", status)
	}
	for _, test := range []struct {
		path string
		want []string
	}{
		{"summit_logs/records?filter=author='" + b.Id + "'", []string{w.logs["b"].Id}},
		// The private trail of b reaches a only through a share, which the bypass never lifts.
		{"trails/records?filter=author='" + b.Id + "'", []string{w.trail["b"].Id}},
	} {
		base := "/api/collections/" + test.path
		if ids, total := w.api.list(base, w.tokens["a"]); len(ids) != 0 || total != 0 {
			t.Errorf("%s as a returned %v (total %d), want none", test.path, ids, total)
		}
		if ids, _ := w.api.list(base+"&show_blocked="+b.Id, w.tokens["a"]); !sameIDs(ids, test.want...) {
			t.Errorf("%s revealing b returned %v, want %v", test.path, ids, test.want)
		}
		for name, value := range map[string]string{"empty": "", "one": "1", "zero": "0", "other actor": w.actors["c"].Id, "remote actor": w.actors["r"].Id} {
			if ids, total := w.api.list(base+"&show_blocked="+value, w.tokens["a"]); len(ids) != 0 || total != 0 {
				t.Errorf("%s with show_blocked %s returned %v (total %d), want none", test.path, name, ids, total)
			}
		}
	}
	feed := "/api/collections/profile_feed/records?filter=actor='" + b.Id + "'"
	if items, total := w.api.items(feed, w.tokens["a"]); len(items) != 0 || total != 0 {
		t.Errorf("profile_feed of b as a returned %d rows, want none", len(items))
	}
	if items, _ := w.api.items(feed+"&show_blocked="+b.Id, w.tokens["a"]); len(items) != 2 {
		t.Errorf("profile_feed of b revealing b returned %d rows, want its trail and list", len(items))
	}
	for _, value := range []string{"", "1", w.actors["c"].Id} {
		if items, _ := w.api.items(feed+"&show_blocked="+value, w.tokens["a"]); len(items) != 0 {
			t.Errorf("profile_feed of b with show_blocked=%q returned %d rows, want none", value, len(items))
		}
	}

	// The bypass only lifts the viewer's own block clause: it never grants access.
	secret := w.secret
	if ids, _ := w.api.list("/api/collections/trails/records?show_blocked="+b.Id+"&perPage=200", w.tokens["a"]); slices.Contains(ids, secret.Id) {
		t.Error("revealing b exposed a private trail of b")
	}
	if ids, _ := w.api.list("/api/collections/trails/records?show_blocked="+b.Id+"&perPage=200", ""); slices.Contains(ids, secret.Id) {
		t.Error("revealing b exposed a private trail to anonymous")
	}
}

func TestBlockShareGrantsNothing(t *testing.T) {
	w := newBlockWorld(t, true)
	a, b := w.actors["a"], w.actors["b"]
	pb, plb := w.privTrail["b"], w.privList["b"]
	rows := map[string]string{
		"trails":      pb.Id,
		"lists":       plb.Id,
		"waypoints":   w.waypoint.Id,
		"summit_logs": w.logs["pb"].Id,
		"comments":    w.comments["pb"].Id,
	}
	get := func(viewer string, bypass bool) map[string]int {
		out := map[string]int{}
		for collection, id := range rows {
			path := "/api/collections/" + collection + "/records/" + id
			if bypass {
				path += "?show_blocked=" + b.Id
			}
			out[collection] = w.api.status(http.MethodGet, path, w.tokens[viewer], nil)
		}
		return out
	}
	listed := func(viewer string) map[string]bool {
		out := map[string]bool{}
		for collection, id := range map[string]string{
			"waypoints": w.waypoint.Id, "summit_logs": w.logs["pb"].Id, "comments": w.comments["pb"].Id, "trail_like": w.likes["pb"].Id,
			"trails": pb.Id, "lists": plb.Id,
		} {
			ids, _ := w.api.list("/api/collections/"+collection+"/records?perPage=200", w.tokens[viewer])
			out[collection] = slices.Contains(ids, id)
		}
		return out
	}

	// Before the block the share works for a and for c.
	for collection, status := range get("a", false) {
		if status != http.StatusOK {
			t.Fatalf("a opens %s of b through the share = %d before the block, want 200", collection, status)
		}
	}
	for collection, present := range listed("a") {
		if !present {
			t.Fatalf("a does not list %s of b through the share before the block", collection)
		}
	}

	if status := w.api.insertBlock(w.tokens["a"], a, b); status != http.StatusOK {
		t.Fatalf("a blocks b = %d", status)
	}
	for _, bypass := range []bool{false, true} {
		for collection, status := range get("a", bypass) {
			if status != http.StatusNotFound {
				t.Errorf("a opens %s of b through the share = %d (show_blocked=%v), want 404", collection, status, bypass)
			}
		}
	}
	for collection, present := range listed("a") {
		if present {
			t.Errorf("a lists %s of b through the share while blocking b", collection)
		}
	}
	for _, bypass := range []bool{false, true} {
		for collection, status := range get("c", bypass) {
			if status != http.StatusOK {
				t.Errorf("c opens %s through the share = %d (show_blocked=%v), want 200", collection, status, bypass)
			}
		}
	}
	for collection, present := range listed("c") {
		if !present {
			t.Errorf("c does not list %s of b through the share", collection)
		}
	}
	if status := w.api.status(http.MethodGet, "/api/collections/trail_like/records/"+w.likes["pb"].Id, w.tokens["c"], nil); status != http.StatusOK {
		t.Errorf("c opens its own like = %d, want 200", status)
	}

	if status := w.api.unblock(w.tokens["a"], a, b); status != http.StatusNoContent {
		t.Fatalf("a unblocks b = %d", status)
	}
	for collection, status := range get("a", false) {
		if status != http.StatusOK {
			t.Errorf("a opens %s of b after unblocking = %d, want 200", collection, status)
		}
	}
	for collection, present := range listed("a") {
		if !present {
			t.Errorf("a does not list %s of b after unblocking", collection)
		}
	}
}

func TestBlockMutual(t *testing.T) {
	w := newBlockWorld(t, false)
	baseline := w.snapshot()
	surfaces := []string{"trails", "lists", "summit_logs", "comments"}
	w.requireHideable(baseline, "a", []string{"b"}, surfaces...)
	w.requireHideable(baseline, "b", []string{"a"}, surfaces...)
	a, b := w.actors["a"], w.actors["b"]
	if status := w.api.insertBlock(w.tokens["a"], a, b); status != http.StatusOK {
		t.Fatalf("a blocks b = %d", status)
	}
	if status := w.api.insertBlock(w.tokens["b"], b, a); status != http.StatusOK {
		t.Fatalf("b blocks a = %d", status)
	}
	w.check(baseline, w.snapshot(), map[string][]string{"a": {"b"}, "b": {"a"}})
}

func TestBlockEmptyAndNull(t *testing.T) {
	w := newBlockWorld(t, false)
	a, b := w.actors["a"], w.actors["b"]
	id := func(records ...*core.Record) []string {
		out := make([]string, 0, len(records))
		for _, record := range records {
			out = append(out, record.Id)
		}
		return out
	}
	public := id(w.trail["a"], w.trail["b"], w.trail["c"], w.trail["r"])
	wantTrails := map[string][]string{
		"a":    append(slices.Clone(public), id(w.privTrail["b"], w.privTrail["c"])...),
		"b":    append(slices.Clone(public), id(w.privTrail["b"], w.secret)...),
		"c":    append(slices.Clone(public), id(w.privTrail["c"])...),
		"anon": public,
	}
	assertTrails := func(label string, want map[string][]string) {
		t.Helper()
		for _, viewer := range blockViewers {
			ids, total := w.api.list("/api/collections/trails/records?perPage=200", w.tokens[viewer])
			if !sameIDs(ids, want[viewer]...) || total != len(want[viewer]) {
				t.Errorf("%s: viewer %s lists %v (total %d), want %v", label, viewer, ids, total, want[viewer])
			}
		}
	}

	assertTrails("no blocks rows", wantTrails)

	if status := w.api.insertBlock(w.tokens["a"], a, b); status != http.StatusOK {
		t.Fatalf("a blocks b = %d", status)
	}
	hidden := cloneLists(wantTrails)
	hidden["a"] = slices.DeleteFunc(slices.Clone(hidden["a"]), func(id string) bool {
		return id == w.trail["b"].Id || id == w.privTrail["b"].Id
	})
	assertTrails("blocking", hidden)

	// No cache row at all: the joined value is NULL.
	if _, err := w.f.app.DB().NewQuery("DELETE FROM user_blocked_actors WHERE user = {:u}").
		Bind(dbx.Params{"u": a.GetString("user")}).Execute(); err != nil {
		t.Fatal(err)
	}
	assertTrails("no cache row", wantTrails)

	// A cache row with an empty value.
	if _, err := w.f.app.DB().NewQuery("INSERT INTO user_blocked_actors (id, user, actors) VALUES ('emptyrowemptyro', {:u}, '')").
		Bind(dbx.Params{"u": a.GetString("user")}).Execute(); err != nil {
		t.Fatal(err)
	}
	assertTrails("empty cache row", wantTrails)

	// Rebuilding from the blocks rows restores the hiding.
	if err := util.RebuildBlockedActors(w.f.app, a.Id); err != nil {
		t.Fatal(err)
	}
	assertTrails("rebuilt cache row", hidden)
}

func cloneLists(in map[string][]string) map[string][]string {
	out := map[string][]string{}
	for key, value := range in {
		out[key] = slices.Clone(value)
	}
	return out
}

func TestBlockKeepsOrder(t *testing.T) {
	f := newRecordHooksFixture(t)
	a, b, c := f.localActor("a"), f.localActor("b"), f.localActor("c")
	owners := []*core.Record{a, b, c, b, a, c, b, c, a}
	authors := map[string]string{}
	for i, owner := range owners {
		trail := f.save("trails", map[string]any{"name": fmt.Sprintf("t%d", i), "author": owner.Id, "public": true})
		authors[trail.Id] = owner.Id
		// Distinct creation times keep the order well defined.
		time.Sleep(3 * time.Millisecond)
	}
	api := newBlockAPI(t, f)
	tokenA, tokenC := api.token(a), api.token(c)
	const path = "/api/collections/trails/records?perPage=100&sort=-created"

	if status := api.insertBlock(tokenA, a, b); status != http.StatusOK {
		t.Fatalf("a blocks b = %d", status)
	}
	all, _ := api.list(path, tokenC)
	if len(all) != len(owners) {
		t.Fatalf("c lists %d trails, want %d", len(all), len(owners))
	}
	want := slices.DeleteFunc(slices.Clone(all), func(id string) bool { return authors[id] == b.Id })
	got, total := api.list(path, tokenA)
	if !slices.Equal(got, want) || total != len(want) {
		t.Errorf("a lists %v (total %d), want %v in the order c sees", got, total, want)
	}
	if len(want) == len(all) {
		t.Error("nothing was hidden from a")
	}
}

// newSchemaApp builds the schema from the migrations, leaving out the named ones.
func newSchemaApp(t *testing.T, skip ...string) *core.BaseApp {
	t.Helper()
	t.Setenv("ORIGIN", "https://example.com")
	app := testschema.NewAppWithout(t, skip...)
	app.Settings().Logs.MaxDays = 0
	return app
}

func TestBlockMigrationDownRestoresRules(t *testing.T) {
	const file = "1792000000_user_blocking.go"
	// Rules that must carry a block clause or guard after Up.
	wrapped := []string{
		"trails.list", "trails.view", "lists.list", "lists.view",
		"summit_logs.list", "summit_logs.view", "comments.list", "comments.view",
		"trail_like.list", "waypoints.list", "waypoints.view", "profile_feed.list",
		"trail_share.list", "trail_share.view", "list_share.list", "list_share.view",
	}
	rules := func(app core.App) map[string]string {
		out := map[string]string{}
		for _, name := range []string{"trails", "lists", "summit_logs", "comments", "trail_like", "waypoints", "profile_feed", "trail_share", "list_share"} {
			collection, err := app.FindCollectionByNameOrId(name)
			if err != nil {
				t.Fatal(err)
			}
			for kind, rule := range map[string]*string{"list": collection.ListRule, "view": collection.ViewRule} {
				if rule == nil {
					out[name+"."+kind] = "<nil>"
				} else {
					out[name+"."+kind] = "=" + *rule
				}
			}
		}
		return out
	}

	// Down of this migration is defined against the rules it left, so both
	// databases are built without the later migration that edits the same rules.
	pre := rules(newSchemaApp(t, file, suspensionMigrationFile, federatedModerationMigrationFile))
	app := newSchemaAppBefore(t, suspensionMigrationFile)
	up := rules(app)
	for _, key := range wrapped {
		if !strings.Contains(up[key], "user_blocked_actors") {
			t.Errorf("%s carries no block clause after Up: %s", key, up[key])
		}
	}
	for _, key := range []string{"trail_like.view", "profile_feed.view"} {
		if up[key] != pre[key] {
			t.Errorf("%s changed although it needs no clause", key)
		}
	}

	var migration *core.Migration
	for _, candidate := range core.AppMigrations.Items() {
		if candidate.File == file {
			migration = candidate
		}
	}
	if migration == nil {
		t.Fatalf("migration %s is not registered", file)
	}
	if err := app.RunInTransaction(migration.Down); err != nil {
		t.Fatal(err)
	}
	for key, rule := range rules(app) {
		if rule != pre[key] {
			t.Errorf("%s after Down:\n got %s\nwant %s", key, rule, pre[key])
		}
	}
	for _, name := range []string{"blocks", "user_blocked_actors"} {
		if _, err := app.FindCollectionByNameOrId(name); err == nil {
			t.Errorf("collection %s survives Down", name)
		}
	}

	if err := app.RunInTransaction(migration.Up); err != nil {
		t.Fatal(err)
	}
	for key, rule := range rules(app) {
		if rule != up[key] {
			t.Errorf("%s after Down and Up:\n got %s\nwant %s", key, rule, up[key])
		}
	}
}

func TestBlockActivityIRIServerOwned(t *testing.T) {
	f := newRecordHooksFixture(t)
	a, b := f.localActor("a"), f.localActor("b")
	api := newBlockAPI(t, f)
	token := api.token(a)
	const path = "/api/collections/blocks/records"

	// The collection hides activity_iri, so a client's value is dropped
	// instead of refused. Field modifiers are not matched by the rule either,
	// so the hook has to win.
	for _, field := range []string{"activity_iri", "activity_iri+", "+activity_iri"} {
		status, body := api.do(http.MethodPost, path, token,
			map[string]string{"blocker": a.Id, "blocked": b.Id, field: "https://remote.example/blocks/1"})
		if status == http.StatusBadRequest {
			continue
		}
		if status != http.StatusOK {
			t.Fatalf("%s = %d: %s", field, status, body)
		}
		var created map[string]any
		if err := json.Unmarshal(body, &created); err != nil {
			t.Fatal(err)
		}
		if _, ok := created["activity_iri"]; ok {
			t.Errorf("%s: the create response shows activity_iri: %s", field, body)
		}
		row, err := f.app.FindFirstRecordByFilter("blocks", "blocker = {:a} && blocked = {:b}", dbx.Params{"a": a.Id, "b": b.Id})
		if err != nil {
			t.Fatal(err)
		}
		if got := row.GetString("activity_iri"); got != "" {
			t.Errorf("%s: stored activity_iri %q, want empty", field, got)
		}
		if err := f.app.Delete(row); err != nil {
			t.Fatal(err)
		}
	}

	if status, body := api.do(http.MethodPost, path, token, map[string]string{"blocker": a.Id, "blocked": b.Id}); status != http.StatusOK {
		t.Fatalf("plain block = %d: %s", status, body)
	}
	items, _ := api.items(path, token)
	if len(items) != 1 {
		t.Fatalf("a lists %d blocks, want 1", len(items))
	}
	if _, ok := items[0]["activity_iri"]; ok {
		t.Errorf("the list of blocks shows activity_iri: %v", items[0])
	}
}
