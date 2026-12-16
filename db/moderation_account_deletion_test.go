package main

import (
	"net/http"
	"net/url"
	"strings"
	"testing"

	"pocketbase/federation"
	"pocketbase/hooks"

	pub "github.com/go-ap/activitypub"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"
)

// deletionScenario is an account with every kind of moderation data pointing at
// it, next to reports and locks of other accounts that must stay.
type deletionScenario struct {
	t                   *testing.T
	w                   *deleteWorld
	subject, bob, carol *core.Record
	trailIRI            string
	remote              bool
	betweenOthers       int
	locks               int
	otherFiles          int
}

func newDeletionScenario(t *testing.T, remote, suspended bool) *deletionScenario {
	t.Helper()
	w := newDeleteWorld(t)
	s := &deletionScenario{t: t, w: w, remote: remote}
	s.bob, s.carol = w.localAccount("bob"), w.localAccount("carol")
	if remote {
		s.subject = w.f.save("activitypub_actors", map[string]any{"preferred_username": "rita", "username": "rita",
			"domain": "other.example", "iri": "https://other.example/api/v1/activitypub/user/rita", "is_local": false,
			"inbox": "https://other.example/api/v1/activitypub/user/rita/inbox", "public_key": "KEY"})
	} else {
		s.subject = w.localAccount("alice")
	}
	own := func(values map[string]any, kind, name string) map[string]any {
		values["author"] = s.subject.Id
		if remote {
			values["iri"] = "https://other.example/api/v1/" + kind + "/" + name
		}
		return values
	}

	trail := w.f.save("trails", own(map[string]any{"name": "Ridge walk", "public": true}, "trail", "ridge"))
	list := w.f.save("lists", own(map[string]any{"name": "Weekend", "public": true}, "list", "weekend"))
	bobsTrail := w.f.save("trails", map[string]any{"name": "Bob's", "author": s.bob.Id, "public": true})
	carolsTrail := w.f.save("trails", map[string]any{"name": "Carol's", "author": s.carol.Id, "public": true})
	commentValues := own(map[string]any{"trail": bobsTrail.Id, "text": "nice"}, "comment", "nice")
	if !remote {
		id := core.GenerateDefaultRandomId()
		commentValues["id"], commentValues["iri"] = id, "https://example.com/api/v1/comment/"+id
	}
	comment := w.f.save("comments", commentValues)
	log := w.f.save("summit_logs", own(map[string]any{"trail": bobsTrail.Id, "text": "Reached it"}, "summit_log", "reached"))
	s.trailIRI = hooks.ReportTargetIRI("trail", trail)

	picture := func() *filesystem.File {
		file, err := filesystem.NewFileFromBytes(reportPNGBytes(t), "evidence.png")
		if err != nil {
			t.Fatal(err)
		}
		return file
	}

	// Reports about the account and what it owns.
	w.actorReport(s.subject, s.bob, "spam")
	w.report("trail", trail, s.bob, "spam")
	w.report("list", list, s.bob, "spam")
	w.report("comment", comment, s.bob, "spam")
	w.report("summit_log", log, s.bob, "spam")
	w.f.save("reports", map[string]any{"target_kind": "trail", "target_id": trail.Id, "target_iri": s.trailIRI,
		"target_actor": s.subject.Id, "category": "other", "comment": "stored by the server", "status": "open"})
	resolved := w.report("list", list, s.carol, "illegal")
	w.f.app.DB().NewQuery("UPDATE reports SET status = 'resolved', action = 'dismissed', resolved_at = '2026-01-01 00:00:00.000Z', snapshot = NULL WHERE id = {:id}").
		Bind(dbx.Params{"id": resolved.Id}).Execute()
	withSnapshot := w.report("trail", trail, s.carol, "harassment")
	w.f.app.DB().NewQuery(`UPDATE reports SET status = 'resolved', action = 'deleted', resolved_at = '2026-01-01 00:00:00.000Z',
		snapshot = '{"name":"Ridge walk"}' WHERE id = {:id}`).Bind(dbx.Params{"id": withSnapshot.Id}).Execute()

	// Reports by the account, one with a picture, one whose picture was dropped.
	byAccount := w.report("trail", bobsTrail, s.subject, "spam")
	byAccount.Set("attachment", picture())
	if err := w.f.app.SaveNoValidate(byAccount); err != nil {
		t.Fatal(err)
	}
	dropped := w.report("trail", carolsTrail, s.subject, "other")
	w.f.app.DB().NewQuery("UPDATE reports SET status = 'resolved', action = 'dismissed', resolved_at = '2026-01-01 00:00:00.000Z', attachment_dropped = 1, snapshot = NULL WHERE id = {:id}").
		Bind(dbx.Params{"id": dropped.Id}).Execute()

	// What other accounts reported stays.
	between := w.report("trail", carolsTrail, s.bob, "spam")
	between.Set("attachment", picture())
	if err := w.f.app.SaveNoValidate(between); err != nil {
		t.Fatal(err)
	}
	other := w.report("trail", bobsTrail, s.carol, "spam")
	w.f.app.DB().NewQuery("UPDATE reports SET status = 'resolved', action = 'dismissed', resolved_at = '2026-01-01 00:00:00.000Z' WHERE id = {:id}").
		Bind(dbx.Params{"id": other.Id}).Execute()
	s.betweenOthers, s.otherFiles = 2, 1

	// Blocks in both directions, and between others.
	w.f.save("blocks", map[string]any{"blocker": s.subject.Id, "blocked": s.bob.Id})
	w.f.save("blocks", map[string]any{"blocker": s.bob.Id, "blocked": s.subject.Id})
	w.f.save("blocks", map[string]any{"blocker": s.bob.Id, "blocked": s.carol.Id})

	// Locks of an address of the account and of somebody else.
	w.f.save("tombstones", map[string]any{"iri": s.trailIRI + "-removed", "kind": "trail", "author_iri": s.subject.GetString("iri")})
	w.f.save("tombstones", map[string]any{"iri": hooks.ReportTargetIRI("trail", carolsTrail) + "-removed", "kind": "trail",
		"author_iri": s.carol.GetString("iri")})
	s.locks = 2

	if suspended {
		status, answer := w.suspend(s.subject.Id, w.openAgainst(s.subject))
		if status != http.StatusOK || answer.Outcome != "suspended" {
			t.Fatalf("suspend = %d %+v", status, answer)
		}
		if here, _ := w.hiddenState(s.subject); !here {
			t.Fatal("the account is not suspended")
		}
	}
	return s
}

