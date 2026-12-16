package federation

import (
	"context"
	"fmt"
	"sort"
	"strings"
	"testing"
	"time"

	pub "github.com/go-ap/activitypub"
	"github.com/pocketbase/pocketbase/core"
)

const (
	susLenaIRI      = "https://trails.example.com/api/v1/activitypub/user/lena"
	susMaxIRI       = "https://trails.example.com/api/v1/activitypub/user/max"
	susAliceIRI     = "https://remote.example/api/v1/activitypub/user/alice"
	susLenaTrailIRI = "https://trails.example.com/api/v1/trail/lt1"
)

// suspensionInbox is a receiving server with a local person lena who owns a
// trail, a second local person max, a remote person alice, and a delivery
// target for each remote person.
type suspensionInbox struct {
	app    core.App
	in     *inboxes
	origin *actorOrigin
	lena   *core.Record
	max    *core.Record
	alice  *core.Record
}

func newSuspensionInbox(t *testing.T) *suspensionInbox {
	t.Helper()
	app := newActorRefreshApp(t)
	addTrailsCollection(t, app)
	addFeedCollection(t, app)
	addBlocksCollection(t, app)
	for _, def := range []struct {
		name   string
		fields []core.Field
	}{
		{"trail_like", []core.Field{&core.TextField{Name: "trail"}, &core.TextField{Name: "actor"}}},
		{"trail_share", []core.Field{&core.TextField{Name: "trail"}, &core.TextField{Name: "actor"}, &core.TextField{Name: "permission"}}},
		{"settings", []core.Field{&core.TextField{Name: "user"}, &core.JSONField{Name: "notifications"}}},
		{"notifications", []core.Field{
			&core.TextField{Name: "type"}, &core.JSONField{Name: "metadata"}, &core.BoolField{Name: "seen"},
			&core.TextField{Name: "recipient"}, &core.TextField{Name: "author"},
		}},
	} {
		collection := core.NewBaseCollection(def.name)
		collection.Fields.Add(def.fields...)
		if def.name == "trail_like" {
			collection.AddIndex("idx_suspension_trail_like", true, "trail,actor", "")
		}
		if err := app.Save(collection); err != nil {
			t.Fatal(err)
		}
	}

	f := &suspensionInbox{app: app, in: newInboxes(t), origin: newActorOrigin(t)}
	f.lena, _ = createSigningActor(t, app, susLenaIRI)
	f.max, _ = createSigningActor(t, app, susMaxIRI)
	for _, local := range []*core.Record{f.lena, f.max} {
		local.Set("user", "u-"+local.GetString("iri")[strings.LastIndex(local.GetString("iri"), "/")+1:])
		if err := app.Save(local); err != nil {
			t.Fatal(err)
		}
		settings := core.NewRecord(mustCollection(t, app, "settings"))
		settings.Set("user", local.GetString("user"))
		preferences := map[string]any{}
		for _, kind := range []string{"new_follower", "trail_share", "trail_like", "trail_mention", "trail_comment"} {
			preferences[kind] = map[string]bool{"web": true, "email": false}
		}
		settings.Set("notifications", preferences)
		if err := app.Save(settings); err != nil {
			t.Fatal(err)
		}
	}
	saveTrail(t, app, susLenaTrailIRI, f.lena, true)
	f.alice = f.remote(t, susAliceIRI, "alice")
	return f
}

func mustCollection(t *testing.T, app core.App, name string) *core.Collection {
	t.Helper()
	collection, err := app.FindCollectionByNameOrId(name)
	if err != nil {
		t.Fatal(err)
	}
	return collection
}

// remote stores a remote person whose inbox is a counted delivery target.
func (f *suspensionInbox) remote(t *testing.T, iri, name string) *core.Record {
	t.Helper()
	actor := seedRemoteActor(t, f.app, iri, time.Now())
	actor.Set("inbox", f.in.url(name))
	if err := f.app.Save(actor); err != nil {
		t.Fatal(err)
	}
	return actor
}

// hide suspends an account, either from this server or from its origin.
func hide(t *testing.T, app core.App, id, by string) {
	t.Helper()
	actor := reloadActor(t, app, id)
	switch by {
	case "this server":
		actor.Set("suspended_at", time.Now())
	case "origin":
		actor.Set("origin_suspended", true)
	default:
		t.Fatalf("unknown suspension %q", by)
	}
	if err := app.Save(actor); err != nil {
		t.Fatal(err)
	}
}

