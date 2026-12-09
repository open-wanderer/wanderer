package federation

import (
	"testing"

	pub "github.com/go-ap/activitypub"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// addBlocksCollection adds the minimal blocks collection the block helpers
// read; the inbox test app has none.
func addBlocksCollection(t *testing.T, app core.App) {
	t.Helper()
	actors, err := app.FindCollectionByNameOrId("activitypub_actors")
	if err != nil {
		t.Fatal(err)
	}
	blocks := core.NewBaseCollection("blocks")
	blocks.Fields.Add(
		&core.RelationField{Name: "blocker", CollectionId: actors.Id, MaxSelect: 1},
		&core.RelationField{Name: "blocked", CollectionId: actors.Id, MaxSelect: 1},
	)
	if err := app.Save(blocks); err != nil {
		t.Fatal(err)
	}
}

func blockActor(t *testing.T, app core.App, blocker, blocked *core.Record) {
	t.Helper()
	collection, err := app.FindCollectionByNameOrId("blocks")
	if err != nil {
		t.Fatal(err)
	}
	record := core.NewRecord(collection)
	record.Set("blocker", blocker.Id)
	record.Set("blocked", blocked.Id)
	if err := app.Save(record); err != nil {
		t.Fatal(err)
	}
}

func activitiesOfType(t *testing.T, app core.App, typ pub.ActivityVocabularyType) int {
	t.Helper()
	n, err := app.CountRecords("activitypub_activities", dbx.HashExp{"type": string(typ)})
	if err != nil {
		t.Fatal(err)
	}
	return int(n)
}

func TestFollowFromBlockedRemoteStaysPending(t *testing.T) {
	app := newLifecycleTestApp(t)
	addBlocksCollection(t, app)
	person := createTestActor(t, app, lifecycleLocalPerson, "person", true)
	remote := createTestActor(t, app, lifecycleRemotePerson, "", false)
	blockActor(t, app, person, remote)

	for _, id := range []string{
		"https://peer.example.com/api/v1/activitypub/activity/b1",
		"https://peer.example.com/api/v1/activitypub/activity/b2",
	} {
		follow := lifecycleFollow(id, remote.GetString("iri"), person.GetString("iri"))
		if err := ProcessFollowActivity(app, remote, follow); err != nil {
			t.Fatalf("Follow %s: %v", id, err)
		}
		if n := lifecycleCountRows(t, app); n != 1 {
			t.Fatalf("want one follows row after %s, got %d", id, n)
		}
		row := lifecycleRow(t, app, remote.Id, person.Id)
		if row == nil || row.GetString("status") != "pending" {
			t.Fatalf("want a pending row after %s, got %v", id, row)
		}
		if n := activitiesOfType(t, app, pub.AcceptType); n != 0 {
			t.Fatalf("an Accept was stored for a blocked follower")
		}
		if n := activitiesOfType(t, app, pub.RejectType); n != 0 {
			t.Fatalf("a Reject was stored for a blocked follower")
		}
	}
}

func TestFollowFromUnblockedRemoteUnchanged(t *testing.T) {
	app := newLifecycleTestApp(t)
	addBlocksCollection(t, app)
	person := createTestActor(t, app, lifecycleLocalPerson, "person", true)
	remote := createTestActor(t, app, lifecycleRemotePerson, "", false)
	other := createTestActor(t, app, "https://peer.example.com/api/v1/activitypub/user/eve", "", false)
	// A block that does not involve the follower changes nothing for it.
	blockActor(t, app, person, other)

	follow := lifecycleFollow("https://peer.example.com/api/v1/activitypub/activity/u1", remote.GetString("iri"), person.GetString("iri"))
	// Delivering the Accept fails to sign in tests; the stored state is what matters.
	_ = ProcessFollowActivity(app, remote, follow)
	row := lifecycleRow(t, app, remote.Id, person.Id)
	if row == nil || row.GetString("status") != "accepted" {
		t.Fatalf("want one accepted row, got %v", row)
	}
	if n := activitiesOfType(t, app, pub.AcceptType); n != 1 {
		t.Fatalf("want one stored Accept, got %d", n)
	}
}
