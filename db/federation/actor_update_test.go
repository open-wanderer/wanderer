package federation

import (
	"bytes"
	"crypto/rand"
	"crypto/rsa"
	"crypto/x509"
	"encoding/json"
	"io"
	"net/http"
	"sync"
	"testing"
	"time"

	pub "github.com/go-ap/activitypub"
	"github.com/pocketbase/pocketbase/core"
	pbtests "github.com/pocketbase/pocketbase/tests"
	"github.com/pocketbase/pocketbase/tools/security"
)

const actorUpdateTestOrigin = "https://local.example"

type actorUpdateFixture struct {
	app   *pbtests.TestApp
	actor *core.Record
	user  *core.Record

	mu       sync.Mutex
	requests []actorUpdateRequest
}

type actorUpdateRequest struct {
	url  string
	body []byte
}

func newActorUpdateFixture(t *testing.T) *actorUpdateFixture {
	t.Helper()
	t.Setenv("ORIGIN", actorUpdateTestOrigin)
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", summitLogTestKey)

	app, err := pbtests.NewTestApp(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(app.Cleanup)
	drainTestAppStartupLogs(t, app)

	settings := core.NewBaseCollection("settings")
	settings.Fields.Add(&core.TextField{Name: "user"}, &core.TextField{Name: "bio"})
	actors := core.NewBaseCollection("activitypub_actors")
	actors.Fields.Add(
		&core.TextField{Name: "iri"},
		&core.TextField{Name: "username"},
		&core.TextField{Name: "preferred_username"},
		&core.TextField{Name: "public_key"},
		&core.TextField{Name: "private_key"},
		&core.TextField{Name: "actor_type"},
		&core.TextField{Name: "user"},
		&core.BoolField{Name: "is_local"},
		&core.DateField{Name: "suspended_at"},
		&core.BoolField{Name: "origin_suspended"},
	)
	activities := core.NewBaseCollection("activitypub_activities")
	activities.Fields.Add(
		&core.TextField{Name: "iri"},
		&core.TextField{Name: "type"},
		&core.JSONField{Name: "to"},
		&core.JSONField{Name: "cc"},
		&core.JSONField{Name: "object"},
		&core.TextField{Name: "actor"},
		&core.DateField{Name: "published"},
	)
	for _, collection := range []*core.Collection{settings, actors, activities} {
		if err := app.Save(collection); err != nil {
			t.Fatal(err)
		}
	}

	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	encrypted, err := security.Encrypt(x509.MarshalPKCS1PrivateKey(key), summitLogTestKey)
	if err != nil {
		t.Fatal(err)
	}

	f := &actorUpdateFixture{app: app}
	f.user = f.save(t, "users", map[string]any{"avatar": "face.jpg"})
	f.save(t, "settings", map[string]any{"user": f.user.Id, "bio": "I walk a lot"})
	f.actor = f.save(t, "activitypub_actors", map[string]any{
		"iri": actorUpdateTestOrigin + "/api/v1/activitypub/user/alice", "username": "Alice Real",
		"preferred_username": "alice", "public_key": "PEM-1", "private_key": encrypted,
		"actor_type": "person", "user": f.user.Id, "is_local": true,
	})

	client := &http.Client{Transport: deliveryPolicyTransport(func(r *http.Request) (*http.Response, error) {
		body, _ := io.ReadAll(r.Body)
		f.mu.Lock()
		f.requests = append(f.requests, actorUpdateRequest{url: r.URL.String(), body: body})
		f.mu.Unlock()
		return &http.Response{StatusCode: http.StatusAccepted, Header: make(http.Header), Body: io.NopCloser(bytes.NewReader(nil)), Request: r}, nil
	})}
	t.Cleanup(SetDeliveryClientForTesting(client))
	return f
}

func (f *actorUpdateFixture) save(t *testing.T, collection string, values map[string]any) *core.Record {
	t.Helper()
	col, err := f.app.FindCollectionByNameOrId(collection)
	if err != nil {
		t.Fatal(err)
	}
	record := core.NewRecord(col)
	record.Load(values)
	if err := f.app.SaveNoValidate(record); err != nil {
		t.Fatal(collection, err)
	}
	return record
}

func (f *actorUpdateFixture) sent(t *testing.T) []actorUpdateRequest {
	t.Helper()
	waitPolicyDelivery(t)
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]actorUpdateRequest(nil), f.requests...)
}

