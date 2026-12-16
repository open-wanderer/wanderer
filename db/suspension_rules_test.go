package main

import (
	"context"
	"database/sql"
	"fmt"
	"net/http"
	"reflect"
	"slices"
	"sort"
	"strings"
	"testing"
	"time"

	"pocketbase/util"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/types"
)

// setSuspension writes both suspension fields of an actor straight to the
// table, the way a moderator action or an origin refresh leaves them.
func setSuspension(t *testing.T, app core.App, actor *core.Record, suspended, origin bool) {
	t.Helper()
	at := ""
	if suspended {
		at = types.NowDateTime().String()
	}
	if _, err := app.DB().NewQuery("UPDATE activitypub_actors SET suspended_at = {:at}, origin_suspended = {:origin} WHERE id = {:id}").
		Bind(dbx.Params{"at": at, "origin": origin, "id": actor.Id}).Execute(); err != nil {
		t.Fatal(err)
	}
}

// suspensionWorld is a small network with content on every surface a
// suspension reaches. Every row records which actors hide it while they are
// suspended: its author, and the author of the trail or list it hangs on.
type suspensionWorld struct {
	t      *testing.T
	f      *recordHooksFixture
	api    *blockAPI
	actors map[string]*core.Record
	tokens map[string]string
	// shares is the share query parameter of the viewers that arrive with a
	// link.
	shares map[string]string
	// hiders maps a collection and a record key to the names of the actors
	// whose suspension hides it.
	hiders map[string]map[string][]string
	trails map[string]*core.Record
	lists  map[string]*core.Record
}

var (
	suspensionViewers  = []string{"a", "b", "c", "d", "linkb", "linkc", "anon", "admin"}
	suspensionSurfaces = []string{"trails", "lists", "summit_logs", "comments", "waypoints", "trail_like", "trail_share", "list_share", "follows", "profile_feed"}
	// viewable lists the surfaces that have a view rule.
	suspensionViewable = []string{"trails", "lists", "summit_logs", "comments", "waypoints", "trail_share", "list_share", "follows"}
)

func (w *suspensionWorld) hide(collection, key string, names ...string) {
	w.hiders[collection][key] = append(w.hiders[collection][key], names...)
}

