package main

import (
	"encoding/json"
	"errors"
	"net/http"
	"regexp"
	"strings"
	"sync/atomic"
	"testing"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/security"
)

// sideWorld is three local actors with the relations a block has to clean up.
type sideWorld struct {
	t       *testing.T
	f       *recordHooksFixture
	a, b, c *core.Record
}

func (w *sideWorld) count(query string, params dbx.Params) int {
	w.t.Helper()
	var n int
	if err := w.f.app.DB().NewQuery(query).Bind(params).Row(&n); err != nil {
		w.t.Fatal(err)
	}
	return n
}

// blob returns the cached list of blocked actors of the actor's user.
func (w *sideWorld) blob(actor *core.Record) string {
	w.t.Helper()
	var blob string
	err := w.f.app.DB().NewQuery("SELECT actors FROM user_blocked_actors WHERE user = {:u}").
		Bind(dbx.Params{"u": actor.GetString("user")}).Row(&blob)
	if err != nil && !strings.Contains(err.Error(), "no rows") {
		w.t.Fatal(err)
	}
	return blob
}

// postBlock creates a block through the records API and returns the status and
// the code of the error on the blocked field, if any.
func postBlock(api *blockAPI, token string, blocker, blocked *core.Record) (int, string) {
	api.t.Helper()
	status, raw := api.do(http.MethodPost, "/api/collections/blocks/records", token,
		map[string]string{"blocker": blocker.Id, "blocked": blocked.Id})
	var body struct {
		Data struct {
			Blocked struct {
				Code string `json:"code"`
			} `json:"blocked"`
		} `json:"data"`
	}
	_ = json.Unmarshal(raw, &body)
	return status, body.Data.Blocked.Code
}

func (w *sideWorld) follow(follower, followee *core.Record, status string) *core.Record {
	return w.f.save("follows", map[string]any{"follower": follower.Id, "followee": followee.Id, "status": status})
}

func (w *sideWorld) notify(recipient, author *core.Record) {
	w.f.save("notifications", map[string]any{"recipient": recipient.Id, "author": author.Id, "type": "trail_like", "seen": false})
}

// feedRow inserts a feed row of the actor's feed with raw SQL, so type and item
// can carry the JSON quotes some rows have.
func (w *sideWorld) feedRow(actor *core.Record, typ, item string) {
	w.t.Helper()
	_, err := w.f.app.DB().NewQuery(`INSERT INTO feed (id, actor, type, item) VALUES ({:id}, {:a}, {:t}, {:i})`).
		Bind(dbx.Params{"id": security.RandomStringWithAlphabet(core.DefaultIdLength, core.DefaultIdAlphabet),
			"a": actor.Id, "t": typ, "i": item}).Execute()
	if err != nil {
		w.t.Fatal(err)
	}
}

func (w *sideWorld) feedCount(actor *core.Record) int {
	return w.count("SELECT COUNT(*) FROM feed WHERE actor = {:a}", dbx.Params{"a": actor.Id})
}

func newSideWorld(t *testing.T) *sideWorld {
	f := newRecordHooksFixture(t)
	return &sideWorld{t: t, f: f, a: f.localActor("a"), b: f.localActor("b"), c: f.localActor("c")}
}

