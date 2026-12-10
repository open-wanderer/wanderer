package main

import (
	"net/http"
	"testing"

	"github.com/pocketbase/pocketbase/core"
)

// breakBlockLookup leaves the blocks table in place but makes every lookup
// fail, the way a locked or damaged database would.
func (w *interactionWorld) breakBlockLookup() {
	w.t.Helper()
	if _, err := w.f.app.DB().NewQuery("ALTER TABLE blocks RENAME COLUMN blocker TO renamed").Execute(); err != nil {
		w.t.Fatal(err)
	}
}

// A block check that cannot run must not let anything reach the blocker.
func TestBlockLookupFailureSilencesNotifications(t *testing.T) {
	w := newInteractionWorld(t)
	a, c := w.a, w.c

	before, mailsBefore := w.notifications(a), w.mails.Load()
	w.interactionRound(c, a, "control")
	if w.notifications(a) == before || w.mails.Load() == mailsBefore {
		t.Fatal("the harness sees no notifications for an unblocked user")
	}

	w.breakBlockLookup()
	before, mailsBefore = w.notifications(a), w.mails.Load()
	w.interactionRound(c, a, "failed lookup")
	if got := w.notifications(a) - before; got != 0 {
		t.Errorf("a failed block lookup let %d notifications through", got)
	}
	if got := w.mails.Load() - mailsBefore; got != 0 {
		t.Errorf("a failed block lookup let %d mails through", got)
	}
}

// Whoever follows while the lookup is failing gets the same answer, so the
// blocked user cannot tell a block from the failure.
func TestBlockFollowLookupFailureAnswersAlike(t *testing.T) {
	w := newInteractionWorld(t)
	a, b, c := w.a, w.b, w.c
	if status := w.api.block(w.api.token(a), a, b); status != http.StatusOK {
		t.Fatalf("block answered %d", status)
	}
	w.breakBlockLookup()

	var statuses [2]int
	var shapes [2]string
	for i, follower := range []*core.Record{b, c} {
		status, raw := w.api.do(http.MethodPost, "/api/collections/follows/records", w.api.token(follower),
			map[string]any{"follower": follower.Id, "followee": a.Id, "status": "accepted"})
		statuses[i], shapes[i] = status, string(raw)
	}
	if statuses[0] == http.StatusOK || statuses[0] == http.StatusBadRequest {
		t.Fatalf("a failed lookup answered %d, want a server error", statuses[0])
	}
	if statuses[0] != statuses[1] || shapes[0] != shapes[1] {
		t.Fatalf("blocked user got %d %s, unblocked user got %d %s", statuses[0], shapes[0], statuses[1], shapes[1])
	}
	w.settle()
	if rows := w.follows(b, a); len(rows) != 0 {
		t.Fatalf("%d follows stored while the lookup failed", len(rows))
	}
	if rows := w.follows(c, a); len(rows) != 0 {
		t.Fatalf("%d follows stored while the lookup failed", len(rows))
	}
}
