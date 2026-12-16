package main

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/url"
	"slices"
	"strings"
	"sync/atomic"
	"testing"

	"pocketbase/federation"
	"pocketbase/hooks"
	"pocketbase/moderation"
	"pocketbase/util"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

type suspendAnswer struct {
	Outcome         string `json:"outcome"`
	Resolved        int64  `json:"resolved"`
	Code            string `json:"code"`
	OpenReports     int64  `json:"open_reports"`
	OriginSuspended bool   `json:"origin_suspended"`
}

func (w *deleteWorld) suspend(actor string, expected any) (int, suspendAnswer) {
	w.t.Helper()
	body := map[string]any{"actor": actor}
	if expected != nil {
		body["expected_reports"] = expected
	}
	status, raw := w.call(http.MethodPost, "/moderation/api/suspend", w.admin, body)
	var answer suspendAnswer
	json.Unmarshal(raw, &answer)
	return status, answer
}

func (w *deleteWorld) unsuspend(actor string) (int, suspendAnswer) {
	w.t.Helper()
	status, raw := w.call(http.MethodPost, "/moderation/api/unsuspend", w.admin, map[string]any{"actor": actor})
	var answer suspendAnswer
	json.Unmarshal(raw, &answer)
	return status, answer
}

func (w *deleteWorld) caseOf(kind string, target *core.Record) moderation.Case {
	w.t.Helper()
	status, raw := w.call(http.MethodGet, "/moderation/api/case?kind="+kind+"&iri="+url.QueryEscape(hooks.ReportTargetIRI(kind, target)), w.admin, nil)
	return decodeModeration[moderation.Case](w.t, status, raw, http.StatusOK)
}

func (w *deleteWorld) actorReport(actor, reporter *core.Record, category string) *core.Record {
	w.t.Helper()
	return w.f.save("reports", map[string]any{"target_kind": "actor", "target_id": actor.Id,
		"target_iri": hooks.ReportTargetIRI("actor", actor), "target_actor": actor.Id,
		"category": category, "comment": "reported", "status": "open", "reporter": reporter.Id})
}

func (w *deleteWorld) openAgainst(actor *core.Record) int {
	return w.count("SELECT COUNT(*) FROM reports WHERE status = 'open' AND target_actor = {:actor}", dbx.Params{"actor": actor.Id})
}

func (w *deleteWorld) hiddenState(actor *core.Record) (here, origin bool) {
	w.t.Helper()
	row, err := w.f.app.FindRecordById("activitypub_actors", actor.Id)
	if err != nil {
		w.t.Fatal(err)
	}
	return !row.GetDateTime("suspended_at").IsZero(), row.GetBool("origin_suspended")
}

