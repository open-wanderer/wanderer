package main

import (
	"net/http"
	"testing"

	"pocketbase/routes"

	"github.com/pocketbase/pocketbase/apis"
)

// remoteBlockAPI serves the records API together with the remote routes the
// web calls for trails, lists and comment threads.
func remoteBlockAPI(t *testing.T, f *recordHooksFixture) *blockAPI {
	t.Helper()
	f.bindHooks()
	router, err := apis.NewRouter(f.app)
	if err != nil {
		t.Fatal(err)
	}
	router.GET("/remote/trail/{id}", routes.RemoteTrailGet)
	router.GET("/remote/trail/{id}/comments", routes.RemoteTrailCommentsList)
	router.GET("/remote/list/{id}", routes.RemoteListGet)
	mux, err := router.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	return &blockAPI{t: t, f: f, mux: mux}
}

// The blocker's view of a trail, a list and a comment thread drops what the
// blocked user wrote; the reveal parameter brings it back for that request.
func TestBlockRemoteRoutesReveal(t *testing.T) {
	f := newRecordHooksFixture(t)
	a, b, c := f.localActor("a"), f.localActor("b"), f.localActor("c")
	trailB := f.save("trails", map[string]any{"name": "tb", "author": b.Id, "public": true})
	trailC := f.save("trails", map[string]any{"name": "tc", "author": c.Id, "public": true})
	logB := f.save("summit_logs", map[string]any{"trail": trailB.Id, "author": b.Id, "text": "log b"})
	logC := f.save("summit_logs", map[string]any{"trail": trailB.Id, "author": c.Id, "text": "log c"})
	commentB := f.save("comments", map[string]any{"trail": trailB.Id, "author": b.Id, "text": "comment b"})
	commentC := f.save("comments", map[string]any{"trail": trailB.Id, "author": c.Id, "text": "comment c"})
	list := f.save("lists", map[string]any{"name": "l", "author": c.Id, "public": true, "trails": []string{trailB.Id, trailC.Id}})

	api := remoteBlockAPI(t, f)
	tokenA, tokenC := api.token(a), api.token(c)
	if status := api.insertBlock(tokenA, a, b); status != http.StatusOK {
		t.Fatalf("a blocks b = %d", status)
	}

	trailPath := "/remote/trail/" + trailB.Id + "?expand=summit_logs_via_trail"
	listPath := "/remote/list/" + list.Id + "?expand=trails"
	commentsPath := "/remote/trail/" + trailB.Id + "/comments?perPage=50"

	t.Run("blocker", func(t *testing.T) {
		if got := api.expanded(trailPath, tokenA, "summit_logs_via_trail"); !sameIDs(got, logC.Id) {
			t.Errorf("summit logs = %v, want only the log of c", got)
		}
		if got := api.expanded(listPath, tokenA, "trails"); !sameIDs(got, trailC.Id) {
			t.Errorf("list trails = %v, want only the trail of c", got)
		}
		if got, _ := api.list(commentsPath, tokenA); !sameIDs(got, commentC.Id) {
			t.Errorf("comments = %v, want only the comment of c", got)
		}
	})

	t.Run("blocker with show_blocked", func(t *testing.T) {
		reveal := "&show_blocked=" + b.Id
		if got := api.expanded(trailPath+reveal, tokenA, "summit_logs_via_trail"); !sameIDs(got, logB.Id, logC.Id) {
			t.Errorf("summit logs = %v, want both logs", got)
		}
		if got := api.expanded(listPath+reveal, tokenA, "trails"); !sameIDs(got, trailB.Id, trailC.Id) {
			t.Errorf("list trails = %v, want both trails", got)
		}
		if got, _ := api.list(commentsPath+reveal, tokenA); !sameIDs(got, commentB.Id, commentC.Id) {
			t.Errorf("comments = %v, want both comments", got)
		}
	})

	t.Run("blocker with a show_blocked that names no blocked author", func(t *testing.T) {
		for _, value := range []string{"", "1", c.Id} {
			reveal := "&show_blocked=" + value
			if got := api.expanded(trailPath+reveal, tokenA, "summit_logs_via_trail"); !sameIDs(got, logC.Id) {
				t.Errorf("show_blocked=%q: summit logs = %v, want only the log of c", value, got)
			}
			if got := api.expanded(listPath+reveal, tokenA, "trails"); !sameIDs(got, trailC.Id) {
				t.Errorf("show_blocked=%q: list trails = %v, want only the trail of c", value, got)
			}
			if got, _ := api.list(commentsPath+reveal, tokenA); !sameIDs(got, commentC.Id) {
				t.Errorf("show_blocked=%q: comments = %v, want only the comment of c", value, got)
			}
		}
	})

	t.Run("viewer without a block", func(t *testing.T) {
		if got := api.expanded(trailPath, tokenC, "summit_logs_via_trail"); !sameIDs(got, logB.Id, logC.Id) {
			t.Errorf("summit logs = %v, want both logs", got)
		}
		if got := api.expanded(listPath, tokenC, "trails"); !sameIDs(got, trailB.Id, trailC.Id) {
			t.Errorf("list trails = %v, want both trails", got)
		}
		if got, _ := api.list(commentsPath, tokenC); !sameIDs(got, commentB.Id, commentC.Id) {
			t.Errorf("comments = %v, want both comments", got)
		}
	})

	t.Run("anonymous", func(t *testing.T) {
		if got := api.expanded(trailPath, "", "summit_logs_via_trail"); !sameIDs(got, logB.Id, logC.Id) {
			t.Errorf("summit logs = %v, want both logs", got)
		}
		if got, _ := api.list(commentsPath, ""); !sameIDs(got, commentB.Id, commentC.Id) {
			t.Errorf("comments = %v, want both comments", got)
		}
	})
}
