package main

import (
	"encoding/json"
	"net/http"
	"net/url"
	"slices"
	"strings"
	"sync"
	"testing"

	"pocketbase/federation"
	"pocketbase/hooks"
	"pocketbase/moderation"

	pub "github.com/go-ap/activitypub"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// remoteCopyWorld holds a copy of a trail of another server together with
// everything of this server and of others that hangs on it.
type remoteCopyWorld struct {
	*deleteWorld
	alice, bob, owner *core.Record
	trail             *core.Record
	comments          []*core.Record
	remoteComments    []*core.Record
	log               *core.Record
	like              *core.Record
	lists             []*core.Record
	remoteList        *core.Record
}

const remoteCopyIRI = "https://owner.example/api/v1/trail/copy"

func newRemoteCopyWorld(t *testing.T) *remoteCopyWorld {
	t.Helper()
	w := &remoteCopyWorld{deleteWorld: newDeleteWorld(t)}
	w.alice, w.bob = w.localAccount("alice"), w.localAccount("bob")
	w.owner = w.remoteActor("owner", "owner.example")
	w.peerInstance("peer.example")

	w.trail = w.f.save("trails", map[string]any{"name": "Remote trail", "author": w.owner.Id, "public": true, "iri": remoteCopyIRI})
	w.comments = []*core.Record{w.comment(w.trail, w.alice, "local one"), w.comment(w.trail, w.bob, "local two")}
	for _, name := range []string{"r1", "r2", "r3"} {
		author := w.remoteActor(name, name+".example")
		id := core.GenerateDefaultRandomId()
		w.remoteComments = append(w.remoteComments, w.f.save("comments", map[string]any{"id": id, "trail": w.trail.Id,
			"author": author.Id, "text": "remote " + name, "iri": "https://" + name + ".example/api/v1/comment/" + id}))
	}
	logID := core.GenerateDefaultRandomId()
	w.log = w.f.save("summit_logs", map[string]any{"id": logID, "trail": w.trail.Id, "author": w.bob.Id, "text": "I was there",
		"iri": "https://example.com/api/v1/summit-log/" + logID})
	w.like = w.f.save("trail_like", map[string]any{"trail": w.trail.Id, "actor": w.alice.Id})
	w.lists = []*core.Record{
		w.f.save("lists", map[string]any{"name": "Alice's list", "author": w.alice.Id, "public": true, "trails": []string{w.trail.Id}}),
		w.f.save("lists", map[string]any{"name": "Bob's list", "author": w.bob.Id, "public": true, "trails": []string{w.trail.Id}}),
	}
	w.remoteList = w.f.save("lists", map[string]any{"name": "Remote list", "author": w.owner.Id, "public": true,
		"trails": []string{w.trail.Id}, "iri": "https://owner.example/api/v1/list/one"})

	w.settle()
	w.search.reset()
	w.deliveries.reset()
	return w
}

func (w *deleteWorld) impactOf(kind string, target *core.Record) (int, moderation.Impact) {
	w.t.Helper()
	status, raw := w.call(http.MethodGet, "/moderation/api/impact?kind="+kind+"&iri="+url.QueryEscape(hooks.ReportTargetIRI(kind, target)), w.admin, nil)
	var impact moderation.Impact
	if status == http.StatusOK {
		if err := json.Unmarshal(raw, &impact); err != nil {
			w.t.Fatal(err)
		}
	}
	return status, impact
}

func (w *deleteWorld) tombstone(iri string) *core.Record {
	w.t.Helper()
	rows, err := w.f.app.FindAllRecords("tombstones", dbx.HashExp{"iri": iri})
	if err != nil {
		w.t.Fatal(err)
	}
	if len(rows) > 1 {
		w.t.Fatalf("%d locks for %s, want at most one", len(rows), iri)
	}
	if len(rows) == 0 {
		return nil
	}
	return rows[0]
}

func (w *deleteWorld) tombstones() int {
	return w.count("SELECT COUNT(*) FROM tombstones")
}

// delivered lists what was sent as "Type object", the object by its address,
// and fails for a body that names the address in nothing's place but its own.
func (w *deleteWorld) delivered() []string {
	w.t.Helper()
	w.settle()
	var sent []string
	for _, line := range w.deliveries.all() {
		var body struct {
			Type   string `json:"type"`
			Object any    `json:"object"`
		}
		line = strings.SplitN(line, " ", 3)[2]
		if err := json.Unmarshal([]byte(line), &body); err != nil {
			w.t.Fatalf("delivery is not JSON: %s", line)
		}
		object, _ := body.Object.(string)
		if embedded, ok := body.Object.(map[string]any); ok {
			object, _ = embedded["id"].(string)
		}
		if strings.Contains(line, remoteCopyIRI) {
			w.t.Errorf("a %s names the copy: %.600s", body.Type, line)
		}
		sent = append(sent, body.Type+" "+object)
	}
	slices.Sort(sent)
	return sent
}

func TestModerationRemoteDelete(t *testing.T) {
	w := newRemoteCopyWorld(t)
	onCopy := w.report("trail", w.trail, w.alice, "spam")
	onLocal := w.report("comment", w.comments[0], w.bob, "harassment")
	onRemote := w.report("comment", w.remoteComments[0], w.alice, "spam")
	onLog := w.report("summit_log", w.log, w.alice, "other")
	elsewhere := w.f.save("trails", map[string]any{"name": "Elsewhere", "author": w.bob.Id, "public": true})
	onElsewhere := w.report("trail", elsewhere, w.alice, "spam")
	w.settle()
	w.deliveries.reset()

	status, impact := w.impactOf("trail", w.trail)
	want := moderation.Impact{Comments: 2, SummitLogs: 1, Likes: 1, Lists: 2, RemoteComments: 3}
	if status != http.StatusOK || impact != want {
		t.Fatalf("impact = %d %+v, want %+v", status, impact, want)
	}

	status, answer := w.moderate("trail", w.trail, &want)
	if status != http.StatusOK || answer.Outcome != moderation.OutcomeTombstoned || answer.Resolved != 4 {
		t.Fatalf("delete = %d %+v, want tombstoned with 4 reports closed", status, answer)
	}

	for name, gone := range map[string]struct {
		collection string
		record     *core.Record
	}{
		"the copy": {"trails", w.trail}, "a local comment": {"comments", w.comments[0]}, "a remote comment": {"comments", w.remoteComments[2]},
		"the summit log": {"summit_logs", w.log}, "the like": {"trail_like", w.like},
	} {
		if w.exists(gone.collection, gone.record) {
			t.Errorf("%s is still stored", name)
		}
	}
	for _, list := range append(slices.Clone(w.lists), w.remoteList) {
		stored, err := w.f.app.FindRecordById("lists", list.Id)
		if err != nil {
			t.Fatalf("list %s is gone: %v", list.GetString("name"), err)
		}
		if len(stored.GetStringSlice("trails")) != 0 {
			t.Errorf("list %s still holds %v", list.GetString("name"), stored.GetStringSlice("trails"))
		}
	}

	lock := w.tombstone(remoteCopyIRI)
	if lock == nil || lock.GetString("kind") != "trail" || lock.GetString("author_iri") != w.owner.GetString("iri") {
		t.Fatalf("lock = %v, want one row for the copy, kind trail, by its author", lock)
	}
	if w.tombstones() != 1 {
		t.Errorf("locks = %d, want 1", w.tombstones())
	}
	for name, report := range map[string]*core.Record{"copy": onCopy, "local comment": onLocal, "remote comment": onRemote, "log": onLog} {
		if status, action := w.reportState(report); status != "resolved" || action != "tombstoned" {
			t.Errorf("report on the %s = %s/%s, want resolved/tombstoned", name, status, action)
		}
	}
	if status, _ := w.reportState(onElsewhere); status != "open" {
		t.Errorf("report elsewhere = %s, want it open", status)
	}

	// The local users' own comments and log are deleted as when they delete
	// them, and their lists, which lost the trail, are updated. Nothing is sent
	// about the copy or about the comments of other servers.
	required := []string{"Delete " + w.comments[0].GetString("iri"), "Delete " + w.comments[1].GetString("iri"),
		"Delete " + w.log.GetString("iri")}
	allowed := append(slices.Clone(required), "Update "+hooks.ReportTargetIRI("list", w.lists[0]),
		"Update "+hooks.ReportTargetIRI("list", w.lists[1]))
	sent := w.delivered()
	for _, one := range sent {
		if !slices.Contains(allowed, one) {
			t.Errorf("sent %q, want only %v", one, allowed)
		}
	}
	for _, one := range required {
		if !slices.Contains(sent, one) {
			t.Errorf("nothing was sent as %q, which a local user wrote", one)
		}
	}
}

func TestModerationRemoteDeleteChanged(t *testing.T) {
	w := newRemoteCopyWorld(t)
	onCopy := w.report("trail", w.trail, w.alice, "spam")
	onComment := w.report("comment", w.comments[0], w.bob, "spam")

	_, shown := w.impactOf("trail", w.trail)
	w.comment(w.trail, w.bob, "arrived while the dialog was open")

	counts := func() []int {
		return []int{w.tombstones(), w.count("SELECT COUNT(*) FROM trails"), w.count("SELECT COUNT(*) FROM comments"),
			w.count("SELECT COUNT(*) FROM reports WHERE status = 'open'"), w.count("SELECT COUNT(*) FROM lists WHERE trails != '[]'")}
	}
	before := counts()
	status, answer := w.moderate("trail", w.trail, &shown)
	if status != http.StatusConflict || answer.Code != "case_changed" {
		t.Fatalf("delete with old numbers = %d %+v, want 409 case_changed", status, answer)
	}
	fresh := shown
	fresh.Comments++
	if answer.Impact == nil || *answer.Impact != fresh {
		t.Errorf("answer carries %+v, want %+v", answer.Impact, fresh)
	}
	if after := counts(); !slices.Equal(before, after) {
		t.Errorf("rows of locks, trails, comments, open reports and filled lists = %v, were %v", after, before)
	}
	if !w.exists("trails", w.trail) || w.tombstone(remoteCopyIRI) != nil {
		t.Error("the refused request changed the copy or locked it")
	}
	for _, report := range []*core.Record{onCopy, onComment} {
		if status, _ := w.reportState(report); status != "open" {
			t.Errorf("report = %s after the refused request, want open", status)
		}
	}

	status, answer = w.moderate("trail", w.trail, answer.Impact)
	if status != http.StatusOK || answer.Outcome != moderation.OutcomeTombstoned {
		t.Errorf("delete with the new numbers = %d %+v, want tombstoned", status, answer)
	}

	t.Run("each number counts", func(t *testing.T) {
		for name, change := range map[string]func(w *remoteCopyWorld){
			"summit log": func(w *remoteCopyWorld) {
				w.f.save("summit_logs", map[string]any{"trail": w.trail.Id, "author": w.alice.Id, "text": "again"})
			},
			"like": func(w *remoteCopyWorld) {
				w.f.save("trail_like", map[string]any{"trail": w.trail.Id, "actor": w.bob.Id})
			},
			"remote list": func(w *remoteCopyWorld) {
				w.f.save("lists", map[string]any{"name": "x", "author": w.bob.Id, "trails": []string{w.trail.Id}})
			},
			"remote comment": func(w *remoteCopyWorld) {
				id := core.GenerateDefaultRandomId()
				w.f.save("comments", map[string]any{"id": id, "trail": w.trail.Id, "author": w.owner.Id, "text": "more",
					"iri": "https://owner.example/api/v1/comment/" + id})
			},
		} {
			world := newRemoteCopyWorld(t)
			world.report("trail", world.trail, world.alice, "spam")
			_, shown := world.impactOf("trail", world.trail)
			change(world)
			if status, answer := world.moderate("trail", world.trail, &shown); status != http.StatusConflict {
				t.Errorf("%s: delete = %d %+v, want 409", name, status, answer)
			}
		}
	})

	t.Run("no numbers", func(t *testing.T) {
		world := newRemoteCopyWorld(t)
		world.report("trail", world.trail, world.alice, "spam")
		if status, _ := world.moderate("trail", world.trail, nil); status != http.StatusBadRequest {
			t.Errorf("delete without numbers = %d, want 400", status)
		}
		if !world.exists("trails", world.trail) || world.tombstones() != 0 {
			t.Error("a request without numbers changed something")
		}
	})
}

func TestModerationRemoteDeleteAgain(t *testing.T) {
	zero := &moderation.Impact{}

	t.Run("the copy is gone", func(t *testing.T) {
		w := newRemoteCopyWorld(t)
		report := w.report("trail", w.trail, w.alice, "spam")
		if err := w.f.app.Delete(w.trail); err != nil {
			t.Fatal(err)
		}
		status, answer := w.moderate("trail", w.trail, &moderation.Impact{Comments: 2})
		if status != http.StatusOK || answer.Outcome != moderation.OutcomeAlreadyDeleted || answer.Resolved != 1 {
			t.Fatalf("delete = %d %+v, want already_deleted with 1 closed", status, answer)
		}
		if lock := w.tombstone(remoteCopyIRI); lock == nil || lock.GetString("author_iri") != w.owner.GetString("iri") {
			t.Errorf("lock = %v, want one for the copy, by its author", lock)
		}
		if status, action := w.reportState(report); status != "resolved" || action != "tombstoned" {
			t.Errorf("report = %s/%s, want resolved/tombstoned", status, action)
		}
	})

	t.Run("a lock that exists is no error", func(t *testing.T) {
		w := newRemoteCopyWorld(t)
		w.report("trail", w.trail, w.alice, "spam")
		_, shown := w.impactOf("trail", w.trail)
		if status, answer := w.moderate("trail", w.trail, &shown); status != http.StatusOK || answer.Outcome != moderation.OutcomeTombstoned {
			t.Fatalf("first = %d %+v", status, answer)
		}
		status, answer := w.moderate("trail", w.trail, &shown)
		if status != http.StatusOK || answer.Outcome != moderation.OutcomeAlreadyDeleted || answer.Resolved != 0 {
			t.Errorf("second = %d %+v, want already_deleted with 0 closed", status, answer)
		}
		if w.tombstones() != 1 {
			t.Errorf("locks = %d, want 1", w.tombstones())
		}
	})

	t.Run("a lock without the deletion", func(t *testing.T) {
		w := newRemoteCopyWorld(t)
		w.report("trail", w.trail, w.alice, "spam")
		w.f.save("tombstones", map[string]any{"iri": remoteCopyIRI, "kind": "trail", "author_iri": "kept"})
		_, shown := w.impactOf("trail", w.trail)
		if status, answer := w.moderate("trail", w.trail, &shown); status != http.StatusOK || answer.Outcome != moderation.OutcomeTombstoned {
			t.Fatalf("delete = %d %+v, want tombstoned: a lock does not stand for a deletion", status, answer)
		}
		if w.exists("trails", w.trail) {
			t.Error("the copy is still stored")
		}
		if lock := w.tombstone(remoteCopyIRI); lock == nil || lock.GetString("author_iri") != "kept" {
			t.Errorf("lock = %v, want the existing row kept", lock)
		}
	})

	t.Run("parallel requests", func(t *testing.T) {
		w := newRemoteCopyWorld(t)
		w.report("trail", w.trail, w.alice, "spam")
		_, shown := w.impactOf("trail", w.trail)
		const requests = 6
		answers := make([]deleteAnswer, requests)
		statuses := make([]int, requests)
		var wg sync.WaitGroup
		for i := range requests {
			wg.Add(1)
			go func() {
				defer wg.Done()
				status, raw := w.call(http.MethodPost, "/moderation/api/delete", w.admin,
					map[string]any{"kind": "trail", "iri": remoteCopyIRI, "expected": shown})
				statuses[i] = status
				json.Unmarshal(raw, &answers[i])
			}()
		}
		wg.Wait()
		for i, status := range statuses {
			if status != http.StatusOK {
				t.Errorf("request %d = %d, want 200", i, status)
			}
		}
		tombstoned := 0
		for _, answer := range answers {
			if answer.Outcome == moderation.OutcomeTombstoned {
				tombstoned++
			}
		}
		if tombstoned != 1 {
			t.Errorf("%d requests deleted the copy, want 1", tombstoned)
		}
		if w.tombstones() != 1 {
			t.Errorf("locks = %d, want 1", w.tombstones())
		}
	})

	t.Run("nothing to compare when the copy is gone", func(t *testing.T) {
		w := newRemoteCopyWorld(t)
		w.report("trail", w.trail, w.alice, "spam")
		if err := w.f.app.Delete(w.trail); err != nil {
			t.Fatal(err)
		}
		if status, answer := w.moderate("trail", w.trail, zero); status != http.StatusOK || answer.Outcome != moderation.OutcomeAlreadyDeleted {
			t.Errorf("delete = %d %+v", status, answer)
		}
	})
}

// A copy that a sync stores while the deletion runs does not survive it.
func TestModerationRemoteDeleteRace(t *testing.T) {
	w := newRemoteCopyWorld(t)
	w.report("trail", w.trail, w.alice, "spam")
	_, shown := w.impactOf("trail", w.trail)

	w.f.app.OnRecordCreate("trails", "lists", "comments", "summit_logs").Unbind("refuseTombstoned")
	var once sync.Once
	w.f.app.OnRecordAfterDeleteSuccess("trails").BindFunc(func(e *core.RecordEvent) error {
		if e.Record.GetString("iri") == remoteCopyIRI {
			once.Do(func() {
				w.f.save("trails", map[string]any{"name": "stored again", "author": w.owner.Id, "public": true, "iri": remoteCopyIRI})
			})
		}
		return e.Next()
	})

	if status, answer := w.moderate("trail", w.trail, &shown); status != http.StatusOK || answer.Outcome != moderation.OutcomeTombstoned {
		t.Fatalf("delete = %d %+v, want tombstoned", status, answer)
	}
	if _, err := w.f.app.FindFirstRecordByData("trails", "iri", remoteCopyIRI); err == nil {
		t.Error("a copy that was stored while the deletion ran is still there")
	}
}

// Every kind of content is locked; an address of this server never is.
func TestModerationRemoteDeleteKinds(t *testing.T) {
	zero := &moderation.Impact{}

	t.Run("copies of remote content", func(t *testing.T) {
		w := newRemoteCopyWorld(t)
		commentID, logID := core.GenerateDefaultRandomId(), core.GenerateDefaultRandomId()
		copies := map[string]struct {
			kind, collection string
			record           *core.Record
		}{
			"list": {"list", "lists", w.remoteList},
			"comment": {"comment", "comments", w.f.save("comments", map[string]any{"id": commentID, "trail": w.trail.Id,
				"author": w.owner.Id, "text": "x", "iri": "https://owner.example/api/v1/comment/" + commentID})},
			"summit log": {"summit_log", "summit_logs", w.f.save("summit_logs", map[string]any{"id": logID, "trail": w.trail.Id,
				"author": w.owner.Id, "text": "x", "iri": "https://owner.example/api/v1/summit-log/" + logID})},
		}
		for name, copied := range copies {
			w.report(copied.kind, copied.record, w.alice, "spam")
			status, answer := w.moderate(copied.kind, copied.record, zero)
			if status != http.StatusOK || answer.Outcome != moderation.OutcomeTombstoned || answer.Resolved != 1 {
				t.Errorf("%s: delete = %d %+v, want tombstoned with 1 closed", name, status, answer)
			}
			if w.exists(copied.collection, copied.record) {
				t.Errorf("%s is still stored", name)
			}
			if lock := w.tombstone(copied.record.GetString("iri")); lock == nil || lock.GetString("kind") != copied.kind {
				t.Errorf("%s: lock = %v, want one of kind %s", name, lock, copied.kind)
			}
		}
	})

	t.Run("content of this server", func(t *testing.T) {
		w := newRemoteCopyWorld(t)
		localIRI := "https://example.com/api/v1/trail/claimed"
		remoteAuthor := w.f.save("trails", map[string]any{"name": "claims a remote author", "author": w.owner.Id, "public": true, "iri": localIRI})
		remoteIRI := w.f.save("trails", map[string]any{"name": "has a remote address", "author": w.alice.Id, "public": true,
			"iri": "https://elsewhere.example/api/v1/trail/mixed"})
		for name, trail := range map[string]*core.Record{"remote author": remoteAuthor, "remote address": remoteIRI} {
			w.report("trail", trail, w.bob, "spam")
			status, answer := w.moderate("trail", trail, zero)
			if status != http.StatusOK {
				t.Errorf("%s: delete = %d %+v", name, status, answer)
			}
			if w.tombstone(trail.GetString("iri")) != nil {
				t.Errorf("%s: the address was locked", name)
			}
		}
		if w.tombstones() != 0 {
			t.Errorf("locks = %d, want none for content of this server", w.tombstones())
		}
	})

	t.Run("a gone address of this server", func(t *testing.T) {
		w := newRemoteCopyWorld(t)
		trail := w.f.save("trails", map[string]any{"name": "mine", "author": w.alice.Id, "public": true})
		report := w.report("trail", trail, w.bob, "spam")
		if err := w.f.app.Delete(trail); err != nil {
			t.Fatal(err)
		}
		if status, answer := w.moderate("trail", trail, zero); status != http.StatusOK || answer.Outcome != moderation.OutcomeAlreadyDeleted {
			t.Errorf("delete = %d %+v", status, answer)
		}
		if w.tombstones() != 0 {
			t.Error("an address of this server was locked")
		}
		if status, action := w.reportState(report); status != "resolved" || action != "deleted" {
			t.Errorf("report = %s/%s, want resolved/deleted", status, action)
		}
	})
}

func TestModerationAllowAgain(t *testing.T) {
	w := newRemoteCopyWorld(t)
	report := w.report("trail", w.trail, w.alice, "spam")
	_, shown := w.impactOf("trail", w.trail)
	if status, answer := w.moderate("trail", w.trail, &shown); status != http.StatusOK || answer.Outcome != moderation.OutcomeTombstoned {
		t.Fatalf("delete = %d %+v", status, answer)
	}
	allow := func() (int, map[string]any) {
		status, raw := w.call(http.MethodPost, "/moderation/api/allow-again", w.admin, map[string]any{"kind": "trail", "iri": remoteCopyIRI})
		var answer map[string]any
		json.Unmarshal(raw, &answer)
		return status, answer
	}
	deliver := func() error {
		object := &pub.Object{ID: pub.IRI(remoteCopyIRI), Type: pub.NoteType,
			Name:         pub.NaturalLanguageValuesNew(pub.LangRefValueNew(pub.NilLangRef, "Remote trail")),
			Content:      pub.NaturalLanguageValuesNew(pub.LangRefValueNew(pub.NilLangRef, "Back again")),
			AttributedTo: pub.IRI(w.owner.GetString("iri")), Location: &pub.Place{Type: pub.PlaceType}, To: pub.ItemCollection{pub.PublicNS}}
		return federation.ProcessInboxActivity(w.f.app, w.owner, w.alice, pub.Activity{ID: pub.IRI(remoteCopyIRI + "#create"),
			Type: pub.CreateType, Actor: pub.IRI(w.owner.GetString("iri")), Object: object, To: pub.ItemCollection{pub.PublicNS}})
	}
	stored := func() bool {
		_, err := w.f.app.FindFirstRecordByData("trails", "iri", remoteCopyIRI)
		return err == nil
	}

	if err := deliver(); err != nil || stored() {
		t.Fatalf("a locked copy sent again: err %v, stored %v, want it dropped", err, stored())
	}

	reopened, err := moderation.Reopen(w.f.app, report.Id)
	if err != nil || !reopened.Reopened {
		t.Fatalf("reopen: %+v %v", reopened, err)
	}
	if status, answer := allow(); status != http.StatusConflict || answer["code"] != "case_open" {
		t.Errorf("allow again with an open report = %d %v, want 409 case_open", status, answer)
	}
	if w.tombstone(remoteCopyIRI) == nil {
		t.Fatal("the lock went with a refused request")
	}

	if _, err := moderation.ResolveOpenForTarget(w.f.app, "trail", remoteCopyIRI, moderation.ActionDismissed); err != nil {
		t.Fatal(err)
	}
	if status, answer := allow(); status != http.StatusOK || answer["lifted"] != true {
		t.Errorf("allow again = %d %v, want 200 lifted", status, answer)
	}
	if w.tombstone(remoteCopyIRI) != nil {
		t.Error("the lock is still there")
	}
	if err := deliver(); err != nil || !stored() {
		t.Errorf("after allowing again: err %v, stored %v, want the copy back", err, stored())
	}
	if status, answer := allow(); status != http.StatusOK || answer["lifted"] != false {
		t.Errorf("second allow again = %d %v, want 200 and lifted false", status, answer)
	}
	if status, _ := w.call(http.MethodPost, "/moderation/api/allow-again", w.admin, map[string]any{"kind": "actor", "iri": "x"}); status != http.StatusBadRequest {
		t.Errorf("allow again for a profile = %d, want 400", status)
	}
}
