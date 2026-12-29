package main

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"

	"pocketbase/util"

	pub "github.com/go-ap/activitypub"
	"github.com/pocketbase/pocketbase/core"
)

// A private local trail takes federated comments and summit logs only from
// actors it is shared with. A refused one downloads no attachment, stores
// nothing and notifies nobody.
func TestSignedInboxRepliesRequireAccessToLocalTrail(t *testing.T) {
	for _, collection := range []string{"comments", "summit_logs"} {
		for _, typ := range []pub.ActivityVocabularyType{pub.CreateType, pub.UpdateType} {
			for _, scenario := range []struct {
				name           string
				public, shared bool
				otherShared    bool
				stored         bool
				accepted       bool
			}{
				{name: "private-stranger"},
				{name: "private-shared-with-another-actor", otherShared: true},
				{name: "private-stored-before", stored: true},
				{name: "private-shared", shared: true, accepted: true},
				{name: "public", public: true, accepted: true},
			} {
				t.Run(fmt.Sprintf("%s/%s/%s", collection, typ, scenario.name), func(t *testing.T) {
					f := newTrailMentionInboxFixture(t)
					owner := f.actor(t, "owner", true)
					mentioned := f.actor(t, "mentioned", true)
					sender := f.actor(t, "sender", false)
					other := f.actor(t, "other", false)
					disableNotificationEmails(t, f.app)

					var downloads atomic.Int32
					server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
						downloads.Add(1)
						_, _ = w.Write([]byte(`<gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1"></gpx>`))
					}))
					t.Cleanup(server.Close)
					t.Cleanup(util.SetRemoteAttachmentClientForTesting(server.Client()))

					trail := saveInboundRecord(t, f.app, "trails", map[string]any{"name": "Local", "author": owner.Id, "public": scenario.public, "iri": "https://example.com/api/v1/trail/local"})
					if scenario.shared {
						saveInboundRecord(t, f.app, "trail_share", map[string]any{"trail": trail.Id, "actor": sender.Id, "permission": "view"})
					}
					if scenario.otherShared {
						saveInboundRecord(t, f.app, "trail_share", map[string]any{"trail": trail.Id, "actor": other.Id, "permission": "view"})
					}
					iri := "https://remote.example/api/v1/comment/reply"
					if collection == "summit_logs" {
						iri = "https://remote.example/api/v1/summit-log/reply"
					}
					if scenario.stored {
						saveInboundRecord(t, f.app, collection, map[string]any{"author": sender.Id, "trail": trail.Id, "text": "Original", "iri": iri})
					}

					mention := pub.MentionNew(pub.IRI(mentioned.GetString("iri")))
					mention.Href = pub.IRI(mentioned.GetString("iri"))
					object := &pub.Object{ID: pub.IRI(iri), Type: pub.NoteType, InReplyTo: pub.IRI(trail.GetString("iri")), AttributedTo: pub.IRI(sender.GetString("iri")),
						Content: pub.NaturalLanguageValuesNew(pub.LangRefValueNew(pub.NilLangRef, "Reply")), Tag: pub.ItemCollection{mention}, To: pub.ItemCollection{pub.PublicNS},
						Attachment: pub.ItemCollection{&pub.Object{Type: pub.DocumentType, MediaType: "application/xml+gpx", URL: pub.IRI(server.URL + "/track.gpx")}}}
					activity := pub.Activity{ID: pub.IRI(sender.GetString("iri") + "/activity/reply"), Type: typ, Actor: pub.IRI(sender.GetString("iri")), Object: object, To: pub.ItemCollection{pub.PublicNS}}
					body, err := json.Marshal(activity)
					if err != nil {
						t.Fatal(err)
					}
					if result := f.process(sender, owner, body); result.err != nil || result.status != http.StatusOK {
						t.Fatalf("signed inbox status=%d err=%v", result.status, result.err)
					}

					records, err := f.app.FindAllRecords(collection)
					if err != nil {
						t.Fatal(err)
					}
					notifications, err := f.app.FindAllRecords("notifications")
					if err != nil {
						t.Fatal(err)
					}
					if !scenario.accepted {
						if n := downloads.Load(); n != 0 {
							t.Errorf("refused reply downloaded %d attachments", n)
						}
						if len(notifications) != 0 {
							t.Errorf("refused reply sent %d notifications", len(notifications))
						}
						if scenario.stored {
							if len(records) != 1 || records[0].GetString("text") != "Original" {
								t.Errorf("refused reply changed the stored one: %v", records)
							}
						} else if len(records) != 0 {
							t.Errorf("refused reply was stored: %v", records)
						}
						return
					}
					if len(records) != 1 || records[0].GetString("text") != "Reply" || records[0].GetString("author") != sender.Id || records[0].GetString("trail") != trail.Id {
						t.Fatalf("reply was not stored: %v", records)
					}
					if collection == "summit_logs" && downloads.Load() != 1 {
						t.Errorf("downloads=%d, want 1", downloads.Load())
					}
					recipients := map[string]bool{}
					for _, notification := range notifications {
						recipients[notification.GetString("recipient")] = true
					}
					// An Update of a comment does not notify the trail's author.
					if !recipients[mentioned.Id] || (typ == pub.CreateType && !recipients[owner.Id]) {
						t.Errorf("notified %v, want the mentioned account and, for a Create, the trail's author", recipients)
					}
				})
			}
		}
	}
}

