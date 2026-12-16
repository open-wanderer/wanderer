package federation

import (
	"net/http"
	"strings"
	"testing"
	"time"

	pub "github.com/go-ap/activitypub"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"

	"pocketbase/util"
)

func TestIncomingSummitLogReachesEachRecipientsFeed(t *testing.T) {
	f := setupAddressingTestApp(t)
	sender := f.record(t, "activitypub_actors", map[string]any{"iri": "https://remote.example/users/sender"})
	alice := f.record(t, "activitypub_actors", map[string]any{"iri": "https://local.example/users/alice", "is_local": true, "actor_type": "person"})
	bob := f.record(t, "activitypub_actors", map[string]any{"iri": "https://local.example/users/bob", "is_local": true, "actor_type": "person"})
	instance := f.record(t, "activitypub_actors", map[string]any{"iri": "https://local.example/instance", "is_local": true, "actor_type": "instance"})
	trail := f.record(t, "trails", map[string]any{"iri": "https://remote.example/api/v1/trail/peak", "author": sender.Id, "public": true})

	object := &pub.Object{ID: pub.IRI("https://remote.example/api/v1/summit-log/log"), Type: pub.NoteType,
		AttributedTo: pub.IRI(sender.GetString("iri")), To: pub.ItemCollection{pub.PublicNS},
		InReplyTo: pub.IRI(trail.GetString("iri")), Content: pub.NaturalLanguageValuesNew(pub.LangRefValueNew(pub.NilLangRef, "On top")),
		Tag: pub.ItemCollection{}}
	activity := pub.Activity{Type: pub.CreateType, Object: object, Actor: pub.IRI(sender.GetString("iri"))}

	// The same Create reaches the instance inbox and two user inboxes.
	for _, recipient := range []string{instance.Id, alice.Id, bob.Id} {
		r, err := f.app.FindRecordById("activitypub_actors", recipient)
		if err != nil {
			t.Fatal(err)
		}
		if err := processCreateOrUpdateSummitLogActivity(activity, f.app, sender, r); err != nil {
			t.Fatalf("delivery to %s: %v", r.GetString("iri"), err)
		}
	}

	log, err := f.app.FindFirstRecordByData("summit_logs", "iri", object.ID.String())
	if err != nil {
		t.Fatal(err)
	}
	for _, c := range []struct {
		actor string
		want  int
	}{{alice.Id, 1}, {bob.Id, 1}, {instance.Id, 0}} {
		entries, err := f.app.FindAllRecords("feed", dbx.HashExp{"actor": c.actor, "item": log.Id, "type": "summit_log"})
		if err != nil {
			t.Fatal(err)
		}
		if len(entries) != c.want {
			t.Errorf("actor %s has %d feed entries for the summit log, want %d", c.actor, len(entries), c.want)
		}
		for _, e := range entries {
			if e.GetString("author") != sender.Id {
				t.Errorf("feed entry author is %q, want the sender", e.GetString("author"))
			}
		}
	}
}

func TestLocalSummitLogDeliveryReachesLocalFollowersFeed(t *testing.T) {
	f := setupAddressingTestApp(t)
	author := f.record(t, "activitypub_actors", map[string]any{"iri": "https://local.example/users/author", "is_local": true, "actor_type": "person"})
	follower := f.record(t, "activitypub_actors", map[string]any{"iri": "https://local.example/users/follower", "is_local": true, "actor_type": "person"})
	trail := f.record(t, "trails", map[string]any{"author": author.Id, "public": true}, "trail")
	log := f.record(t, "summit_logs", map[string]any{"author": author.Id, "trail": trail.Id}, "summit-log")

	object := &pub.Object{ID: pub.IRI(log.GetString("iri")), Type: pub.NoteType, AttributedTo: pub.IRI(author.GetString("iri")),
		InReplyTo: pub.IRI(trail.GetString("iri"))}
	activity := pub.Activity{Type: pub.CreateType, Object: object, Actor: pub.IRI(author.GetString("iri"))}

	for _, recipient := range []*struct{ id string }{{follower.Id}, {author.Id}} {
		r, err := f.app.FindRecordById("activitypub_actors", recipient.id)
		if err != nil {
			t.Fatal(err)
		}
		if err := processCreateOrUpdateSummitLogActivity(activity, f.app, author, r); err != nil {
			t.Fatal(err)
		}
	}

	followerEntries, err := f.app.FindAllRecords("feed", dbx.HashExp{"actor": follower.Id, "item": log.Id, "type": "summit_log"})
	if err != nil {
		t.Fatal(err)
	}
	if len(followerEntries) != 1 {
		t.Errorf("follower has %d feed entries for the summit log, want 1", len(followerEntries))
	}
	// The author's own entry is written when the log is created, not on delivery.
	authorEntries, err := f.app.FindAllRecords("feed", dbx.HashExp{"actor": author.Id, "item": log.Id})
	if err != nil {
		t.Fatal(err)
	}
	if len(authorEntries) != 0 {
		t.Errorf("delivery to the author added %d feed entries, want 0", len(authorEntries))
	}
}