// newSuspensionWorld builds the content. a and c are active, b is the author
// that gets suspended, r is a remote author and d only reads: it holds the
// shares. Trails of b and c carry logs, comments, likes and waypoints of the
// other authors, and some rows have no author or no trail.
func newSuspensionWorld(t *testing.T) *suspensionWorld {
	t.Helper()
	f := newRecordHooksFixture(t)
	w := &suspensionWorld{
		t: t, f: f, actors: map[string]*core.Record{}, tokens: map[string]string{}, shares: map[string]string{},
		hiders: map[string]map[string][]string{}, trails: map[string]*core.Record{}, lists: map[string]*core.Record{},
	}
	for _, surface := range suspensionSurfaces {
		w.hiders[surface] = map[string][]string{}
	}
	for _, name := range []string{"a", "b", "c", "d"} {
		w.actors[name] = f.localActor(name)
	}
	w.actors["r"] = f.save("activitypub_actors", map[string]any{"preferred_username": "r",
		"iri": "https://remote.example/users/r", "is_local": false})
	id := func(name string) string { return w.actors[name].Id }

	for _, name := range []string{"a", "b", "c", "r"} {
		w.trails[name] = f.save("trails", map[string]any{"name": "t" + name, "author": id(name), "public": true})
		w.hide("trails", w.trails[name].Id, name)
		w.hide("profile_feed", "trail:"+w.trails[name].Id, name)
	}
	// Private trails reach d through a share, and a link visitor through a token.
	for _, name := range []string{"b", "c"} {
		trail := f.save("trails", map[string]any{"name": "private " + name, "author": id(name)})
		w.trails["p"+name] = trail
		w.hide("trails", trail.Id, name)
		share := f.save("trail_share", map[string]any{"trail": trail.Id, "actor": id("d"), "permission": "view"})
		w.hide("trail_share", share.Id, name)
		f.save("trail_link_share", map[string]any{"trail": trail.Id, "token": "token-" + name, "permission": "view"})
		w.shares["link"+name] = "token-" + name
		w.hide("waypoints", f.save("waypoints", map[string]any{"trail": trail.Id, "name": "wp private " + name}).Id, name)
		list := f.save("lists", map[string]any{"name": "private list " + name, "author": id(name)})
		w.lists["p"+name] = list
		w.hide("lists", list.Id, name)
		w.hide("profile_feed", "list:"+list.Id, name)
		share = f.save("list_share", map[string]any{"list": list.Id, "actor": id("d"), "permission": "view"})
		w.hide("list_share", share.Id, name)
	}
	// A public trail without an author is as visible as it always was.
	orphan := f.save("trails", map[string]any{"name": "orphan", "public": true})
	w.trails["orphan"] = orphan
	w.hide("trails", orphan.Id)

	for _, name := range []string{"a", "b", "c", "r"} {
		list := f.save("lists", map[string]any{"name": "l" + name, "author": id(name), "public": true,
			"trails": []string{w.trails["a"].Id, w.trails["b"].Id, w.trails["c"].Id, w.trails["r"].Id}})
		w.lists[name] = list
		w.hide("lists", list.Id, name)
		w.hide("profile_feed", "list:"+list.Id, name)
	}

	// Everybody writes on the trails of c and of b.
	for _, host := range []string{"c", "b"} {
		trail := w.trails[host]
		for _, name := range []string{"a", "b", "c", "r"} {
			hiders := []string{name, host}
			log := f.save("summit_logs", map[string]any{"trail": trail.Id, "author": id(name), "text": "log " + name + " on " + host})
			w.hide("summit_logs", log.Id, hiders...)
			comment := f.save("comments", map[string]any{"trail": trail.Id, "author": id(name), "text": "comment " + name + " on " + host})
			w.hide("comments", comment.Id, hiders...)
			like := f.save("trail_like", map[string]any{"trail": trail.Id, "actor": id(name)})
			w.hide("trail_like", like.Id, hiders...)
		}
		w.hide("waypoints", f.save("waypoints", map[string]any{"trail": trail.Id, "name": "wp " + host}).Id, host)
	}
	w.hide("waypoints", f.save("waypoints", map[string]any{"trail": w.trails["a"].Id, "name": "wp a"}).Id, "a")
	// Content on a private trail that is shared with d.
	pb := w.trails["pb"]
	w.hide("summit_logs", f.save("summit_logs", map[string]any{"trail": pb.Id, "author": id("c"), "text": "log on private b"}).Id, "c", "b")
	w.hide("comments", f.save("comments", map[string]any{"trail": pb.Id, "author": id("c"), "text": "comment on private b"}).Id, "c", "b")

	// Rows that lack the relation the clause follows.
	w.hide("summit_logs", f.save("summit_logs", map[string]any{"author": id("a"), "text": "log without a trail"}).Id, "a")
	w.hide("comments", f.save("comments", map[string]any{"trail": w.trails["c"].Id, "text": "comment without an author"}).Id, "c")
	w.hide("summit_logs", f.save("summit_logs", map[string]any{"trail": w.trails["c"].Id, "text": "log without an author"}).Id, "c")

	for _, pair := range [][2]string{{"a", "b"}, {"b", "a"}, {"a", "c"}, {"c", "r"}, {"r", "a"}, {"d", "c"}} {
		follow := f.save("follows", map[string]any{"follower": id(pair[0]), "followee": id(pair[1]), "status": "accepted"})
		w.hide("follows", follow.Id, pair[0], pair[1])
	}

	admin := f.save("_superusers", map[string]any{"email": "root@example.com", "password": "test-password"})
	w.api = newBlockAPI(t, f)
	for _, name := range []string{"a", "b", "c", "d"} {
		w.tokens[name] = w.api.token(w.actors[name])
	}
	w.tokens["anon"], w.tokens["linkb"], w.tokens["linkc"] = "", "", ""
	var err error
	if w.tokens["admin"], err = admin.NewAuthToken(); err != nil {
		t.Fatal(err)
	}
	return w
}

func (w *suspensionWorld) path(viewer, path string) string {
	if share := w.shares[viewer]; share != "" {
		sep := "?"
		if strings.Contains(path, "?") {
			sep = "&"
		}
		return path + sep + "share=" + share
	}
	return path
}