func (s *deletionScenario) reportsOfSubject() int {
	return s.w.count("SELECT COUNT(*) FROM reports WHERE reporter = {:a} OR target_actor = {:a}", dbx.Params{"a": s.subject.Id})
}

// checkAfterDeletion states what a deleted account leaves behind: nothing of its
// own, and everything of the others.
func (s *deletionScenario) checkAfterDeletion() {
	t, w := s.t, s.w
	t.Helper()
	if got := s.reportsOfSubject(); got != 0 {
		t.Errorf("%d reports by or about the account remain", got)
	}
	if got := w.count("SELECT COUNT(*) FROM reports"); got != s.betweenOthers {
		t.Errorf("%d reports remain, want the %d between other accounts", got, s.betweenOthers)
	}
	if got := w.count("SELECT COUNT(*) FROM tombstones"); got != s.locks {
		t.Errorf("%d locks remain, want all %d: locks hold no relation", got, s.locks)
	}
	if got := w.count("SELECT COUNT(*) FROM blocks WHERE blocker = {:a} OR blocked = {:a}", dbx.Params{"a": s.subject.Id}); got != 0 {
		t.Errorf("%d blocks of the account remain", got)
	}
	if got := w.count("SELECT COUNT(*) FROM blocks WHERE blocker = {:b} AND blocked = {:c}", dbx.Params{"b": s.bob.Id, "c": s.carol.Id}); got != 1 {
		t.Errorf("the block between other accounts is gone (%d)", got)
	}
	if got := w.count("SELECT COUNT(*) FROM activitypub_actors WHERE id = {:a}", dbx.Params{"a": s.subject.Id}); got != 0 {
		t.Error("the actor of the account remains")
	}
	for _, other := range []*core.Record{s.bob, s.carol} {
		if _, err := w.f.app.FindRecordById("activitypub_actors", other.Id); err != nil {
			t.Errorf("another account is gone: %v", err)
		}
	}
	if got := w.count("SELECT COUNT(*) FROM trails WHERE author IN ({:b}, {:c})", dbx.Params{"b": s.bob.Id, "c": s.carol.Id}); got != 2 {
		t.Errorf("%d trails of other accounts remain, want 2", got)
	}
	if !reportWaitFor(func() bool { return len(storedReportFiles(t, w.f.app)) == s.otherFiles }) {
		t.Errorf("storage holds %v, want only the picture of a report between other accounts", storedReportFiles(t, w.f.app))
	}

	status, body := w.call(http.MethodGet, "/moderation/api/case?kind=trail&iri="+url.QueryEscape(s.trailIRI), w.admin, nil)
	if status != http.StatusNotFound {
		t.Errorf("a case that was open in a browser = %d %s, want 404", status, strings.TrimSpace(string(body)))
	}
}

func TestAccountDeletionWithModeration(t *testing.T) {
	t.Run("the user deletes the own account", func(t *testing.T) {
		s := newDeletionScenario(t, false, false)
		if s.reportsOfSubject() < 8 {
			t.Fatalf("the scenario stores %d reports of the account, want at least 8", s.reportsOfSubject())
		}
		user := s.subject.GetString("user")
		status, body := s.w.call(http.MethodDelete, "/api/collections/users/records/"+user, s.w.token(s.subject), nil)
		if status != http.StatusNoContent {
			t.Fatalf("delete = %d: %s", status, body)
		}
		s.checkAfterDeletion()
		if _, err := s.w.f.app.FindRecordById("users", user); err == nil {
			t.Error("the user remains")
		}
	})

	t.Run("a superuser deletes a suspended account", func(t *testing.T) {
		s := newDeletionScenario(t, false, true)
		user := s.subject.GetString("user")
		status, body := s.w.call(http.MethodDelete, "/api/collections/users/records/"+user, s.w.admin, nil)
		if status != http.StatusNoContent {
			t.Fatalf("delete = %d: %s", status, body)
		}
		s.checkAfterDeletion()
		if _, err := s.w.f.app.FindRecordById("users", user); err == nil {
			t.Error("the user remains")
		}
	})

	t.Run("a remote account that was suspended deletes itself", func(t *testing.T) {
		s := newDeletionScenario(t, true, true)
		iri := pub.IRI(s.subject.GetString("iri"))
		err := federation.ProcessDeleteActivity(s.w.f.app, s.subject, pub.Activity{Type: pub.DeleteType, Actor: iri, Object: iri})
		if err != nil {
			t.Fatalf("incoming Delete: %v", err)
		}
		s.checkAfterDeletion()
	})
}
