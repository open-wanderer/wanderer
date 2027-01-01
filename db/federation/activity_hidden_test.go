package federation

import (
	"testing"
	"time"

	"github.com/pocketbase/pocketbase/core"
)

// Likes, their Undos and a Delete addressed to whoever held a copy name
// people the public listing of activitypub_activities must not show.

func addHiddenField(t *testing.T, app core.App) {
	t.Helper()
	activities, err := app.FindCollectionByNameOrId("activitypub_activities")
	if err != nil {
		t.Fatal(err)
	}
	if activities.Fields.GetByName("hidden") == nil {
		activities.Fields.Add(&core.BoolField{Name: "hidden"})
		if err := app.Save(activities); err != nil {
			t.Fatal(err)
		}
	}
}

func recordedActivity(t *testing.T, app core.App, typ string) *core.Record {
	t.Helper()
	r, err := app.FindFirstRecordByData("activitypub_activities", "type", typ)
	if err != nil {
		t.Fatalf("no %s recorded: %v", typ, err)
	}
	return r
}

func TestLikeAndUnlikeAreHidden(t *testing.T) {
	in := newInboxes(t)
	a := newLikeSender(t, in, true)
	addHiddenField(t, a.app)

	like := saveTrailLike(t, a.app, a.trail, a.bob)
	if err := CreateLikeActivity(a.app, like); err != nil {
		t.Fatal(err)
	}
	in.wait("carol", 1, 5*time.Second)
	if err := CreateUnlikeActivity(a.app, like); err != nil {
		t.Fatal(err)
	}
	in.wait("carol", 2, 5*time.Second)

	for _, typ := range []string{"Like", "Undo"} {
		if !recordedActivity(t, a.app, typ).GetBool("hidden") {
			t.Errorf("the %s is listed", typ)
		}
	}
}

func TestDeleteNamingHoldersIsHidden(t *testing.T) {
	t.Run("FollowersOnly", func(t *testing.T) {
		f := setupTrailDeleteTestApp(t)
		addHiddenField(t, f.app)

		trail := f.localTrail(t, f.actor(t, "b", true), true)
		f.sendTrailDelete(t, trail)

		if recordedActivity(t, f.app, "Delete").GetBool("hidden") {
			t.Fatal("a Delete addressed to followers alone is hidden")
		}
	})

	t.Run("SharedTrail", func(t *testing.T) {
		f := setupTrailDeleteTestApp(t)
		addHiddenField(t, f.app)

		trail := f.localTrail(t, f.actor(t, "b", true), true)
		f.interaction(t, "trail_share", "actor", f.actor(t, "sharee", false), trail)
		f.sendTrailDelete(t, trail)

		if !recordedActivity(t, f.app, "Delete").GetBool("hidden") {
			t.Fatal("a Delete naming the share recipient is listed")
		}
	})

	t.Run("SharedList", func(t *testing.T) {
		f := setupTrailDeleteTestApp(t)
		addHiddenField(t, f.app)

		list := f.localContent(t, f.lists, "list", f.actor(t, "b", true), true)
		f.interaction(t, "list_share", "actor", f.actor(t, "sharee", false), list)
		f.sendListDelete(t, list)

		if !recordedActivity(t, f.app, "Delete").GetBool("hidden") {
			t.Fatal("a Delete naming the share recipient is listed")
		}
	})
}
