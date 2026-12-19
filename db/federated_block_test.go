package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"strings"
	"testing"

	"pocketbase/federation"
	"pocketbase/util"

	"github.com/go-fed/httpsig"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// blockFederationWorld is the interaction world with a recording delivery
// client and one remote person on remote.example.
type blockFederationWorld struct {
	*interactionWorld
	log    *announceRecorder
	remote *core.Record
}

func saveRemotePerson(f *recordHooksFixture, name, host string) *core.Record {
	return f.save("activitypub_actors", map[string]any{"preferred_username": name, "username": name,
		"domain": host, "iri": "https://" + host + "/users/" + name, "is_local": false, "actor_type": "person",
		"inbox": "https://" + host + "/users/" + name + "/inbox", "public_key": "KEY"})
}

func newBlockFederationWorld(t *testing.T) *blockFederationWorld {
	t.Helper()
	t.Cleanup(util.ReplaceInboxRateLimitersForTesting())
	w := &blockFederationWorld{interactionWorld: newInteractionWorld(t), log: &announceRecorder{answers: map[string]func() (*http.Response, error){}}}
	restore := federation.SetDeliveryClientForTesting(&http.Client{Transport: w.log})
	t.Cleanup(func() {
		w.settle()
		restore()
	})
	w.remote = saveRemotePerson(w.f, "r", "remote.example")
	w.settle()
	w.log.reset()
	return w
}

func (w *blockFederationWorld) sent() []announcedRequest {
	w.t.Helper()
	w.settle()
	return w.log.all()
}

func (w *blockFederationWorld) blockRow(blocker, blocked *core.Record) *core.Record {
	w.t.Helper()
	row, err := w.f.app.FindFirstRecordByFilter("blocks", "blocker = {:a} && blocked = {:b}",
		dbx.Params{"a": blocker.Id, "b": blocked.Id})
	if err != nil {
		w.t.Fatalf("no block row: %v", err)
	}
	return row
}

func (w *blockFederationWorld) noBlockRow(blocker, blocked *core.Record) bool {
	w.t.Helper()
	_, err := w.f.app.FindFirstRecordByFilter("blocks", "blocker = {:a} && blocked = {:b}",
		dbx.Params{"a": blocker.Id, "b": blocked.Id})
	return errors.Is(err, sql.ErrNoRows)
}

func decodeObject(t *testing.T, raw []byte) map[string]any {
	t.Helper()
	var body map[string]any
	if err := json.Unmarshal(raw, &body); err != nil {
		t.Fatalf("the delivery is not JSON: %v", err)
	}
	return body
}

func answerWith(status int) func() (*http.Response, error) {
	return func() (*http.Response, error) {
		return &http.Response{StatusCode: status, Header: http.Header{}, Body: io.NopCloser(strings.NewReader(""))}, nil
	}
}

func TestBlockSentToRemoteServer(t *testing.T) {
	w := newBlockFederationWorld(t)
	activitiesBefore := activityRows(t, w.f.app)

	if status := w.api.block(w.api.token(w.a), w.a, w.remote); status != http.StatusOK {
		t.Fatalf("block = %d", status)
	}
	requests := w.sent()
	if len(requests) != 1 {
		t.Fatalf("%d deliveries, want 1", len(requests))
	}
	request := requests[0]
	if request.inbox != w.remote.GetString("inbox") {
		t.Fatalf("delivered to %s, want %s", request.inbox, w.remote.GetString("inbox"))
	}

	row := w.blockRow(w.a, w.remote)
	body := decodeObject(t, request.body)
	id := row.GetString("activity_iri")
	if !strings.HasPrefix(id, w.a.GetString("iri")+"#blocks/") || len(id) <= len(w.a.GetString("iri")+"#blocks/") {
		t.Fatalf("stored id %q is not a block id of the blocker", id)
	}
	if body["type"] != "Block" || body["id"] != id || body["actor"] != w.a.GetString("iri") || body["object"] != w.remote.GetString("iri") {
		t.Fatalf("unexpected Block: %s", request.body)
	}
	if to := jsonStrings(t, body["to"]); len(to) != 1 || to[0] != w.remote.GetString("iri") {
		t.Fatalf("Block is addressed to %v, want the blocked user", to)
	}

	verifier, err := httpsig.NewVerifier(request.req)
	if err != nil {
		t.Fatalf("no signature: %v", err)
	}
	if want := w.a.GetString("iri") + "#main-key"; verifier.KeyId() != want {
		t.Fatalf("signed with %q, want %q", verifier.KeyId(), want)
	}

	if after := activityRows(t, w.f.app); after != activitiesBefore {
		t.Fatalf("activitypub_activities went from %d to %d rows", activitiesBefore, after)
	}
}

