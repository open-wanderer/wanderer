package main

import (
	"net/http"
	"testing"
	"time"

	"github.com/pocketbase/pocketbase/core"
)

// A block that commits while a follow request is between its block lookup and
// its insert must not leave the follow accepted behind it.
func TestBlockRacingAFollowRequestLeavesNoAcceptedFollow(t *testing.T) {
	w := newInteractionWorld(t)
	a, b := w.a, w.b

	// The block starts when the follow is about to be stored, after its lookup
	// found no block yet.
	blocked := make(chan int, 1)
	fired := false
	w.f.app.OnRecordCreateRequest("follows").BindFunc(func(e *core.RecordRequestEvent) error {
		if !fired {
			fired = true
			go func() { blocked <- w.api.block(w.api.token(a), a, b) }()
			// A writer that is not held back finishes within this time.
			time.Sleep(300 * time.Millisecond)
		}
		return e.Next()
	})

	status, raw := w.api.do(http.MethodPost, "/api/collections/follows/records", w.api.token(b),
		map[string]any{"follower": b.Id, "followee": a.Id, "status": "accepted"})
	if status != http.StatusOK {
		t.Fatalf("follow answered %d: %s", status, raw)
	}
	if status := <-blocked; status != http.StatusOK {
		t.Fatalf("block answered %d", status)
	}
	w.settle()

	for _, row := range w.follows(b, a) {
		if row.GetString("status") == "accepted" {
			t.Fatal("an accepted follow of the blocked user survived the block")
		}
	}
	if rows := w.follows(a, b); len(rows) != 0 {
		t.Fatalf("%d follows toward the blocked user are left", len(rows))
	}
}
