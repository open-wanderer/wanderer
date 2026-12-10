package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"sort"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"pocketbase/federation"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// interactionWorld is three local accounts created through the user hook, so
// they have real actors, inboxes and settings rows, plus a counter of the mail
// the notification code tries to send.
type interactionWorld struct {
	t       *testing.T
	f       *recordHooksFixture
	api     *blockAPI
	a, b, c *core.Record
	mails   atomic.Int32
}

func newInteractionWorld(t *testing.T) *interactionWorld {
	t.Helper()
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", "fde406459dc1f6ca6f348e1f44a9a2af")
	f := newRecordHooksFixture(t)
	api := newBlockAPI(t, f)
	w := &interactionWorld{t: t, f: f, api: api}
	f.app.OnMailerSend().BindFunc(func(e *core.MailerEvent) error {
		w.mails.Add(1)
		return nil
	})
	w.a, w.b, w.c = w.account("a"), w.account("b"), w.account("c")
	return w
}

func (w *interactionWorld) account(name string) *core.Record {
	w.t.Helper()
	user := w.f.save("users", map[string]any{"email": name + "@example.com", "username": name,
		"password": "test-password", "verified": true})
	actor, err := w.f.app.FindFirstRecordByData("activitypub_actors", "user", user.Id)
	if err != nil {
		w.t.Fatal(err)
	}
	settings, err := w.f.app.FindFirstRecordByData("settings", "user", user.Id)
	if err != nil {
		w.t.Fatal(err)
	}
	settings.Set("notifications", map[string]any{})
	if err := w.f.app.SaveNoValidate(settings); err != nil {
		w.t.Fatal(err)
	}
	return actor
}

func (w *interactionWorld) settle() {
	w.t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := federation.WaitForDeliveries(ctx); err != nil {
		w.t.Fatal(err)
	}
}

func (w *interactionWorld) notifications(recipient *core.Record) int {
	w.t.Helper()
	var n int
	err := w.f.app.DB().NewQuery("SELECT COUNT(*) FROM notifications WHERE recipient = {:r}").
		Bind(dbx.Params{"r": recipient.Id}).Row(&n)
	if err != nil {
		w.t.Fatal(err)
	}
	return n
}

func (w *interactionWorld) activities(typ string) int {
	w.t.Helper()
	var n int
	err := w.f.app.DB().NewQuery("SELECT COUNT(*) FROM activitypub_activities WHERE type = {:t}").
		Bind(dbx.Params{"t": typ}).Row(&n)
	if err != nil {
		w.t.Fatal(err)
	}
	return n
}

func (w *interactionWorld) trail(author *core.Record, name string) *core.Record {
	return w.f.save("trails", map[string]any{"name": name, "author": author.Id, "public": true})
}

func (w *interactionWorld) follows(follower, followee *core.Record) []*core.Record {
	w.t.Helper()
	rows, err := w.f.app.FindRecordsByFilter("follows", "follower = {:a} && followee = {:b}", "", -1, 0,
		dbx.Params{"a": follower.Id, "b": followee.Id})
	if err != nil {
		w.t.Fatal(err)
	}
	return rows
}

// shape is the sorted key set of a JSON object, which is what a client could
// compare between a blocked and an unblocked request.
func interactionShape(t *testing.T, raw []byte) string {
	t.Helper()
	var body map[string]json.RawMessage
	if err := json.Unmarshal(raw, &body); err != nil {
		t.Fatalf("response is not a JSON object: %s", raw)
	}
	keys := make([]string, 0, len(body))
	for key := range body {
		keys = append(keys, key)
	}
	sort.Strings(keys)
	return strings.Join(keys, ",")
}

type interactionResult struct {
	status int
	shape  string
}

