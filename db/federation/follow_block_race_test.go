package federation

import (
	"testing"
	"time"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// blockWithCleanup creates the block the way the create request does: the row
// and the removal of the pair's follows commit together.
func blockWithCleanup(app core.App, blocker, blocked *core.Record) error {
	collection, err := app.FindCollectionByNameOrId("blocks")
	if err != nil {
		return err
	}
	return app.RunInTransaction(func(txApp core.App) error {
		record := core.NewRecord(collection)
		record.Set("blocker", blocker.Id)
		record.Set("blocked", blocked.Id)
		if err := txApp.Save(record); err != nil {
			return err
		}
		_, err := txApp.DB().NewQuery(`
			DELETE FROM follows
			WHERE (follower = {:a} AND followee = {:b}) OR (follower = {:b} AND followee = {:a})
		`).Bind(dbx.Params{"a": blocker.Id, "b": blocked.Id}).Execute()
		return err
	})
}

// A block that commits while an inbound Follow is being stored must not leave
// an accepted follow behind: it either finds the block and parks the follow, or
// its cleanup removes the follow that was stored first.
func TestInboundFollowRacingABlockLeavesNoAcceptedFollow(t *testing.T) {
	app := newLifecycleTestApp(t)
	addBlocksCollection(t, app)
	person := createTestActor(t, app, lifecycleLocalPerson, "person", true)
	remote := createTestActor(t, app, lifecycleRemotePerson, "", false)

	// The block starts when the follow is about to be inserted, that is after
	// the follow's own lookup of the blocks.
	blocked := make(chan error, 1)
	fired := false
	app.OnRecordCreate("follows").BindFunc(func(e *core.RecordEvent) error {
		if !fired {
			fired = true
			go func() { blocked <- blockWithCleanup(app, person, remote) }()
			// A writer that is not blocked finishes within this time.
			time.Sleep(300 * time.Millisecond)
		}
		return e.Next()
	})

	follow := lifecycleFollow("https://peer.example.com/api/v1/activitypub/activity/race1", remote.GetString("iri"), person.GetString("iri"))
	// Delivering the Accept fails to sign in tests; the stored state is what matters.
	_ = ProcessFollowActivity(app, remote, follow)
	if err := <-blocked; err != nil {
		t.Fatalf("block: %v", err)
	}

	// The block committed before the insert, so the follow is parked.
	row := lifecycleRow(t, app, remote.Id, person.Id)
	if row == nil || row.GetString("status") != "pending" {
		t.Fatalf("want a pending follow of the blocked actor, got %v", row)
	}
	if n := activitiesOfType(t, app, "Accept"); n != 0 {
		t.Fatalf("%d Accept activities were stored for a follow that was parked", n)
	}
	if n := activitiesOfType(t, app, "Reject"); n != 0 {
		t.Fatalf("%d Reject activities were stored", n)
	}
}

func TestInboundFollowLookupFailureIsAnError(t *testing.T) {
	app := newLifecycleTestApp(t)
	addBlocksCollection(t, app)
	person := createTestActor(t, app, lifecycleLocalPerson, "person", true)
	remote := createTestActor(t, app, lifecycleRemotePerson, "", false)
	if _, err := app.DB().NewQuery("ALTER TABLE blocks RENAME COLUMN blocker TO renamed").Execute(); err != nil {
		t.Fatal(err)
	}

	follow := lifecycleFollow("https://peer.example.com/api/v1/activitypub/activity/fail1", remote.GetString("iri"), person.GetString("iri"))
	if err := ProcessFollowActivity(app, remote, follow); err == nil {
		t.Fatal("a failed block lookup was treated as no block")
	}
	if n := lifecycleCountRows(t, app); n != 0 {
		t.Fatalf("%d follows were stored while the block lookup failed", n)
	}
}
