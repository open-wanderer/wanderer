package main

import (
	"errors"
	"fmt"
	"net/http"
	"strings"
	"testing"
	"time"

	"pocketbase/federation"

	pub "github.com/go-ap/activitypub"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

func blockFrom(actor, object *core.Record, id string) pub.Activity {
	return pub.Activity{ID: pub.IRI(id), Type: pub.BlockType, Actor: pub.IRI(actor.GetString("iri")),
		Object: pub.IRI(object.GetString("iri")), To: pub.ItemCollection{pub.IRI(object.GetString("iri"))}}
}

func undoBlockFrom(actor *core.Record, object pub.Item) pub.Activity {
	return pub.Activity{ID: pub.IRI(actor.GetString("iri") + "#undo/" + time.Now().Format("150405.000000000")),
		Type: pub.UndoType, Actor: pub.IRI(actor.GetString("iri")), Object: object}
}

func embeddedBlock(actor, object *core.Record, id string) *pub.Activity {
	block := blockFrom(actor, object, id)
	return &block
}

func (w *blockFederationWorld) blockRows() int {
	w.t.Helper()
	return w.api.countBlocks()
}

func (w *blockFederationWorld) accepted(follower, followee *core.Record) {
	w.t.Helper()
	w.f.save("follows", map[string]any{"follower": follower.Id, "followee": followee.Id, "status": "accepted"})
}

func (w *blockFederationWorld) shares(collection string) int {
	w.t.Helper()
	count, err := w.f.app.CountRecords(collection)
	if err != nil {
		w.t.Fatal(err)
	}
	return int(count)
}

func TestIncomingBlock(t *testing.T) {
	t.Run("stores the block, removes the follows and tells nobody", func(t *testing.T) {
		w := newBlockFederationWorld(t)
		x, l := w.remote, w.a
		blockID := x.GetString("iri") + "#blocks/first"

		w.accepted(x, l)
		w.accepted(l, x)
		xTrail, lTrail, lOther := w.trail(x, "from x"), w.trail(l, "from l"), w.trail(l, "from l too")
		w.f.save("trail_share", map[string]any{"trail": xTrail.Id, "actor": l.Id, "permission": "view"})
		w.f.save("trail_share", map[string]any{"trail": lTrail.Id, "actor": x.Id, "permission": "view"})
		like := func(trail *core.Record) pub.Activity {
			return pub.Activity{ID: pub.IRI(x.GetString("iri") + "#likes/" + trail.Id), Type: pub.LikeType,
				Actor: pub.IRI(x.GetString("iri")), Object: pub.IRI(trail.GetString("iri"))}
		}

		before := w.notifications(l)
		if err := federation.ProcessInboxActivity(w.f.app, x, l, like(lTrail)); err != nil {
			t.Fatal(err)
		}
		if w.notifications(l) != before+1 {
			t.Fatal("a like of a user who does not block the author creates no notification")
		}
		w.settle()
		w.log.reset()
		activitiesBefore := activityRows(t, w.f.app)

		if err := federation.ProcessInboxActivity(w.f.app, x, l, blockFrom(x, l, blockID)); err != nil {
			t.Fatal(err)
		}

		row := w.blockRow(x, l)
		if row.GetString("activity_iri") != blockID {
			t.Fatalf("activity_iri = %q, want %q", row.GetString("activity_iri"), blockID)
		}
		if got := len(w.follows(x, l)) + len(w.follows(l, x)); got != 0 {
			t.Fatalf("%d follows remain between the two", got)
		}
		if got := w.shares("trail_share"); got != 0 {
			t.Fatalf("%d trail shares remain between the two", got)
		}
		if got := len(w.sent()); got != 0 {
			t.Fatalf("%d deliveries, want none", got)
		}
		if after := activityRows(t, w.f.app); after != activitiesBefore {
			t.Fatalf("activitypub_activities went from %d to %d rows", activitiesBefore, after)
		}

		if status := w.api.status(http.MethodGet, "/api/collections/trails/records/"+xTrail.Id, w.api.token(l), nil); status != http.StatusOK {
			t.Fatalf("the blocked user reads the blocker's public trail with %d, want 200", status)
		}

		before = w.notifications(l)
		if err := federation.ProcessInboxActivity(w.f.app, x, l, like(lOther)); err != nil {
			t.Fatal(err)
		}
		if got := w.notifications(l); got != before {
			t.Fatalf("a like by the blocker created %d notifications", got-before)
		}

		count, err := w.f.app.CountRecords("blocks", dbx.HashExp{"blocker": l.Id})
		if err != nil || count != 0 {
			t.Fatalf("the local user's own blocks: %d (%v), want 0", count, err)
		}
	})

	t.Run("past 100 Blocks of one server an hour the inbox is busy", func(t *testing.T) {
		w := newBlockFederationWorld(t)
		x, l := w.remote, w.a
		for i := 1; i <= 100; i++ {
			if err := federation.ProcessInboxActivity(w.f.app, x, l, blockFrom(x, l, fmt.Sprintf("%s#blocks/%d", x.GetString("iri"), i))); err != nil {
				t.Fatalf("Block %d: %v", i, err)
			}
		}
		err := federation.ProcessInboxActivity(w.f.app, x, l, blockFrom(x, l, x.GetString("iri")+"#blocks/101"))
		if !errors.Is(err, federation.ErrInboxBusy) {
			t.Fatalf("Block 101 = %v, want ErrInboxBusy", err)
		}
		if got := w.blockRow(x, l).GetString("activity_iri"); got != x.GetString("iri")+"#blocks/100" {
			t.Fatalf("activity_iri = %q, want the last Block that was taken", got)
		}
		other := saveRemotePerson(w.f, "o", "other.example")
		if err := federation.ProcessInboxActivity(w.f.app, other, l, blockFrom(other, l, other.GetString("iri")+"#blocks/1")); err != nil {
			t.Fatalf("a Block of another server = %v, want it taken", err)
		}
	})

	t.Run("repeating a Block keeps one row with the newer id", func(t *testing.T) {
		w := newBlockFederationWorld(t)
		x, l := w.remote, w.a
		for _, id := range []string{x.GetString("iri") + "#blocks/one", x.GetString("iri") + "#blocks/two"} {
			if err := federation.ProcessInboxActivity(w.f.app, x, l, blockFrom(x, l, id)); err != nil {
				t.Fatal(err)
			}
		}
		if w.blockRows() != 1 {
			t.Fatalf("%d block rows, want 1", w.blockRows())
		}
		if got := w.blockRow(x, l).GetString("activity_iri"); got != x.GetString("iri")+"#blocks/two" {
			t.Fatalf("activity_iri = %q, want the newer id", got)
		}
	})

	t.Run("an id of another host or beyond 2000 characters is not stored", func(t *testing.T) {
		w := newBlockFederationWorld(t)
		x, l := w.remote, w.a
		for _, id := range []string{"https://elsewhere.example/blocks/1", x.GetString("iri") + "#" + strings.Repeat("a", 2000)} {
			if err := federation.ProcessInboxActivity(w.f.app, x, l, blockFrom(x, l, id)); err != nil {
				t.Fatal(err)
			}
			if got := w.blockRow(x, l).GetString("activity_iri"); got != "" {
				t.Fatalf("activity_iri = %q, want empty", got)
			}
		}
		if err := federation.ProcessInboxActivity(w.f.app, x, l, blockFrom(x, l, "")); err != nil {
			t.Fatal(err)
		}
		if got := w.blockRow(x, l).GetString("activity_iri"); got != "" {
			t.Fatalf("a Block without an id stored %q", got)
		}
	})

	t.Run("is stored without a follow and for a suspended recipient", func(t *testing.T) {
		w := newBlockFederationWorld(t)
		x := w.remote
		if err := federation.ProcessInboxActivity(w.f.app, x, w.a, blockFrom(x, w.a, x.GetString("iri")+"#blocks/a")); err != nil {
			t.Fatal(err)
		}
		w.blockRow(x, w.a)

		suspended := w.c
		suspended.Set("suspended_at", time.Now())
		if err := w.f.app.SaveNoValidate(suspended); err != nil {
			t.Fatal(err)
		}
		w.settle()
		w.log.reset()
		if err := federation.ProcessInboxActivity(w.f.app, x, suspended, blockFrom(x, suspended, x.GetString("iri")+"#blocks/c")); err != nil {
			t.Fatal(err)
		}
		w.blockRow(x, suspended)
		if got := len(w.sent()); got != 0 {
			t.Fatalf("%d deliveries, want none", got)
		}
	})

	t.Run("refuses what is not a Block of the sender to the recipient", func(t *testing.T) {
		w := newBlockFederationWorld(t)
		x, l := w.remote, w.a
		y := saveRemotePerson(w.f, "y", "other.example")
		instance := w.f.save("activitypub_actors", map[string]any{"preferred_username": federation.InstanceActorUsername,
			"is_local": true, "actor_type": "instance", "iri": "https://example.com/api/v1/activitypub/instance",
			"inbox": "https://example.com/api/v1/activitypub/instance/inbox"})
		peer := w.f.save("activitypub_actors", map[string]any{"preferred_username": federation.InstanceActorUsername,
			"domain": "peer.example", "is_local": false, "actor_type": "instance", "iri": "https://peer.example/actor",
			"inbox": "https://peer.example/inbox"})
		hidden := w.f.save("activitypub_actors", map[string]any{"preferred_username": "hidden", "username": "hidden",
			"domain": "hidden.example", "iri": "https://hidden.example/users/hidden", "is_local": false, "actor_type": "person",
			"inbox": "https://hidden.example/users/hidden/inbox", "public_key": "KEY", "origin_suspended": true})
		w.settle()
		w.log.reset()

		cases := []struct {
			name      string
			sender    *core.Record
			recipient *core.Record
			activity  pub.Activity
			wantError bool
		}{
			{"an actor that is not the sender", x, l, blockFrom(y, l, y.GetString("iri")+"#blocks/1"), true},
			{"an object that is another local user", x, l, blockFrom(x, w.c, x.GetString("iri")+"#blocks/2"), true},
			{"the local instance actor as object", x, l, blockFrom(x, instance, x.GetString("iri")+"#blocks/3"), true},
			{"the local instance actor as recipient", x, instance, blockFrom(x, instance, x.GetString("iri")+"#blocks/4"), true},
			{"a remote recipient", x, y, blockFrom(x, y, x.GetString("iri")+"#blocks/5"), true},
			{"a Block without an object", x, l, pub.Activity{ID: pub.IRI(x.GetString("iri") + "#blocks/6"), Type: pub.BlockType, Actor: pub.IRI(x.GetString("iri"))}, true},
			{"a local sender", w.b, l, blockFrom(w.b, l, w.b.GetString("iri")+"#blocks/7"), false},
			{"a remote instance actor as sender", peer, l, blockFrom(peer, l, peer.GetString("iri")+"#blocks/8"), false},
			{"a suspended sender", hidden, l, blockFrom(hidden, l, hidden.GetString("iri")+"#blocks/9"), false},
		}
		for _, c := range cases {
			err := federation.ProcessInboxActivity(w.f.app, c.sender, c.recipient, c.activity)
			if (err != nil) != c.wantError {
				t.Errorf("%s: error %v, want error: %v", c.name, err, c.wantError)
			}
			if rows := w.blockRows(); rows != 0 {
				t.Fatalf("%s: stored %d blocks", c.name, rows)
			}
		}
		if got := len(w.sent()); got != 0 {
			t.Fatalf("%d deliveries, want none", got)
		}
	})
}

func TestIncomingBlockFollowHeld(t *testing.T) {
	w := newBlockFederationWorld(t)
	x, l := w.remote, w.a
	w.accepted(x, l)
	w.accepted(l, x)
	blockID := x.GetString("iri") + "#blocks/held"
	if err := federation.ProcessInboxActivity(w.f.app, x, l, blockFrom(x, l, blockID)); err != nil {
		t.Fatal(err)
	}
	if got := len(w.sent()); got != 0 {
		t.Fatalf("%d deliveries for a Block, want none", got)
	}

	follow := func() int {
		return w.api.status(http.MethodPost, "/api/collections/follows/records", w.api.token(l),
			map[string]any{"follower": l.Id, "followee": x.Id, "status": "accepted"})
	}
	if status := follow(); status != http.StatusOK {
		t.Fatalf("follow = %d, want 200", status)
	}
	rows := w.follows(l, x)
	if len(rows) != 1 || rows[0].GetString("status") != "pending" {
		t.Fatalf("stored follow: %d rows, want one pending", len(rows))
	}
	if got := len(w.sent()); got != 0 {
		t.Fatalf("%d deliveries for a held follow, want none", got)
	}
	if err := w.f.app.Delete(rows[0]); err != nil {
		t.Fatal(err)
	}

	undo := undoBlockFrom(x, embeddedBlock(x, l, blockID))
	if err := federation.ProcessInboxActivity(w.f.app, x, l, undo); err != nil {
		t.Fatal(err)
	}
	if !w.noBlockRow(x, l) {
		t.Fatal("the block is still there after its Undo")
	}
	if got := len(w.follows(x, l)) + len(w.follows(l, x)); got != 0 {
		t.Fatalf("%d follows came back with the Undo", got)
	}

	if status := follow(); status != http.StatusOK {
		t.Fatalf("follow after the Undo = %d, want 200", status)
	}
	requests := w.sent()
	if len(requests) != 1 || requests[0].inbox != x.GetString("inbox") {
		t.Fatalf("%d deliveries after the Undo, want one Follow to %s", len(requests), x.GetString("inbox"))
	}
	if body := decodeObject(t, requests[0].body); body["type"] != "Follow" {
		t.Fatalf("delivered %v, want a Follow", body["type"])
	}
}

func TestIncomingUndoBlock(t *testing.T) {
	t.Run("a late Undo of an earlier Block keeps the newer block", func(t *testing.T) {
		w := newBlockFederationWorld(t)
		x, l := w.remote, w.a
		earlier, newer := x.GetString("iri")+"#blocks/earlier", x.GetString("iri")+"#blocks/newer"
		for _, id := range []string{earlier, newer} {
			if err := federation.ProcessInboxActivity(w.f.app, x, l, blockFrom(x, l, id)); err != nil {
				t.Fatal(err)
			}
		}
		undo := undoBlockFrom(x, embeddedBlock(x, l, earlier))
		if err := federation.ProcessInboxActivity(w.f.app, x, l, undo); err != nil {
			t.Fatal(err)
		}
		if row := w.blockRow(x, l); row == nil || row.GetString("activity_iri") != newer {
			t.Fatalf("the block of the newer Block is gone or changed: %v", row)
		}
		if got := len(w.sent()); got != 0 {
			t.Fatalf("%d deliveries, want none", got)
		}
	})

	t.Run("an embedded Block without an id lifts the block", func(t *testing.T) {
		w := newBlockFederationWorld(t)
		x, l := w.remote, w.a
		if err := federation.ProcessInboxActivity(w.f.app, x, l, blockFrom(x, l, x.GetString("iri")+"#blocks/stored")); err != nil {
			t.Fatal(err)
		}
		undo := undoBlockFrom(x, embeddedBlock(x, l, ""))
		if err := federation.ProcessInboxActivity(w.f.app, x, l, undo); err != nil {
			t.Fatal(err)
		}
		if !w.noBlockRow(x, l) {
			t.Fatal("the block is still there")
		}
	})

	t.Run("an Undo that names the stored id lifts the block", func(t *testing.T) {
		w := newBlockFederationWorld(t)
		x, l := w.remote, w.a
		id := x.GetString("iri") + "#blocks/stored"
		if err := federation.ProcessInboxActivity(w.f.app, x, l, blockFrom(x, l, id)); err != nil {
			t.Fatal(err)
		}
		if err := federation.ProcessInboxActivity(w.f.app, x, l, undoBlockFrom(x, pub.IRI(id))); err != nil {
			t.Fatal(err)
		}
		if !w.noBlockRow(x, l) {
			t.Fatal("the block is still there")
		}
	})

	t.Run("somebody else removes nothing", func(t *testing.T) {
		w := newBlockFederationWorld(t)
		x, l := w.remote, w.a
		y := saveRemotePerson(w.f, "y", "other.example")
		id := x.GetString("iri") + "#blocks/stored"
		if err := federation.ProcessInboxActivity(w.f.app, x, l, blockFrom(x, l, id)); err != nil {
			t.Fatal(err)
		}
		_ = federation.ProcessInboxActivity(w.f.app, y, l, undoBlockFrom(y, embeddedBlock(x, l, id)))
		_ = federation.ProcessInboxActivity(w.f.app, y, l, undoBlockFrom(y, embeddedBlock(y, l, id)))
		_ = federation.ProcessInboxActivity(w.f.app, y, l, undoBlockFrom(y, pub.IRI(id)))
		w.blockRow(x, l)
		if w.blockRows() != 1 {
			t.Fatalf("%d block rows, want 1", w.blockRows())
		}
	})

	t.Run("a bare address that names no block is an error", func(t *testing.T) {
		w := newBlockFederationWorld(t)
		x, l := w.remote, w.a
		if err := federation.ProcessInboxActivity(w.f.app, x, l, blockFrom(x, l, x.GetString("iri")+"#blocks/stored")); err != nil {
			t.Fatal(err)
		}
		undo := undoBlockFrom(x, pub.IRI(x.GetString("iri")+"#blocks/other"))
		if err := federation.ProcessInboxActivity(w.f.app, x, l, undo); err == nil {
			t.Fatal("expected an error for an address that names no block")
		}
		w.blockRow(x, l)
	})
}

func TestIncomingBlockOrdering(t *testing.T) {
	received := time.Now()
	earlier, later := received.Add(-2*time.Second), received.Add(-time.Second)

	t.Run("an Undo processed first but received after its Block leaves no row", func(t *testing.T) {
		w := newBlockFederationWorld(t)
		x, l := w.remote, w.a
		id := x.GetString("iri") + "#blocks/ordered"
		undo := undoBlockFrom(x, embeddedBlock(x, l, id))
		if err := federation.ProcessReceivedInboxActivity(w.f.app, x, l, undo, later); err != nil {
			t.Fatal(err)
		}
		if err := federation.ProcessReceivedInboxActivity(w.f.app, x, l, blockFrom(x, l, id), earlier); err != nil {
			t.Fatal(err)
		}
		if !w.noBlockRow(x, l) {
			t.Fatal("the block outlived an Undo that was received after it")
		}
	})

	t.Run("a Block and then its Undo leave no row", func(t *testing.T) {
		w := newBlockFederationWorld(t)
		x, l := w.remote, w.a
		id := x.GetString("iri") + "#blocks/ordered"
		if err := federation.ProcessReceivedInboxActivity(w.f.app, x, l, blockFrom(x, l, id), earlier); err != nil {
			t.Fatal(err)
		}
		w.blockRow(x, l)
		if err := federation.ProcessReceivedInboxActivity(w.f.app, x, l, undoBlockFrom(x, embeddedBlock(x, l, id)), later); err != nil {
			t.Fatal(err)
		}
		if !w.noBlockRow(x, l) {
			t.Fatal("the Undo did not lift the block")
		}
	})

	t.Run("an Undo received before a later Block leaves the row", func(t *testing.T) {
		w := newBlockFederationWorld(t)
		x, l := w.remote, w.a
		id := x.GetString("iri") + "#blocks/ordered"
		if err := federation.ProcessReceivedInboxActivity(w.f.app, x, l, undoBlockFrom(x, embeddedBlock(x, l, id)), earlier); err != nil {
			t.Fatal(err)
		}
		if err := federation.ProcessReceivedInboxActivity(w.f.app, x, l, blockFrom(x, l, id), later); err != nil {
			t.Fatal(err)
		}
		w.blockRow(x, l)
	})
}
