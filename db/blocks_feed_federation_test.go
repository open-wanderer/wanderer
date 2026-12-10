package main

import (
	"encoding/json"
	"net/http"
	"testing"

	"pocketbase/federation"
	"pocketbase/util"

	pub "github.com/go-ap/activitypub"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/security"
)

// interactionFeedRow stores a feed row with raw SQL, so a row the block
// cleanup would have removed can be put back as a stale one.
func (w *interactionWorld) interactionFeedRow(actor *core.Record, typ, item string) {
	w.t.Helper()
	_, err := w.f.app.DB().NewQuery(`INSERT INTO feed (id, actor, type, item) VALUES ({:id}, {:a}, {:t}, {:i})`).
		Bind(dbx.Params{"id": security.RandomStringWithAlphabet(core.DefaultIdLength, core.DefaultIdAlphabet),
			"a": actor.Id, "t": typ, "i": item}).Execute()
	if err != nil {
		w.t.Fatal(err)
	}
}

func (w *interactionWorld) interactionFeedCount(actor *core.Record, item string) int {
	w.t.Helper()
	var n int
	err := w.f.app.DB().NewQuery("SELECT COUNT(*) FROM feed WHERE actor = {:a} AND item = {:i}").
		Bind(dbx.Params{"a": actor.Id, "i": item}).Row(&n)
	if err != nil {
		w.t.Fatal(err)
	}
	return n
}

// interactionFeedItems returns, per feed row item id, whether the response
// carried the expanded item.
func (w *interactionWorld) interactionFeedItems(path, token string) map[string]bool {
	w.t.Helper()
	status, raw := w.api.do(http.MethodGet, path, token, nil)
	if status != http.StatusOK {
		w.t.Fatalf("GET %s = %d: %s", path, status, raw)
	}
	var body struct {
		Items []struct {
			Item   string `json:"item"`
			Expand struct {
				Item *struct {
					ID string `json:"id"`
				} `json:"item"`
			} `json:"expand"`
		} `json:"items"`
	}
	if err := json.Unmarshal(raw, &body); err != nil {
		w.t.Fatal(err)
	}
	items := map[string]bool{}
	for _, item := range body.Items {
		items[item.Item] = item.Expand.Item != nil
	}
	return items
}

func TestBlockRemoteFollowSilent(t *testing.T) {
	w := newInteractionWorld(t)
	a := w.a
	remote := w.f.save("activitypub_actors", map[string]any{"preferred_username": "r", "domain": "remote.example",
		"iri": "https://remote.example/users/r", "inbox": "https://remote.example/users/r/inbox", "is_local": false})
	w.f.save("blocks", map[string]any{"blocker": a.Id, "blocked": remote.Id})

	notificationsBefore, mailsBefore := w.notifications(a), w.mails.Load()
	follow := pub.FollowNew(pub.IRI("https://remote.example/activity/f1"), pub.IRI(a.GetString("iri")))
	follow.Actor = pub.IRI(remote.GetString("iri"))
	if err := federation.ProcessFollowActivity(w.f.app, remote, *follow); err != nil {
		t.Fatal(err)
	}
	w.settle()

	rows := w.follows(remote, a)
	if len(rows) != 1 || rows[0].GetString("status") != "pending" {
		t.Fatalf("stored follow = %d rows, want one pending", len(rows))
	}
	if got := w.notifications(a) - notificationsBefore; got != 0 {
		t.Errorf("the blocker received %d notifications from the blocked remote actor", got)
	}
	if got := w.mails.Load() - mailsBefore; got != 0 {
		t.Errorf("the blocker received %d mails from the blocked remote actor", got)
	}
	for _, typ := range []string{"Accept", "Reject"} {
		if got := w.activities(typ); got != 0 {
			t.Errorf("%d %s activities were stored for a blocked follower", got, typ)
		}
	}
}