type suspensionSnapshot struct {
	lists map[string]map[string]blockView // viewer, surface
	views map[string]map[string]int       // viewer, "collection/id"
	feed  map[string][]string             // feed rows of a that carry their item
}

// snapshot reads every surface as every viewer: the lists, a direct view of
// every row and the feed of a.
func (w *suspensionWorld) snapshot() suspensionSnapshot {
	w.t.Helper()
	snap := suspensionSnapshot{lists: map[string]map[string]blockView{}, views: map[string]map[string]int{}}
	for _, viewer := range suspensionViewers {
		snap.lists[viewer] = map[string]blockView{}
		snap.views[viewer] = map[string]int{}
		for _, surface := range suspensionSurfaces {
			items, total := w.api.items(w.path(viewer, "/api/collections/"+surface+"/records?perPage=500"), w.tokens[viewer])
			keys := make([]string, 0, len(items))
			for _, item := range items {
				keys = append(keys, blockKey(surface, item))
			}
			sort.Strings(keys)
			snap.lists[viewer][surface] = blockView{keys: keys, total: total}
		}
		for _, surface := range suspensionViewable {
			for id := range w.hiders[surface] {
				snap.views[viewer][surface+"/"+id] = w.api.status(http.MethodGet,
					w.path(viewer, "/api/collections/"+surface+"/records/"+id), w.tokens[viewer], nil)
			}
		}
	}
	return snap
}

// hiddenBy reports whether any of the actors that hide a row is suspended.
func (w *suspensionWorld) hiddenBy(surface, key string, suspended map[string]bool) bool {
	for _, name := range w.hiders[surface][key] {
		if suspended[name] {
			return true
		}
	}
	return false
}

// compare checks a snapshot against the baseline minus the rows that the
// suspended actors hide. The superuser sees everything throughout.
func (w *suspensionWorld) compare(t *testing.T, viewer string, baseline, got suspensionSnapshot, suspended map[string]bool) {
	t.Helper()
	if viewer == "admin" {
		suspended = nil
	}
	for _, surface := range suspensionSurfaces {
		var want []string
		for _, key := range baseline.lists[viewer][surface].keys {
			if _, known := w.hiders[surface][key]; !known {
				t.Fatalf("%s row %s is not known to the world", surface, key)
			}
			if !w.hiddenBy(surface, key, suspended) {
				want = append(want, key)
			}
		}
		view := got.lists[viewer][surface]
		if !slices.Equal(view.keys, want) || view.total != len(want) {
			t.Errorf("%s lists %s as %v (total %d), want %v", viewer, surface, view.keys, view.total, want)
		}
	}
	for key, before := range baseline.views[viewer] {
		surface, id, _ := strings.Cut(key, "/")
		want := before
		if before == http.StatusOK && w.hiddenBy(surface, id, suspended) {
			want = http.StatusNotFound
		}
		if got.views[viewer][key] != want {
			t.Errorf("%s opens %s = %d, want %d", viewer, key, got.views[viewer][key], want)
		}
	}
}

// requireObservable fails when a viewer sees none of the rows that the
// suspended actors hide on a surface, because the comparison would prove
// nothing there.
func (w *suspensionWorld) requireObservable(baseline suspensionSnapshot, viewer string, suspended map[string]bool, surfaces ...string) {
	w.t.Helper()
	for _, surface := range surfaces {
		seen := false
		for _, key := range baseline.lists[viewer][surface].keys {
			if w.hiddenBy(surface, key, suspended) {
				seen = true
			}
		}
		if !seen {
			w.t.Fatalf("viewer %s sees no row of %s that %v hide, the comparison would prove nothing", viewer, surface, suspended)
		}
	}
}

func (w *suspensionWorld) set(names map[string][2]bool) {
	w.t.Helper()
	for name, state := range names {
		setSuspension(w.t, w.f.app, w.actors[name], state[0], state[1])
	}
}

func (w *suspensionWorld) phase(t *testing.T, label string, baseline suspensionSnapshot, suspended map[string]bool) {
	t.Helper()
	got := w.snapshot()
	for _, viewer := range suspensionViewers {
		t.Run(label+"/"+viewer, func(t *testing.T) {
			w.compare(t, viewer, baseline, got, suspended)
		})
	}
}