func (f *suspensionInbox) wire(t *testing.T, activity *pub.Activity) pub.Activity {
	t.Helper()
	decoded, err := UnmarshalInboxActivity(marshalActivity(t, activity))
	if err != nil {
		t.Fatal(err)
	}
	return decoded
}

// deliver hands an activity to the inbox the way a verified delivery arrives.
func (f *suspensionInbox) deliver(t *testing.T, sender, recipient *core.Record, activity pub.Activity) error {
	t.Helper()
	err := ProcessReceivedInboxActivity(f.app, sender, recipient, activity, time.Now())
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	if waitErr := WaitForDeliveries(ctx); waitErr != nil {
		t.Fatal(waitErr)
	}
	return err
}

// snapshot is the content of every table an incoming activity can touch.
func (f *suspensionInbox) snapshot(t *testing.T) string {
	t.Helper()
	var parts []string
	for _, name := range []string{"activitypub_actors", "follows", "trails", "trail_like", "trail_share", "notifications", "feed", "activitypub_activities"} {
		records, err := f.app.FindAllRecords(name)
		if err != nil {
			t.Fatal(err)
		}
		for _, record := range records {
			encoded, err := record.MarshalJSON()
			if err != nil {
				t.Fatal(err)
			}
			parts = append(parts, name+" "+string(encoded))
		}
	}
	sort.Strings(parts)
	return strings.Join(parts, "\n")
}

func susTrailActivity(typ pub.ActivityVocabularyType, actorIRI, trailIRI, name string, recipientIRI string, mention bool) *pub.Activity {
	activity := signedGateCreateTrail(actorIRI, trailIRI)
	activity.Type = typ
	activity.ID = pub.IRI(fmt.Sprintf("%s/activity/%s-%s", actorIRI, strings.ToLower(string(typ)), name))
	object := activity.Object.(*pub.Object)
	object.Name = pub.NaturalLanguageValuesNew(pub.LangRefValueNew(pub.NilLangRef, name))
	if mention {
		tag := pub.MentionNew(pub.IRI(recipientIRI))
		tag.Href = pub.IRI(recipientIRI)
		object.Tag = pub.ItemCollection{tag}
	}
	if typ == pub.AnnounceType {
		activity.To = pub.ItemCollection{pub.IRI(recipientIRI)}
	}
	return activity
}

func susFollowActivity(id, actorIRI, objectIRI string) *pub.Activity {
	follow := pub.FollowNew(pub.IRI(id), pub.IRI(objectIRI))
	follow.Actor = pub.IRI(actorIRI)
	return follow
}

// suspensionCase is one kind of incoming activity. prepare stores what the
// activity refers to before an account is suspended; by is who suspends the
// sender or the recipient, empty for the control run.
type suspensionCase struct {
	name     string
	prepare  func(t *testing.T, f *suspensionInbox, sender *core.Record, by string)
	activity func(t *testing.T, f *suspensionInbox, sender *core.Record) pub.Activity
	// delivers is the inbox name a delivery to the sender's own server would
	// reach, empty when the case sends nothing.
	delivers string
}

func susPrepareNothing(*testing.T, *suspensionInbox, *core.Record, string) {}

