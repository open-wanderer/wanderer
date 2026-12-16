package federation

import (
	"crypto/rsa"
	"crypto/x509"
	"encoding/pem"
	"fmt"
	"io"
	"net/http"
	"pocketbase/util"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/pocketbase/pocketbase/core"
)

const (
	refreshAliceIRI = "https://remote.example/users/alice"
	refreshBobIRI   = "https://remote.example/users/bob"
	refreshCarolIRI = "https://third.example/users/carol"
	refreshLocalIRI = "https://trails.example.com/api/v1/activitypub/user/lena"
	refreshInstIRI  = "https://trails.example.com/api/v1/activitypub/instance"
)

// actorOrigin stands in for the servers accounts live on. It answers every
// request for an actor document from its table and counts them per address.
type actorOrigin struct {
	mu       sync.Mutex
	status   map[string]int
	body     map[string]string
	requests map[string]int
	// respond, when set, decides one answer and may wait before it.
	respond func(iri string, request int) (status int, body string, wait time.Duration)
}

func (o *actorOrigin) count(iri string) int {
	o.mu.Lock()
	defer o.mu.Unlock()
	return o.requests[iri]
}

func (o *actorOrigin) total() int {
	o.mu.Lock()
	defer o.mu.Unlock()
	n := 0
	for _, c := range o.requests {
		n += c
	}
	return n
}

func (o *actorOrigin) serve(iri string, status int, body string) {
	o.mu.Lock()
	defer o.mu.Unlock()
	o.status[iri], o.body[iri] = status, body
}

func newActorOrigin(t *testing.T) *actorOrigin {
	t.Helper()
	origin := &actorOrigin{status: map[string]int{}, body: map[string]string{}, requests: map[string]int{}}
	previous := newActorFetchHTTPClient
	t.Cleanup(func() { newActorFetchHTTPClient = previous })
	newActorFetchHTTPClient = func() *http.Client {
		return &http.Client{Transport: identityLookupTransport(func(request *http.Request) (*http.Response, error) {
			iri := request.URL.String()
			origin.mu.Lock()
			origin.requests[iri]++
			n := origin.requests[iri]
			status, body := origin.status[iri], origin.body[iri]
			respond := origin.respond
			origin.mu.Unlock()
			var wait time.Duration
			if respond != nil {
				status, body, wait = respond(iri, n)
			}
			if wait > 0 {
				time.Sleep(wait)
			}
			if status == 0 {
				status = http.StatusNotFound
			}
			return &http.Response{StatusCode: status, Header: make(http.Header), Request: request, Body: io.NopCloser(strings.NewReader(body))}, nil
		})}
	}
	return origin
}

// actorDocumentJSON builds the document an account's server serves. marker is
// the raw JSON of the suspended property, empty to leave it out. A suspended
// account's document carries a blank name, bio and picture.
func actorDocumentJSON(iri, marker string, blank bool) string {
	name, summary, icon := `"Alice Real"`, `"Real bio"`, `{"type":"Image","url":"https://remote.example/real.png"}`
	if blank {
		name, summary, icon = `""`, `""`, `null`
	}
	suspended := ""
	if marker != "" {
		suspended = `"suspended":` + marker + `,`
	}
	return fmt.Sprintf(`{"id":%q,"type":"Person","preferredUsername":"alice","name":%s,"summary":%s,"icon":%s,%s"inbox":%q,"outbox":%q,"publicKey":{"id":%q,"owner":%q,"publicKeyPem":"origin-key"}}`,
		iri, name, summary, icon, suspended, iri+"/inbox", iri+"/outbox", iri+"#main-key", iri)
}

