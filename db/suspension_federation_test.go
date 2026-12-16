package main

import (
	"bytes"
	"crypto/x509"
	"encoding/json"
	"encoding/pem"
	"errors"
	"io"
	"net/http"
	"sort"
	"strings"
	"sync"
	"testing"
	"time"

	"pocketbase/federation"
	"pocketbase/suspension"

	"github.com/go-fed/httpsig"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// announcedRequest is one delivery that left the process.
type announcedRequest struct {
	inbox  string
	body   []byte
	header http.Header
	req    *http.Request
}

// announceRecorder is the delivery client of a test: it records every request
// and answers each inbox as its test says.
type announceRecorder struct {
	mu       sync.Mutex
	requests []announcedRequest
	answers  map[string]func() (*http.Response, error)
}

func (r *announceRecorder) RoundTrip(req *http.Request) (*http.Response, error) {
	body, _ := io.ReadAll(req.Body)
	r.mu.Lock()
	r.requests = append(r.requests, announcedRequest{inbox: req.URL.String(), body: body, header: req.Header.Clone(), req: req})
	answer := r.answers[req.URL.String()]
	r.mu.Unlock()
	if answer != nil {
		return answer()
	}
	return &http.Response{StatusCode: http.StatusAccepted, Header: http.Header{}, Body: io.NopCloser(strings.NewReader("")), Request: req}, nil
}

func (r *announceRecorder) reset() {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.requests = nil
}

func (r *announceRecorder) all() []announcedRequest {
	r.mu.Lock()
	defer r.mu.Unlock()
	return append([]announcedRequest(nil), r.requests...)
}

// announceWorld is a local account with a bio and a picture that a remote
// follower, a remote followee, a remote commenter and a connected instance
// know, on the real schema with every hook bound.
type announceWorld struct {
	*interactionWorld
	log *announceRecorder

	target, user *core.Record
	follower     *core.Record
	followee     *core.Record
	commenter    *core.Record
	peer         *core.Record
	stranger     *core.Record
	informed     []string
}

func newAnnounceWorld(t *testing.T) *announceWorld {
	t.Helper()
	w := &announceWorld{interactionWorld: newInteractionWorld(t), log: &announceRecorder{answers: map[string]func() (*http.Response, error){}}}
	restore := federation.SetDeliveryClientForTesting(&http.Client{Transport: w.log})
	t.Cleanup(func() {
		w.settle()
		restore()
	})

	w.target = w.b
	user, err := w.f.app.FindRecordById("users", w.target.GetString("user"))
	if err != nil {
		t.Fatal(err)
	}
	user.Set("avatar", "face.jpg")
	if err := w.f.app.SaveNoValidate(user); err != nil {
		t.Fatal(err)
	}
	w.user = user
	settings, err := w.f.app.FindFirstRecordByData("settings", "user", user.Id)
	if err != nil {
		t.Fatal(err)
	}
	settings.Set("bio", "I walk a lot")
	if err := w.f.app.SaveNoValidate(settings); err != nil {
		t.Fatal(err)
	}

	remote := func(name, host string) *core.Record {
		return w.f.save("activitypub_actors", map[string]any{"preferred_username": name, "username": name,
			"domain": host, "iri": "https://" + host + "/users/" + name, "is_local": false, "actor_type": "person",
			"inbox": "https://" + host + "/users/" + name + "/inbox", "public_key": "KEY"})
	}
	w.follower = remote("follower", "followers.example")
	w.followee = remote("followee", "followees.example")
	w.commenter = remote("commenter", "commenters.example")
	w.stranger = remote("stranger", "strangers.example")
	accepted := func(follower, followee *core.Record) {
		w.f.save("follows", map[string]any{"follower": follower.Id, "followee": followee.Id, "status": "accepted"})
	}
	accepted(w.follower, w.target)
	accepted(w.target, w.followee)
	accepted(w.a, w.target)

	trail := w.f.save("trails", map[string]any{"name": "Private ridge", "author": w.target.Id, "public": false})
	w.f.save("comments", map[string]any{"author": w.commenter.Id, "trail": trail.Id, "text": "nice"})

	instance := w.f.save("activitypub_actors", map[string]any{"preferred_username": federation.InstanceActorUsername,
		"is_local": true, "actor_type": "instance", "iri": "https://example.com/api/v1/activitypub/instance",
		"inbox": "https://example.com/api/v1/activitypub/instance/inbox"})
	w.peer = w.f.save("activitypub_actors", map[string]any{"preferred_username": federation.InstanceActorUsername,
		"domain": "peer.example", "is_local": false, "actor_type": "instance", "iri": "https://peer.example/actor",
		"inbox": "https://peer.example/inbox"})
	accepted(w.peer, instance)

	w.informed = []string{w.follower.GetString("inbox"), w.followee.GetString("inbox"), w.commenter.GetString("inbox"), w.peer.GetString("inbox")}
	sort.Strings(w.informed)
	w.settle()
	w.log.reset()
	return w
}

func (w *announceWorld) settled() []announcedRequest {
	w.t.Helper()
	w.settle()
	return w.log.all()
}

// perInbox counts the deliveries of each type to each inbox.
func perInbox(t *testing.T, requests []announcedRequest) map[string]map[string]int {
	t.Helper()
	counts := map[string]map[string]int{}
	for _, request := range requests {
		var activity struct {
			Type string `json:"type"`
		}
		if err := json.Unmarshal(request.body, &activity); err != nil {
			t.Fatalf("delivery to %s is not JSON: %v", request.inbox, err)
		}
		if counts[request.inbox] == nil {
			counts[request.inbox] = map[string]int{}
		}
		counts[request.inbox][activity.Type]++
	}
	return counts
}

func (w *announceWorld) stored(typ string) int {
	w.t.Helper()
	var n int
	if err := w.f.app.DB().NewQuery("SELECT COUNT(*) FROM activitypub_activities WHERE type = {:t}").
		Bind(dbx.Params{"t": typ}).Row(&n); err != nil {
		w.t.Fatal(err)
	}
	return n
}

func (w *announceWorld) followRows() []string {
	w.t.Helper()
	rows, err := w.f.app.FindAllRecords("follows")
	if err != nil {
		w.t.Fatal(err)
	}
	var out []string
	for _, row := range rows {
		out = append(out, row.Id+":"+row.GetString("follower")+">"+row.GetString("followee")+":"+row.GetString("status"))
	}
	sort.Strings(out)
	return out
}

// expectOneUpdateEach checks that exactly the informed inboxes got one Update
// and nothing else, and returns the object of the Update that the first got.
func (w *announceWorld) expectOneUpdateEach(t *testing.T, requests []announcedRequest) map[string]any {
	t.Helper()
	counts := perInbox(t, requests)
	var got []string
	for inbox, types := range counts {
		got = append(got, inbox)
		if len(types) != 1 || types["Update"] != 1 {
			t.Errorf("deliveries to %s: %v, want one Update", inbox, types)
		}
	}
	sort.Strings(got)
	if strings.Join(got, ",") != strings.Join(w.informed, ",") {
		t.Errorf("delivered to %v, want %v", got, w.informed)
	}
	for _, request := range requests {
		if strings.HasPrefix(request.inbox, "https://example.com") {
			t.Errorf("delivered to the inbox %s of this server", request.inbox)
		}
	}
	if len(requests) == 0 {
		t.Fatal("nothing was delivered")
	}
	return w.checkUpdate(t, requests[0])
}

// checkUpdate verifies the signature of a delivery and returns its object.
func (w *announceWorld) checkUpdate(t *testing.T, request announcedRequest) map[string]any {
	t.Helper()
	iri := w.target.GetString("iri")
	var activity struct {
		Type   string         `json:"type"`
		Actor  string         `json:"actor"`
		Object map[string]any `json:"object"`
	}
	if err := json.Unmarshal(request.body, &activity); err != nil {
		t.Fatal(err)
	}
	if activity.Type != "Update" || activity.Actor != iri || activity.Object["id"] != iri {
		t.Errorf("activity %q by %q about %v, want an Update by and about %s", activity.Type, activity.Actor, activity.Object["id"], iri)
	}

	verifier, err := httpsig.NewVerifier(request.req)
	if err != nil {
		t.Fatalf("no signature: %v", err)
	}
	if verifier.KeyId() != iri+"#main-key" {
		t.Errorf("signed with %q, want %q", verifier.KeyId(), iri+"#main-key")
	}
	block, _ := pem.Decode([]byte(w.target.GetString("public_key")))
	if block == nil {
		t.Fatal("the account has no public key")
	}
	key, err := x509.ParsePKIXPublicKey(block.Bytes)
	if err != nil {
		t.Fatal(err)
	}
	if err := verifier.Verify(key, httpsig.RSA_SHA256); err != nil {
		t.Errorf("the signature does not verify with the account's key: %v", err)
	}
	return activity.Object
}

func (w *announceWorld) document(suspended bool) map[string]any {
	iri := w.target.GetString("iri")
	document := map[string]any{
		"id": iri, "type": "Person", "inbox": iri + "/inbox", "outbox": iri + "/outbox",
		"preferredUsername": "b", "followers": iri + "/followers", "following": iri + "/following",
		"manuallyApprovesFollowers": false, "url": "https://example.com/profile/@b",
		"published": w.user.GetDateTime("created").Time().UTC().Format("2006-01-02T15:04:05.000Z"),
		"publicKey": map[string]any{"id": iri + "#main-key", "owner": iri, "publicKeyPem": w.target.GetString("public_key")},
	}
	if suspended {
		document["suspended"] = true
		return document
	}
	document["name"] = w.target.GetString("username")
	document["summary"] = "I walk a lot"
	document["icon"] = map[string]any{"type": "Image", "url": "https://example.com/api/v1/files/users/" + w.user.Id + "/face.jpg"}
	return document
}

func sameJSON(t *testing.T, got, want map[string]any) {
	t.Helper()
	gotJSON, _ := json.Marshal(got)
	wantJSON, _ := json.Marshal(want)
	if !bytes.Equal(gotJSON, wantJSON) {
		t.Errorf("object\n got %s\nwant %s", gotJSON, wantJSON)
	}
}

// TestSuspensionAnnounced suspends and lifts local accounts through the
// service and through a plain save of the actor, with the real hooks, and
// watches what the other servers get.
func TestSuspensionAnnounced(t *testing.T) {
	t.Run("suspending tells every server that knows the account once, and lifting tells them again", func(t *testing.T) {
		w := newAnnounceWorld(t)
		followsBefore := w.followRows()
		deletesBefore, rejectsBefore := w.stored("Delete"), w.stored("Reject")

		result, err := suspension.Suspend(w.f.app, w.target.Id, 0)
		if err != nil || result.Outcome != suspension.OutcomeSuspended {
			t.Fatalf("Suspend = %+v, %v", result, err)
		}
		sent := w.settled()
		sameJSON(t, w.expectOneUpdateEach(t, sent), w.document(true))
		if got := w.stored("Update"); got != 1 {
			t.Errorf("%d stored Updates after suspending, want 1", got)
		}

		w.log.reset()
		if result, err := suspension.Suspend(w.f.app, w.target.Id, 0); err != nil || result.Outcome != suspension.OutcomeAlreadySuspended {
			t.Fatalf("second Suspend = %+v, %v", result, err)
		}
		if sent := w.settled(); len(sent) != 0 {
			t.Errorf("a second Suspend delivered %d requests, want none", len(sent))
		}
		if got := w.stored("Update"); got != 1 {
			t.Errorf("%d stored Updates after a repeated suspension, want 1", got)
		}

		if result, err := suspension.Unsuspend(w.f.app, w.target.Id); err != nil || result.Outcome != suspension.OutcomeUnsuspended {
			t.Fatalf("Unsuspend = %+v, %v", result, err)
		}
		sent = w.settled()
		lifted := w.expectOneUpdateEach(t, sent)
		sameJSON(t, lifted, w.document(false))
		if _, present := lifted["suspended"]; present {
			t.Error("the lifted document still has the marker")
		}
		if got := w.stored("Update"); got != 2 {
			t.Errorf("%d stored Updates after lifting, want 2", got)
		}

		w.log.reset()
		if result, err := suspension.Unsuspend(w.f.app, w.target.Id); err != nil || result.Outcome != suspension.OutcomeNotSuspended {
			t.Fatalf("second Unsuspend = %+v, %v", result, err)
		}
		if sent := w.settled(); len(sent) != 0 {
			t.Errorf("lifting a suspension that was not set delivered %d requests, want none", len(sent))
		}

		if got := w.stored("Delete") - deletesBefore; got != 0 {
			t.Errorf("%d Delete activities were stored", got)
		}
		if got := w.stored("Reject") - rejectsBefore; got != 0 {
			t.Errorf("%d Reject activities were stored", got)
		}
		if after := w.followRows(); strings.Join(after, "\n") != strings.Join(followsBefore, "\n") {
			t.Errorf("follows changed:\nbefore %v\nafter  %v", followsBefore, after)
		}
	})

	t.Run("a change of suspended_at in the dashboard is announced the same way", func(t *testing.T) {
		w := newAnnounceWorld(t)
		actor, err := w.f.app.FindRecordById("activitypub_actors", w.target.Id)
		if err != nil {
			t.Fatal(err)
		}
		actor.Set("suspended_at", time.Now())
		if err := w.f.app.Save(actor); err != nil {
			t.Fatal(err)
		}
		sameJSON(t, w.expectOneUpdateEach(t, w.settled()), w.document(true))

		w.log.reset()
		actor, err = w.f.app.FindRecordById("activitypub_actors", w.target.Id)
		if err != nil {
			t.Fatal(err)
		}
		actor.Set("suspended_at", "")
		if err := w.f.app.Save(actor); err != nil {
			t.Fatal(err)
		}
		sameJSON(t, w.expectOneUpdateEach(t, w.settled()), w.document(false))
	})

	t.Run("nothing is announced for other changes", func(t *testing.T) {
		w := newAnnounceWorld(t)
		actor, err := w.f.app.FindRecordById("activitypub_actors", w.target.Id)
		if err != nil {
			t.Fatal(err)
		}
		actor.Set("origin_suspended", true)
		if err := w.f.app.Save(actor); err != nil {
			t.Fatal(err)
		}
		actor, err = w.f.app.FindRecordById("activitypub_actors", w.target.Id)
		if err != nil {
			t.Fatal(err)
		}
		actor.Set("origin_suspended", false)
		actor.Set("summary", "a new bio")
		if err := w.f.app.Save(actor); err != nil {
			t.Fatal(err)
		}
		if _, err := suspension.Suspend(w.f.app, w.follower.Id, 0); err != nil {
			t.Fatal(err)
		}
		if _, err := suspension.Unsuspend(w.f.app, w.follower.Id); err != nil {
			t.Fatal(err)
		}
		if sent := w.settled(); len(sent) != 0 {
			t.Errorf("%d requests were delivered, want none: %v", len(sent), perInbox(t, sent))
		}
		if got := w.stored("Update"); got != 0 {
			t.Errorf("%d Updates were stored, want none", got)
		}
	})

	t.Run("a server that fails or does not answer neither delays nor fails the suspension", func(t *testing.T) {
		w := newAnnounceWorld(t)
		w.log.answers[w.follower.GetString("inbox")] = func() (*http.Response, error) {
			return &http.Response{StatusCode: http.StatusInternalServerError, Header: http.Header{}, Body: io.NopCloser(strings.NewReader("broken"))}, nil
		}
		w.log.answers[w.followee.GetString("inbox")] = func() (*http.Response, error) {
			return nil, errors.New("connection refused")
		}
		started := time.Now()
		result, err := suspension.Suspend(w.f.app, w.target.Id, 0)
		if err != nil || result.Outcome != suspension.OutcomeSuspended {
			t.Fatalf("Suspend = %+v, %v", result, err)
		}
		if took := time.Since(started); took > 3*time.Second {
			t.Errorf("Suspend took %s", took)
		}
		row, err := w.f.app.FindRecordById("activitypub_actors", w.target.Id)
		if err != nil || row.GetDateTime("suspended_at").IsZero() {
			t.Errorf("the account is not suspended: %v", err)
		}
		counts := perInbox(t, w.settled())
		for _, inbox := range w.informed {
			if counts[inbox]["Update"] != 1 {
				t.Errorf("deliveries to %s: %v, want one Update", inbox, counts[inbox])
			}
		}
	})

	t.Run("new posts reach followers that are not suspended and come back for a follower after its suspension is lifted", func(t *testing.T) {
		w := newAnnounceWorld(t)
		hereSuspended := w.f.save("activitypub_actors", map[string]any{"preferred_username": "here", "username": "here",
			"domain": "here.example", "iri": "https://here.example/users/here", "is_local": false, "actor_type": "person",
			"inbox": "https://here.example/inbox", "public_key": "KEY"})
		byOrigin := w.f.save("activitypub_actors", map[string]any{"preferred_username": "origin", "username": "origin",
			"domain": "origin.example", "iri": "https://origin.example/users/origin", "is_local": false, "actor_type": "person",
			"inbox": "https://origin.example/inbox", "public_key": "KEY", "origin_suspended": true})
		for _, follower := range []*core.Record{hereSuspended, byOrigin} {
			w.f.save("follows", map[string]any{"follower": follower.Id, "followee": w.target.Id, "status": "accepted"})
		}
		if _, err := suspension.Suspend(w.f.app, hereSuspended.Id, 0); err != nil {
			t.Fatal(err)
		}
		w.settle()
		followsBefore := w.followRows()

		deliveredTo := func(name string) map[string]int {
			t.Helper()
			w.f.save("trails", map[string]any{"name": name, "author": w.target.Id, "public": true})
			counts := map[string]int{}
			for inbox, types := range perInbox(t, w.settled()) {
				counts[inbox] = types["Create"]
			}
			w.log.reset()
			return counts
		}

		first := deliveredTo("First")
		if first[w.follower.GetString("inbox")] != 1 {
			t.Errorf("the active follower got %d Creates, want 1: %v", first[w.follower.GetString("inbox")], first)
		}
		if first["https://here.example/inbox"] != 0 {
			t.Errorf("a follower suspended here got %d Creates, want 0", first["https://here.example/inbox"])
		}
		if first["https://origin.example/inbox"] != 0 {
			t.Errorf("a follower suspended by its own server got %d Creates, want 0", first["https://origin.example/inbox"])
		}
		if after := w.followRows(); strings.Join(after, "\n") != strings.Join(followsBefore, "\n") {
			t.Errorf("follows changed while the followers are suspended:\nbefore %v\nafter  %v", followsBefore, after)
		}

		if _, err := suspension.Unsuspend(w.f.app, hereSuspended.Id); err != nil {
			t.Fatal(err)
		}
		w.settle()
		w.log.reset()
		second := deliveredTo("Second")
		if second["https://here.example/inbox"] != 1 {
			t.Errorf("a follower whose suspension was lifted got %d Creates, want 1", second["https://here.example/inbox"])
		}
		if second["https://origin.example/inbox"] != 0 {
			t.Errorf("a follower suspended by its own server got %d Creates, want 0", second["https://origin.example/inbox"])
		}
		if after := w.followRows(); strings.Join(after, "\n") != strings.Join(followsBefore, "\n") {
			t.Errorf("follows changed after lifting:\nbefore %v\nafter  %v", followsBefore, after)
		}
	})

	t.Run("a retraction still reaches a follower that is suspended", func(t *testing.T) {
		w := newAnnounceWorld(t)
		suspendedFollower := w.f.save("activitypub_actors", map[string]any{"preferred_username": "here", "username": "here",
			"domain": "here.example", "iri": "https://here.example/users/here", "is_local": false, "actor_type": "person",
			"inbox": "https://here.example/inbox", "public_key": "KEY"})
		w.f.save("follows", map[string]any{"follower": suspendedFollower.Id, "followee": w.target.Id, "status": "accepted"})
		if _, err := suspension.Suspend(w.f.app, suspendedFollower.Id, 0); err != nil {
			t.Fatal(err)
		}
		trail := w.f.save("trails", map[string]any{"name": "Gone soon", "author": w.target.Id, "public": true})
		w.settle()
		w.log.reset()

		if err := w.f.app.Delete(trail); err != nil {
			t.Fatal(err)
		}
		counts := perInbox(t, w.settled())
		for _, inbox := range []string{"https://here.example/inbox", w.follower.GetString("inbox")} {
			if counts[inbox]["Delete"] != 1 {
				t.Errorf("deliveries to %s: %v, want one Delete", inbox, counts[inbox])
			}
		}
	})
}