func (f *actorUpdateFixture) storedUpdates(t *testing.T) []*core.Record {
	t.Helper()
	records, err := f.app.FindAllRecords("activitypub_activities")
	if err != nil {
		t.Fatal(err)
	}
	return records
}

func (f *actorUpdateFixture) setSuspended(t *testing.T, suspended bool) {
	t.Helper()
	if suspended {
		f.actor.Set("suspended_at", time.Now())
	} else {
		f.actor.Set("suspended_at", "")
	}
	if err := f.app.Save(f.actor); err != nil {
		t.Fatal(err)
	}
}

// documentOf returns the object of a delivered Update as a generic map.
func documentOf(t *testing.T, body []byte) map[string]any {
	t.Helper()
	var activity struct {
		Type   string         `json:"type"`
		Actor  string         `json:"actor"`
		Object map[string]any `json:"object"`
	}
	if err := json.Unmarshal(body, &activity); err != nil {
		t.Fatalf("delivered body is not JSON: %v\n%s", err, body)
	}
	if activity.Type != "Update" || activity.Object == nil {
		t.Fatalf("delivered %q with object %v, want an Update with an object", activity.Type, activity.Object)
	}
	if activity.Actor != activity.Object["id"] {
		t.Errorf("actor %q is not the object %q", activity.Actor, activity.Object["id"])
	}
	return activity.Object
}

func expectedDocument(f *actorUpdateFixture, suspended, withPicture bool) map[string]any {
	iri := f.actor.GetString("iri")
	document := map[string]any{
		"id": iri, "type": "Person",
		"inbox": iri + "/inbox", "outbox": iri + "/outbox",
		"preferredUsername": "alice",
		"followers":         iri + "/followers", "following": iri + "/following",
		"manuallyApprovesFollowers": false,
		"url":                       actorUpdateTestOrigin + "/profile/@alice",
		"published":                 f.user.GetDateTime("created").Time().UTC().Format("2006-01-02T15:04:05.000Z"),
		"publicKey":                 map[string]any{"id": iri + "#main-key", "owner": iri, "publicKeyPem": "PEM-1"},
	}
	if suspended {
		document["suspended"] = true
		return document
	}
	document["name"] = "Alice Real"
	document["summary"] = "I walk a lot"
	icon := map[string]any{"type": "Image"}
	if withPicture {
		icon["url"] = actorUpdateTestOrigin + "/api/v1/files/users/" + f.user.Id + "/face.jpg"
	}
	document["icon"] = icon
	return document
}

func equalJSON(t *testing.T, got, want map[string]any) {
	t.Helper()
	gotJSON, _ := json.Marshal(got)
	wantJSON, _ := json.Marshal(want)
	if !bytes.Equal(gotJSON, wantJSON) {
		t.Errorf("document\n got %s\nwant %s", gotJSON, wantJSON)
	}
}