// interactionRound lets the actor reach the target in every way the blocked
// user can: comment, like, summit log and share on the target's content, and a
// comment that mentions the target. Each round uses fresh trails so repeated
// rounds do not collide on unique relations.
func (w *interactionWorld) interactionRound(actor, target *core.Record, label string) map[string]interactionResult {
	w.t.Helper()
	targetTrail := w.trail(target, label+" target")
	ownTrail := w.trail(actor, label+" own")
	token := w.api.token(actor)
	mention := fmt.Sprintf(`<p><a class="mention" href="%s">@%s</a> hello</p>`, target.GetString("iri"), target.GetString("preferred_username"))
	requests := []struct {
		name, path string
		body       map[string]any
	}{
		{"comment", "/api/collections/comments/records", map[string]any{"trail": targetTrail.Id, "author": actor.Id, "text": "<p>nice</p>"}},
		{"like", "/api/collections/trail_like/records", map[string]any{"trail": targetTrail.Id, "actor": actor.Id}},
		{"summit_log", "/api/collections/summit_logs/records", map[string]any{"trail": targetTrail.Id, "author": actor.Id, "text": "<p>done</p>", "date": "2026-01-01 00:00:00.000Z"}},
		{"share", "/api/collections/trail_share/records", map[string]any{"trail": ownTrail.Id, "actor": target.Id, "permission": "view"}},
		{"mention in comment", "/api/collections/comments/records", map[string]any{"trail": ownTrail.Id, "author": actor.Id, "text": mention}},
		{"mention in trail", "/api/collections/trails/records", map[string]any{"name": label + " mention", "author": actor.Id, "public": true, "description": mention}},
	}
	results := map[string]interactionResult{}
	for _, request := range requests {
		status, raw := w.api.do(http.MethodPost, request.path, token, request.body)
		result := interactionResult{status: status}
		if status == http.StatusOK {
			result.shape = interactionShape(w.t, raw)
		} else {
			result.shape = string(raw)
		}
		results[request.name] = result
	}
	w.settle()
	return results
}

func TestBlockSilencesNotifications(t *testing.T) {
	w := newInteractionWorld(t)
	a, b, c := w.a, w.b, w.c

	// Baseline before any block: what c's five actions produce for a.
	notificationsBefore, mailsBefore := w.notifications(a), w.mails.Load()
	control := w.interactionRound(c, a, "control")
	baselineNotifications := w.notifications(a) - notificationsBefore
	baselineMails := int(w.mails.Load() - mailsBefore)
	for name, result := range control {
		if result.status != http.StatusOK {
			t.Fatalf("control %s answered %d: %s", name, result.status, result.shape)
		}
	}
	if baselineNotifications == 0 || baselineMails == 0 {
		t.Fatalf("the harness sees no notifications for an unblocked user: rows=%d mails=%d",
			baselineNotifications, baselineMails)
	}

	// The same for a mention of b by a, measured for the blocker's side.
	mentionOfB := func(name string) map[string]any {
		return map[string]any{"name": name, "author": a.Id, "public": true,
			"description": fmt.Sprintf(`<p><a class="mention" href="%s">@b</a></p>`, b.GetString("iri"))}
	}
	bBefore := w.notifications(b)
	if status := w.api.status(http.MethodPost, "/api/collections/trails/records", w.api.token(a), mentionOfB("mention control")); status != http.StatusOK {
		t.Fatalf("mention control answered %d", status)
	}
	w.settle()
	if w.notifications(b) == bBefore {
		t.Fatal("a's mention of b notified nobody before the block")
	}

	if status := w.api.block(w.api.token(a), a, b); status != http.StatusOK {
		t.Fatalf("block answered %d", status)
	}

	// The blocked user's actions answer like the unblocked user's and reach
	// nobody.
	notificationsBefore, mailsBefore = w.notifications(a), w.mails.Load()
	blocked := w.interactionRound(b, a, "blocked")
	for name, result := range blocked {
		if result.status != http.StatusOK {
			t.Errorf("blocked %s answered %d: %s", name, result.status, result.shape)
		}
		if result != control[name] {
			t.Errorf("blocked %s answered %+v, an unblocked user gets %+v", name, result, control[name])
		}
	}
	if got := w.notifications(a) - notificationsBefore; got != 0 {
		t.Errorf("the blocker received %d notifications from the blocked user", got)
	}
	if got := w.mails.Load() - mailsBefore; got != 0 {
		t.Errorf("the blocker received %d mails from the blocked user", got)
	}

	// A third user still reaches the blocker exactly as before.
	notificationsBefore, mailsBefore = w.notifications(a), w.mails.Load()
	w.interactionRound(c, a, "third")
	if got := w.notifications(a) - notificationsBefore; got != baselineNotifications {
		t.Errorf("the third user caused %d notifications, %d before the block", got, baselineNotifications)
	}
	if got := int(w.mails.Load() - mailsBefore); got != baselineMails {
		t.Errorf("the third user caused %d mails, %d before the block", got, baselineMails)
	}

	// The blocker's mention of the blocked user notifies nobody either.
	bBefore, mailsBefore = w.notifications(b), w.mails.Load()
	if status := w.api.status(http.MethodPost, "/api/collections/trails/records", w.api.token(a), mentionOfB("mention blocked")); status != http.StatusOK {
		t.Fatalf("mention by the blocker answered %d", status)
	}
	w.settle()
	if got := w.notifications(b) - bBefore; got != 0 {
		t.Errorf("the blocked user received %d notifications from the blocker's mention", got)
	}
	if got := w.mails.Load() - mailsBefore; got != 0 {
		t.Errorf("the blocked user received %d mails from the blocker's mention", got)
	}
}