func TestSuspensionTruthTable(t *testing.T) {
	w := newSuspensionWorld(t)
	baseline := w.snapshot()
	b, r := map[string]bool{"b": true}, map[string]bool{"r": true}
	for _, viewer := range []string{"a", "c", "d", "anon"} {
		w.requireObservable(baseline, viewer, b, "trails", "lists", "summit_logs", "comments", "trail_like", "profile_feed", "follows", "waypoints")
		w.requireObservable(baseline, viewer, r, "trails", "lists", "summit_logs", "comments", "trail_like", "profile_feed")
	}
	w.requireObservable(baseline, "d", b, "trail_share", "list_share")
	w.requireObservable(baseline, "linkb", b, "trails", "waypoints")
	w.requireObservable(baseline, "b", b, "trails", "lists", "summit_logs", "comments", "trail_like", "follows")
	for _, surface := range suspensionSurfaces {
		for _, viewer := range suspensionViewers {
			if viewer != "linkb" && viewer != "linkc" && len(baseline.lists[viewer][surface].keys) == 0 && surface != "trail_share" && surface != "list_share" {
				t.Fatalf("%s sees nothing on %s before the suspension", viewer, surface)
			}
		}
	}

	t.Run("a local author is suspended", func(t *testing.T) {
		w.set(map[string][2]bool{"b": {true, false}})
		w.phase(t, "suspended_at", baseline, b)
		w.set(map[string][2]bool{"b": {false, false}})
		w.phase(t, "lifted", baseline, nil)
	})

	t.Run("a remote author is suspended by its origin", func(t *testing.T) {
		w.set(map[string][2]bool{"r": {false, true}})
		w.phase(t, "origin_suspended", baseline, r)
		w.set(map[string][2]bool{"r": {false, false}})
		w.phase(t, "lifted", baseline, nil)
	})

	t.Run("either side hides while it holds", func(t *testing.T) {
		w.set(map[string][2]bool{"b": {true, true}})
		w.phase(t, "both", baseline, b)
		w.set(map[string][2]bool{"b": {false, true}})
		w.phase(t, "local side lifted", baseline, b)
		w.set(map[string][2]bool{"b": {false, false}})
		w.phase(t, "origin side lifted", baseline, nil)

		w.set(map[string][2]bool{"b": {true, true}})
		w.set(map[string][2]bool{"b": {true, false}})
		w.phase(t, "origin side lifted first", baseline, b)
		w.set(map[string][2]bool{"b": {false, false}})
		w.phase(t, "local side lifted last", baseline, nil)
	})

	t.Run("two authors at once", func(t *testing.T) {
		both := map[string]bool{"b": true, "r": true}
		w.set(map[string][2]bool{"b": {true, false}, "r": {false, true}})
		w.phase(t, "b and r", baseline, both)
		w.set(map[string][2]bool{"b": {false, false}})
		w.phase(t, "only r", baseline, r)
		w.set(map[string][2]bool{"r": {false, false}})
		w.phase(t, "lifted", baseline, nil)
	})

	t.Run("a block parameter does not reveal a suspended author", func(t *testing.T) {
		setSuspension(t, w.f.app, w.actors["b"], true, false)
		defer setSuspension(t, w.f.app, w.actors["b"], false, false)
		for _, viewer := range []string{"a", "c", "anon"} {
			for _, surface := range []string{"trails", "lists", "summit_logs", "comments"} {
				path := "/api/collections/" + surface + "/records?perPage=500&show_blocked=" + w.actors["b"].Id
				items, _ := w.api.items(w.path(viewer, path), w.tokens[viewer])
				for _, item := range items {
					if w.hiddenBy(surface, fmt.Sprint(item["id"]), map[string]bool{"b": true}) {
						t.Errorf("%s still lists %s %v with show_blocked", viewer, surface, item["id"])
					}
				}
			}
		}
	})

	t.Run("feed rows lose the item of a hidden author", func(t *testing.T) {
		a := w.actors["a"]
		for _, row := range []struct{ kind, item string }{
			{"trail", w.trails["a"].Id}, {"trail", w.trails["b"].Id}, {"trail", w.trails["r"].Id}, {"list", w.lists["b"].Id},
		} {
			w.f.save("feed", map[string]any{"actor": a.Id, "type": row.kind, "item": row.item})
		}
		withItem := func() []string {
			items, _ := w.api.items("/api/collections/feed/records?perPage=100&expand=item", w.tokens["a"])
			var out []string
			for _, item := range items {
				if expand, ok := item["expand"].(map[string]any); ok && expand["item"] != nil {
					out = append(out, fmt.Sprint(item["item"]))
				}
			}
			sort.Strings(out)
			return out
		}
		all := []string{w.trails["a"].Id, w.trails["b"].Id, w.trails["r"].Id, w.lists["b"].Id}
		sort.Strings(all)
		if got := withItem(); !slices.Equal(got, all) {
			t.Fatalf("the feed carries %v, want %v", got, all)
		}
		setSuspension(t, w.f.app, w.actors["b"], true, false)
		setSuspension(t, w.f.app, w.actors["r"], false, true)
		want := []string{w.trails["a"].Id}
		if got := withItem(); !slices.Equal(got, want) {
			t.Errorf("the feed of a carries %v while b and r are suspended, want %v", got, want)
		}
		setSuspension(t, w.f.app, w.actors["b"], false, false)
		setSuspension(t, w.f.app, w.actors["r"], false, false)
		if got := withItem(); !slices.Equal(got, all) {
			t.Errorf("the feed of a carries %v after the lift, want %v", got, all)
		}
	})

	t.Run("expanded children", func(t *testing.T) {
		list, trail := w.lists["c"], w.trails["c"]
		listPath := "/api/collections/lists/records/" + list.Id + "?expand=trails"
		trailPath := "/api/collections/trails/records/" + trail.Id + "?expand=summit_logs_via_trail,comments_via_trail"
		expanded := func(viewer string) map[string][]string {
			out := map[string][]string{"trails": w.api.expanded(w.path(viewer, listPath), w.tokens[viewer], "trails")}
			for _, field := range []string{"summit_logs_via_trail", "comments_via_trail"} {
				out[field] = w.api.expanded(w.path(viewer, trailPath), w.tokens[viewer], field)
			}
			return out
		}
		before := map[string]map[string][]string{}
		for _, viewer := range suspensionViewers {
			before[viewer] = expanded(viewer)
			if len(before[viewer]["trails"]) < 3 || len(before[viewer]["summit_logs_via_trail"]) < 4 || len(before[viewer]["comments_via_trail"]) < 4 {
				t.Fatalf("%s expands %v before the suspension", viewer, before[viewer])
			}
		}

		setSuspension(t, w.f.app, w.actors["b"], true, false)
		setSuspension(t, w.f.app, w.actors["r"], false, true)
		suspended := map[string]bool{"b": true, "r": true}
		for _, viewer := range suspensionViewers {
			got := expanded(viewer)
			if viewer == "admin" {
				suspended = nil
			}
			wantTrails := slices.DeleteFunc(slices.Clone(before[viewer]["trails"]), func(id string) bool {
				return w.hiddenBy("trails", id, suspended)
			})
			if !sameIDs(got["trails"], wantTrails...) {
				t.Errorf("%s expands the trails of a list to %v, want %v", viewer, got["trails"], wantTrails)
			}
			for field, surface := range map[string]string{"summit_logs_via_trail": "summit_logs", "comments_via_trail": "comments"} {
				want := slices.DeleteFunc(slices.Clone(before[viewer][field]), func(id string) bool {
					return w.hiddenBy(surface, id, suspended)
				})
				if !sameIDs(got[field], want...) {
					t.Errorf("%s expands %s to %v, want %v", viewer, field, got[field], want)
				}
			}
			suspended = map[string]bool{"b": true, "r": true}
		}
		setSuspension(t, w.f.app, w.actors["b"], false, false)
		setSuspension(t, w.f.app, w.actors["r"], false, false)
		for _, viewer := range suspensionViewers {
			got := expanded(viewer)
			for field, ids := range before[viewer] {
				if !sameIDs(got[field], ids...) {
					t.Errorf("%s expands %s to %v after the lift, want %v", viewer, field, got[field], ids)
				}
			}
		}
	})
}

