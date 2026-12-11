package main

import (
	"encoding/json"
	"net/http"
	"regexp"
	"strings"
	"testing"
	"time"

	"pocketbase/moderation"
	"pocketbase/routes"

	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
)

// newModerationAPI serves the routes of the review page over the app of a
// report world, whose hooks are bound already.
func newModerationAPI(t *testing.T, w *reportWorld) *blockAPI {
	t.Helper()
	router, err := apis.NewRouter(w.f.app)
	if err != nil {
		t.Fatal(err)
	}
	routes.RegisterModeration(&core.ServeEvent{App: w.f.app, Router: router})
	mux, err := router.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	return &blockAPI{t: t, f: w.f, mux: mux}
}

// report sends a report through the records API as the owner of an actor. The
// short pause keeps the stored times of two reports apart.
func (w *reportWorld) report(actor *core.Record, kind string, target *core.Record, category string) {
	w.t.Helper()
	status, body := w.reportPost(w.api.token(actor), "", map[string]string{"target_kind": kind, "target_id": target.Id,
		"category": category, "comment": "comment of " + actor.GetString("preferred_username") + " on " + category}, nil)
	if status != http.StatusOK {
		w.t.Fatalf("report = %d: %s", status, body)
	}
	time.Sleep(5 * time.Millisecond)
}

func decodeModeration[T any](t *testing.T, status int, body []byte, want int) T {
	t.Helper()
	var decoded T
	if status != want {
		t.Fatalf("status = %d, want %d: %s", status, want, body)
	}
	if err := json.Unmarshal(body, &decoded); err != nil {
		t.Fatalf("decode %s: %v", body, err)
	}
	return decoded
}