func TestModerationSuspendRoute(t *testing.T) {
	for _, variant := range []string{"local", "remote"} {
		t.Run(variant, func(t *testing.T) {
			w := newDeleteWorld(t)
			alice, bob := w.localAccount("alice"), w.localAccount("bob")
			var author *core.Record
			trailValues := map[string]any{"name": "Ridge walk", "public": true}
			listValues := map[string]any{"name": "Weekend", "public": true}
			if variant == "local" {
				author = w.localAccount("carl")
			} else {
				author = w.remoteActor("carl", "other.example")
				trailValues["iri"] = "https://other.example/api/v1/trail/ridge"
				listValues["iri"] = "https://other.example/api/v1/list/weekend"
			}
			trailValues["author"], listValues["author"] = author.Id, author.Id
			trail := w.f.save("trails", trailValues)
			list := w.f.save("lists", listValues)
			bobsTrail := w.f.save("trails", map[string]any{"name": "Bob's", "author": bob.Id, "public": true})
			comment := w.comment(bobsTrail, author, "nice")
			elsewhere := w.report("trail", bobsTrail, alice, "spam")

			w.report("trail", trail, alice, "spam")
			w.report("list", list, alice, "other")
			w.report("comment", comment, alice, "harassment")
			w.actorReport(author, alice, "spam")

			if got := w.caseOf("trail", trail).Author; got == nil || got.OpenReports != 4 || got.SuspendedHere || got.ID != author.Id {
				t.Fatalf("author of the case = %+v, want 4 open reports and not suspended", got)
			}

			t.Run("a wrong number refuses and changes nothing", func(t *testing.T) {
				status, answer := w.suspend(author.Id, 3)
				if status != http.StatusConflict || answer.Code != "case_changed" || answer.OpenReports != 4 {
					t.Fatalf("suspend with 3 = %d %+v, want 409 case_changed with 4 open", status, answer)
				}
				if here, _ := w.hiddenState(author); here || w.openAgainst(author) != 4 {
					t.Errorf("suspended %v with %d open reports, want nothing changed", here, w.openAgainst(author))
				}
			})

			t.Run("the right number suspends and closes the reports", func(t *testing.T) {
				status, answer := w.suspend(author.Id, 4)
				if status != http.StatusOK || answer.Outcome != "suspended" || answer.Resolved != 4 {
					t.Fatalf("suspend with 4 = %d %+v, want suspended with 4 closed", status, answer)
				}
				found := w.caseOf("trail", trail)
				if found.Author == nil || !found.Author.SuspendedHere || found.Author.OpenReports != 0 || found.OpenCount != 0 {
					t.Errorf("case after = %+v, want a suspended author and no open report", found)
				}
				if row, _ := w.f.app.FindRecordById("reports", elsewhere.Id); row.GetString("status") != "open" {
					t.Error("a report on somebody else was closed")
				}
			})

			t.Run("a second moderator reads that the account was already suspended", func(t *testing.T) {
				status, answer := w.suspend(author.Id, 4)
				if status != http.StatusOK || answer.Outcome != "already_suspended" || answer.Resolved != 0 {
					t.Errorf("second suspend = %d %+v, want already_suspended and nothing closed", status, answer)
				}
			})

			t.Run("lifting", func(t *testing.T) {
				if variant == "remote" {
					row, _ := w.f.app.FindRecordById("activitypub_actors", author.Id)
					row.Set("origin_suspended", true)
					if err := w.f.app.SaveNoValidate(row); err != nil {
						t.Fatal(err)
					}
				}
				status, answer := w.unsuspend(author.Id)
				if status != http.StatusOK || answer.Outcome != "unsuspended" || answer.OriginSuspended != (variant == "remote") {
					t.Errorf("unsuspend = %d %+v, want unsuspended, origin_suspended %v", status, answer, variant == "remote")
				}
				if here, origin := w.hiddenState(author); here || origin != (variant == "remote") {
					t.Errorf("after the lift here %v origin %v, want only the origin's side to stay", here, origin)
				}
				if status, answer := w.unsuspend(author.Id); status != http.StatusOK || answer.Outcome != "not_suspended" {
					t.Errorf("second unsuspend = %d %+v, want not_suspended", status, answer)
				}
				if got := w.caseOf("trail", trail); got.Author == nil || got.Author.SuspendedHere {
					t.Errorf("case after the lift = %+v, want an author that is not suspended here", got.Author)
				}
			})
		})
	}

	t.Run("refusals", func(t *testing.T) {
		w := newDeleteWorld(t)
		alice := w.localAccount("alice")
		trail := w.f.save("trails", map[string]any{"name": "Walk", "author": alice.Id, "public": true})
		instance := w.f.save("activitypub_actors", map[string]any{"preferred_username": federation.InstanceActorUsername,
			"is_local": true, "actor_type": "instance", "iri": "https://example.com/api/v1/activitypub/instance",
			"inbox": "https://example.com/api/v1/activitypub/instance/inbox"})

		for name, id := range map[string]string{"unknown id": "doesnotexist000", "not an actor": trail.Id} {
			if status, _ := w.suspend(id, 0); status != http.StatusNotFound {
				t.Errorf("suspend with %s = %d, want 404", name, status)
			}
			if status, _ := w.unsuspend(id); status != http.StatusNotFound {
				t.Errorf("unsuspend with %s = %d, want 404", name, status)
			}
		}
		if status, answer := w.suspend(instance.Id, 0); status != http.StatusBadRequest || answer.Code != "instance_account" {
			t.Errorf("suspend of the instance actor = %d %+v, want 400 instance_account", status, answer)
		}
		if here, _ := w.hiddenState(instance); here {
			t.Error("the instance actor was suspended")
		}
		for name, body := range map[string]map[string]any{
			"no number":       {"actor": alice.Id},
			"negative number": {"actor": alice.Id, "expected_reports": -1},
			"text as number":  {"actor": alice.Id, "expected_reports": "0"},
			"no actor":        {"expected_reports": 0},
		} {
			if status, _ := w.call(http.MethodPost, "/moderation/api/suspend", w.admin, body); status != http.StatusBadRequest {
				t.Errorf("suspend with %s = %d, want 400", name, status)
			}
		}
		if status, _ := w.call(http.MethodPost, "/moderation/api/unsuspend", w.admin, map[string]any{}); status != http.StatusBadRequest {
			t.Errorf("unsuspend without an actor = %d, want 400", status)
		}
		if here, _ := w.hiddenState(alice); here {
			t.Error("a refused request suspended the account")
		}
	})
}

