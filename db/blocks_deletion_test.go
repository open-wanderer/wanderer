package main

import (
	"testing"

	"pocketbase/util"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// TestBlockAccountDeletion deletes the blocked user, a remote blocked actor and
// finally the blocker, and expects every deletion to succeed and every
// remaining blocker's cached list to follow the blocks rows.
func TestBlockAccountDeletion(t *testing.T) {
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", "fde406459dc1f6ca6f348e1f44a9a2af")
	f := newRecordHooksFixture(t)
	f.bindHooks()
	w := &sideWorld{t: t, f: f}

	a, b, c := f.registeredActor("a"), f.registeredActor("b"), f.registeredActor("c")
	r := f.save("activitypub_actors", map[string]any{"preferred_username": "r",
		"iri": "https://remote.example/users/r", "inbox": "https://remote.example/inbox"})
	f.save("blocks", map[string]any{"blocker": a.Id, "blocked": b.Id})
	f.save("blocks", map[string]any{"blocker": a.Id, "blocked": r.Id})
	f.save("blocks", map[string]any{"blocker": c.Id, "blocked": a.Id})

	if got := w.blob(a); got != b.Id+","+r.Id {
		t.Fatalf("a's blob = %q, want b and r", got)
	}
	if got := w.blob(c); got != a.Id {
		t.Fatalf("c's blob = %q, want a", got)
	}

	deleteUser := func(actor *core.Record) {
		t.Helper()
		user, err := f.app.FindRecordById("users", actor.GetString("user"))
		if err != nil {
			t.Fatal(err)
		}
		if err := f.app.Delete(user); err != nil {
			t.Fatalf("delete user: %v", err)
		}
	}

	deleteUser(b)
	if n := w.count("SELECT COUNT(*) FROM blocks WHERE blocked = {:b}", dbx.Params{"b": b.Id}); n != 0 {
		t.Errorf("blocks of the deleted user = %d, want 0", n)
	}
	if got := w.blob(a); got != r.Id {
		t.Errorf("a's blob after deleting b = %q, want %q", got, r.Id)
	}

	if err := f.app.Delete(r); err != nil {
		t.Fatalf("delete remote actor: %v", err)
	}
	if n := w.count("SELECT COUNT(*) FROM blocks WHERE blocker = {:a}", dbx.Params{"a": a.Id}); n != 0 {
		t.Errorf("a's blocks after deleting r = %d, want 0", n)
	}
	if got := w.blob(a); got != "" {
		t.Errorf("a's blob after deleting r = %q, want empty", got)
	}

	deleteUser(a)
	if n := w.count("SELECT COUNT(*) FROM blocks", nil); n != 0 {
		t.Errorf("blocks left after deleting a = %d, want 0", n)
	}
	if n := w.count("SELECT COUNT(*) FROM user_blocked_actors WHERE user = {:u}", dbx.Params{"u": a.GetString("user")}); n != 0 {
		t.Errorf("the deleted user's cache rows = %d, want 0", n)
	}
	if got := w.blob(c); got != "" {
		t.Errorf("c's blob after deleting a = %q, want empty", got)
	}
}

func TestBlockBlobRepair(t *testing.T) {
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", "fde406459dc1f6ca6f348e1f44a9a2af")
	f := newRecordHooksFixture(t)
	f.bindHooks()
	w := &sideWorld{t: t, f: f}

	a, b, c := f.registeredActor("a"), f.registeredActor("b"), f.registeredActor("c")
	remote := f.save("activitypub_actors", map[string]any{"preferred_username": "r",
		"iri": "https://remote.example/users/r", "inbox": "https://remote.example/inbox"})
	f.save("blocks", map[string]any{"blocker": a.Id, "blocked": b.Id})
	f.save("blocks", map[string]any{"blocker": a.Id, "blocked": c.Id})
	if got := w.blob(a); got != b.Id+","+c.Id {
		t.Fatalf("blob = %q, want b and c", got)
	}

	// A raw delete bypasses the hooks and leaves the cached list stale.
	if _, err := f.app.DB().NewQuery("DELETE FROM blocks WHERE blocker = {:a} AND blocked = {:b}").
		Bind(dbx.Params{"a": a.Id, "b": b.Id}).Execute(); err != nil {
		t.Fatal(err)
	}
	if got := w.blob(a); got != b.Id+","+c.Id {
		t.Fatalf("blob = %q, want it stale", got)
	}
	if err := util.RebuildBlockedActors(f.app, a.Id); err != nil {
		t.Fatal(err)
	}
	if got := w.blob(a); got != c.Id {
		t.Errorf("repaired blob = %q, want %q", got, c.Id)
	}

	if err := util.RebuildBlockedActors(f.app, "doesnotexist00"); err != nil {
		t.Errorf("rebuild for a missing actor = %v, want nil", err)
	}
	if err := util.RebuildBlockedActors(f.app, remote.Id); err != nil {
		t.Errorf("rebuild for a remote actor = %v, want nil", err)
	}
	if n := w.count("SELECT COUNT(*) FROM user_blocked_actors", nil); n != 1 {
		t.Errorf("cache rows = %d, want only a's", n)
	}
}
