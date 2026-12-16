package main

import (
	"fmt"
	"io"
	"net/http"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"pocketbase/federation"
	"pocketbase/suspension"
	"pocketbase/util"

	"github.com/pocketbase/pocketbase/core"
)

type documentTransport func(*http.Request) (*http.Response, error)

func (d documentTransport) RoundTrip(r *http.Request) (*http.Response, error) { return d(r) }

// TestSuspensionOriginMarker refreshes a remote account whose own server
// suspends and then lifts it, on the real schema with every hook bound: the
// account and what it wrote drop out of the lists and return, its profile
// survives, and the hooks of a changed hidden state see both changes.
func TestSuspensionOriginMarker(t *testing.T) {
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", "fde406459dc1f6ca6f348e1f44a9a2af")
	f := newRecordHooksFixture(t)
	api := newBlockAPI(t, f)

	const iri = "https://remote.example/api/v1/activitypub/user/alice"
	remote := f.save("activitypub_actors", map[string]any{
		"iri": iri, "is_local": false, "actor_type": "person", "domain": "remote.example",
		"preferred_username": "alice", "username": "Alice Real", "summary": "Real bio",
		"inbox": iri + "/inbox", "outbox": iri + "/outbox", "public_key": "origin-key",
		"last_fetched": time.Now().Add(-3 * time.Hour),
	})
	trail := f.save("trails", map[string]any{"name": "Alice's ridge", "author": remote.Id, "public": true,
		"iri": "https://remote.example/api/v1/trail/ridge"})

	var suspendedDocument atomic.Bool
	restore := federation.SetActorFetchClientForTesting(func() *http.Client {
		return &http.Client{Transport: documentTransport(func(request *http.Request) (*http.Response, error) {
			name, summary, marker := `"Alice Real"`, `"Real bio"`, ""
			if suspendedDocument.Load() {
				name, summary, marker = `""`, `""`, `"suspended":true,`
			}
			body := fmt.Sprintf(`{"id":%q,"type":"Person","preferredUsername":"alice","name":%s,"summary":%s,%s"inbox":%q,"outbox":%q,"publicKey":{"id":%q,"owner":%q,"publicKeyPem":"origin-key"}}`,
				iri, name, summary, marker, iri+"/inbox", iri+"/outbox", iri+"#main-key", iri)
			return &http.Response{StatusCode: http.StatusOK, Header: make(http.Header), Request: request, Body: io.NopCloser(strings.NewReader(body))}, nil
		})}
	})
	t.Cleanup(restore)

	var changes []suspension.Change
	f.app.OnRecordAfterUpdateSuccess("activitypub_actors").BindFunc(func(e *core.RecordEvent) error {
		changes = append(changes, suspension.ChangeOf(e.Record))
		return e.Next()
	})

	listed := func() bool {
		ids, _ := api.list("/api/collections/trails/records", "")
		for _, id := range ids {
			if id == trail.Id {
				return true
			}
		}
		return false
	}
	refresh := func() *core.Record {
		t.Helper()
		if _, err := federation.RefreshActor(f.app, t.Context(), iri); err != nil {
			t.Fatal(err)
		}
		return mustActor(t, f.app, remote.Id)
	}

	if !listed() {
		t.Fatal("the control trail is not listed")
	}

	suspendedDocument.Store(true)
	got := refresh()
	if !got.GetBool("origin_suspended") || !util.ActorHidden(got) {
		t.Fatal("the origin's marker was not stored")
	}
	if got.GetString("username") != "Alice Real" || got.GetString("summary") != "Real bio" {
		t.Fatalf("the profile of a suspended account was replaced: %q %q", got.GetString("username"), got.GetString("summary"))
	}
	if listed() {
		t.Fatal("a trail of an account suspended by its server is still listed")
	}
	if len(changes) != 1 || changes[0].WasHidden || !changes[0].Hidden || changes[0].WasSuspended || changes[0].Suspended {
		t.Fatalf("the hooks of a changed hidden state saw %+v", changes)
	}

	// This server's own suspension does not end with the origin's.
	setSuspension(t, f.app, got, true, true)
	suspendedDocument.Store(false)
	got = refresh()
	if got.GetBool("origin_suspended") || got.GetDateTime("suspended_at").IsZero() || !util.ActorHidden(got) {
		t.Fatalf("after the origin lifted: origin_suspended %v, suspended_at %v", got.GetBool("origin_suspended"), got.GetDateTime("suspended_at"))
	}
	if listed() {
		t.Fatal("an account this server suspended came back when its server lifted its suspension")
	}

	setSuspension(t, f.app, got, false, false)
	got = refresh()
	if util.ActorHidden(got) || got.GetString("username") != "Alice Real" || got.GetString("summary") != "Real bio" {
		t.Fatalf("lifted account: hidden %v, %q, %q", util.ActorHidden(got), got.GetString("username"), got.GetString("summary"))
	}
	if !listed() {
		t.Fatal("a trail did not come back after both suspensions ended")
	}
}