func TestBlockFeedInsertion(t *testing.T) {
	w := newInteractionWorld(t)
	a, b, c := w.a, w.b, w.c
	ta, tb, tc := w.trail(a, "ta"), w.trail(b, "tb"), w.trail(c, "tc")
	w.f.save("follows", map[string]any{"follower": a.Id, "followee": c.Id, "status": "accepted"})
	if status := w.api.block(w.api.token(a), a, b); status != http.StatusOK {
		t.Fatalf("block answered %d", status)
	}

	for _, test := range []struct {
		name          string
		actor, author *core.Record
		trail         *core.Record
		stored        bool
	}{
		{"blocker's feed, blocked author", a, b, tb, false},
		{"blocked user's feed, blocker as author", b, a, ta, false},
		{"unrelated author", a, c, tc, true},
		{"own item", a, a, ta, true},
	} {
		record, err := util.InsertIntoFeed(w.f.app, test.actor.Id, test.author.Id, test.trail.Id, util.TrailFeed)
		if err != nil {
			t.Errorf("%s: %v", test.name, err)
		}
		if (record != nil) != test.stored {
			t.Errorf("%s: record returned = %t, want %t", test.name, record != nil, test.stored)
		}
		if got := w.interactionFeedCount(test.actor, test.trail.Id); (got == 1) != test.stored || got > 1 {
			t.Errorf("%s: %d feed rows, stored = %t", test.name, got, test.stored)
		}
	}
}

func TestBlockFeedItemGate(t *testing.T) {
	w := newInteractionWorld(t)
	a, b, c := w.a, w.b, w.c
	tb, tc := w.trail(b, "tb"), w.trail(c, "tc")
	if status := w.api.block(w.api.token(a), a, b); status != http.StatusOK {
		t.Fatalf("block answered %d", status)
	}
	// A row that survived or predates the block.
	w.interactionFeedRow(a, "trail", tb.Id)
	w.interactionFeedRow(a, "trail", tc.Id)
	w.interactionFeedRow(c, "trail", tb.Id)

	items := w.interactionFeedItems("/api/collections/feed/records?perPage=100", w.api.token(a))
	if !items[tc.Id] {
		t.Errorf("the blocker's feed did not expand the unrelated item: %v", items)
	}
	if items[tb.Id] {
		t.Errorf("the blocker's feed expanded an item of the blocked user")
	}
	items = w.interactionFeedItems("/api/collections/feed/records?perPage=100", w.api.token(c))
	if !items[tb.Id] {
		t.Errorf("a feed without a block did not expand the item: %v", items)
	}
}

func TestBlockProfileFeedReveal(t *testing.T) {
	w := newInteractionWorld(t)
	a, b := w.a, w.b
	tb := w.trail(b, "tb")
	lb := w.f.save("lists", map[string]any{"name": "lb", "author": b.Id, "public": true})
	if status := w.api.block(w.api.token(a), a, b); status != http.StatusOK {
		t.Fatalf("block answered %d", status)
	}
	path := "/api/collections/profile_feed/records?perPage=100&filter=actor='" + b.Id + "'"
	token := w.api.token(a)

	if items := w.interactionFeedItems(path, token); len(items) != 0 {
		t.Errorf("profile_feed of the blocked user returned %v, want none", items)
	}
	items := w.interactionFeedItems(path+"&show_blocked="+b.Id, token)
	if len(items) != 2 || !items[tb.Id] || !items[lb.Id] {
		t.Errorf("profile_feed revealing the author returned %v, want its trail and list expanded", items)
	}
	for _, value := range []string{"", "1", w.c.Id} {
		if items := w.interactionFeedItems(path+"&show_blocked="+value, token); len(items) != 0 {
			t.Errorf("profile_feed with show_blocked=%q returned %v, want none", value, items)
		}
	}
	// A viewer without a block sees the same rows.
	items = w.interactionFeedItems(path, w.api.token(w.c))
	if len(items) != 2 || !items[tb.Id] || !items[lb.Id] {
		t.Errorf("profile_feed for a third user returned %v, want its trail and list expanded", items)
	}
}