// newActorRefreshApp is the inbox test app with the columns a refreshed
// account is written with.
func newActorRefreshApp(t *testing.T) core.App {
	t.Helper()
	t.Setenv("ORIGIN", "https://trails.example.com")
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", "0123456789abcdef0123456789abcdef")
	app := newInboxTestApp(t)
	actors, err := app.FindCollectionByNameOrId("activitypub_actors")
	if err != nil {
		t.Fatal(err)
	}
	actors.Fields.Add(
		&core.TextField{Name: "icon"}, &core.TextField{Name: "published"}, &core.TextField{Name: "legacy_public_key"},
		&core.TextField{Name: "followers"}, &core.TextField{Name: "following"}, &core.TextField{Name: "user"},
		&core.NumberField{Name: "follower_count", OnlyInt: true}, &core.NumberField{Name: "following_count", OnlyInt: true},
		&core.BoolField{Name: "follower_count_pending"}, &core.BoolField{Name: "following_count_pending"},
		&core.DateField{Name: "suspended_at"}, &core.BoolField{Name: "origin_suspended"},
	)
	if err := app.Save(actors); err != nil {
		t.Fatal(err)
	}
	return app
}

// seedRemoteActor stores a fetched remote account with a real profile.
func seedRemoteActor(t *testing.T, app core.App, iri string, fetchedAt time.Time) *core.Record {
	t.Helper()
	collection, err := app.FindCollectionByNameOrId("activitypub_actors")
	if err != nil {
		t.Fatal(err)
	}
	record := core.NewRecord(collection)
	record.Set("iri", iri)
	record.Set("is_local", false)
	record.Set("actor_type", "person")
	record.Set("domain", mustURLHost(t, iri))
	record.Set("preferred_username", "alice")
	record.Set("username", "Alice Real")
	record.Set("summary", "Real bio")
	record.Set("icon", "https://remote.example/real.png")
	record.Set("inbox", iri+"/inbox")
	record.Set("outbox", iri+"/outbox")
	record.Set("public_key", "origin-key")
	record.Set("last_fetched", fetchedAt)
	if err := app.Save(record); err != nil {
		t.Fatal(err)
	}
	return record
}

func reloadActor(t *testing.T, app core.App, id string) *core.Record {
	t.Helper()
	record, err := app.FindRecordById("activitypub_actors", id)
	if err != nil {
		t.Fatal(err)
	}
	return record
}