func TestBlockSideEffects(t *testing.T) {
	w := newSideWorld(t)
	f, a, b, c := w.f, w.a, w.b, w.c

	w.follow(a, b, "accepted")
	w.follow(b, a, "pending")
	w.follow(a, c, "accepted")

	ta := f.save("trails", map[string]any{"name": "ta", "author": a.Id, "public": true})
	tb := f.save("trails", map[string]any{"name": "tb", "author": b.Id, "public": true})
	tc := f.save("trails", map[string]any{"name": "tc", "author": c.Id, "public": true})
	la := f.save("lists", map[string]any{"name": "la", "author": a.Id, "public": true, "trails": []string{tb.Id, ta.Id}})
	lb := f.save("lists", map[string]any{"name": "lb", "author": b.Id, "public": true})
	lc := f.save("lists", map[string]any{"name": "lc", "author": c.Id, "public": true})
	sb := f.save("summit_logs", map[string]any{"trail": ta.Id, "author": b.Id, "text": "by b"})
	cb := f.save("comments", map[string]any{"trail": ta.Id, "author": b.Id, "text": "by b"})
	lk := f.save("trail_like", map[string]any{"trail": ta.Id, "actor": b.Id})

	f.save("trail_share", map[string]any{"trail": ta.Id, "actor": b.Id, "permission": "view"})
	f.save("trail_share", map[string]any{"trail": tb.Id, "actor": a.Id, "permission": "view"})
	keepTrailShare := f.save("trail_share", map[string]any{"trail": ta.Id, "actor": c.Id, "permission": "view"})
	f.save("list_share", map[string]any{"list": la.Id, "actor": b.Id, "permission": "view"})
	f.save("list_share", map[string]any{"list": lb.Id, "actor": a.Id, "permission": "view"})
	keepListShare := f.save("list_share", map[string]any{"list": la.Id, "actor": c.Id, "permission": "view"})

	w.notify(a, b)
	w.notify(a, b)
	w.notify(a, c)
	w.notify(b, a)

	w.feedRow(a, "trail", tb.Id)
	w.feedRow(a, "list", lb.Id)
	w.feedRow(a, "summit_log", sb.Id)
	w.feedRow(a, "trail", tc.Id)
	w.feedRow(a, `"trail"`, `"`+tb.Id+`"`)
	w.feedRow(a, "list", lc.Id)
	w.feedRow(b, "trail", ta.Id)

	api := newBlockAPI(t, f)
	var shareDeletes atomic.Int32
	f.app.OnRecordAfterDeleteSuccess("trail_share", "list_share").BindFunc(func(e *core.RecordEvent) error {
		shareDeletes.Add(1)
		return e.Next()
	})

	if status, code := postBlock(api, api.token(a), a, b); status != http.StatusOK {
		t.Fatalf("a blocks b = %d %s", status, code)
	}

	pair := dbx.Params{"a": a.Id, "b": b.Id}
	if n := w.count("SELECT COUNT(*) FROM follows WHERE (follower = {:a} AND followee = {:b}) OR (follower = {:b} AND followee = {:a})", pair); n != 0 {
		t.Errorf("follows between a and b = %d, want 0", n)
	}
	if n := w.count("SELECT COUNT(*) FROM follows WHERE follower = {:a} AND followee = {:c}", dbx.Params{"a": a.Id, "c": c.Id}); n != 1 {
		t.Errorf("follow a to c = %d, want kept", n)
	}
	if n := w.count("SELECT COUNT(*) FROM trail_share", nil); n != 1 {
		t.Errorf("trail_share rows = %d, want only a's share to c", n)
	}
	if n := w.count("SELECT COUNT(*) FROM list_share", nil); n != 1 {
		t.Errorf("list_share rows = %d, want only a's share to c", n)
	}
	for _, share := range []*core.Record{keepTrailShare, keepListShare} {
		if _, err := f.app.FindRecordById(share.Collection().Name, share.Id); err != nil {
			t.Errorf("share to c was removed: %v", err)
		}
	}
	if got := shareDeletes.Load(); got != 4 {
		t.Errorf("share deletions seen by the delete hooks = %d, want 4", got)
	}

	if n := w.count("SELECT COUNT(*) FROM notifications WHERE recipient = {:a} AND author = {:b}", pair); n != 0 {
		t.Errorf("notifications a received from b = %d, want 0", n)
	}
	if n := w.count("SELECT COUNT(*) FROM notifications", nil); n != 2 {
		t.Errorf("notifications left = %d, want the one from c and the one b received", n)
	}

	if n := w.count("SELECT COUNT(*) FROM feed WHERE actor = {:a} AND TRIM(item, '\"') IN ({:t}, {:l}, {:s})",
		dbx.Params{"a": a.Id, "t": tb.Id, "l": lb.Id, "s": sb.Id}); n != 0 {
		t.Errorf("feed rows of a for b's items = %d, want 0", n)
	}
	if n := w.feedCount(a); n != 2 {
		t.Errorf("feed rows of a = %d, want the rows for c's trail and list", n)
	}
	if n := w.feedCount(b); n != 1 {
		t.Errorf("feed rows of b = %d, want 1", n)
	}

	for _, check := range []struct {
		name  string
		query string
		want  int
	}{
		{"b's trails", "SELECT COUNT(*) FROM trails WHERE author = {:b}", 1},
		{"b's lists", "SELECT COUNT(*) FROM lists WHERE author = {:b}", 1},
		{"b's comments", "SELECT COUNT(*) FROM comments WHERE author = {:b}", 1},
		{"b's likes", "SELECT COUNT(*) FROM trail_like WHERE actor = {:b}", 1},
		{"b's summit logs", "SELECT COUNT(*) FROM summit_logs WHERE author = {:b}", 1},
	} {
		if n := w.count(check.query, pair); n != check.want {
			t.Errorf("%s = %d, want %d", check.name, n, check.want)
		}
	}
	_ = cb
	_ = lk
	list, err := f.app.FindRecordById("lists", la.Id)
	if err != nil {
		t.Fatal(err)
	}
	if got := list.GetStringSlice("trails"); len(got) != 2 || got[0] != tb.Id {
		t.Errorf("a's list trails = %v, want b's trail kept", got)
	}

	if got := w.blob(a); got != b.Id {
		t.Errorf("a's blob = %q, want %q", got, b.Id)
	}
}