type lookupAnswer struct {
	Actor       string `json:"actor"`
	Handle      string `json:"handle"`
	Host        string `json:"host"`
	IsLocal     bool   `json:"is_local"`
	Here        bool   `json:"here"`
	Origin      bool   `json:"origin"`
	SuspendedAt string `json:"suspended_at"`
	OpenReports int64  `json:"open_reports"`
	Code        string `json:"code"`
}

type countingTransport struct{ requests atomic.Int32 }

func (c *countingTransport) RoundTrip(r *http.Request) (*http.Response, error) {
	c.requests.Add(1)
	return nil, fmt.Errorf("unexpected request to %s", r.URL)
}

func TestModerationLookup(t *testing.T) {
	w := newDeleteWorld(t)
	t.Setenv("ORIGIN", "https://own.host")

	transport := &countingTransport{}
	client := func() *http.Client { return &http.Client{Transport: transport} }
	t.Cleanup(federation.SetActorFetchClientForTesting(client))
	t.Cleanup(federation.SetCollectionFetchClientForTesting(client))
	t.Cleanup(util.SetRemoteAttachmentClientForTesting(client()))
	defaultTransport := http.DefaultTransport
	http.DefaultTransport = transport
	t.Cleanup(func() { http.DefaultTransport = defaultTransport })

	localDora := w.localAccount("dora")
	remoteDora := w.remoteActor("dora", "other.example")
	w.remoteActor("Eve", "Mixed.Example")
	w.localAccount("percent")
	wild := w.remoteActor("50%_off", "other.example")
	instance := w.f.save("activitypub_actors", map[string]any{"preferred_username": federation.InstanceActorUsername,
		"is_local": true, "actor_type": "instance", "iri": "https://own.host/api/v1/activitypub/instance",
		"inbox": "https://own.host/api/v1/activitypub/instance/inbox"})
	w.f.save("activitypub_actors", map[string]any{"preferred_username": "-instance", "domain": "peer.example",
		"is_local": false, "actor_type": "instance", "iri": "https://peer.example/actor", "inbox": "https://peer.example/inbox"})
	w.deliveries.reset()

	lookup := func(handle string) (int, lookupAnswer) {
		status, raw := w.call(http.MethodGet, "/moderation/api/lookup?handle="+url.QueryEscape(handle), w.admin, nil)
		var answer lookupAnswer
		json.Unmarshal(raw, &answer)
		return status, answer
	}

	t.Run("handles that find an account of this server", func(t *testing.T) {
		for _, handle := range []string{"@dora", "dora", " @dora@own.host ", "dora@OWN.HOST", "@DORA", "\t@Dora@own.host\n"} {
			status, answer := lookup(handle)
			if status != http.StatusOK || answer.Actor != localDora.Id || !answer.IsLocal || answer.Handle != "@dora" {
				t.Errorf("lookup %q = %d %+v, want the local @dora", handle, status, answer)
			}
		}
	})

	t.Run("handles that find an account of another server", func(t *testing.T) {
		for _, handle := range []string{"@dora@other.example", "dora@other.example", "@dora@OTHER.example", " @dora@other.example "} {
			status, answer := lookup(handle)
			if status != http.StatusOK || answer.Actor != remoteDora.Id || answer.IsLocal || answer.Handle != "@dora@other.example" || answer.Host != "other.example" {
				t.Errorf("lookup %q = %d %+v, want the stored @dora@other.example", handle, status, answer)
			}
		}
		if status, answer := lookup("@Eve@mixed.example"); status != http.StatusOK || answer.Host != "Mixed.Example" {
			t.Errorf("lookup of a host stored with capitals = %d %+v, want it found", status, answer)
		}
	})

	t.Run("text that is no handle", func(t *testing.T) {
		for _, handle := range []string{"", "   ", "@", "@@", "a@b@c", "@a@b@c", "do ra", "dora@other .example", "dora@", "@@dora", "dora\x00", "dora x", strings.Repeat("a", 600)} {
			status, answer := lookup(handle)
			if status != http.StatusBadRequest || answer.Code != "handle_invalid" {
				t.Errorf("lookup %q = %d %+v, want 400 handle_invalid", handle, status, answer)
			}
		}
	})

	t.Run("accounts this server does not know", func(t *testing.T) {
		for _, handle := range []string{"@nobody", "@nobody@other.example", "@dora@unknown.example", "@eve", "@dora@other.example.evil"} {
			status, answer := lookup(handle)
			if status != http.StatusNotFound || answer.Code != "unknown_user" {
				t.Errorf("lookup %q = %d %+v, want 404 unknown_user", handle, status, answer)
			}
		}
	})

	t.Run("the account of the server itself", func(t *testing.T) {
		for _, handle := range []string{"@-instance", "-instance@own.host", "@-instance@peer.example"} {
			status, answer := lookup(handle)
			if status != http.StatusBadRequest || answer.Code != "instance_account" {
				t.Errorf("lookup %q = %d %+v, want 400 instance_account", handle, status, answer)
			}
		}
		if instance.Id == "" {
			t.Fatal("no instance actor")
		}
	})

	t.Run("wildcards of a query are only text", func(t *testing.T) {
		for _, handle := range []string{"%", "_", "d_ra", "dor%", "@%@other.example", "@d%@other.example", "@dora@%", "@dora@other_example", "@50%@other.example", "@_0%_off@other.example"} {
			if status, answer := lookup(handle); status == http.StatusOK {
				t.Errorf("lookup %q found %+v, want no account", handle, answer)
			}
		}
		if status, answer := lookup("@50%_off@other.example"); status != http.StatusOK || answer.Actor != wild.Id {
			t.Errorf("lookup of a name with wildcards = %d %+v, want that account", status, answer)
		}
	})

	t.Run("the answer says who suspended and how many reports are open", func(t *testing.T) {
		reporter := w.localAccount("reporter")
		w.actorReport(remoteDora, reporter, "spam")
		trail := w.f.save("trails", map[string]any{"name": "Theirs", "author": remoteDora.Id, "public": true, "iri": "https://other.example/trail/1"})
		w.report("trail", trail, reporter, "other")

		if _, answer := lookup("@dora@other.example"); answer.Here || answer.Origin || answer.OpenReports != 2 || answer.SuspendedAt != "" {
			t.Errorf("answer = %+v, want not suspended and 2 open reports", answer)
		}
		row, _ := w.f.app.FindRecordById("activitypub_actors", remoteDora.Id)
		row.Set("suspended_at", "2026-12-01 10:00:00.000Z")
		row.Set("origin_suspended", true)
		if err := w.f.app.SaveNoValidate(row); err != nil {
			t.Fatal(err)
		}
		if _, answer := lookup("@dora@other.example"); !answer.Here || !answer.Origin || answer.SuspendedAt != "2026-12-01T10:00:00.000Z" {
			t.Errorf("answer = %+v, want both sides and the time of this server's", answer)
		}
	})

	t.Run("no request leaves the server", func(t *testing.T) {
		if got := transport.requests.Load(); got != 0 {
			t.Errorf("%d requests were made, want none", got)
		}
		if got := w.deliveries.all(); len(got) != 0 {
			t.Errorf("%d deliveries were made, want none: %v", len(got), got)
		}
	})
}

