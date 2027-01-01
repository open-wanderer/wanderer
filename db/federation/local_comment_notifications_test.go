package federation

import (
	"context"
	"testing"
	"time"

	pub "github.com/go-ap/activitypub"
	"github.com/pocketbase/pocketbase/core"
)

// localNotificationFixture is a trail with three accounts of this instance:
// its author, someone writing on it, and someone they mention.
type localNotificationFixture struct {
	*trailMentionFixture
	trailAuthor, writer, mentioned *core.Record
}

func newLocalNotificationFixture(t *testing.T) *localNotificationFixture {
	t.Helper()
	f := &localNotificationFixture{trailMentionFixture: newTrailMentionFixture(t)}
	account := func(name string) *core.Record {
		actor := f.localActor(t, name)
		settings, err := f.app.FindFirstRecordByData("settings", "user", actor.GetString("user"))
		if err != nil {
			t.Fatal(err)
		}
		preferences := map[string]any{}
		for _, typ := range []string{"trail_comment", "comment_mention", "summit_log_create", "summit_log_mention"} {
			preferences[typ] = map[string]any{"web": true, "email": false}
		}
		settings.Set("notifications", preferences)
		if err := f.app.Save(settings); err != nil {
			t.Fatal(err)
		}
		return actor
	}
	f.trailAuthor, f.writer, f.mentioned = account("trailauthor"), account("writer"), account("mentioned")
	return f
}

// received returns how often each account got each type of notification.
func (f *localNotificationFixture) received(t *testing.T) map[string]int {
	t.Helper()
	ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
	defer cancel()
	if err := WaitForDeliveries(ctx); err != nil {
		t.Fatal(err)
	}
	records, err := f.app.FindAllRecords("notifications")
	if err != nil {
		t.Fatal(err)
	}
	got := map[string]int{}
	for _, r := range records {
		if r.GetString("author") != f.writer.Id {
			t.Errorf("notification author is %q, want the writer", r.GetString("author"))
		}
		var metadata map[string]string
		if err := r.UnmarshalJSONField("metadata", &metadata); err != nil {
			t.Fatal(err)
		}
		if metadata["trail_id"] == "" || metadata["trail_name"] != "Peak" || metadata["trail_author"] == "" {
			t.Errorf("notification does not name the trail: %v", metadata)
		}
		recipient, err := f.app.FindRecordById("activitypub_actors", r.GetString("recipient"))
		if err != nil {
			t.Fatal(err)
		}
		got[recipient.GetString("preferred_username")+" "+r.GetString("type")]++
	}
	return got
}

func assertReceived(t *testing.T, got, want map[string]int) {
	t.Helper()
	if len(got) != len(want) {
		t.Fatalf("notifications = %v, want %v", got, want)
	}
	for k, n := range want {
		if got[k] != n {
			t.Fatalf("notifications = %v, want %v", got, want)
		}
	}
}

func TestLocalCommentAndSummitLogNotifyLocalAccounts(t *testing.T) {
	const mention = `<p><a class="mention" href="/profile/@mentioned">@mentioned</a> and again <a class="mention">@mentioned</a></p>`
	for _, c := range []struct {
		collection, path, created, mentionedAs string
		send                                   func(core.App, context.Context, *core.Record, pub.ActivityVocabularyType) error
	}{
		{"comments", "comment", "trail_comment", "comment_mention", CreateCommentActivity},
		{"summit_logs", "summit-log", "summit_log_create", "summit_log_mention", CreateSummitLogActivity},
	} {
		write := func(t *testing.T, f *localNotificationFixture, author *core.Record, public bool, text string, typ pub.ActivityVocabularyType) {
			t.Helper()
			trail := f.record(t, "trails", map[string]any{"author": f.trailAuthor.Id, "name": "Peak", "public": public}, "trail")
			record := f.record(t, c.collection, map[string]any{"author": author.Id, "trail": trail.Id, "text": text}, c.path)
			if err := c.send(f.app, context.Background(), record, typ); err != nil {
				t.Fatal(err)
			}
		}

		t.Run(c.collection+" notifies the trail author and the mentioned account once", func(t *testing.T) {
			f := newLocalNotificationFixture(t)
			// Following the writer brings the activity to the same inboxes.
			f.follow(t, f.mentioned, f.writer)
			f.follow(t, f.trailAuthor, f.writer)
			write(t, f, f.writer, true, mention, pub.CreateType)
			assertReceived(t, f.received(t), map[string]int{"trailauthor " + c.created: 1, "mentioned " + c.mentionedAs: 1})
		})

		t.Run(c.collection+" edited only notifies the mentioned account", func(t *testing.T) {
			f := newLocalNotificationFixture(t)
			write(t, f, f.writer, true, mention, pub.UpdateType)
			assertReceived(t, f.received(t), map[string]int{"mentioned " + c.mentionedAs: 1})
		})

		t.Run(c.collection+" does not notify followers or the writer", func(t *testing.T) {
			f := newLocalNotificationFixture(t)
			f.follow(t, f.mentioned, f.trailAuthor)
			write(t, f, f.trailAuthor, true, `<p><a class="mention">@trailauthor</a></p>`, pub.CreateType)
			assertReceived(t, f.received(t), map[string]int{})
		})

		t.Run(c.collection+" on a private trail notifies nobody", func(t *testing.T) {
			f := newLocalNotificationFixture(t)
			write(t, f, f.writer, false, mention, pub.CreateType)
			assertReceived(t, f.received(t), map[string]int{})
		})
	}
}

// Most inboxes belong to followers, who must not cost a lookup each: with a
// trail that cannot be found, only a delivery that looks it up fails.
func TestLocalCommentAndSummitLogOnlyLoadTrailForNotifiedAccounts(t *testing.T) {
	f := newLocalNotificationFixture(t)
	follower := f.localActor(t, "follower")
	mention := pub.MentionNew(pub.IRI(f.mentioned.GetString("iri")))
	mention.Href = pub.IRI(f.mentioned.GetString("iri"))

	for kind, process := range map[string]func(pub.Activity, core.App, *core.Record, *core.Record) error{
		"comment":    processCreateOrUpdateCommentActivity,
		"summit-log": processCreateOrUpdateSummitLogActivity,
	} {
		for _, c := range []struct {
			name      string
			typ       pub.ActivityVocabularyType
			recipient *core.Record
			loads     bool
		}{
			{"created, follower", pub.CreateType, follower, false},
			{"edited, follower", pub.UpdateType, follower, false},
			{"edited, trail author", pub.UpdateType, f.trailAuthor, false},
			{"created, trail author", pub.CreateType, f.trailAuthor, true},
			{"edited, mentioned account", pub.UpdateType, f.mentioned, true},
		} {
			t.Run(kind+" "+c.name, func(t *testing.T) {
				to := pub.ItemCollection{pub.PublicNS, pub.IRI(f.trailAuthor.GetString("iri"))}
				object := &pub.Object{
					ID:        pub.IRI("https://local.example/api/v1/" + kind + "/entry"),
					Type:      pub.NoteType,
					To:        to,
					InReplyTo: pub.IRI("https://local.example/api/v1/trail/missing"),
					Content:   pub.NaturalLanguageValuesNew(pub.LangRefValueNew(pub.NilLangRef, "text")),
					Tag:       pub.ItemCollection{mention},
				}
				err := process(pub.Activity{Type: c.typ, To: to, Object: object}, f.app, f.writer, c.recipient)
				if loaded := err != nil; loaded != c.loads {
					t.Errorf("trail loaded = %v, want %v (error: %v)", loaded, c.loads, err)
				}
			})
		}
	}
}