func susCases() (dropped, withdrawals []suspensionCase) {
	dropped = []suspensionCase{
		{
			name:     "Follow",
			prepare:  susPrepareNothing,
			delivers: "alice",
			activity: func(t *testing.T, f *suspensionInbox, sender *core.Record) pub.Activity {
				return f.wire(t, susFollowActivity(sender.GetString("iri")+"/activity/follow1", sender.GetString("iri"), susLenaIRI))
			},
		},
		{
			name: "Accept",
			prepare: func(t *testing.T, f *suspensionInbox, sender *core.Record, _ string) {
				follows := mustCollection(t, f.app, "follows")
				follow := core.NewRecord(follows)
				follow.Set("follower", f.lena.Id)
				follow.Set("followee", sender.Id)
				follow.Set("status", "pending")
				if err := f.app.Save(follow); err != nil {
					t.Fatal(err)
				}
			},
			activity: func(t *testing.T, f *suspensionInbox, sender *core.Record) pub.Activity {
				follow := susFollowActivity(susLenaIRI+"/activity/follow2", susLenaIRI, sender.GetString("iri"))
				accept := pub.AcceptNew(pub.IRI(sender.GetString("iri")+"/activity/accept1"), follow)
				accept.Actor = pub.IRI(sender.GetString("iri"))
				return f.wire(t, accept)
			},
		},
		{
			name:    "Create",
			prepare: susPrepareNothing,
			activity: func(t *testing.T, f *suspensionInbox, sender *core.Record) pub.Activity {
				return f.wire(t, susTrailActivity(pub.CreateType, sender.GetString("iri"), "https://remote.example/api/v1/trail/new1", "New", susLenaIRI, false))
			},
		},
		{
			name:    "Create with a mention",
			prepare: susPrepareNothing,
			activity: func(t *testing.T, f *suspensionInbox, sender *core.Record) pub.Activity {
				return f.wire(t, susTrailActivity(pub.CreateType, sender.GetString("iri"), "https://remote.example/api/v1/trail/new2", "Mentioning", susLenaIRI, true))
			},
		},
		{
			name:    "Announce",
			prepare: susPrepareNothing,
			activity: func(t *testing.T, f *suspensionInbox, sender *core.Record) pub.Activity {
				return f.wire(t, susTrailActivity(pub.AnnounceType, sender.GetString("iri"), "https://remote.example/api/v1/trail/shared1", "Shared", susLenaIRI, false))
			},
		},
		{
			name:    "Like",
			prepare: susPrepareNothing,
			activity: func(t *testing.T, f *suspensionInbox, sender *core.Record) pub.Activity {
				like := pub.LikeNew(pub.IRI(sender.GetString("iri")+"/activity/like1"), pub.IRI(susLenaTrailIRI))
				like.Actor = pub.IRI(sender.GetString("iri"))
				return f.wire(t, like)
			},
		},
		{
			name: "Update of a trail",
			prepare: func(t *testing.T, f *suspensionInbox, sender *core.Record, _ string) {
				if err := f.deliver(t, sender, f.lena, f.wire(t, susTrailActivity(pub.CreateType, sender.GetString("iri"), "https://remote.example/api/v1/trail/t1", "Before", susLenaIRI, false))); err != nil {
					t.Fatal(err)
				}
			},
			activity: func(t *testing.T, f *suspensionInbox, sender *core.Record) pub.Activity {
				return f.wire(t, susTrailActivity(pub.UpdateType, sender.GetString("iri"), "https://remote.example/api/v1/trail/t1", "After", susLenaIRI, false))
			},
		},
	}
	withdrawals = []suspensionCase{
		{
			name: "Delete of the own trail",
			prepare: func(t *testing.T, f *suspensionInbox, sender *core.Record, _ string) {
				saveTrail(t, f.app, "https://remote.example/api/v1/trail/own1", sender, true)
			},
			activity: func(t *testing.T, f *suspensionInbox, sender *core.Record) pub.Activity {
				del := pub.DeleteNew(pub.IRI("https://remote.example/api/v1/trail/own1/delete"), pub.IRI("https://remote.example/api/v1/trail/own1"))
				del.Actor = pub.IRI(sender.GetString("iri"))
				return f.wire(t, del)
			},
		},
		{
			name: "Undo of a like",
			prepare: func(t *testing.T, f *suspensionInbox, sender *core.Record, _ string) {
				trail, err := f.app.FindFirstRecordByData("trails", "iri", susLenaTrailIRI)
				if err != nil {
					t.Fatal(err)
				}
				saveTrailLike(t, f.app, trail, sender)
			},
			activity: func(t *testing.T, f *suspensionInbox, sender *core.Record) pub.Activity {
				like := pub.LikeNew(pub.IRI(sender.GetString("iri")+"/activity/like1"), pub.IRI(susLenaTrailIRI))
				like.Actor = pub.IRI(sender.GetString("iri"))
				undo := pub.UndoNew(pub.IRI(sender.GetString("iri")+"/activity/undo1"), like)
				undo.Actor = pub.IRI(sender.GetString("iri"))
				return f.wire(t, undo)
			},
		},
		{
			name: "Undo of a follow",
			prepare: func(t *testing.T, f *suspensionInbox, sender *core.Record, _ string) {
				follow := core.NewRecord(mustCollection(t, f.app, "follows"))
				follow.Set("follower", sender.Id)
				follow.Set("followee", f.lena.Id)
				follow.Set("status", "accepted")
				if err := f.app.Save(follow); err != nil {
					t.Fatal(err)
				}
			},
			activity: func(t *testing.T, f *suspensionInbox, sender *core.Record) pub.Activity {
				follow := susFollowActivity(sender.GetString("iri")+"/activity/follow1", sender.GetString("iri"), susLenaIRI)
				undo := pub.UndoNew(pub.IRI(sender.GetString("iri")+"/activity/undo2"), follow)
				undo.Actor = pub.IRI(sender.GetString("iri"))
				return f.wire(t, undo)
			},
		},
	}
	return dropped, withdrawals
}

