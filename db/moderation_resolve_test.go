package main

import (
	"fmt"
	"net/http"
	"sync"
	"testing"

	"pocketbase/moderation"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

type storedReport struct {
	Status     string `db:"status"`
	ResolvedAt string `db:"resolved_at"`
	Action     string `db:"action"`
	NotifiedAt string `db:"notified_at"`
	Created    string `db:"created"`
	Rest       string `db:"rest"`
}

// reportState reads what resolving and reopening can change, and in rest
// everything they must not.
func (c *caseWorld) reportState(id string) storedReport {
	c.t.Helper()
	var state storedReport
	err := c.f.app.DB().NewQuery(`SELECT status, COALESCE(resolved_at, '') AS resolved_at, COALESCE(action, '') AS action,
		COALESCE(notified_at, '') AS notified_at, created,
		COALESCE(reporter, '') || '|' || COALESCE(target_actor, '') || '|' || target_kind || '|' || target_id || '|' ||
		target_iri || '|' || category || '|' || comment || '|' || COALESCE(CAST(snapshot AS TEXT), '') || '|' ||
		COALESCE(attachment, '') || '|' || COALESCE(attachment_dropped, 0) AS rest
		FROM reports WHERE id = {:id}`).Bind(dbx.Params{"id": id}).One(&state)
	if err != nil {
		c.t.Fatal(err)
	}
	return state
}

func (c *caseWorld) resolve(kind, iri, seen string) map[string]int {
	c.t.Helper()
	status, body := c.moderationAPI.do(http.MethodPost, "/moderation/api/resolve", c.admin,
		map[string]string{"kind": kind, "iri": iri, "seen_until": seen})
	return decodeModeration[map[string]int](c.t, status, body, http.StatusOK)
}

func TestModerationResolveSeenUntil(t *testing.T) {
	c := newCaseWorld(t)
	const (
		iri      = "https://example.com/api/v1/trail/seen"
		moment   = "2026-03-01 10:00:00.000Z"
		later    = "2026-03-01 10:00:00.001Z"
		category = "spam"
	)
	first := c.storeReport(moment, map[string]any{"target_iri": iri, "category": category})
	withoutReporter := c.storeReport(moment, map[string]any{"target_iri": iri, "category": category, "reporter": ""})
	third := c.storeReport(later, map[string]any{"target_iri": iri, "category": "other"})

	if got := c.resolve("trail", iri, moment); got["resolved"] != 2 || got["still_open"] != 1 {
		t.Fatalf("resolve = %v, want 2 resolved and 1 still open", got)
	}
	closed, other := c.reportState(first.Id), c.reportState(withoutReporter.Id)
	if closed.Status != "resolved" || other.Status != "resolved" || closed.Action != moderation.ActionDismissed ||
		closed.ResolvedAt == "" || closed.ResolvedAt != other.ResolvedAt {
		t.Errorf("closed reports = %+v and %+v, want both resolved at one time as dismissed, the one without a reporter included", closed, other)
	}
	if open := c.reportState(third.Id); open.Status != "open" || open.ResolvedAt != "" || open.Action != "" {
		t.Errorf("report created a millisecond later = %+v, want it untouched", open)
	}
	if c.reportState(first.Id).NotifiedAt != "" {
		t.Error("resolving wrote a mail time")
	}

	t.Run("a report that arrives between loading the case and resolving", func(t *testing.T) {
		trail := c.f.save("trails", map[string]any{"name": "Busy", "author": c.b.Id, "public": true})
		c.report(c.a, "trail", trail, "spam")
		seen := c.load("trail", trail.GetString("iri")).SeenUntil
		c.report(c.c, "trail", trail, "spam")

		if got := c.resolve("trail", trail.GetString("iri"), seen); got["resolved"] != 1 || got["still_open"] != 1 {
			t.Errorf("resolve = %v, want one closed and the new one still open", got)
		}
		if open := c.queue("open", 0); open.Total < 1 {
			t.Errorf("open queue has %d rows, want the trail as it has an open report", open.Total)
		}
	})
}

func TestModerationResolveActor(t *testing.T) {
	c := newCaseWorld(t)
	trail := c.f.save("trails", map[string]any{"name": "Ridge walk", "author": c.b.Id, "public": true})
	comment := c.f.save("comments", map[string]any{"trail": trail.Id, "author": c.b.Id, "text": "comment"})
	list := c.f.save("lists", map[string]any{"name": "Weekend", "author": c.b.Id, "public": true})
	elsewhere := c.f.save("trails", map[string]any{"name": "Other author", "author": c.c.Id, "public": true})

	c.report(c.a, "trail", trail, "spam")
	c.report(c.a, "comment", comment, "spam")
	c.report(c.a, "actor", c.b, "spam")
	c.report(c.c, "list", list, "spam")
	c.report(c.a, "trail", elsewhere, "spam")
	if _, err := moderation.ResolveOpenForTarget(c.f.app, "list", list.GetString("iri"), moderation.ActionDismissed); err != nil {
		t.Fatal(err)
	}
	var listReport, otherReport string
	for _, report := range c.load("list", list.GetString("iri")).Reports {
		listReport = report.ID
	}
	for _, report := range c.load("trail", elsewhere.GetString("iri")).Reports {
		otherReport = report.ID
	}
	listBefore := c.reportState(listReport)

	if got, err := moderation.CountOpenForActor(c.f.app, c.b.Id); err != nil || got != 3 {
		t.Fatalf("open reports of the author = %d, %v, want 3", got, err)
	}
	if got, err := moderation.ResolveOpenForActor(c.f.app, c.b.Id, "removed"); err == nil || got != 0 {
		t.Errorf("an unknown action closed %d reports, error %v", got, err)
	}
	closed, err := moderation.ResolveOpenForActor(c.f.app, c.b.Id, moderation.ActionSuspended)
	if err != nil || closed != 3 {
		t.Fatalf("closed = %d, %v, want 3", closed, err)
	}
	times := map[string]bool{}
	rows, err := c.f.app.FindAllRecords("reports")
	if err != nil {
		t.Fatal(err)
	}
	for _, row := range rows {
		state := c.reportState(row.Id)
		switch {
		case row.Id == listReport:
			if state != listBefore {
				t.Errorf("a report that was resolved before changed: %+v, was %+v", state, listBefore)
			}
		case row.Id == otherReport:
			if state.Status != "open" {
				t.Errorf("a report on another author's content = %+v, want it open", state)
			}
		default:
			if state.Status != "resolved" || state.Action != moderation.ActionSuspended || state.ResolvedAt == "" || state.NotifiedAt != "" {
				t.Errorf("report = %+v, want resolved as suspended without a mail time", state)
			}
			times[state.ResolvedAt] = true
		}
	}
	if len(times) != 1 {
		t.Errorf("the three reports were resolved at %d different times, want one", len(times))
	}
	if again, err := moderation.ResolveOpenForActor(c.f.app, c.b.Id, moderation.ActionSuspended); err != nil || again != 0 {
		t.Errorf("second run = %d, %v, want 0", again, err)
	}
	if got, err := moderation.CountOpenForActor(c.f.app, c.b.Id); err != nil || got != 0 {
		t.Errorf("open reports after = %d, %v, want 0", got, err)
	}

	t.Run("an author without open reports", func(t *testing.T) {
		if got, err := moderation.ResolveOpenForActor(c.f.app, "nobodyatall0000", moderation.ActionSuspended); err != nil || got != 0 {
			t.Errorf("closed = %d, %v, want 0", got, err)
		}
	})

	t.Run("many targets are closed together", func(t *testing.T) {
		const count = 430
		targets := make([]moderation.Target, 0, count+1)
		for i := 0; i < count; i++ {
			iri := fmt.Sprintf("https://example.com/api/v1/trail/bulk%03d", i)
			c.storeReport("2026-03-01 10:00:00.000Z", map[string]any{"target_iri": iri})
			targets = append(targets, moderation.Target{Kind: "trail", IRI: iri})
		}
		targets = append(targets, moderation.Target{Kind: "list", IRI: "https://example.com/api/v1/list/without-reports"})
		got, err := moderation.ResolveOpenForTargets(c.f.app, targets, moderation.ActionDeleted)
		if err != nil || got != count {
			t.Fatalf("closed = %d, %v, want %d", got, err, count)
		}
		var distinct int
		if err := c.f.app.DB().NewQuery("SELECT COUNT(DISTINCT resolved_at) FROM reports WHERE target_iri LIKE '%/trail/bulk%'").Row(&distinct); err != nil {
			t.Fatal(err)
		}
		if distinct != 1 {
			t.Errorf("%d different resolved times, want one", distinct)
		}
		if got, err := moderation.ResolveOpenForTargets(c.f.app, nil, moderation.ActionDeleted); err != nil || got != 0 {
			t.Errorf("no targets closed %d, %v, want 0", got, err)
		}
		if got, err := moderation.ResolveOpenForTarget(c.f.app, "trail", "https://example.com/api/v1/trail/bulk000", moderation.ActionDeleted); err != nil || got != 0 {
			t.Errorf("a target without open reports closed %d, %v, want 0", got, err)
		}
	})
}

func TestModerationReopenMailState(t *testing.T) {
	c := newCaseWorld(t)
	resolved := func(iri, created string) string {
		return c.storeReport(created, map[string]any{"target_iri": iri, "status": "resolved",
			"action": moderation.ActionDismissed, "resolved_at": "2026-03-05 10:00:00.000Z"}).Id
	}
	reopen := func(iri string) {
		t.Helper()
		if status, answer := c.reopenCase("trail", iri); status != http.StatusOK || answer["reopened"] != float64(1) {
			t.Fatalf("reopen = %d %v, want 200 and one reopened", status, answer)
		}
	}

	t.Run("no mail was ever sent", func(t *testing.T) {
		id := resolved("https://example.com/api/v1/trail/mail-a", "2026-03-01 09:00:00.000Z")
		reopen("https://example.com/api/v1/trail/mail-a")
		if got := c.reportState(id).NotifiedAt; got != "2026-03-01 09:00:00.000Z" {
			t.Errorf("notified_at = %q, want the creation time of the report", got)
		}
	})

	t.Run("a mail was sent", func(t *testing.T) {
		for _, mailed := range []string{"2026-03-02 08:00:00.000Z", "2026-03-04 08:00:00.000Z", "2026-03-03 08:00:00.000Z"} {
			c.storeReport("2026-03-01 09:00:00.000Z", map[string]any{"target_iri": "https://example.com/api/v1/trail/mail-" + mailed,
				"notified_at": mailed})
		}
		id := resolved("https://example.com/api/v1/trail/mail-b", "2026-03-01 09:30:00.000Z")
		reopen("https://example.com/api/v1/trail/mail-b")
		if got := c.reportState(id).NotifiedAt; got != "2026-03-04 08:00:00.000Z" {
			t.Errorf("notified_at = %q, want the time of the newest mail", got)
		}
	})

	t.Run("a report that was mailed keeps its time", func(t *testing.T) {
		id := c.storeReport("2026-03-01 09:40:00.000Z", map[string]any{"target_iri": "https://example.com/api/v1/trail/mail-c",
			"status": "resolved", "action": moderation.ActionDismissed, "resolved_at": "2026-03-05 10:00:00.000Z",
			"notified_at": "2026-03-01 10:00:00.000Z"}).Id
		reopen("https://example.com/api/v1/trail/mail-c")
		if got := c.reportState(id).NotifiedAt; got != "2026-03-01 10:00:00.000Z" {
			t.Errorf("notified_at = %q, want the time it had", got)
		}
	})

	t.Run("resolving writes no mail time", func(t *testing.T) {
		iri := "https://example.com/api/v1/trail/mail-d"
		id := c.storeReport("2026-03-01 09:50:00.000Z", map[string]any{"target_iri": iri}).Id
		if _, err := moderation.ResolveOpenForTarget(c.f.app, "trail", iri, moderation.ActionDeleted); err != nil {
			t.Fatal(err)
		}
		if got := c.reportState(id); got.Status != "resolved" || got.NotifiedAt != "" {
			t.Errorf("report = %+v, want resolved with no mail time", got)
		}
	})
}

func (c *caseWorld) reopenCase(kind, iri string) (int, map[string]any) {
	c.t.Helper()
	status, body := c.moderationAPI.do(http.MethodPost, "/moderation/api/reopen", c.admin, map[string]string{"kind": kind, "iri": iri})
	answer := map[string]any{}
	if status == http.StatusOK {
		answer = decodeModeration[map[string]any](c.t, status, body, status)
	}
	return status, answer
}

func TestModerationReopenCase(t *testing.T) {
	c := newCaseWorld(t)
	resolved := func(iri, created, resolvedAt string, values map[string]any) string {
		fields := map[string]any{"target_iri": iri, "status": "resolved", "action": moderation.ActionDeleted, "resolved_at": resolvedAt}
		for name, value := range values {
			fields[name] = value
		}
		return c.storeReport(created, fields).Id
	}

	t.Run("the reports of the last resolution open again and nothing else changes", func(t *testing.T) {
		const iri = "https://example.com/api/v1/trail/case-last"
		older := resolved(iri, "2026-03-01 09:00:00.000Z", "2026-03-02 10:00:00.000Z", map[string]any{"reporter": c.c.Id, "category": "other"})
		first := resolved(iri, "2026-03-03 09:00:00.000Z", "2026-03-04 10:00:00.000Z", nil)
		second := resolved(iri, "2026-03-03 09:30:00.000Z", "2026-03-04 10:00:00.000Z", map[string]any{"reporter": c.c.Id})
		before := map[string]storedReport{first: c.reportState(first), second: c.reportState(second), older: c.reportState(older)}

		status, answer := c.reopenCase("trail", iri)
		if status != http.StatusOK || answer["reopened"] != float64(2) || answer["already_open"] != false {
			t.Fatalf("reopen = %d %v, want 200 and 2 reopened", status, answer)
		}
		for _, id := range []string{first, second} {
			after := c.reportState(id)
			if after.Status != "open" || after.ResolvedAt != "" || after.Action != "" || after.Rest != before[id].Rest ||
				after.Created != before[id].Created || after.NotifiedAt != before[id].Created {
				t.Errorf("report after = %+v, want it open with no outcome, marked as mailed at its creation, and nothing else changed (before %+v)", after, before[id])
			}
		}
		if got := c.reportState(older); got != before[older] {
			t.Errorf("a report of an earlier resolution changed: %+v, was %+v", got, before[older])
		}

		status, answer = c.reopenCase("trail", iri)
		if status != http.StatusOK || answer["reopened"] != float64(0) || answer["already_open"] != true {
			t.Errorf("reopen of an open case = %d %v, want 200 and already_open", status, answer)
		}
	})

	t.Run("of one person and category only the newest opens", func(t *testing.T) {
		const iri = "https://example.com/api/v1/trail/case-twins"
		old := resolved(iri, "2026-03-01 09:00:00.000Z", "2026-03-04 10:00:00.000Z", nil)
		newer := resolved(iri, "2026-03-02 09:00:00.000Z", "2026-03-04 10:00:00.000Z", nil)
		nobodyOld := resolved(iri, "2026-03-01 09:00:00.000Z", "2026-03-04 10:00:00.000Z", map[string]any{"reporter": ""})
		nobodyNew := resolved(iri, "2026-03-02 09:00:00.000Z", "2026-03-04 10:00:00.000Z", map[string]any{"reporter": ""})

		status, answer := c.reopenCase("trail", iri)
		if status != http.StatusOK || answer["reopened"] != float64(2) {
			t.Fatalf("reopen = %d %v, want 200 and 2 reopened", status, answer)
		}
		for id, want := range map[string]string{old: "resolved", newer: "open", nobodyOld: "resolved", nobodyNew: "open"} {
			if got := c.reportState(id).Status; got != want {
				t.Errorf("report %s = %s, want %s", id, got, want)
			}
		}
	})

	t.Run("deleted content and its lock stay", func(t *testing.T) {
		trail := c.f.save("trails", map[string]any{"name": "Ridge walk", "author": c.b.Id, "public": true})
		c.report(c.a, "trail", trail, "spam")
		iri := trail.GetString("iri")
		if _, err := moderation.ResolveOpenForTarget(c.f.app, "trail", iri, moderation.ActionDeleted); err != nil {
			t.Fatal(err)
		}
		if err := c.f.app.Delete(trail); err != nil {
			t.Fatal(err)
		}
		c.f.save("tombstones", map[string]any{"iri": iri, "kind": "trail", "author_iri": c.b.GetString("iri")})

		if status, answer := c.reopenCase("trail", iri); status != http.StatusOK || answer["reopened"] != float64(1) {
			t.Fatalf("reopen = %d %v, want 200 and one reopened", status, answer)
		}
		if _, err := c.f.app.FindRecordById("trails", trail.Id); err == nil {
			t.Error("reopening brought the deleted trail back")
		}
		var locks int
		if err := c.f.app.DB().NewQuery("SELECT COUNT(*) FROM tombstones WHERE iri = {:iri}").Bind(dbx.Params{"iri": iri}).Row(&locks); err != nil || locks != 1 {
			t.Errorf("%d locks after reopening, %v, want the one that was there", locks, err)
		}
	})

	t.Run("parallel requests open the case once", func(t *testing.T) {
		const iri = "https://example.com/api/v1/trail/case-parallel"
		resolved(iri, "2026-03-01 09:00:00.000Z", "2026-03-04 10:00:00.000Z", nil)
		resolved(iri, "2026-03-01 09:30:00.000Z", "2026-03-04 10:00:00.000Z", map[string]any{"reporter": c.c.Id})

		const requests = 20
		statuses := make([]int, requests)
		reopened := make([]float64, requests)
		var wait sync.WaitGroup
		for i := 0; i < requests; i++ {
			wait.Add(1)
			go func() {
				defer wait.Done()
				status, answer := c.reopenCase("trail", iri)
				statuses[i] = status
				reopened[i], _ = answer["reopened"].(float64)
			}()
		}
		wait.Wait()

		won := 0
		for i, status := range statuses {
			if status != http.StatusOK {
				t.Errorf("request %d answered %d, want 200", i, status)
			}
			if reopened[i] > 0 {
				won++
				if reopened[i] != 2 {
					t.Errorf("request %d reopened %v reports, want both", i, reopened[i])
				}
			}
		}
		var open int
		if err := c.f.app.DB().NewQuery("SELECT COUNT(*) FROM reports WHERE target_iri = {:iri} AND status = 'open'").
			Bind(dbx.Params{"iri": iri}).Row(&open); err != nil {
			t.Fatal(err)
		}
		if open != 2 || won != 1 {
			t.Errorf("%d reports open and %d requests reopened, want 2 open by exactly one request", open, won)
		}
	})

	t.Run("a case without reports or with a bad kind", func(t *testing.T) {
		if status, _ := c.reopenCase("trail", "https://example.com/api/v1/trail/no-reports"); status != http.StatusNotFound {
			t.Errorf("reopen of a case without reports = %d, want 404", status)
		}
		if status, _ := c.reopenCase("planet", "https://example.com/api/v1/trail/case-last"); status != http.StatusBadRequest {
			t.Errorf("reopen with an unknown kind = %d, want 400", status)
		}
	})
}

// reopenReport opens the case of a report through ReopenCase, for tests that
// need a resolved report open again.
func reopenReport(t *testing.T, app core.App, id string) {
	t.Helper()
	var target struct {
		Kind string `db:"target_kind"`
		IRI  string `db:"target_iri"`
	}
	if err := app.DB().NewQuery("SELECT target_kind, target_iri FROM reports WHERE id = {:id}").
		Bind(dbx.Params{"id": id}).One(&target); err != nil {
		t.Fatal(err)
	}
	result, err := moderation.ReopenCase(app, target.Kind, target.IRI)
	if err != nil || result.Reopened == 0 {
		t.Fatalf("reopen = %+v, %v", result, err)
	}
}