func TestBlockNothingToClean(t *testing.T) {
	w := newSideWorld(t)
	api := newBlockAPI(t, w.f)
	if status, code := postBlock(api, api.token(w.a), w.a, w.c); status != http.StatusOK {
		t.Fatalf("a blocks c = %d %s", status, code)
	}
	if got := w.blob(w.a); got != w.c.Id {
		t.Errorf("a's blob = %q, want %q", got, w.c.Id)
	}
}

func TestBlockValidation(t *testing.T) {
	w := newSideWorld(t)
	instance := w.f.save("activitypub_actors", map[string]any{"preferred_username": "instance",
		"iri": "https://remote.example/actor", "is_local": false, "actor_type": "instance"})
	api := newBlockAPI(t, w.f)
	token := api.token(w.a)

	if status, code := postBlock(api, token, w.a, w.a); status != http.StatusBadRequest || code != "block_self" {
		t.Errorf("self block = %d %q, want 400 block_self", status, code)
	}
	if status, code := postBlock(api, token, w.a, instance); status != http.StatusBadRequest || code != "block_instance_actor" {
		t.Errorf("instance block = %d %q, want 400 block_instance_actor", status, code)
	}
	if api.countBlocks() != 0 || w.blob(w.a) != "" {
		t.Fatalf("a refusal left %d blocks and blob %q", api.countBlocks(), w.blob(w.a))
	}

	if status, code := postBlock(api, token, w.a, w.b); status != http.StatusOK {
		t.Fatalf("a blocks b = %d %s", status, code)
	}
	if status, _ := postBlock(api, token, w.a, w.b); status != http.StatusBadRequest {
		t.Errorf("duplicate block = %d, want 400", status)
	}
	if api.countBlocks() != 1 || w.blob(w.a) != w.b.Id {
		t.Errorf("after a duplicate: %d blocks, blob %q, want 1 and %q", api.countBlocks(), w.blob(w.a), w.b.Id)
	}
}