// susOwnAccountUpdate is the Update of the sender's own account. The sender's
// server answers with the state the other side of the suspension is not in, so
// that applying it changes the stored row.
func susOwnAccountUpdate() suspensionCase {
	return suspensionCase{
		name: "Update of the own account",
		prepare: func(t *testing.T, f *suspensionInbox, sender *core.Record, by string) {
			marker := ``
			if by == "this server" {
				marker = `true`
			}
			f.origin.serve(sender.GetString("iri"), 200, actorDocumentJSON(sender.GetString("iri"), marker, marker != ""))
		},
		activity: func(t *testing.T, f *suspensionInbox, sender *core.Record) pub.Activity {
			body := actorUpdateBody(sender.GetString("iri"), fmt.Sprintf("%q", sender.GetString("iri")))
			activity, err := UnmarshalInboxActivity(body)
			if err != nil {
				t.Fatal(err)
			}
			return activity
		},
	}
}

// runSuspensionCase delivers the activity of a case: once from a sender or to a
// recipient that is not suspended, which has to change something, and then
// once for every kind of suspension, which has to change nothing or, for a
// withdrawal, something as well.
func runSuspensionCase(t *testing.T, tc suspensionCase, recipientSuspended, mustChange bool) {
	t.Helper()
	scenarios := []string{"this server", "origin"}
	if !mustChange {
		scenarios = append([]string{""}, scenarios...)
	}
	for _, by := range scenarios {
		name := "suspended by " + by
		if by == "" {
			name = "control, nobody suspended"
		}
		t.Run(name, func(t *testing.T) {
			f := newSuspensionInbox(t)
			tc.prepare(t, f, f.alice, by)
			if by != "" {
				if recipientSuspended {
					hide(t, f.app, f.lena.Id, by)
				} else {
					hide(t, f.app, f.alice.Id, by)
				}
			}
			recipient := reloadActor(t, f.app, f.lena.Id)
			before, deliveredBefore := f.snapshot(t), f.in.count("alice")
			activity := tc.activity(t, f, f.alice)

			// The sender is passed as it was loaded before the suspension.
			if err := f.deliver(t, f.alice, recipient, activity); err != nil {
				t.Fatalf("the sender must be answered with success: %v", err)
			}

			changed := f.snapshot(t) != before
			dropped := by != "" && !mustChange
			switch {
			case dropped && changed:
				t.Fatal("a dropped activity changed a row")
			case !dropped && !changed:
				t.Fatal("the activity changed nothing, so the test shows nothing")
			}
			if dropped && f.in.count("alice") != deliveredBefore {
				t.Fatal("a dropped activity caused a delivery")
			}
			if by == "" && tc.delivers != "" && f.in.wait(tc.delivers, 1, 5*time.Second) == 0 {
				t.Fatal("the control run delivered nothing, so the delivery check shows nothing")
			}
		})
	}
}