// Likes follow the same rule: a refused one is not stored and the trail's
// author is not notified.
func TestSignedInboxLikesRequireAccessToLocalTrail(t *testing.T) {
	for _, scenario := range []struct {
		name           string
		public, shared bool
		otherShared    bool
		want           int
	}{
		{name: "private-stranger"},
		{name: "private-shared-with-another-actor", otherShared: true},
		{name: "private-shared", shared: true, want: 1},
		{name: "public", public: true, want: 1},
	} {
		t.Run(scenario.name, func(t *testing.T) {
			f := newTrailMentionInboxFixture(t)
			owner := f.actor(t, "owner", true)
			sender := f.actor(t, "sender", false)
			other := f.actor(t, "other", false)
			disableNotificationEmails(t, f.app)

			trail := saveInboundRecord(t, f.app, "trails", map[string]any{"name": "Local", "author": owner.Id, "public": scenario.public, "iri": "https://example.com/api/v1/trail/local"})
			if scenario.shared {
				saveInboundRecord(t, f.app, "trail_share", map[string]any{"trail": trail.Id, "actor": sender.Id, "permission": "view"})
			}
			if scenario.otherShared {
				saveInboundRecord(t, f.app, "trail_share", map[string]any{"trail": trail.Id, "actor": other.Id, "permission": "view"})
			}

			like := pub.LikeNew(pub.IRI(sender.GetString("iri")+"/activity/like"), pub.IRI(trail.GetString("iri")))
			like.Actor = pub.IRI(sender.GetString("iri"))
			body, err := json.Marshal(like)
			if err != nil {
				t.Fatal(err)
			}
			if result := f.process(sender, owner, body); result.err != nil || result.status != http.StatusOK {
				t.Fatalf("signed inbox status=%d err=%v", result.status, result.err)
			}

			for _, collection := range []string{"trail_like", "notifications"} {
				records, err := f.app.FindAllRecords(collection)
				if err != nil {
					t.Fatal(err)
				}
				if len(records) != scenario.want {
					t.Errorf("%s = %d, want %d", collection, len(records), scenario.want)
				}
			}
		})
	}
}

func disableNotificationEmails(t *testing.T, app core.App) {
	t.Helper()
	settings, err := app.FindAllRecords("settings")
	if err != nil {
		t.Fatal(err)
	}
	preferences := map[string]any{}
	for _, typ := range []util.NotificationType{util.CommentMention, util.TrailComment, util.SummitLogMention, util.SummitLogCreate, util.TrailLike} {
		preferences[string(typ)] = map[string]any{"web": true, "email": false}
	}
	for _, record := range settings {
		record.Set("notifications", preferences)
		if err := app.Save(record); err != nil {
			t.Fatal(err)
		}
	}
}