// The route handlers and hooks that other code runs on the same fields read
// them through util; the Go predicate must say the same as the rules.
func TestSuspensionPredicate(t *testing.T) {
	f := newRecordHooksFixture(t)
	actor := f.localActor("p")
	if util.ActorHidden(nil) || util.ActorHidden(actor) {
		t.Fatal("a plain actor is hidden")
	}
	for _, state := range []struct {
		name              string
		suspended, origin bool
	}{{"local side", true, false}, {"origin side", false, true}, {"both", true, true}, {"none", false, false}} {
		setSuspension(t, f.app, actor, state.suspended, state.origin)
		fresh, err := f.app.FindRecordById("activitypub_actors", actor.Id)
		if err != nil {
			t.Fatal(err)
		}
		want := state.suspended || state.origin
		if got := util.ActorHidden(fresh); got != want {
			t.Errorf("%s: ActorHidden = %v, want %v", state.name, got, want)
		}
		if got, err := util.ActorHiddenByID(f.app, actor.Id); err != nil || got != want {
			t.Errorf("%s: ActorHiddenByID = %v, %v, want %v", state.name, got, err, want)
		}
		if got, err := util.UserSuspended(f.app, actor.GetString("user")); err != nil || got != want {
			t.Errorf("%s: UserSuspended = %v, %v, want %v", state.name, got, err, want)
		}
		var ids []string
		if err := f.app.DB().NewQuery(util.HiddenActorsSQL).Column(&ids); err != nil {
			t.Fatal(err)
		}
		if got := slices.Contains(ids, actor.Id); got != want {
			t.Errorf("%s: HiddenActorsSQL lists the actor = %v, want %v", state.name, got, want)
		}
	}

	for name, id := range map[string]string{"empty": "", "unknown": "zzzzzzzzzzzzzzz"} {
		if got, err := util.ActorHiddenByID(f.app, id); err != nil || got {
			t.Errorf("%s id: ActorHiddenByID = %v, %v, want false", name, got, err)
		}
	}
	for name, id := range map[string]string{"empty": "", "unknown": "zzzzzzzzzzzzzzz"} {
		if got, err := util.UserSuspended(f.app, id); err != nil || got {
			t.Errorf("%s user: UserSuspended = %v, %v, want false", name, got, err)
		}
	}
	// A user without an actor is not suspended.
	user := f.save("users", map[string]any{"email": "bare@example.com", "username": "bare"})
	if _, err := f.app.DB().NewQuery("DELETE FROM activitypub_actors WHERE user = {:id}").Bind(dbx.Params{"id": user.Id}).Execute(); err != nil {
		t.Fatal(err)
	}
	if got, err := util.UserSuspended(f.app, user.Id); err != nil || got {
		t.Errorf("a user without an actor: UserSuspended = %v, %v, want false", got, err)
	}
}