func TestBlockFollowHeld(t *testing.T) {
	w := newInteractionWorld(t)
	a, b := w.a, w.b
	if status := w.api.block(w.api.token(a), a, b); status != http.StatusOK {
		t.Fatalf("block answered %d", status)
	}
	followsBefore, notificationsBefore := w.activities("Follow"), w.notifications(a)

	status, raw := w.api.do(http.MethodPost, "/api/collections/follows/records", w.api.token(b),
		map[string]any{"follower": b.Id, "followee": a.Id, "status": "accepted"})
	if status != http.StatusOK {
		t.Fatalf("follow by the blocked user answered %d: %s", status, raw)
	}
	w.settle()
	rows := w.follows(b, a)
	if len(rows) != 1 || rows[0].GetString("status") != "pending" {
		t.Fatalf("stored follow = %d rows, want one pending", len(rows))
	}
	if got := w.activities("Follow"); got != followsBefore {
		t.Errorf("%d Follow activities were stored for a held follow", got-followsBefore)
	}
	if got := w.notifications(a); got != notificationsBefore {
		t.Errorf("the blocker received %d notifications", got-notificationsBefore)
	}

	// The follower cannot promote the request to an accepted follow.
	status, raw = w.api.do(http.MethodPatch, "/api/collections/follows/records/"+rows[0].Id, w.api.token(b),
		map[string]any{"status": "accepted"})
	if status != http.StatusOK {
		t.Fatalf("status update answered %d: %s", status, raw)
	}
	w.settle()
	if rows = w.follows(b, a); len(rows) != 1 || rows[0].GetString("status") != "pending" {
		t.Fatalf("follow after the status update = %d rows with status %q, want pending",
			len(rows), rows[0].GetString("status"))
	}

	// Unblocking does not promote it.
	if status := w.api.unblock(w.api.token(a), a, b); status != http.StatusNoContent {
		t.Fatalf("unblock answered %d", status)
	}
	if rows = w.follows(b, a); len(rows) != 1 || rows[0].GetString("status") != "pending" {
		t.Fatalf("follow after unblock = %d rows, want one pending", len(rows))
	}
}

func TestBlockFollowRefusedForBlocker(t *testing.T) {
	w := newInteractionWorld(t)
	a, b := w.a, w.b
	if status := w.api.block(w.api.token(a), a, b); status != http.StatusOK {
		t.Fatalf("block answered %d", status)
	}
	follow := map[string]any{"follower": a.Id, "followee": b.Id, "status": "accepted"}
	if status := w.api.status(http.MethodPost, "/api/collections/follows/records", w.api.token(a), follow); status != http.StatusBadRequest {
		t.Fatalf("follow by the blocker answered %d, want 400", status)
	}
	w.settle()
	if rows := w.follows(a, b); len(rows) != 0 {
		t.Fatalf("%d follow rows stored for the blocker", len(rows))
	}

	// With the block in both directions each side is a blocker and is refused.
	if status := w.api.block(w.api.token(b), b, a); status != http.StatusOK {
		t.Fatalf("second block answered %d", status)
	}
	if status := w.api.status(http.MethodPost, "/api/collections/follows/records", w.api.token(a), follow); status != http.StatusBadRequest {
		t.Fatalf("follow by a in a mutual block answered %d, want 400", status)
	}
	back := map[string]any{"follower": b.Id, "followee": a.Id, "status": "accepted"}
	if status := w.api.status(http.MethodPost, "/api/collections/follows/records", w.api.token(b), back); status != http.StatusBadRequest {
		t.Fatalf("follow by b in a mutual block answered %d, want 400", status)
	}
	w.settle()
	if rows := w.follows(a, b); len(rows) != 0 {
		t.Fatalf("%d follow rows stored for a", len(rows))
	}
	if rows := w.follows(b, a); len(rows) != 0 {
		t.Fatalf("%d follow rows stored for b", len(rows))
	}
}