func TestActorUpdateOutbound(t *testing.T) {
	inbox := "https://remote.example/inbox"

	t.Run("an active account goes out with name, bio and picture and without the marker", func(t *testing.T) {
		f := newActorUpdateFixture(t)
		if err := CreateActorUpdateActivity(f.app, f.actor, []string{inbox}); err != nil {
			t.Fatal(err)
		}
		sent := f.sent(t)
		if len(sent) != 1 || sent[0].url != inbox {
			t.Fatalf("sent %+v, want one request to %s", sent, inbox)
		}
		equalJSON(t, documentOf(t, sent[0].body), expectedDocument(f, false, true))
	})

	t.Run("an active account without a picture has an icon without an address, as served", func(t *testing.T) {
		f := newActorUpdateFixture(t)
		f.user.Set("avatar", "")
		if err := f.app.SaveNoValidate(f.user); err != nil {
			t.Fatal(err)
		}
		if err := CreateActorUpdateActivity(f.app, f.actor, []string{inbox}); err != nil {
			t.Fatal(err)
		}
		equalJSON(t, documentOf(t, f.sent(t)[0].body), expectedDocument(f, false, false))
	})

	t.Run("a suspended account goes out with the marker and without name, bio and picture", func(t *testing.T) {
		f := newActorUpdateFixture(t)
		f.setSuspended(t, true)
		if err := CreateActorUpdateActivity(f.app, f.actor, []string{inbox}); err != nil {
			t.Fatal(err)
		}
		document := documentOf(t, f.sent(t)[0].body)
		equalJSON(t, document, expectedDocument(f, true, true))
		for _, key := range []string{"name", "summary", "icon"} {
			if _, present := document[key]; present {
				t.Errorf("the suspended document has %s", key)
			}
		}
	})

	t.Run("the stored activity is the Update that was sent", func(t *testing.T) {
		f := newActorUpdateFixture(t)
		f.setSuspended(t, true)
		if err := CreateActorUpdateActivity(f.app, f.actor, []string{inbox}); err != nil {
			t.Fatal(err)
		}
		f.sent(t)
		stored := f.storedUpdates(t)
		if len(stored) != 1 {
			t.Fatalf("%d stored activities, want 1", len(stored))
		}
		row := stored[0]
		if row.GetString("type") != "Update" || row.GetString("actor") != f.actor.GetString("iri") {
			t.Errorf("stored %q by %q", row.GetString("type"), row.GetString("actor"))
		}
		var object map[string]any
		if err := json.Unmarshal([]byte(row.GetString("object")), &object); err != nil {
			t.Fatal(err)
		}
		equalJSON(t, object, expectedDocument(f, true, true))
	})

	t.Run("the typed actor reads the document and the marker survives the receiving side's reader", func(t *testing.T) {
		for _, suspended := range []bool{false, true} {
			f := newActorUpdateFixture(t)
			f.setSuspended(t, suspended)
			if err := CreateActorUpdateActivity(f.app, f.actor, []string{inbox}); err != nil {
				t.Fatal(err)
			}
			raw, err := json.Marshal(documentOf(t, f.sent(t)[0].body))
			if err != nil {
				t.Fatal(err)
			}

			var typed pub.Actor
			if err := json.Unmarshal(raw, &typed); err != nil {
				t.Fatalf("suspended=%v: pub.Actor cannot read the document: %v", suspended, err)
			}
			if string(typed.ID) != f.actor.GetString("iri") || typed.Type != pub.PersonType ||
				typed.Inbox.GetLink().String() != f.actor.GetString("iri")+"/inbox" || typed.PublicKey.PublicKeyPem != "PEM-1" {
				t.Errorf("suspended=%v: typed actor %+v", suspended, typed)
			}

			var read actorDocument
			if err := json.Unmarshal(raw, &read); err != nil {
				t.Fatal(err)
			}
			if read.suspended != suspended {
				t.Errorf("the reader of an account's own document sees suspended=%v for a document with suspended=%v", read.suspended, suspended)
			}
		}
	})

	t.Run("a remote account, the instance actor and nobody to tell store and send nothing", func(t *testing.T) {
		f := newActorUpdateFixture(t)
		remote := f.save(t, "activitypub_actors", map[string]any{
			"iri": "https://remote.example/users/bob", "preferred_username": "bob", "is_local": false, "user": f.user.Id,
		})
		instance := f.save(t, "activitypub_actors", map[string]any{
			"iri": actorUpdateTestOrigin + "/api/v1/activitypub/instance", "preferred_username": "instance",
			"is_local": true, "actor_type": "instance",
		})
		for name, call := range map[string]func() error{
			"remote actor":   func() error { return CreateActorUpdateActivity(f.app, remote, []string{inbox}) },
			"instance actor": func() error { return CreateActorUpdateActivity(f.app, instance, []string{inbox}) },
			"no recipients":  func() error { return CreateActorUpdateActivity(f.app, f.actor, nil) },
			"only local inbox": func() error {
				return CreateActorUpdateActivity(f.app, f.actor, []string{actorUpdateTestOrigin + "/inbox"})
			},
		} {
			if err := call(); err != nil {
				t.Errorf("%s: %v", name, err)
			}
		}
		if sent := f.sent(t); len(sent) != 0 {
			t.Errorf("sent %d requests", len(sent))
		}
		if stored := f.storedUpdates(t); len(stored) != 0 {
			t.Errorf("stored %d activities", len(stored))
		}
	})

	t.Run("every inbox is told once", func(t *testing.T) {
		f := newActorUpdateFixture(t)
		other := "https://other.example/inbox"
		if err := CreateActorUpdateActivity(f.app, f.actor, []string{inbox, other, inbox, actorUpdateTestOrigin + "/inbox"}); err != nil {
			t.Fatal(err)
		}
		counts := map[string]int{}
		for _, request := range f.sent(t) {
			counts[request.url]++
		}
		if len(counts) != 2 || counts[inbox] != 1 || counts[other] != 1 {
			t.Errorf("deliveries per inbox: %v", counts)
		}
	})
}