func TestActorMarker(t *testing.T) {
	// Which values of the property count: only the JSON value true.
	for _, tc := range []struct {
		name, marker string
		suspended    bool
	}{
		{"true", `true`, true},
		{"false", `false`, false},
		{"absent", ``, false},
		{"null", `null`, false},
		{"string", `"true"`, false},
		{"number", `1`, false},
		{"object", `{"value":true}`, false},
	} {
		t.Run("the document says "+tc.name, func(t *testing.T) {
			app := newActorRefreshApp(t)
			origin := newActorOrigin(t)
			stored := seedRemoteActor(t, app, refreshAliceIRI, time.Now())
			stored.Set("origin_suspended", !tc.suspended)
			suspendedAt := time.Now().Add(-time.Hour).UTC().Truncate(time.Second)
			stored.Set("suspended_at", suspendedAt)
			if err := app.Save(stored); err != nil {
				t.Fatal(err)
			}
			origin.serve(refreshAliceIRI, 200, actorDocumentJSON(refreshAliceIRI, tc.marker, tc.suspended))

			if _, err := RefreshActor(app, t.Context(), refreshAliceIRI); err != nil {
				t.Fatal(err)
			}

			got := reloadActor(t, app, stored.Id)
			if got.GetBool("origin_suspended") != tc.suspended {
				t.Fatalf("origin_suspended = %v, want %v", got.GetBool("origin_suspended"), tc.suspended)
			}
			if !got.GetDateTime("suspended_at").Time().Equal(suspendedAt) {
				t.Fatalf("a refresh changed this server's suspension: %v", got.GetDateTime("suspended_at"))
			}
			wantName, wantSummary, wantIcon := "Alice Real", "Real bio", "https://remote.example/real.png"
			if got.GetString("username") != wantName || got.GetString("summary") != wantSummary || got.GetString("icon") != wantIcon {
				t.Fatalf("profile = %q %q %q, want %q %q %q", got.GetString("username"), got.GetString("summary"), got.GetString("icon"), wantName, wantSummary, wantIcon)
			}
		})
	}

	t.Run("a lifted account gets its real profile back", func(t *testing.T) {
		app := newActorRefreshApp(t)
		origin := newActorOrigin(t)
		stored := seedRemoteActor(t, app, refreshAliceIRI, time.Now())
		stored.Set("username", "Stale Name")
		stored.Set("summary", "")
		stored.Set("icon", "")
		if err := app.Save(stored); err != nil {
			t.Fatal(err)
		}

		origin.serve(refreshAliceIRI, 200, actorDocumentJSON(refreshAliceIRI, `true`, true))
		if _, err := RefreshActor(app, t.Context(), refreshAliceIRI); err != nil {
			t.Fatal(err)
		}
		got := reloadActor(t, app, stored.Id)
		if !got.GetBool("origin_suspended") || got.GetString("username") != "Stale Name" {
			t.Fatalf("a suspended document must not replace the stored profile: %q suspended=%v", got.GetString("username"), got.GetBool("origin_suspended"))
		}

		origin.serve(refreshAliceIRI, 200, actorDocumentJSON(refreshAliceIRI, ``, false))
		if _, err := RefreshActor(app, t.Context(), refreshAliceIRI); err != nil {
			t.Fatal(err)
		}
		got = reloadActor(t, app, stored.Id)
		if got.GetBool("origin_suspended") || got.GetString("username") != "Alice Real" || got.GetString("summary") != "Real bio" || got.GetString("icon") != "https://remote.example/real.png" {
			t.Fatalf("lifted profile = %q %q %q suspended=%v", got.GetString("username"), got.GetString("summary"), got.GetString("icon"), got.GetBool("origin_suspended"))
		}
	})

	t.Run("an account first seen with the marker gets its handle as name", func(t *testing.T) {
		app := newActorRefreshApp(t)
		origin := newActorOrigin(t)
		origin.serve(refreshAliceIRI, 200, strings.Replace(actorDocumentJSON(refreshAliceIRI, `true`, true), `"summary":""`, `"summary":"Leaked bio"`, 1))

		actor, err := GetActorByIRI(app, t.Context(), refreshAliceIRI, false)
		if err != nil {
			t.Fatal(err)
		}
		got := reloadActor(t, app, actor.Id)
		if !got.GetBool("origin_suspended") || !util.ActorHidden(got) {
			t.Fatal("a new account with the marker must be hidden")
		}
		if got.GetString("username") != "alice@remote.example" || got.GetString("summary") != "" || got.GetString("icon") != "" {
			t.Fatalf("profile = %q %q %q", got.GetString("username"), got.GetString("summary"), got.GetString("icon"))
		}
		if got.GetString("inbox") == "" || got.GetString("public_key") == "" {
			t.Fatal("the address and key of a suspended account are still stored")
		}
	})

	t.Run("a cached fetch also reads the marker", func(t *testing.T) {
		app := newActorRefreshApp(t)
		origin := newActorOrigin(t)
		stored := seedRemoteActor(t, app, refreshAliceIRI, time.Now().Add(-3*time.Hour))
		origin.serve(refreshAliceIRI, 200, actorDocumentJSON(refreshAliceIRI, `true`, true))
		if _, err := GetActorByIRI(app, t.Context(), refreshAliceIRI, false); err != nil {
			t.Fatal(err)
		}
		if !reloadActor(t, app, stored.Id).GetBool("origin_suspended") {
			t.Fatal("the marker of an ordinary fetch was not stored")
		}
	})

	t.Run("a failed fetch leaves the state as it is", func(t *testing.T) {
		for _, suspended := range []bool{true, false} {
			for _, status := range []int{http.StatusInternalServerError, http.StatusNotFound} {
				app := newActorRefreshApp(t)
				origin := newActorOrigin(t)
				stored := seedRemoteActor(t, app, refreshAliceIRI, time.Now())
				stored.Set("origin_suspended", suspended)
				if err := app.Save(stored); err != nil {
					t.Fatal(err)
				}
				origin.serve(refreshAliceIRI, status, "")
				if _, err := RefreshActor(app, t.Context(), refreshAliceIRI); err == nil {
					t.Fatalf("status %d: a failed fetch must report an error", status)
				}
				if reloadActor(t, app, stored.Id).GetBool("origin_suspended") != suspended {
					t.Fatalf("status %d: a failed fetch changed origin_suspended away from %v", status, suspended)
				}
			}
		}
	})

	t.Run("the marks of the origin and of this server never change each other", func(t *testing.T) {
		type step struct {
			name string
			do   func(t *testing.T, app core.App, origin *actorOrigin, id string)
			want [2]bool // hidden by this server, hidden by the origin
		}
		suspendHere := func(t *testing.T, app core.App, _ *actorOrigin, id string) {
			r := reloadActor(t, app, id)
			r.Set("suspended_at", time.Now())
			if err := app.Save(r); err != nil {
				t.Fatal(err)
			}
		}
		liftHere := func(t *testing.T, app core.App, _ *actorOrigin, id string) {
			r := reloadActor(t, app, id)
			r.Set("suspended_at", nil)
			if err := app.Save(r); err != nil {
				t.Fatal(err)
			}
		}
		originSays := func(marker string, blank bool) func(*testing.T, core.App, *actorOrigin, string) {
			return func(t *testing.T, app core.App, origin *actorOrigin, _ string) {
				origin.serve(refreshAliceIRI, 200, actorDocumentJSON(refreshAliceIRI, marker, blank))
				if _, err := RefreshActor(app, t.Context(), refreshAliceIRI); err != nil {
					t.Fatal(err)
				}
			}
		}
		for _, order := range [][]step{
			{
				{"this server suspends", suspendHere, [2]bool{true, false}},
				{"the origin suspends", originSays(`true`, true), [2]bool{true, true}},
				{"the origin lifts", originSays(``, false), [2]bool{true, false}},
				{"this server lifts", liftHere, [2]bool{false, false}},
			},
			{
				{"the origin suspends", originSays(`true`, true), [2]bool{false, true}},
				{"this server suspends", suspendHere, [2]bool{true, true}},
				{"this server lifts", liftHere, [2]bool{false, true}},
				{"the origin lifts", originSays(``, false), [2]bool{false, false}},
			},
		} {
			app := newActorRefreshApp(t)
			origin := newActorOrigin(t)
			stored := seedRemoteActor(t, app, refreshAliceIRI, time.Now())
			for _, s := range order {
				s.do(t, app, origin, stored.Id)
				got := reloadActor(t, app, stored.Id)
				here, there := !got.GetDateTime("suspended_at").IsZero(), got.GetBool("origin_suspended")
				if [2]bool{here, there} != s.want {
					t.Fatalf("after %q: this server %v, origin %v, want %v", s.name, here, there, s.want)
				}
				if util.ActorHidden(got) != (s.want[0] || s.want[1]) {
					t.Fatalf("after %q: hidden = %v", s.name, util.ActorHidden(got))
				}
			}
		}
	})
}