// listPlans runs a records list request as a viewer and returns the query
// plan of every statement that reads a page of rows.
func listPlans(t *testing.T, f *recordHooksFixture, api *blockAPI, table, path, token string) [][]string {
	t.Helper()
	db, ok := f.app.ConcurrentDB().(*dbx.DB)
	if !ok {
		t.Fatalf("the concurrent database is a %T", f.app.ConcurrentDB())
	}
	var statements []string
	db.QueryLogFunc = func(_ context.Context, _ time.Duration, sql string, _ *sql.Rows, _ error) {
		if strings.Contains(sql, "FROM `"+table+"`") && strings.Contains(sql, "LIMIT") && !strings.Contains(sql, "COUNT(") {
			statements = append(statements, sql)
		}
	}
	defer func() { db.QueryLogFunc = nil }()
	api.items(path, token)
	if len(statements) == 0 {
		t.Fatalf("no statement read a page of %s", table)
	}
	var plans [][]string
	for _, statement := range statements {
		var rows []struct {
			Detail string `db:"detail"`
		}
		if err := f.app.DB().NewQuery("EXPLAIN QUERY PLAN " + statement).All(&rows); err != nil {
			t.Fatalf("explain %s: %v", statement, err)
		}
		var plan []string
		for _, row := range rows {
			plan = append(plan, row.Detail)
		}
		plans = append(plans, plan)
	}
	return plans
}