func TestIncomingSummitLogConcurrentDeliveriesFeedEveryRecipient(t *testing.T) {
	f := setupAddressingTestApp(t)
	logs, err := f.app.FindCollectionByNameOrId("summit_logs")
	if err != nil {
		t.Fatal(err)
	}
	logs.Fields.Add(&core.FileField{Name: "gpx", MaxSelect: 1})
	logs.AddIndex("idx_feed_race_summit_logs_iri", true, "`iri`", "iri IS NOT NULL AND iri != ''")
	if err := f.app.Save(logs); err != nil {
		t.Fatal(err)
	}
	// The production attachment client refuses loopback.
	t.Cleanup(util.SetRemoteAttachmentClientForTesting(&http.Client{Timeout: 10 * time.Second}))

	sender := f.record(t, "activitypub_actors", map[string]any{"iri": "https://remote.example/users/sender"})
	alice := f.record(t, "activitypub_actors", map[string]any{"iri": "https://local.example/users/alice", "is_local": true, "actor_type": "person"})
	bob := f.record(t, "activitypub_actors", map[string]any{"iri": "https://local.example/users/bob", "is_local": true, "actor_type": "person"})
	instance := f.record(t, "activitypub_actors", map[string]any{"iri": "https://local.example/instance", "is_local": true, "actor_type": "instance"})
	trail := f.record(t, "trails", map[string]any{"iri": "https://remote.example/api/v1/trail/peak", "author": sender.Id, "public": true})

	// Every delivery waits in its GPX download until all have looked the log
	// up and found nothing, so all of them try to insert it.
	recipients := []*core.Record{instance, alice, bob}
	server := raceCreateBarrierServer(t, int32(len(recipients)))
	object := &pub.Object{ID: pub.IRI("https://remote.example/api/v1/summit-log/log"), Type: pub.NoteType,
		AttributedTo: pub.IRI(sender.GetString("iri")), To: pub.ItemCollection{pub.PublicNS},
		InReplyTo: pub.IRI(trail.GetString("iri")), Content: pub.NaturalLanguageValuesNew(pub.LangRefValueNew(pub.NilLangRef, "On top")),
		Tag: pub.ItemCollection{},
		Attachment: pub.ItemCollection{&pub.Object{Type: pub.DocumentType, MediaType: "application/xml+gpx",
			URL: pub.IRI(strings.TrimRight(server.URL, "/") + "/log.gpx")}}}
	activity := pub.Activity{Type: pub.CreateType, Object: object, Actor: pub.IRI(sender.GetString("iri"))}

	for i, err := range raceCreateDeliverConcurrently(f.app, sender, recipients, activity) {
		if err != nil {
			t.Errorf("delivery to %s: %v", recipients[i].GetString("iri"), err)
		}
	}

	if n, err := f.app.CountRecords("summit_logs", dbx.HashExp{"iri": object.ID.String()}); err != nil || n != 1 {
		t.Fatalf("stored %d copies of the summit log (err %v), want 1", n, err)
	}
	log, err := f.app.FindFirstRecordByData("summit_logs", "iri", object.ID.String())
	if err != nil {
		t.Fatal(err)
	}
	for _, c := range []struct {
		actor *core.Record
		want  int64
	}{{alice, 1}, {bob, 1}, {instance, 0}} {
		n, err := f.app.CountRecords("feed", dbx.HashExp{"actor": c.actor.Id, "item": log.Id, "type": "summit_log"})
		if err != nil {
			t.Fatal(err)
		}
		if n != c.want {
			t.Errorf("%s has %d feed entries for the summit log, want %d", c.actor.GetString("iri"), n, c.want)
		}
	}
}
