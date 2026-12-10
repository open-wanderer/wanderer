package main

import (
	"errors"
	"strings"
	"testing"
	"time"

	"pocketbase/util"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// A rebuild that starts while another writer holds the database must read the
// blocks rows after that writer committed. Otherwise it caches the list as it
// was before the commit and overwrites the newer rebuild.
func TestBlockBlobRebuildReadsAfterConcurrentWriter(t *testing.T) {
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", "fde406459dc1f6ca6f348e1f44a9a2af")
	f := newRecordHooksFixture(t)
	f.bindHooks()
	w := &sideWorld{t: t, f: f}

	a, x, y := f.registeredActor("a"), f.registeredActor("x"), f.registeredActor("y")
	f.save("blocks", map[string]any{"blocker": a.Id, "blocked": x.Id})
	f.save("blocks", map[string]any{"blocker": a.Id, "blocked": y.Id})
	if got := w.blob(a); !sameIDs(strings.Split(got, ","), x.Id, y.Id) {
		t.Fatalf("blob = %q, want x and y", got)
	}

	done := make(chan error, 1)
	err := f.app.RunInTransaction(func(tx core.App) error {
		if _, err := tx.DB().NewQuery("DELETE FROM blocks WHERE blocker = {:a} AND blocked = {:b}").
			Bind(dbx.Params{"a": a.Id, "b": y.Id}).Execute(); err != nil {
			return err
		}
		go func() { done <- util.RebuildBlockedActors(f.app, a.Id) }()
		// Give the rebuild time to read before this transaction commits.
		time.Sleep(300 * time.Millisecond)
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	if err := <-done; err != nil {
		t.Fatal(err)
	}
	if got := w.blob(a); got != x.Id {
		t.Fatalf("blob = %q after the concurrent unblock, want only x", got)
	}
}

// A rebuild inside a caller's transaction joins it instead of waiting for a
// second writer, and its cache write rolls back with the caller's work.
func TestBlockBlobRebuildJoinsTransaction(t *testing.T) {
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", "fde406459dc1f6ca6f348e1f44a9a2af")
	f := newRecordHooksFixture(t)
	f.bindHooks()
	w := &sideWorld{t: t, f: f}

	a, x, y := f.registeredActor("a"), f.registeredActor("x"), f.registeredActor("y")
	f.save("blocks", map[string]any{"blocker": a.Id, "blocked": x.Id})
	f.save("blocks", map[string]any{"blocker": a.Id, "blocked": y.Id})

	errRollback := errors.New("roll back")
	err := f.app.RunInTransaction(func(tx core.App) error {
		if _, err := tx.DB().NewQuery("DELETE FROM blocks WHERE blocked = {:b}").
			Bind(dbx.Params{"b": y.Id}).Execute(); err != nil {
			return err
		}
		if err := util.RebuildBlockedActors(tx, a.Id); err != nil {
			return err
		}
		return errRollback
	})
	if err != errRollback {
		t.Fatalf("transaction = %v, want the rollback error", err)
	}
	if got := w.blob(a); !sameIDs(strings.Split(got, ","), x.Id, y.Id) {
		t.Fatalf("blob = %q after rollback, want it unchanged", got)
	}
}