func TestModerationTracer(t *testing.T) {
	w := newReportWorld(t)
	api := newModerationAPI(t, w)
	admin := w.superuserToken()

	queue := func(view string) moderation.QueuePage {
		status, body := api.do(http.MethodGet, "/moderation/api/queue?view="+view, admin, nil)
		return decodeModeration[moderation.QueuePage](t, status, body, http.StatusOK)
	}
	caseOf := func(kind, iri string) moderation.Case {
		status, body := api.do(http.MethodGet, "/moderation/api/case?kind="+kind+"&iri="+iri, admin, nil)
		return decodeModeration[moderation.Case](t, status, body, http.StatusOK)
	}
	resolve := func(kind, iri, seen string) (int, []byte) {
		return api.do(http.MethodPost, "/moderation/api/resolve", admin, map[string]string{"kind": kind, "iri": iri, "seen_until": seen})
	}

	t.Run("nothing to review", func(t *testing.T) {
		status, body := api.do(http.MethodGet, "/moderation/api/queue?view=open", admin, nil)
		if status != http.StatusOK || !strings.Contains(string(body), `"items":[]`) || !strings.Contains(string(body), `"total":0`) {
			t.Errorf("empty queue = %d %s, want an empty items array and total 0", status, body)
		}
		if got := api.status(http.MethodGet, "/moderation/api/case?kind=trail&iri=https%3A%2F%2Fexample.test%2Fnone", admin, nil); got != http.StatusNotFound {
			t.Errorf("case without a report = %d, want 404", got)
		}
		if got := api.status(http.MethodPost, "/moderation/api/resolve", admin,
			map[string]string{"kind": "trail", "iri": "https://example.test/none", "seen_until": "2026-01-01 00:00:00.000Z"}); got != http.StatusNotFound {
			t.Errorf("resolve without a report = %d, want 404", got)
		}
	})

	trail := w.f.save("trails", map[string]any{"name": "Ridge walk", "author": w.b.Id, "public": true})
	list := w.f.save("lists", map[string]any{"name": "Weekend", "author": w.b.Id, "public": true})
	w.report(w.a, "trail", trail, "spam")
	w.report(w.c, "trail", trail, "harassment")
	w.report(w.a, "list", list, "other")

	page := queue("open")
	if page.Total != 2 || len(page.Items) != 2 || page.Limit != moderation.PageSize || page.Offset != 0 {
		t.Fatalf("queue = %+v, want two items", page)
	}
	first, second := page.Items[0], page.Items[1]
	if first.Kind != "trail" || first.IRI != trail.GetString("iri") || first.Title != "Ridge walk" ||
		first.ReportCount != 2 || strings.Join(first.Categories, ",") != "spam,harassment" {
		t.Errorf("first row = %+v, want the trail with two reports", first)
	}
	if second.Kind != "list" || second.Title != "Weekend" || second.ReportCount != 1 || strings.Join(second.Categories, ",") != "other" {
		t.Errorf("second row = %+v, want the list with one report", second)
	}
	if first.Author == nil || first.Author.ID != w.b.Id || first.Author.Handle != "@b" || !first.Author.IsLocal {
		t.Errorf("author = %+v, want the local account @b", first.Author)
	}
	if first.Oldest > second.Oldest || first.Oldest > first.Newest {
		t.Errorf("rows are not ordered by their oldest report: %s, %s", first.Oldest, second.Oldest)
	}

	found := caseOf("trail", first.IRI)
	if found.OpenCount != 2 || len(found.Reports) != 2 || found.Title != "Ridge walk" || found.Author == nil || found.Author.Handle != "@b" {
		t.Fatalf("case = %+v, want two open reports of the trail", found)
	}
	for i, want := range []struct{ handle, category string }{{"@a", "spam"}, {"@c", "harassment"}} {
		got := found.Reports[i]
		if got.Reporter == nil || got.Reporter.Handle != want.handle || got.Category != want.category ||
			got.Status != "open" || got.Comment != "comment of "+want.handle[1:]+" on "+want.category {
			t.Errorf("report %d = %+v, want %s on %s", i, got, want.handle, want.category)
		}
	}
	if !regexp.MustCompile(`^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3}Z$`).MatchString(found.SeenUntil) {
		t.Errorf("seen_until = %q, want the stored form of a time", found.SeenUntil)
	}

	t.Run("bad requests", func(t *testing.T) {
		for name, tc := range map[string]struct {
			method, path string
			body         any
		}{
			"unknown kind": {http.MethodGet, "/moderation/api/case?kind=waypoint&iri=x", nil},
			"unknown view": {http.MethodGet, "/moderation/api/queue?view=other", nil},
			"bad offset":   {http.MethodGet, "/moderation/api/queue?view=open&offset=-3", nil},
			"missing iri":  {http.MethodGet, "/moderation/api/case?kind=trail", nil},
			"resolve with unknown kind": {http.MethodPost, "/moderation/api/resolve",
				map[string]string{"kind": "waypoint", "iri": first.IRI, "seen_until": found.SeenUntil}},
			"resolve without iri": {http.MethodPost, "/moderation/api/resolve",
				map[string]string{"kind": "trail", "seen_until": found.SeenUntil}},
			"resolve with a word as time": {http.MethodPost, "/moderation/api/resolve",
				map[string]string{"kind": "trail", "iri": first.IRI, "seen_until": "yesterday"}},
			"resolve without a time": {http.MethodPost, "/moderation/api/resolve",
				map[string]string{"kind": "trail", "iri": first.IRI}},
		} {
			if got := api.status(tc.method, tc.path, admin, tc.body); got != http.StatusBadRequest {
				t.Errorf("%s = %d, want 400", name, got)
			}
		}
		if got := w.count("SELECT COUNT(*) FROM reports WHERE status = 'open'"); got != 3 {
			t.Errorf("%d open reports after bad requests, want 3", got)
		}
	})

	status, body := resolve("trail", first.IRI, found.SeenUntil)
	closed := decodeModeration[map[string]int](t, status, body, http.StatusOK)
	if closed["resolved"] != 2 || closed["still_open"] != 0 {
		t.Fatalf("resolve = %v, want 2 resolved and none open", closed)
	}
	for _, row := range w.reportRows() {
		resolved := row.GetString("target_id") == trail.Id
		if (row.GetString("status") == "resolved") != resolved || row.GetDateTime("resolved_at").IsZero() == resolved {
			t.Errorf("report of %s: status %q, resolved_at %v", row.GetString("target_kind"), row.GetString("status"), row.GetDateTime("resolved_at"))
		}
		wantAction := ""
		if resolved {
			wantAction = moderation.ActionDismissed
		}
		if row.GetString("action") != wantAction || !row.GetDateTime("notified_at").IsZero() {
			t.Errorf("report of %s: action %q, notified_at %v, want action %q and no notification",
				row.GetString("target_kind"), row.GetString("action"), row.GetDateTime("notified_at"), wantAction)
		}
	}

	if open := queue("open"); open.Total != 1 || open.Items[0].Kind != "list" {
		t.Errorf("open queue = %+v, want only the list", open)
	}
	if done := queue("resolved"); done.Total != 1 || done.Items[0].Kind != "trail" || done.Items[0].ReportCount != 2 || done.Items[0].ResolvedAt == "" {
		t.Errorf("resolved queue = %+v, want only the trail", done)
	}
	if again := caseOf("trail", first.IRI); again.OpenCount != 0 || again.SeenUntil != "" || again.Reports[0].Status != "resolved" {
		t.Errorf("resolved case = %+v, want no open report", again)
	}

	status, body = resolve("trail", first.IRI, found.SeenUntil)
	if closed = decodeModeration[map[string]int](t, status, body, http.StatusOK); closed["resolved"] != 0 || closed["still_open"] != 0 {
		t.Errorf("second resolve = %v, want nothing to close", closed)
	}

	t.Run("a report that arrived later stays open", func(t *testing.T) {
		w.report(w.c, "trail", trail, "spam")
		seen := caseOf("trail", first.IRI).SeenUntil
		w.report(w.a, "trail", trail, "spam")

		status, body := resolve("trail", first.IRI, seen)
		closed := decodeModeration[map[string]int](t, status, body, http.StatusOK)
		if closed["resolved"] != 1 || closed["still_open"] != 1 {
			t.Errorf("resolve = %v, want one closed and one still open", closed)
		}
		if open := queue("open"); open.Total != 2 {
			t.Errorf("open queue has %d rows, want the trail again and the list", open.Total)
		}
		if done := queue("resolved"); done.Total != 0 {
			t.Errorf("resolved queue has %d rows, want none while a report is open", done.Total)
		}
	})
}

func TestModerationResolveStoresAction(t *testing.T) {
	w := newReportWorld(t)
	trail := w.f.save("trails", map[string]any{"name": "Ridge walk", "author": w.b.Id, "public": true})
	w.report(w.a, "trail", trail, "spam")
	iri := trail.GetString("iri")

	if _, err := moderation.ResolveOpenForTarget(w.f.app, "trail", iri, "removed"); err == nil {
		t.Error("an unknown action was accepted")
	}
	if got := w.count("SELECT COUNT(*) FROM reports WHERE status = 'open'"); got != 1 {
		t.Fatalf("%d open reports after a refused action, want 1", got)
	}

	closed, err := moderation.ResolveOpenForTarget(w.f.app, "trail", iri, moderation.ActionTombstoned)
	if err != nil || closed != 1 {
		t.Fatalf("resolve = %d, %v, want one closed", closed, err)
	}
	row := w.reportRows()[0]
	if row.GetString("action") != moderation.ActionTombstoned || row.GetString("status") != "resolved" || !row.GetDateTime("notified_at").IsZero() {
		t.Errorf("report = action %q, status %q, notified_at %v, want tombstoned and resolved without a notification",
			row.GetString("action"), row.GetString("status"), row.GetDateTime("notified_at"))
	}
}