func TestBlockSentToRemoteServerAnswers(t *testing.T) {
	answers := map[string]func() (*http.Response, error){
		"500":         answerWith(http.StatusInternalServerError),
		"unreachable": func() (*http.Response, error) { return nil, errors.New("connection refused") },
	}
	for name, answer := range answers {
		t.Run(name, func(t *testing.T) {
			w := newBlockFederationWorld(t)
			w.log.answers[w.remote.GetString("inbox")] = answer
			if status := w.api.block(w.api.token(w.a), w.a, w.remote); status != http.StatusOK {
				t.Fatalf("block = %d", status)
			}
			w.blockRow(w.a, w.remote)
			if got := len(w.sent()); got != 1 {
				t.Fatalf("%d deliveries, want 1", got)
			}
			if status := w.api.unblock(w.api.token(w.a), w.a, w.remote); status != http.StatusNoContent {
				t.Fatalf("unblock = %d", status)
			}
			if !w.noBlockRow(w.a, w.remote) {
				t.Fatal("the block is still there")
			}
		})
	}
}

func TestUnblockSendsUndoBlock(t *testing.T) {
	w := newBlockFederationWorld(t)
	if status := w.api.block(w.api.token(w.a), w.a, w.remote); status != http.StatusOK {
		t.Fatalf("block = %d", status)
	}
	id := w.blockRow(w.a, w.remote).GetString("activity_iri")
	w.sent()
	w.log.reset()
	activitiesBefore := activityRows(t, w.f.app)

	if status := w.api.unblock(w.api.token(w.a), w.a, w.remote); status != http.StatusNoContent {
		t.Fatalf("unblock = %d", status)
	}
	requests := w.sent()
	if len(requests) != 1 {
		t.Fatalf("%d deliveries, want 1", len(requests))
	}
	if requests[0].inbox != w.remote.GetString("inbox") {
		t.Fatalf("delivered to %s, want %s", requests[0].inbox, w.remote.GetString("inbox"))
	}
	body := decodeObject(t, requests[0].body)
	if body["type"] != "Undo" || body["id"] != id+"/undo" || body["actor"] != w.a.GetString("iri") {
		t.Fatalf("unexpected Undo: %s", requests[0].body)
	}
	if to := jsonStrings(t, body["to"]); len(to) != 1 || to[0] != w.remote.GetString("iri") {
		t.Fatalf("Undo is addressed to %v, want the blocked user", to)
	}
	block, ok := body["object"].(map[string]any)
	if !ok {
		t.Fatalf("the Undo does not embed the Block: %s", requests[0].body)
	}
	if block["type"] != "Block" || block["id"] != id || block["actor"] != w.a.GetString("iri") || block["object"] != w.remote.GetString("iri") {
		t.Fatalf("unexpected embedded Block: %v", block)
	}
	if after := activityRows(t, w.f.app); after != activitiesBefore {
		t.Fatalf("activitypub_activities went from %d to %d rows", activitiesBefore, after)
	}
}

func TestUnblockSendsUndoBlockWhenDeliveryFails(t *testing.T) {
	w := newBlockFederationWorld(t)
	if status := w.api.block(w.api.token(w.a), w.a, w.remote); status != http.StatusOK {
		t.Fatalf("block = %d", status)
	}
	w.sent()
	w.log.reset()
	w.log.answers[w.remote.GetString("inbox")] = func() (*http.Response, error) { return nil, errors.New("connection refused") }
	if status := w.api.unblock(w.api.token(w.a), w.a, w.remote); status != http.StatusNoContent {
		t.Fatalf("unblock = %d", status)
	}
	if got := len(w.sent()); got != 1 {
		t.Fatalf("%d deliveries, want 1", got)
	}
}