func TestSuspensionQueryPlan(t *testing.T) {
	// The same world on the database before the migration and after it.
	build := func(app *core.BaseApp) (*recordHooksFixture, *blockAPI, map[string]string) {
		f := &recordHooksFixture{t: t, app: app}
		a, b := f.localActor("a"), f.localActor("b")
		for i := 0; i < 5; i++ {
			trail := f.save("trails", map[string]any{"name": fmt.Sprint("t", i), "author": []string{a.Id, b.Id}[i%2], "public": true})
			f.save("summit_logs", map[string]any{"trail": trail.Id, "author": []string{a.Id, b.Id}[i%2], "text": "log"})
		}
		api := newBlockAPI(t, f)
		return f, api, map[string]string{"anon": "", "user": api.token(a)}
	}
	beforeApp := newSchemaAppBefore(t, suspensionMigrationFile)
	beforeF, beforeAPI, beforeTokens := build(beforeApp)
	afterF, afterAPI, afterTokens := build(newRealSchemaApp(t))

	for _, table := range []string{"trails", "summit_logs"} {
		for _, viewer := range []string{"anon", "user"} {
			path := "/api/collections/" + table + "/records?perPage=30&sort=-created"
			before := listPlans(t, beforeF, beforeAPI, table, path, beforeTokens[viewer])
			after := listPlans(t, afterF, afterAPI, table, path, afterTokens[viewer])
			if !reflect.DeepEqual(before, after) {
				t.Errorf("%s as %s: the plan changed\n before %q\n  after %q", table, viewer, before, after)
			}
			for _, plan := range after {
				for _, line := range plan {
					if strings.HasPrefix(line, "SCAN") && !strings.HasPrefix(line, "SCAN "+table) && !strings.Contains(line, "USE TEMP") {
						t.Errorf("%s as %s: %q scans a joined table", table, viewer, line)
					}
					if strings.Contains(line, "SCAN activitypub_actors") || strings.Contains(line, "SCAN "+table+"_author") {
						t.Errorf("%s as %s: %q scans the actors", table, viewer, line)
					}
				}
			}
		}
	}

	t.Run("hidden actors use the partial index", func(t *testing.T) {
		for _, statement := range []string{
			util.HiddenActorsSQL,
			"SELECT id FROM trails WHERE author NOT IN (" + util.HiddenActorsSQL + ")",
		} {
			var rows []struct {
				Detail string `db:"detail"`
			}
			if err := afterF.app.DB().NewQuery("EXPLAIN QUERY PLAN " + statement).All(&rows); err != nil {
				t.Fatal(err)
			}
			found := false
			for _, row := range rows {
				found = found || strings.Contains(row.Detail, "idx_activitypub_actors_hidden")
			}
			if !found {
				t.Errorf("%s\n does not use the partial index: %v", statement, rows)
			}
		}
	})
}