// actorUpdateBody is the Update of an account as a server sends it. object is
// the raw JSON of its object.
func actorUpdateBody(actor, object string) []byte {
	return []byte(fmt.Sprintf(`{"@context":"https://www.w3.org/ns/activitystreams","id":%q,"type":"Update","actor":%q,"object":%s}`,
		actor+"#updates/1", actor, object))
}

func embeddedPerson(iri string, extra string) string {
	return fmt.Sprintf(`{"id":%q,"type":"Person","preferredUsername":"alice","inbox":%q,"outbox":%q,%s"publicKey":{"id":%q,"owner":%q,"publicKeyPem":"embedded-key"}}`,
		iri, iri+"/inbox", iri+"/outbox", extra, iri+"#main-key", iri)
}

func receiveUpdate(t *testing.T, app core.App, sender, recipient *core.Record, body []byte) error {
	t.Helper()
	activity, err := UnmarshalInboxActivity(body)
	if err != nil {
		t.Fatal(err)
	}
	return ProcessReceivedInboxActivity(app, sender, recipient, activity, time.Now())
}

func TestActorUpdateInbound(t *testing.T) {
	newFixture := func(t *testing.T) (core.App, *actorOrigin, *core.Record, *core.Record) {
		t.Helper()
		app := newActorRefreshApp(t)
		origin := newActorOrigin(t)
		sender := seedRemoteActor(t, app, refreshAliceIRI, time.Now())
		recipient := createTestActor(t, app, refreshLocalIRI, "person", true)
		createTestActor(t, app, refreshInstIRI, "instance", true)
		return app, origin, sender, recipient
	}

	t.Run("the sender's document is fetched again, also when it is fresh", func(t *testing.T) {
		for _, object := range []struct{ name, json string }{
			{"as an address", fmt.Sprintf("%q", refreshAliceIRI)},
			{"as an embedded object", embeddedPerson(refreshAliceIRI, "")},
		} {
			t.Run(object.name, func(t *testing.T) {
				app, origin, sender, recipient := newFixture(t)
				origin.serve(refreshAliceIRI, 200, actorDocumentJSON(refreshAliceIRI, `true`, true))
				if err := receiveUpdate(t, app, sender, recipient, actorUpdateBody(refreshAliceIRI, object.json)); err != nil {
					t.Fatal(err)
				}
				if origin.count(refreshAliceIRI) != 1 {
					t.Fatalf("requests = %d, want 1", origin.count(refreshAliceIRI))
				}
				if !reloadActor(t, app, sender.Id).GetBool("origin_suspended") {
					t.Fatal("the origin's marker was not applied")
				}

				origin.serve(refreshAliceIRI, 200, actorDocumentJSON(refreshAliceIRI, ``, false))
				if err := receiveUpdate(t, app, sender, recipient, actorUpdateBody(refreshAliceIRI, object.json)); err != nil {
					t.Fatal(err)
				}
				got := reloadActor(t, app, sender.Id)
				if origin.count(refreshAliceIRI) != 2 || got.GetBool("origin_suspended") || got.GetString("username") != "Alice Real" {
					t.Fatalf("requests = %d, suspended = %v, name = %q", origin.count(refreshAliceIRI), got.GetBool("origin_suspended"), got.GetString("username"))
				}
			})
		}
	})

	t.Run("an embedded marker is not believed", func(t *testing.T) {
		app, origin, sender, recipient := newFixture(t)
		origin.serve(refreshAliceIRI, 200, actorDocumentJSON(refreshAliceIRI, ``, false))
		body := actorUpdateBody(refreshAliceIRI, embeddedPerson(refreshAliceIRI, `"suspended":true,`))
		if err := receiveUpdate(t, app, sender, recipient, body); err != nil {
			t.Fatal(err)
		}
		got := reloadActor(t, app, sender.Id)
		if origin.count(refreshAliceIRI) != 1 || got.GetBool("origin_suspended") || got.GetString("public_key") != "origin-key" {
			t.Fatalf("requests = %d, suspended = %v, key = %q", origin.count(refreshAliceIRI), got.GetBool("origin_suspended"), got.GetString("public_key"))
		}
	})

	t.Run("an Update about another account changes nothing and asks nobody", func(t *testing.T) {
		for _, target := range []struct{ name, iri string }{
			{"another account of the same server", refreshBobIRI},
			{"an account of a third server", refreshCarolIRI},
			{"a local account", refreshLocalIRI},
			{"the instance actor", refreshInstIRI},
		} {
			for _, form := range []string{"address", "embedded"} {
				t.Run(target.name+" as "+form, func(t *testing.T) {
					app, origin, sender, recipient := newFixture(t)
					other := seedRemoteActor(t, app, refreshBobIRI, time.Now())
					seedRemoteActor(t, app, refreshCarolIRI, time.Now())
					for _, iri := range []string{refreshAliceIRI, refreshBobIRI, refreshCarolIRI, refreshLocalIRI, refreshInstIRI} {
						origin.serve(iri, 200, actorDocumentJSON(iri, `true`, true))
					}
					object := fmt.Sprintf("%q", target.iri)
					if form == "embedded" {
						object = embeddedPerson(target.iri, `"suspended":true,`)
					}
					if err := receiveUpdate(t, app, sender, recipient, actorUpdateBody(refreshAliceIRI, object)); err != nil {
						t.Fatalf("the answer must be success: %v", err)
					}
					if origin.total() != 0 {
						t.Fatalf("%d requests were made for a foreign account", origin.total())
					}
					for _, id := range []string{sender.Id, other.Id, recipient.Id} {
						if reloadActor(t, app, id).GetBool("origin_suspended") {
							t.Fatalf("actor %s was marked suspended by a message about someone else", id)
						}
					}
				})
			}
		}
	})

	t.Run("a Create of an account is refused", func(t *testing.T) {
		app, origin, sender, recipient := newFixture(t)
		origin.serve(refreshAliceIRI, 200, actorDocumentJSON(refreshAliceIRI, `true`, true))
		body := strings.Replace(string(actorUpdateBody(refreshAliceIRI, embeddedPerson(refreshAliceIRI, `"suspended":true,`))), `"Update"`, `"Create"`, 1)
		if err := receiveUpdate(t, app, sender, recipient, []byte(body)); err == nil {
			t.Fatal("a Create of an account must be refused")
		}
		if origin.total() != 0 || reloadActor(t, app, sender.Id).GetBool("origin_suspended") {
			t.Fatal("a Create of an account must not fetch or change anything")
		}
	})

	t.Run("a document that can't be read makes the next view read it", func(t *testing.T) {
		app, origin, sender, recipient := newFixture(t)
		origin.serve(refreshAliceIRI, 500, "")
		if err := receiveUpdate(t, app, sender, recipient, actorUpdateBody(refreshAliceIRI, fmt.Sprintf("%q", refreshAliceIRI))); err == nil {
			t.Fatal("an unreadable document is reported to the inbox")
		}
		if !reloadActor(t, app, sender.Id).GetDateTime("last_fetched").IsZero() {
			t.Fatal("last_fetched must be cleared")
		}
		origin.serve(refreshAliceIRI, 200, actorDocumentJSON(refreshAliceIRI, `true`, true))
		if _, err := GetActorByIRI(app, t.Context(), refreshAliceIRI, false); err != nil {
			t.Fatal(err)
		}
		if origin.count(refreshAliceIRI) != 2 || !reloadActor(t, app, sender.Id).GetBool("origin_suspended") {
			t.Fatal("the next view must fetch the document")
		}
	})

	t.Run("two Updates in the wrong order end in the state of the document", func(t *testing.T) {
		app, origin, sender, recipient := newFixture(t)
		suspendBody := actorUpdateBody(refreshAliceIRI, fmt.Sprintf("%q", refreshAliceIRI))
		liftBody := []byte(strings.Replace(string(suspendBody), "#updates/1", "#updates/2", 1))

		// The lift is the later message and arrives first, the suspension
		// arrives last; the document says the account is not suspended.
		origin.serve(refreshAliceIRI, 200, actorDocumentJSON(refreshAliceIRI, ``, false))
		if err := receiveUpdate(t, app, sender, recipient, liftBody); err != nil {
			t.Fatal(err)
		}
		if err := receiveUpdate(t, app, sender, recipient, suspendBody); err != nil {
			t.Fatal(err)
		}
		if reloadActor(t, app, sender.Id).GetBool("origin_suspended") {
			t.Fatal("an old Update must not bring a suspension back that the document no longer has")
		}

		// The same the other way round with a document that says suspended.
		origin.serve(refreshAliceIRI, 200, actorDocumentJSON(refreshAliceIRI, `true`, true))
		if err := receiveUpdate(t, app, sender, recipient, suspendBody); err != nil {
			t.Fatal(err)
		}
		if err := receiveUpdate(t, app, sender, recipient, liftBody); err != nil {
			t.Fatal(err)
		}
		if !reloadActor(t, app, sender.Id).GetBool("origin_suspended") {
			t.Fatal("a lift message must not lift a suspension the document still has")
		}
	})

	t.Run("Updates that arrive together are applied in the order of their documents", func(t *testing.T) {
		app, origin, sender, recipient := newFixture(t)
		// The first request to reach the origin gets the suspended document
		// after a delay, the second the lifted one at once. Without an order
		// the slower first answer is saved last.
		origin.respond = func(iri string, request int) (int, string, time.Duration) {
			if request == 1 {
				return 200, actorDocumentJSON(iri, `true`, true), 300 * time.Millisecond
			}
			return 200, actorDocumentJSON(iri, ``, false), 0
		}
		body := actorUpdateBody(refreshAliceIRI, fmt.Sprintf("%q", refreshAliceIRI))
		var wg sync.WaitGroup
		for i := range 2 {
			wg.Add(1)
			go func() {
				defer wg.Done()
				if i == 1 {
					time.Sleep(100 * time.Millisecond)
				}
				if err := receiveUpdate(t, app, sender, recipient, body); err != nil {
					t.Error(err)
				}
			}()
		}
		wg.Wait()
		if reloadActor(t, app, sender.Id).GetBool("origin_suspended") {
			t.Fatal("the document fetched last was not the one saved last")
		}
	})

	t.Run("an instance inbox of a connected server takes it, another one does not", func(t *testing.T) {
		t.Setenv("POCKETBASE_PROXY_SECRET", "s3cret")
		const (
			peerInstanceIRI = "https://peer.example.com/api/v1/activitypub/instance"
			peerUserIRI     = "https://peer.example.com/api/v1/activitypub/user/bob"
			otherUserIRI    = "https://stranger.example.com/api/v1/activitypub/user/eve"
		)
		setup := func(t *testing.T, connected bool) (core.App, *actorOrigin, *rsa.PrivateKey, *core.Record) {
			t.Helper()
			app := newActorRefreshApp(t)
			addTrailsCollection(t, app)
			addFeedCollection(t, app)
			origin := newActorOrigin(t)
			local := createTestActor(t, app, refreshInstIRI, "instance", true)
			peerInst := seedRemoteActor(t, app, peerInstanceIRI, time.Now())
			peerInst.Set("actor_type", "instance")
			user := seedRemoteActor(t, app, peerUserIRI, time.Now())
			stranger := seedRemoteActor(t, app, otherUserIRI, time.Now())
			priv, pubKey, err := util.GenerateRSAKeyPair()
			if err != nil {
				t.Fatal(err)
			}
			der, err := x509.MarshalPKIXPublicKey(pubKey)
			if err != nil {
				t.Fatal(err)
			}
			pemKey := string(pem.EncodeToMemory(&pem.Block{Type: "PUBLIC KEY", Bytes: der}))
			for _, a := range []*core.Record{user, stranger} {
				a.Set("public_key", pemKey)
				if err := app.Save(a); err != nil {
					t.Fatal(err)
				}
			}
			if err := app.Save(peerInst); err != nil {
				t.Fatal(err)
			}
			if connected {
				follows, err := app.FindCollectionByNameOrId("follows")
				if err != nil {
					t.Fatal(err)
				}
				follow := core.NewRecord(follows)
				follow.Set("follower", peerInst.Id)
				follow.Set("followee", local.Id)
				follow.Set("status", "accepted")
				if err := app.Save(follow); err != nil {
					t.Fatal(err)
				}
			}
			return app, origin, priv, user
		}
		send := func(t *testing.T, app core.App, priv *rsa.PrivateKey, actorIRI string) error {
			t.Helper()
			body := actorUpdateBody(actorIRI, fmt.Sprintf("%q", actorIRI))
			return testInstanceInboxHandler(signedInstanceInboxEventAt(t, app, priv, actorIRI+"#main-key", body, body, time.Now()))
		}

		app, origin, priv, user := setup(t, true)
		origin.serve(peerUserIRI, 200, actorDocumentJSON(peerUserIRI, `true`, true))
		assertInstanceInboxStatus(t, send(t, app, priv, peerUserIRI), 200)
		if origin.count(peerUserIRI) != 1 || !reloadActor(t, app, user.Id).GetBool("origin_suspended") {
			t.Fatalf("requests = %d, suspended = %v", origin.count(peerUserIRI), reloadActor(t, app, user.Id).GetBool("origin_suspended"))
		}

		app, origin, priv, _ = setup(t, true)
		origin.serve(otherUserIRI, 200, actorDocumentJSON(otherUserIRI, `true`, true))
		assertInstanceInboxStatus(t, send(t, app, priv, otherUserIRI), 403)
		if origin.total() != 0 {
			t.Fatalf("a server that is not connected made this server fetch %d documents", origin.total())
		}
	})
}