func TestBlockFederationSendsNothingWithoutRemoteTarget(t *testing.T) {
	t.Run("a local user", func(t *testing.T) {
		w := newBlockFederationWorld(t)
		if status := w.api.block(w.api.token(w.a), w.a, w.b); status != http.StatusOK {
			t.Fatalf("block = %d", status)
		}
		if id := w.blockRow(w.a, w.b).GetString("activity_iri"); id != "" {
			t.Fatalf("activity_iri = %q, want empty", id)
		}
		if status := w.api.unblock(w.api.token(w.a), w.a, w.b); status != http.StatusNoContent {
			t.Fatalf("unblock = %d", status)
		}
		if got := len(w.sent()); got != 0 {
			t.Fatalf("%d deliveries, want none", got)
		}
	})

	t.Run("a block without a stored Block id", func(t *testing.T) {
		w := newBlockFederationWorld(t)
		w.f.save("blocks", map[string]any{"blocker": w.a.Id, "blocked": w.remote.Id})
		if status := w.api.unblock(w.api.token(w.a), w.a, w.remote); status != http.StatusNoContent {
			t.Fatalf("unblock = %d", status)
		}
		if got := len(w.sent()); got != 0 {
			t.Fatalf("%d deliveries, want none", got)
		}
	})

	t.Run("an account removal", func(t *testing.T) {
		w := newBlockFederationWorld(t)
		if status := w.api.block(w.api.token(w.c), w.c, w.remote); status != http.StatusOK {
			t.Fatalf("block = %d", status)
		}
		w.sent()
		w.log.reset()
		user, err := w.f.app.FindRecordById("users", w.c.GetString("user"))
		if err != nil {
			t.Fatal(err)
		}
		if err := w.f.app.Delete(user); err != nil {
			t.Fatal(err)
		}
		if got := w.f.app.HasTable("blocks"); !got {
			t.Fatal("no blocks table")
		}
		count, err := w.f.app.CountRecords("blocks", dbx.HashExp{"blocker": w.c.Id})
		if err != nil || count != 0 {
			t.Fatalf("%d blocks of the removed account remain (%v)", count, err)
		}
		if got := len(w.sent()); got != 0 {
			t.Fatalf("%d deliveries, want none", got)
		}
	})

	t.Run("a remote user without an inbox", func(t *testing.T) {
		w := newBlockFederationWorld(t)
		quiet := w.f.save("activitypub_actors", map[string]any{"preferred_username": "quiet", "username": "quiet",
			"domain": "quiet.example", "iri": "https://quiet.example/users/quiet", "is_local": false, "actor_type": "person"})
		if status := w.api.block(w.api.token(w.a), w.a, quiet); status != http.StatusOK {
			t.Fatalf("block = %d", status)
		}
		if id := w.blockRow(w.a, quiet).GetString("activity_iri"); id != "" {
			t.Fatalf("activity_iri = %q, want empty", id)
		}
		if status := w.api.unblock(w.api.token(w.a), w.a, quiet); status != http.StatusNoContent {
			t.Fatalf("unblock = %d", status)
		}
		if got := len(w.sent()); got != 0 {
			t.Fatalf("%d deliveries, want none", got)
		}
	})

	t.Run("a refused block", func(t *testing.T) {
		w := newBlockFederationWorld(t)
		instance := w.f.save("activitypub_actors", map[string]any{"preferred_username": federation.InstanceActorUsername,
			"domain": "peer.example", "is_local": false, "actor_type": "instance", "iri": "https://peer.example/actor",
			"inbox": "https://peer.example/inbox"})
		if status := w.api.block(w.api.token(w.a), w.a, w.a); status != http.StatusBadRequest {
			t.Fatalf("block of oneself = %d, want 400", status)
		}
		if status := w.api.block(w.api.token(w.a), w.a, instance); status != http.StatusBadRequest {
			t.Fatalf("block of an instance actor = %d, want 400", status)
		}
		if count := w.api.countBlocks(); count != 0 {
			t.Fatalf("%d blocks, want none", count)
		}
		if got := len(w.sent()); got != 0 {
			t.Fatalf("%d deliveries, want none", got)
		}
	})
}

func TestBlockActivityKeepsAudience(t *testing.T) {
	w := newBlockFederationWorld(t)
	remoteIRI := w.remote.GetString("iri")
	if status := w.api.block(w.api.token(w.a), w.a, w.remote); status != http.StatusOK {
		t.Fatalf("block = %d", status)
	}
	requests := w.sent()
	if len(requests) != 1 {
		t.Fatalf("%d deliveries, want 1", len(requests))
	}
	block := decodeObject(t, requests[0].body)
	if to := jsonStrings(t, block["to"]); len(to) != 1 || to[0] != remoteIRI {
		t.Fatalf("Block to = %v, want [%s]", to, remoteIRI)
	}
	if object, ok := block["object"].(string); !ok || object != remoteIRI {
		t.Fatalf("Block object = %v, want the address %s", block["object"], remoteIRI)
	}

	w.log.reset()
	if status := w.api.unblock(w.api.token(w.a), w.a, w.remote); status != http.StatusNoContent {
		t.Fatalf("unblock = %d", status)
	}
	requests = w.sent()
	if len(requests) != 1 {
		t.Fatalf("%d deliveries, want 1", len(requests))
	}
	undo := decodeObject(t, requests[0].body)
	embedded, ok := undo["object"].(map[string]any)
	if !ok {
		t.Fatalf("the Undo does not embed the Block: %s", requests[0].body)
	}
	if to := jsonStrings(t, embedded["to"]); len(to) != 1 || to[0] != remoteIRI {
		t.Fatalf("embedded Block to = %v, want [%s]", to, remoteIRI)
	}
	if object, ok := embedded["object"].(string); !ok || object != remoteIRI {
		t.Fatalf("embedded Block object = %v, want the address %s", embedded["object"], remoteIRI)
	}
}