func TestSuspensionStateIsPrivate(t *testing.T) {
	w := newSuspensionWorld(t)
	b, r := w.actors["b"], w.actors["r"]
	setSuspension(t, w.f.app, b, true, false)
	setSuspension(t, w.f.app, r, false, true)

	actorBody := func(actor *core.Record, token string) string {
		t.Helper()
		status, body := w.api.do(http.MethodGet, "/api/collections/activitypub_actors/records/"+actor.Id, token, nil)
		if status != http.StatusOK {
			t.Fatalf("GET actor %s = %d: %s", actor.Id, status, body)
		}
		return string(body)
	}
	for _, viewer := range []string{"a", "b", "anon"} {
		for _, actor := range []*core.Record{b, r} {
			body := actorBody(actor, w.tokens[viewer])
			if !strings.Contains(body, actor.Id) || strings.Contains(body, "suspended_at") || strings.Contains(body, "origin_suspended") {
				t.Errorf("%s reads the actor as %s", viewer, body)
			}
		}
	}
	if body := actorBody(b, w.tokens["admin"]); !strings.Contains(body, `"suspended_at":"`) || strings.Contains(body, `"suspended_at":""`) ||
		!strings.Contains(body, `"origin_suspended":false`) {
		t.Errorf("the superuser reads %s, want both fields with the suspension time set", body)
	}
	if body := actorBody(r, w.tokens["admin"]); !strings.Contains(body, `"origin_suspended":true`) {
		t.Errorf("the superuser reads %s, want origin_suspended true", body)
	}

	filters := []string{
		"/api/collections/activitypub_actors/records?filter=suspended_at!=''",
		"/api/collections/activitypub_actors/records?filter=origin_suspended=true",
		"/api/collections/activitypub_actors/records?sort=-suspended_at",
		"/api/collections/activitypub_actors/records?sort=origin_suspended",
		"/api/collections/trails/records?filter=author.suspended_at!=''",
		"/api/collections/trails/records?filter=author.origin_suspended=true",
		"/api/collections/comments/records?filter=trail.author.suspended_at!=''",
		"/api/collections/follows/records?filter=followee.origin_suspended=true",
	}
	for _, viewer := range []string{"a", "b", "anon"} {
		for _, path := range filters {
			if status := w.api.status(http.MethodGet, strings.NewReplacer("'", "%27", "!", "%21").Replace(path), w.tokens[viewer], nil); status != http.StatusBadRequest {
				t.Errorf("%s asks %s = %d, want 400", viewer, path, status)
			}
		}
	}
	for _, path := range filters[:2] {
		status, body := w.api.do(http.MethodGet, strings.NewReplacer("'", "%27", "!", "%21").Replace(path), w.tokens["admin"], nil)
		if status != http.StatusOK {
			t.Errorf("the superuser asks %s = %d: %s", path, status, body)
		}
	}

	// Nobody but a superuser writes the state, not even the actor's owner.
	for _, viewer := range []string{"a", "b", "anon"} {
		for _, body := range []map[string]any{{"suspended_at": ""}, {"origin_suspended": false}} {
			if status := w.api.status(http.MethodPatch, "/api/collections/activitypub_actors/records/"+b.Id, w.tokens[viewer], body); status < 400 {
				t.Errorf("%s patches the actor with %v = %d", viewer, body, status)
			}
		}
		create := map[string]any{"preferred_username": "x" + viewer, "iri": "https://remote.example/users/x" + viewer, "suspended_at": "2026-01-01 00:00:00.000Z"}
		if status := w.api.status(http.MethodPost, "/api/collections/activitypub_actors/records", w.tokens[viewer], create); status < 400 {
			t.Errorf("%s creates an actor with the state = %d", viewer, status)
		}
	}
	if !util.ActorHidden(mustActor(t, w.f.app, b.Id)) || !util.ActorHidden(mustActor(t, w.f.app, r.Id)) {
		t.Error("a refused write lifted a suspension")
	}

	// The hand-made actors lack the required fields a valid update needs.
	c := w.actors["c"]
	c.Set("username", "c")
	c.Set("inbox", "https://example.com/inbox/c")
	c.Set("public_key", "key")
	if err := w.f.app.SaveNoValidate(c); err != nil {
		t.Fatal(err)
	}
	path := "/api/collections/activitypub_actors/records/" + c.Id
	if status, body := w.api.do(http.MethodPatch, path, w.tokens["admin"], map[string]any{"suspended_at": "2026-01-01 00:00:00.000Z"}); status != http.StatusOK {
		t.Fatalf("the superuser suspends = %d: %s", status, body)
	}
	if !util.ActorHidden(mustActor(t, w.f.app, c.Id)) {
		t.Error("the superuser's write did not suspend the actor")
	}
	if status, body := w.api.do(http.MethodPatch, path, w.tokens["admin"], map[string]any{"suspended_at": "", "origin_suspended": true}); status != http.StatusOK {
		t.Fatalf("the superuser sets the origin side = %d: %s", status, body)
	}
	if got := mustActor(t, w.f.app, c.Id); got.GetBool("origin_suspended") != true || !got.GetDateTime("suspended_at").IsZero() {
		t.Errorf("after the second write: suspended_at %v, origin_suspended %v", got.GetDateTime("suspended_at"), got.GetBool("origin_suspended"))
	}
}

func mustActor(t *testing.T, app core.App, id string) *core.Record {
	t.Helper()
	actor, err := app.FindRecordById("activitypub_actors", id)
	if err != nil {
		t.Fatal(err)
	}
	return actor
}