func TestBlockCap(t *testing.T) {
	w := newSideWorld(t)
	api := newBlockAPI(t, w.f)
	token := api.token(w.a)
	shape := regexp.MustCompile(`^[a-z0-9]{15}$`)

	err := w.f.app.RunInTransaction(func(tx core.App) error {
		for i := 0; i < 1999; i++ {
			blocked := security.RandomStringWithAlphabet(core.DefaultIdLength, core.DefaultIdAlphabet)
			if !shape.MatchString(blocked) {
				t.Fatalf("generated id %q has the wrong shape", blocked)
			}
			_, err := tx.DB().NewQuery("INSERT INTO blocks (id, blocker, blocked) VALUES ({:id}, {:a}, {:b})").
				Bind(dbx.Params{"id": security.RandomStringWithAlphabet(core.DefaultIdLength, core.DefaultIdAlphabet),
					"a": w.a.Id, "b": blocked}).Execute()
			if err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}

	if status, code := postBlock(api, token, w.a, w.b); status != http.StatusOK {
		t.Fatalf("2000th block = %d %s, want 200", status, code)
	}
	if got := w.blob(w.a); len(got) != 31999 {
		t.Errorf("blob length = %d, want 31999", len(got))
	}
	if status, code := postBlock(api, token, w.a, w.c); status != http.StatusBadRequest || code != "block_limit" {
		t.Errorf("2001st block = %d %q, want 400 block_limit", status, code)
	}
	if api.countBlocks() != 2000 {
		t.Errorf("blocks = %d, want 2000", api.countBlocks())
	}

	if status := api.unblock(token, w.a, w.b); status != http.StatusNoContent {
		t.Fatalf("unblock = %d", status)
	}
	if status, code := postBlock(api, token, w.a, w.c); status != http.StatusOK {
		t.Errorf("block after an unblock = %d %s, want 200", status, code)
	}
}

func TestBlockAtomic(t *testing.T) {
	w := newSideWorld(t)
	f, a, b := w.f, w.a, w.b
	w.follow(a, b, "accepted")
	tb := f.save("trails", map[string]any{"name": "tb", "author": b.Id, "public": true})
	f.save("trail_share", map[string]any{"trail": tb.Id, "actor": a.Id, "permission": "view"})
	w.notify(a, b)
	w.feedRow(a, "trail", tb.Id)

	api := newBlockAPI(t, f)
	f.app.OnRecordDelete("trail_share").BindFunc(func(e *core.RecordEvent) error {
		return errors.New("share removal failed")
	})

	status, _ := postBlock(api, api.token(a), a, b)
	if status >= 200 && status < 300 {
		t.Fatalf("block answered %d although a side effect failed", status)
	}
	if api.countBlocks() != 0 {
		t.Errorf("blocks = %d, want none", api.countBlocks())
	}
	for _, check := range []struct{ name, query string }{
		{"follows", "SELECT COUNT(*) FROM follows"},
		{"trail_share", "SELECT COUNT(*) FROM trail_share"},
		{"notifications", "SELECT COUNT(*) FROM notifications"},
		{"feed", "SELECT COUNT(*) FROM feed"},
	} {
		if n := w.count(check.query, nil); n != 1 {
			t.Errorf("%s rows = %d, want 1 (unchanged)", check.name, n)
		}
	}
	if got := w.blob(a); got != "" {
		t.Errorf("blob = %q, want empty", got)
	}
}

func TestBlockAgainAfterUnblock(t *testing.T) {
	w := newSideWorld(t)
	api := newBlockAPI(t, w.f)
	token := api.token(w.a)

	if status, code := postBlock(api, token, w.a, w.b); status != http.StatusOK {
		t.Fatalf("block = %d %s", status, code)
	}
	if status := api.unblock(token, w.a, w.b); status != http.StatusNoContent {
		t.Fatalf("unblock = %d", status)
	}
	if got := w.blob(w.a); got != "" {
		t.Fatalf("blob after unblock = %q, want empty", got)
	}

	w.follow(w.a, w.b, "accepted")
	if status, code := postBlock(api, token, w.a, w.b); status != http.StatusOK {
		t.Fatalf("second block = %d %s", status, code)
	}
	if n := w.count("SELECT COUNT(*) FROM follows", nil); n != 0 {
		t.Errorf("follows after the second block = %d, want 0", n)
	}
	if got := w.blob(w.a); got != w.b.Id {
		t.Errorf("blob = %q, want %q", got, w.b.Id)
	}
}
