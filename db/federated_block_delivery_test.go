package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"strings"
	"testing"
	"time"

	"pocketbase/federation"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/logger"
)

const blockerHost = "remote.example"

// blockerServerWorld is a local user l that the remote user x on remote.example
// has blocked, with a public trail of x on this server, a second remote user y on
// the same server who follows l, and that server's instance actor as a peer.
type blockerServerWorld struct {
	*blockFederationWorld
	l, x, y *core.Record
	peer    *core.Record
	xTrail  *core.Record
}

func newBlockerServerWorld(t *testing.T) *blockerServerWorld {
	t.Helper()
	w := &blockerServerWorld{blockFederationWorld: newBlockFederationWorld(t)}
	w.l, w.x = w.a, w.remote
	w.y = saveRemotePerson(w.f, "y", blockerHost)
	// A fresh fetch time keeps mention lookups from asking the network.
	for _, actor := range []*core.Record{w.x, w.y} {
		actor.Set("last_fetched", time.Now())
		if err := w.f.app.SaveNoValidate(actor); err != nil {
			t.Fatal(err)
		}
	}
	w.accepted(w.y, w.l)

	instance := w.f.save("activitypub_actors", map[string]any{"preferred_username": federation.InstanceActorUsername,
		"is_local": true, "actor_type": "instance", "iri": "https://example.com/api/v1/activitypub/instance",
		"inbox": "https://example.com/api/v1/activitypub/instance/inbox"})
	w.peer = w.f.save("activitypub_actors", map[string]any{"preferred_username": federation.InstanceActorUsername,
		"domain": blockerHost, "is_local": false, "actor_type": "instance", "iri": "https://" + blockerHost + "/actor",
		"inbox": "https://" + blockerHost + "/inbox"})
	w.accepted(w.peer, instance)

	w.xTrail = w.f.save("trails", map[string]any{"name": "Ridge", "author": w.x.Id, "public": true,
		"iri": "https://" + blockerHost + "/trail/view/ridge"})
	w.settle()
	w.log.reset()
	return w
}

func (w *blockerServerWorld) xBlocksL() {
	w.t.Helper()
	blockID := w.x.GetString("iri") + "#blocks/one"
	if err := federation.ProcessInboxActivity(w.f.app, w.x, w.l, blockFrom(w.x, w.l, blockID)); err != nil {
		w.t.Fatal(err)
	}
	w.settle()
	w.log.reset()
}

func (w *blockerServerWorld) post(actor *core.Record, collection string, body map[string]any) string {
	w.t.Helper()
	status, raw := w.api.do(http.MethodPost, "/api/collections/"+collection+"/records", w.api.token(actor), body)
	if status != http.StatusOK {
		w.t.Fatalf("POST %s answered %d: %s", collection, status, raw)
	}
	var created struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal(raw, &created); err != nil {
		w.t.Fatal(err)
	}
	return created.ID
}

func (w *blockerServerWorld) comment(actor *core.Record, trail *core.Record, text string) string {
	return w.post(actor, "comments", map[string]any{"trail": trail.Id, "author": actor.Id, "text": text})
}

func (w *blockerServerWorld) summitLog(actor *core.Record, trail *core.Record) string {
	return w.post(actor, "summit_logs", map[string]any{"trail": trail.Id, "author": actor.Id, "text": "<p>done</p>",
		"date": "2026-01-01 00:00:00.000Z"})
}

func (w *blockerServerWorld) like(actor *core.Record, trail *core.Record) string {
	return w.post(actor, "trail_like", map[string]any{"trail": trail.Id, "actor": actor.Id})
}

func (w *blockerServerWorld) readable(actor *core.Record, collection, id string) bool {
	w.t.Helper()
	return w.api.status(http.MethodGet, "/api/collections/"+collection+"/records/"+id, w.api.token(actor), nil) == http.StatusOK
}

// toBlockerServer lists the type and inbox of each delivery to the server of x.
func (w *blockerServerWorld) toBlockerServer() []string {
	w.t.Helper()
	var reached []string
	for _, request := range w.sent() {
		if !strings.Contains(request.inbox, "//"+blockerHost+"/") {
			continue
		}
		var activity struct {
			Type string `json:"type"`
		}
		if err := json.Unmarshal(request.body, &activity); err != nil {
			w.t.Fatal(err)
		}
		reached = append(reached, activity.Type+" "+request.inbox)
	}
	return reached
}