// An accepted follow must not be pointed at another actor: that would hand a
// blocked user an accepted follow of the blocker, or the blocker a follow of
// the blocked user, without either passing the checks of a new follow.
func TestBlockFollowCannotBeRepointed(t *testing.T) {
	w := newInteractionWorld(t)
	a, b, c := w.a, w.b, w.c
	if status := w.api.block(w.api.token(a), a, b); status != http.StatusOK {
		t.Fatalf("block answered %d", status)
	}
	for _, follower := range []*core.Record{a, b} {
		if status := w.api.status(http.MethodPost, "/api/collections/follows/records", w.api.token(follower),
			map[string]any{"follower": follower.Id, "followee": c.Id, "status": "accepted"}); status != http.StatusOK {
			t.Fatalf("follow of the third user answered %d", status)
		}
	}
	w.settle()

	repoint := func(follower, followee *core.Record) int {
		rows := w.follows(follower, c)
		if len(rows) != 1 {
			t.Fatalf("%d follows of the third user, want one", len(rows))
		}
		return w.api.status(http.MethodPatch, "/api/collections/follows/records/"+rows[0].Id, w.api.token(follower),
			map[string]any{"followee": followee.Id})
	}
	if status := repoint(b, a); status != http.StatusBadRequest {
		t.Errorf("pointing the blocked user's follow at the blocker answered %d, want 400", status)
	}
	if status := repoint(a, b); status != http.StatusBadRequest {
		t.Errorf("pointing the blocker's follow at the blocked user answered %d, want 400", status)
	}
	if rows := w.follows(b, a); len(rows) != 0 {
		t.Errorf("the blocked user holds a follow of the blocker with status %q", rows[0].GetString("status"))
	}
	if rows := w.follows(a, b); len(rows) != 0 {
		t.Errorf("the blocker holds a follow of the blocked user with status %q", rows[0].GetString("status"))
	}

	// Without a block the answer is the same, so it tells nothing about one.
	if status := w.api.unblock(w.api.token(a), a, b); status != http.StatusNoContent {
		t.Fatalf("unblock answered %d", status)
	}
	if status := repoint(b, a); status != http.StatusBadRequest {
		t.Errorf("pointing a follow at another user without a block answered %d, want 400", status)
	}
}

func TestBlockFollowControl(t *testing.T) {
	w := newInteractionWorld(t)
	a, c := w.a, w.c
	before := w.notifications(a)
	status, raw := w.api.do(http.MethodPost, "/api/collections/follows/records", w.api.token(c),
		map[string]any{"follower": c.Id, "followee": a.Id, "status": "accepted"})
	if status != http.StatusOK {
		t.Fatalf("follow answered %d: %s", status, raw)
	}
	w.settle()
	rows := w.follows(c, a)
	if len(rows) != 1 || rows[0].GetString("status") != "accepted" {
		t.Fatalf("stored follow = %d rows, want one accepted", len(rows))
	}
	var newFollower int
	err := w.f.app.DB().NewQuery("SELECT COUNT(*) FROM notifications WHERE recipient = {:r} AND type = 'new_follower'").
		Bind(dbx.Params{"r": a.Id}).Row(&newFollower)
	if err != nil {
		t.Fatal(err)
	}
	if got := w.notifications(a) - before; got != 1 || newFollower != 1 {
		t.Fatalf("a received %d new notifications, %d of them new_follower; want one", got, newFollower)
	}
}