func TestModerationSuspendedList(t *testing.T) {
	w := newDeleteWorld(t)

	type expected struct {
		id           string
		here, origin bool
		key          string
	}
	var want []expected
	key := func(name, host, id string) string {
		return strings.ToLower(name) + "\x00" + strings.ToLower(host) + "\x00" + id
	}
	hide := func(actor *core.Record, here, origin bool) {
		row, err := w.f.app.FindRecordById("activitypub_actors", actor.Id)
		if err != nil {
			t.Fatal(err)
		}
		if here {
			row.Set("suspended_at", "2026-12-01 10:00:00.000Z")
		}
		row.Set("origin_suspended", origin)
		if err := w.f.app.SaveNoValidate(row); err != nil {
			t.Fatal(err)
		}
		want = append(want, expected{actor.Id, here, origin, key(row.GetString("preferred_username"), row.GetString("domain"), actor.Id)})
	}

	for _, name := range []string{"lena", "Mara", "nils"} {
		hide(w.localAccount(name), true, false)
	}
	names := []string{"zed", "Alpha", "100%", "a_b", "%", "same", "same", "same"}
	sides := [][2]bool{{true, false}, {false, true}, {true, true}}
	for i := 0; len(want) < 53; i++ {
		name := names[i%len(names)]
		if i >= len(names) {
			name = fmt.Sprintf("u%02d", i)
		}
		host := fmt.Sprintf("host%d.example", i%7)
		if name == "same" {
			host = fmt.Sprintf("same%d.example", i)
		}
		hide(w.remoteActor(name, host), sides[i%3][0], sides[i%3][1])
	}
	for i := range 4 {
		w.remoteActor(fmt.Sprintf("active%d", i), "active.example")
	}
	w.localAccount("quiet")
	instance := w.f.save("activitypub_actors", map[string]any{"preferred_username": federation.InstanceActorUsername,
		"is_local": true, "actor_type": "instance", "iri": "https://example.com/api/v1/activitypub/instance",
		"inbox": "https://example.com/api/v1/activitypub/instance/inbox", "suspended_at": "2026-12-01 10:00:00.000Z", "origin_suspended": true})
	peer := w.f.save("activitypub_actors", map[string]any{"preferred_username": "-instance", "domain": "peer.example",
		"is_local": false, "actor_type": "instance", "iri": "https://peer.example/actor", "inbox": "https://peer.example/inbox",
		"origin_suspended": true})

	type page struct {
		Items    []lookupAnswer `json:"items"`
		Total    int            `json:"total"`
		Offset   int            `json:"offset"`
		PageSize int            `json:"page_size"`
	}
	get := func(path string) page {
		status, raw := w.call(http.MethodGet, path, w.admin, nil)
		if status != http.StatusOK {
			t.Fatalf("GET %s = %d: %s", path, status, raw)
		}
		var decoded page
		if err := json.Unmarshal(raw, &decoded); err != nil {
			t.Fatal(err)
		}
		return decoded
	}

	slices.SortFunc(want, func(a, b expected) int { return strings.Compare(a.key, b.key) })
	first := get("/moderation/api/suspended")
	second := get("/moderation/api/suspended?offset=50")
	if first.Total != 53 || second.Total != 53 || len(first.Items) != 50 || len(second.Items) != 3 ||
		first.PageSize != 50 || second.Offset != 50 {
		t.Fatalf("pages = %d/%d items of %d/%d, page size %d, want 50 and 3 of 53", len(first.Items), len(second.Items), first.Total, second.Total, first.PageSize)
	}

	all := append(first.Items, second.Items...)
	seen := map[string]bool{}
	for i, entry := range all {
		if seen[entry.Actor] {
			t.Errorf("%s is listed twice", entry.Actor)
		}
		seen[entry.Actor] = true
		if entry.Actor == instance.Id || entry.Actor == peer.Id {
			t.Errorf("an instance actor is listed: %+v", entry)
		}
		if entry.Actor != want[i].id {
			t.Errorf("entry %d is %s (%s), want %s: sorted by name, then host, then id", i, entry.Actor, entry.Handle, want[i].id)
			continue
		}
		if entry.Here != want[i].here || entry.Origin != want[i].origin || (entry.SuspendedAt != "") != want[i].here {
			t.Errorf("%s: here %v origin %v at %q, want here %v origin %v", entry.Handle, entry.Here, entry.Origin, entry.SuspendedAt, want[i].here, want[i].origin)
		}
		if entry.IsLocal != (strings.Count(entry.Handle, "@") == 1) {
			t.Errorf("%s: is_local %v does not match its handle", entry.Handle, entry.IsLocal)
		}
	}
	if len(seen) != 53 {
		t.Errorf("%d different accounts listed, want 53", len(seen))
	}

	if beyond := get("/moderation/api/suspended?offset=100"); beyond.Total != 53 || beyond.Items == nil || len(beyond.Items) != 0 {
		t.Errorf("a page behind the end = %+v, want an empty list and the total", beyond)
	}
	for _, offset := range []string{"-1", "x", "1.5"} {
		if status, _ := w.call(http.MethodGet, "/moderation/api/suspended?offset="+url.QueryEscape(offset), w.admin, nil); status != http.StatusBadRequest {
			t.Errorf("offset %q = %d, want 400", offset, status)
		}
	}
}