func (w *blockerServerWorld) reached(typ string, inbox *core.Record) bool {
	w.t.Helper()
	want := typ + " " + inbox.GetString("inbox")
	for _, delivery := range w.toBlockerServer() {
		if delivery == want {
			return true
		}
	}
	return false
}

func TestBlockedUserReachesNoBlockerServer(t *testing.T) {
	t.Run("comments, summit logs and likes on the blocker's trail stay on this server", func(t *testing.T) {
		w := newBlockerServerWorld(t)
		w.xBlocksL()

		commentID := w.comment(w.l, w.xTrail, "<p>nice</p>")
		logID := w.summitLog(w.l, w.xTrail)
		w.like(w.l, w.xTrail)

		if got := w.toBlockerServer(); len(got) != 0 {
			t.Fatalf("the blocker's server received %v", got)
		}
		if !w.readable(w.l, "comments", commentID) || !w.readable(nil, "comments", commentID) {
			t.Fatal("the comment is not shown on this server")
		}
		if !w.readable(w.l, "summit_logs", logID) || !w.readable(nil, "summit_logs", logID) {
			t.Fatal("the summit log is not shown on this server")
		}
	})

	t.Run("a user who is not blocked still reaches the trail author", func(t *testing.T) {
		w := newBlockerServerWorld(t)
		w.xBlocksL()

		w.comment(w.c, w.xTrail, "<p>nice</p>")
		if !w.reached("Create", w.x) {
			t.Fatalf("the comment of a user who is not blocked did not reach x: %v", w.toBlockerServer())
		}
	})

	t.Run("a mention of the blocker on the blocked user's own trail reaches the followers but not the blocker", func(t *testing.T) {
		w := newBlockerServerWorld(t)
		lTrail := w.trail(w.l, "own")
		mention := fmt.Sprintf(`<p><a class="mention" href="%s">@r@%s</a> hello</p>`, w.x.GetString("iri"), blockerHost)
		w.comment(w.l, lTrail, mention)
		if !w.reached("Create", w.x) {
			t.Fatalf("before the block the mention did not reach x: %v", w.toBlockerServer())
		}
		w.xBlocksL()

		w.comment(w.l, lTrail, mention)

		if !w.reached("Create", w.y) {
			t.Fatalf("the comment did not reach the follower: %v", w.toBlockerServer())
		}
		if w.reached("Create", w.x) {
			t.Fatal("the comment reached the blocker through the mention")
		}
	})

	t.Run("deleting a comment still tells the trail author", func(t *testing.T) {
		w := newBlockerServerWorld(t)
		commentID := w.comment(w.l, w.xTrail, "<p>before the block</p>")
		w.xBlocksL()

		status := w.api.status(http.MethodDelete, "/api/collections/comments/records/"+commentID, w.api.token(w.l), nil)
		if status != http.StatusNoContent {
			t.Fatalf("delete answered %d", status)
		}
		if !w.reached("Delete", w.x) {
			t.Fatalf("the Delete was held back: %v", w.toBlockerServer())
		}
	})

	t.Run("an Undo of the Block lifts the guard", func(t *testing.T) {
		w := newBlockerServerWorld(t)
		w.xBlocksL()
		w.comment(w.l, w.xTrail, "<p>held</p>")
		if got := w.toBlockerServer(); len(got) != 0 {
			t.Fatalf("the blocker's server received %v", got)
		}

		blockID := w.x.GetString("iri") + "#blocks/one"
		if err := federation.ProcessInboxActivity(w.f.app, w.x, w.l, undoBlockFrom(w.x, embeddedBlock(w.x, w.l, blockID))); err != nil {
			t.Fatal(err)
		}
		w.settle()
		w.log.reset()

		w.comment(w.l, w.xTrail, "<p>released</p>")
		if !w.reached("Create", w.x) {
			t.Fatalf("the comment after the Undo did not reach x: %v", w.toBlockerServer())
		}
	})

	t.Run("without a blocks table every recipient is let through", func(t *testing.T) {
		w := newBlockerServerWorld(t)
		if _, err := w.f.app.DB().NewQuery("DROP TABLE blocks").Execute(); err != nil {
			t.Fatal(err)
		}

		w.comment(w.l, w.xTrail, "<p>nice</p>")
		if !w.reached("Create", w.x) {
			t.Fatalf("the comment did not reach x: %v", w.toBlockerServer())
		}
	})

	t.Run("a failing lookup delivers nothing", func(t *testing.T) {
		w := newBlockerServerWorld(t)
		if _, err := w.f.app.DB().NewQuery("DROP TABLE blocks").Execute(); err != nil {
			t.Fatal(err)
		}
		if _, err := w.f.app.DB().NewQuery("CREATE TABLE blocks (id TEXT PRIMARY KEY)").Execute(); err != nil {
			t.Fatal(err)
		}

		w.f.app.Settings().Logs.MaxDays = 1
		w.f.app.Settings().Logs.MinLevel = -4
		w.comment(w.l, w.xTrail, "<p>nice</p>")
		w.like(w.l, w.xTrail)
		if got := w.sent(); len(got) != 0 {
			t.Fatalf("%d deliveries although the block lookup failed", len(got))
		}
		if err := w.f.app.Logger().Handler().(*logger.BatchHandler).WriteAll(context.Background()); err != nil {
			t.Fatal(err)
		}
		var rows []*core.Log
		if err := w.f.app.LogQuery().All(&rows); err != nil {
			t.Fatal(err)
		}
		failures := 0
		for _, row := range rows {
			if row.Message != "Failed to look up the servers that block the sender" {
				continue
			}
			failures++
			data, _ := json.Marshal(row.Data)
			if strings.Contains(string(data), w.l.GetString("iri")) || strings.Contains(string(data), w.l.Id) {
				t.Fatalf("the log line names the sender: %s", data)
			}
		}
		if failures < 2 {
			t.Fatalf("%d log lines for the failed lookups of the comment and the like, want 2", failures)
		}
	})

	t.Run("a blocker whose inbox is on another server does not silence the user there", func(t *testing.T) {
		w := newBlockerServerWorld(t)
		// The actor document of e names y's inbox as its own.
		e := w.f.save("activitypub_actors", map[string]any{"preferred_username": "e", "username": "e",
			"domain": "evil.example", "iri": "https://evil.example/users/e", "is_local": false, "actor_type": "person",
			"inbox": w.y.GetString("inbox"), "public_key": "KEY", "last_fetched": time.Now()})
		if err := federation.ProcessInboxActivity(w.f.app, e, w.l, blockFrom(e, w.l, e.GetString("iri")+"#blocks/one")); err != nil {
			t.Fatal(err)
		}
		w.settle()
		w.log.reset()

		lTrail := w.trail(w.l, "own")
		w.comment(w.l, lTrail, "<p>hello</p>")
		if !w.reached("Create", w.y) {
			t.Fatalf("the comment did not reach the follower whose inbox e named: %v", w.toBlockerServer())
		}
	})
}

func TestBlockedUserSummitLogMentionSkipsBlocker(t *testing.T) {
	w := newBlockerServerWorld(t)
	lTrail := w.trail(w.l, "own")
	mention := fmt.Sprintf(`<p><a class="mention" href="%s">@r@%s</a> hello</p>`, w.x.GetString("iri"), blockerHost)
	log := map[string]any{"trail": lTrail.Id, "author": w.l.Id, "text": mention, "date": "2026-01-01 00:00:00.000Z"}
	w.post(w.l, "summit_logs", log)
	if !w.reached("Create", w.x) {
		t.Fatalf("before the block the mention did not reach x: %v", w.toBlockerServer())
	}
	w.xBlocksL()

	logID := w.post(w.l, "summit_logs", log)
	if !w.readable(w.l, "summit_logs", logID) {
		t.Fatal("the summit log is not shown on this server")
	}
	if !w.reached("Create", w.y) {
		t.Fatalf("the summit log did not reach the follower: %v", w.toBlockerServer())
	}
	if w.reached("Create", w.x) {
		t.Fatal("the summit log reached the blocker through the mention")
	}
}