func TestInboxSuspendedSender(t *testing.T) {
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", likeTestKey)
	dropped, withdrawals := susCases()
	for _, tc := range dropped {
		t.Run(tc.name+" is dropped", func(t *testing.T) { runSuspensionCase(t, tc, false, false) })
	}
	for _, tc := range append(withdrawals, susOwnAccountUpdate()) {
		t.Run(tc.name+" still works", func(t *testing.T) { runSuspensionCase(t, tc, false, true) })
	}

	t.Run("a sender read before its suspension is dropped", func(t *testing.T) {
		f := newSuspensionInbox(t)
		stale := reloadActor(t, f.app, f.alice.Id)
		hide(t, f.app, f.alice.Id, "this server")
		before := f.snapshot(t)
		activity := f.wire(t, susTrailActivity(pub.CreateType, susAliceIRI, "https://remote.example/api/v1/trail/late1", "Late", susLenaIRI, false))
		if err := f.deliver(t, stale, f.lena, activity); err != nil {
			t.Fatal(err)
		}
		if f.snapshot(t) != before {
			t.Fatal("a delivery from an account suspended after its signature was checked changed a row")
		}
	})

	t.Run("a suspended local account is dropped as well", func(t *testing.T) {
		f := newSuspensionInbox(t)
		hide(t, f.app, f.max.Id, "this server")
		before := f.snapshot(t)
		like := pub.LikeNew(pub.IRI(susMaxIRI+"/activity/like1"), pub.IRI(susLenaTrailIRI))
		like.Actor = pub.IRI(susMaxIRI)
		if err := f.deliver(t, reloadActor(t, f.app, f.max.Id), f.lena, f.wire(t, like)); err != nil {
			t.Fatal(err)
		}
		if f.snapshot(t) != before {
			t.Fatal("a like of a suspended local account was delivered")
		}
	})

	t.Run("a suspended sender that is not stored is dropped", func(t *testing.T) {
		f := newSuspensionInbox(t)
		unsaved := core.NewRecord(mustCollection(t, f.app, "activitypub_actors"))
		unsaved.Set("iri", "https://remote.example/api/v1/activitypub/user/ghost")
		unsaved.Set("origin_suspended", true)
		before := f.snapshot(t)
		activity := f.wire(t, susTrailActivity(pub.CreateType, unsaved.GetString("iri"), "https://remote.example/api/v1/trail/ghost1", "Ghost", susLenaIRI, false))
		if err := f.deliver(t, unsaved, f.lena, activity); err != nil {
			t.Fatal(err)
		}
		if f.snapshot(t) != before {
			t.Fatal("a suspended sender without a stored row was processed")
		}
	})
}

func TestInboxSuspendedRecipient(t *testing.T) {
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", likeTestKey)
	dropped, withdrawals := susCases()
	// The sender is an ordinary remote account here and the recipient is the
	// suspended one. An Update, like a Delete or an Undo, is still taken: it
	// changes what its sender already put there.
	for _, tc := range dropped {
		if tc.name == "Update of a trail" {
			withdrawals = append(withdrawals, tc)
			continue
		}
		t.Run(tc.name+" is dropped", func(t *testing.T) { runSuspensionCase(t, tc, true, false) })
	}
	for _, tc := range withdrawals {
		t.Run(tc.name+" still works", func(t *testing.T) { runSuspensionCase(t, tc, true, true) })
	}

	t.Run("deliveries between local accounts are not dropped", func(t *testing.T) {
		f := newSuspensionInbox(t)
		hide(t, f.app, f.lena.Id, "this server")
		before := f.snapshot(t)
		like := pub.LikeNew(pub.IRI(susMaxIRI+"/activity/like1"), pub.IRI(susLenaTrailIRI))
		like.Actor = pub.IRI(susMaxIRI)
		if err := f.deliver(t, f.max, reloadActor(t, f.app, f.lena.Id), f.wire(t, like)); err != nil {
			t.Fatal(err)
		}
		if f.snapshot(t) == before {
			t.Fatal("a delivery between two local accounts was dropped")
		}
	})

	t.Run("the instance actor is never a suspended recipient", func(t *testing.T) {
		f := newSuspensionInbox(t)
		instance := createTestActor(t, f.app, refreshInstIRI, "instance", true)
		hide(t, f.app, instance.Id, "this server")
		before := f.snapshot(t)
		activity := f.wire(t, susTrailActivity(pub.CreateType, susAliceIRI, "https://remote.example/api/v1/trail/inst1", "ToInstance", refreshInstIRI, false))
		if err := f.deliver(t, f.alice, reloadActor(t, f.app, instance.Id), activity); err != nil {
			t.Fatal(err)
		}
		if f.snapshot(t) == before {
			t.Fatal("a delivery to the instance actor was dropped")
		}
	})
}
