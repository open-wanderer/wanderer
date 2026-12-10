package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/url"
	"strings"
	"testing"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

var reportKinds = []string{"trail", "list", "summit_log", "comment", "actor"}

// reportItems holds one object of every kind, owned by one actor. The log and
// the comment sit on the trail.
type reportItems map[string]*core.Record

// items saves a trail, a list, a summit log and a comment of the owner. The
// trail and the list are private unless public is set; the owner's profile is
// the fifth object.
func (w *reportWorld) items(owner *core.Record, public bool) reportItems {
	w.t.Helper()
	trail := w.f.save("trails", map[string]any{"name": "trail of " + owner.GetString("preferred_username"),
		"author": owner.Id, "public": public})
	return reportItems{
		"trail":      trail,
		"list":       w.f.save("lists", map[string]any{"name": "list", "author": owner.Id, "public": public, "trails": []string{trail.Id}}),
		"summit_log": w.f.save("summit_logs", map[string]any{"trail": trail.Id, "author": owner.Id, "text": "log text"}),
		"comment":    w.f.save("comments", map[string]any{"trail": trail.Id, "author": owner.Id, "text": "comment text"}),
		"actor":      owner,
	}
}

// remoteActor saves an actor of another server.
func (w *reportWorld) remoteActor(name string) *core.Record {
	w.t.Helper()
	return w.f.save("activitypub_actors", map[string]any{"preferred_username": name, "username": name,
		"domain": "remote.example", "iri": "https://remote.example/users/" + name, "is_local": false,
		"summary": "remote bio", "icon": "https://remote.example/avatar.png",
		"inbox": "https://remote.example/inbox-marker", "public_key": "PUBLICKEYMARKER"})
}

func (w *reportWorld) send(token, query, kind, id, category string) (int, []byte) {
	w.t.Helper()
	return w.reportPost(token, query, map[string]string{"target_kind": kind, "target_id": id,
		"category": category, "comment": "see this"}, nil)
}

// reportAnswerCode returns data.report.code of an answer.
func reportAnswerCode(t *testing.T, body []byte) string {
	t.Helper()
	var answer struct {
		Data map[string]struct {
			Code string `json:"code"`
		} `json:"data"`
	}
	if err := json.Unmarshal(body, &answer); err != nil {
		t.Fatalf("%s: %v", body, err)
	}
	return answer.Data["report"].Code
}

func reportSnapshotOf(t *testing.T, row *core.Record) map[string]any {
	t.Helper()
	var snapshot map[string]any
	if err := json.Unmarshal([]byte(row.GetString("snapshot")), &snapshot); err != nil {
		t.Fatal(err)
	}
	return snapshot
}

func reportLastRow(t *testing.T, w *reportWorld) *core.Record {
	t.Helper()
	rows := w.reportRows()
	if len(rows) == 0 {
		t.Fatal("no report stored")
	}
	return rows[len(rows)-1]
}

func TestReportTargets(t *testing.T) {
	w := newReportWorld(t)
	token := w.api.token(w.a)
	remote := w.remoteActor("rem")
	remoteTrail := w.f.save("trails", map[string]any{"name": "far trail", "author": remote.Id, "public": true,
		"iri": "https://remote.example/trail/1"})
	remoteItems := reportItems{
		"trail": remoteTrail,
		"list": w.f.save("lists", map[string]any{"name": "far list", "author": remote.Id, "public": true,
			"iri": "https://remote.example/list/1"}),
		"summit_log": w.f.save("summit_logs", map[string]any{"trail": remoteTrail.Id, "author": remote.Id, "text": "far log",
			"iri": "https://remote.example/log/1"}),
		"comment": w.f.save("comments", map[string]any{"trail": remoteTrail.Id, "author": remote.Id, "text": "far comment",
			"iri": "https://remote.example/comment/1"}),
		"actor": remote,
	}
	local := w.items(w.b, true)

	for name, items := range map[string]reportItems{"local": local, "remote": remoteItems} {
		for _, kind := range reportKinds {
			t.Run(name+" "+kind, func(t *testing.T) {
				item := items[kind]
				before := len(w.reportRows())
				status, body := w.send(token, "", kind, item.Id, "spam")
				if status != http.StatusOK {
					t.Fatalf("report = %d: %s", status, body)
				}
				if got := len(w.reportRows()); got != before+1 {
					t.Fatalf("%d rows, want %d", got, before+1)
				}
				row := reportLastRow(t, w)
				author := items["actor"]
				if row.GetString("target_kind") != kind || row.GetString("target_id") != item.Id ||
					row.GetString("target_actor") != author.Id || row.GetString("reporter") != w.a.Id {
					t.Errorf("row kind %q id %q actor %q reporter %q", row.GetString("target_kind"), row.GetString("target_id"),
						row.GetString("target_actor"), row.GetString("reporter"))
				}
				wantIRI := item.GetString("iri")
				if wantIRI == "" {
					wantIRI = "https://example.com/api/v1/" + map[string]string{"summit_log": "summit-log", "comment": "comment"}[kind] + "/" + item.Id
				}
				if got := row.GetString("target_iri"); got != wantIRI {
					t.Errorf("target_iri = %q, want %q", got, wantIRI)
				}
				snapshot := reportSnapshotOf(t, row)
				if snapshot["kind"] != kind || snapshot["id"] != item.Id || snapshot["iri"] != wantIRI {
					t.Errorf("snapshot = %v", snapshot)
				}
			})
		}
	}

	t.Run("computed address", func(t *testing.T) {
		items := w.items(w.c, true)
		paths := map[string]string{"list": "list", "summit_log": "summit-log", "comment": "comment", "actor": "actor"}
		for _, kind := range []string{"list", "summit_log", "comment", "actor"} {
			item := items[kind]
			item.Set("iri", "")
			if err := w.f.app.UnsafeWithoutHooks().SaveNoValidate(item); err != nil {
				t.Fatal(err)
			}
			if status, body := w.send(token, "", kind, item.Id, "other"); status != http.StatusOK {
				t.Fatalf("%s: report = %d: %s", kind, status, body)
			}
			want := "https://example.com/api/v1/" + paths[kind] + "/" + item.Id
			if got := reportLastRow(t, w).GetString("target_iri"); got != want {
				t.Errorf("%s: target_iri = %q, want %q", kind, got, want)
			}
		}
	})

	t.Run("an address above 2000 characters is cut", func(t *testing.T) {
		long := "https://example.com/" + strings.Repeat("a", 2500)
		list := w.f.save("lists", map[string]any{"name": "long", "author": w.b.Id, "public": true, "iri": long})
		if status, body := w.send(token, "", "list", list.Id, "illegal"); status != http.StatusOK {
			t.Fatalf("report = %d: %s", status, body)
		}
		got := reportLastRow(t, w).GetString("target_iri")
		if len([]rune(got)) != 2000 || !strings.HasPrefix(long, got) {
			t.Errorf("target_iri has %d characters", len([]rune(got)))
		}
	})
}

func TestReportUnavailableIsUniform(t *testing.T) {
	w := newReportWorld(t)
	token := w.api.token(w.a)
	query := ""

	baselineStatus, baseline := w.send(token, query, "trail", "aaaaaaaaaaaaaaa", "other")
	if baselineStatus != http.StatusBadRequest || reportAnswerCode(t, baseline) != "target_unavailable" {
		t.Fatalf("baseline = %d: %s", baselineStatus, baseline)
	}
	refused := func(t *testing.T, name, token, query, kind, id string) {
		t.Helper()
		status, body := w.send(token, query, kind, id, "other")
		if status != baselineStatus || !bytes.Equal(body, baseline) {
			t.Errorf("%s: %d %s, want %d %s", name, status, body, baselineStatus, baseline)
		}
	}

	for _, kind := range reportKinds {
		for name, id := range map[string]string{"unknown": "bbbbbbbbbbbbbbb", "short": "x", "long": strings.Repeat("c", 200), "empty": ""} {
			refused(t, kind+" "+name+" id", token, "", kind, id)
		}
	}

	secret := w.items(w.b, false)
	for _, kind := range []string{"trail", "list", "summit_log", "comment"} {
		refused(t, "private "+kind, token, "", kind, secret[kind].Id)
	}

	shared := w.f.save("trails", map[string]any{"name": "link", "author": w.b.Id})
	w.f.save("trail_link_share", map[string]any{"trail": shared.Id, "token": strings.Repeat("a1", 16), "permission": "view"})
	sharedLog := w.f.save("summit_logs", map[string]any{"trail": shared.Id, "author": w.b.Id, "text": "on a link"})
	for name, share := range map[string]string{"without a token": "", "with a wrong token": url.Values{"share": {strings.Repeat("z9", 16)}}.Encode(),
		"with an empty token": "share="} {
		refused(t, "link-shared trail "+name, token, share, "trail", shared.Id)
		refused(t, "log on a link-shared trail "+name, token, share, "summit_log", sharedLog.Id)
	}

	for name, privacy := range map[string]any{"private": map[string]any{"account": "private"}, "unparsable": []string{"not", "an", "object"}} {
		user := w.f.save("users", map[string]any{"email": name + "@example.com", "username": name, "password": "test-password"})
		actor, err := w.f.app.FindFirstRecordByData("activitypub_actors", "user", user.Id)
		if err != nil {
			t.Fatal(err)
		}
		settings, err := w.f.app.FindFirstRecordByData("settings", "user", user.Id)
		if err != nil {
			t.Fatal(err)
		}
		settings.Set("privacy", privacy)
		if err := w.f.app.SaveNoValidate(settings); err != nil {
			t.Fatal(err)
		}
		refused(t, name+" profile", token, "", "actor", actor.Id)
	}

	instance := w.f.save("activitypub_actors", map[string]any{"preferred_username": "instance", "username": "instance",
		"iri": "https://example.com/api/v1/activitypub/instance", "is_local": true, "actor_type": "instance"})
	refused(t, "instance actor", token, "", "actor", instance.Id)
	orphan := w.f.save("trails", map[string]any{"name": "orphan", "public": true, "author": w.b.Id})
	orphan.Set("author", "")
	if err := w.f.app.UnsafeWithoutHooks().SaveNoValidate(orphan); err != nil {
		t.Fatal(err)
	}
	refused(t, "trail without an author", token, "", "trail", orphan.Id)

	// b shares a private trail with a, then a blocks b: the share no longer
	// grants a view.
	blocked := w.f.save("trails", map[string]any{"name": "shared before the block", "author": w.b.Id})
	w.f.save("trail_share", map[string]any{"trail": blocked.Id, "actor": w.a.Id, "permission": "view"})
	if status, body := w.send(token, "", "trail", blocked.Id, "harassment"); status != http.StatusOK {
		t.Fatalf("a share before the block = %d: %s", status, body)
	}
	if status := w.api.block(token, w.a, w.b); status != http.StatusOK {
		t.Fatalf("block = %d", status)
	}
	refused(t, "trail shared before a blocked its owner", token, "", "trail", blocked.Id)

	rows := w.reportRows()
	if len(rows) != 1 {
		t.Fatalf("%d reports stored, want only the one before the block", len(rows))
	}

	public := w.f.save("trails", map[string]any{"name": "control", "author": w.c.Id, "public": true})
	if status, body := w.send(token, "", "trail", public.Id, "spam"); status != http.StatusOK {
		t.Errorf("positive control = %d: %s", status, body)
	}
}

func TestReportSharedContent(t *testing.T) {
	w := newReportWorld(t)
	token := w.api.token(w.a)

	assertPrivate := func(t *testing.T, kind, id, query string) {
		t.Helper()
		status, body := w.send(token, query, kind, id, "spam")
		if status != http.StatusOK {
			t.Fatalf("%s = %d: %s", kind, status, body)
		}
		if got := reportSnapshotOf(t, reportLastRow(t, w)); got["public"] != false || got["kind"] != kind || got["id"] != id {
			t.Errorf("snapshot of a shared %s = %v", kind, got)
		}
	}

	trail := w.f.save("trails", map[string]any{"name": "shared", "author": w.b.Id})
	w.f.save("trail_share", map[string]any{"trail": trail.Id, "actor": w.a.Id, "permission": "view"})
	assertPrivate(t, "trail", trail.Id, "")

	list := w.f.save("lists", map[string]any{"name": "shared list", "author": w.b.Id})
	w.f.save("list_share", map[string]any{"list": list.Id, "actor": w.a.Id, "permission": "view"})
	assertPrivate(t, "list", list.Id, "")

	linked := w.f.save("trails", map[string]any{"name": "linked", "author": w.c.Id})
	shareToken := strings.Repeat("k7", 16)
	w.f.save("trail_link_share", map[string]any{"trail": linked.Id, "token": shareToken, "permission": "view"})
	query := url.Values{"share": {shareToken}}.Encode()
	assertPrivate(t, "trail", linked.Id, query)
	log := w.f.save("summit_logs", map[string]any{"trail": linked.Id, "author": w.c.Id, "text": "on a link"})
	assertPrivate(t, "summit_log", log.Id, query)

	comment := w.f.save("comments", map[string]any{"trail": linked.Id, "author": w.c.Id, "text": "on a link"})
	before := len(w.reportRows())
	status, body := w.send(token, query, "comment", comment.Id, "spam")
	if status != http.StatusBadRequest || reportAnswerCode(t, body) != "target_unavailable" {
		t.Errorf("comment on a link-shared trail = %d: %s", status, body)
	}
	if got := len(w.reportRows()); got != before {
		t.Errorf("%d reports stored, want %d", got, before)
	}
}

func TestReportBlockedAuthor(t *testing.T) {
	w := newReportWorld(t)
	token := w.api.token(w.a)
	items := w.items(w.b, true)

	if status := w.api.block(token, w.a, w.b); status != http.StatusOK {
		t.Fatalf("block = %d", status)
	}
	for _, kind := range reportKinds {
		if status, body := w.send(token, "", kind, items[kind].Id, "harassment"); status != http.StatusOK {
			t.Errorf("%s of a blocked user = %d: %s", kind, status, body)
		}
	}
	if got := len(w.reportRows()); got != len(reportKinds) {
		t.Errorf("%d reports, want %d", got, len(reportKinds))
	}
}

func TestReportOwnContent(t *testing.T) {
	w := newReportWorld(t)
	token := w.api.token(w.a)
	own := w.items(w.a, true)

	for _, kind := range reportKinds {
		status, body := w.send(token, "", kind, own[kind].Id, "spam")
		if status != http.StatusBadRequest || reportAnswerCode(t, body) != "own_content" {
			t.Errorf("own %s = %d: %s", kind, status, body)
		}
	}

	ownPrivate := w.f.save("trails", map[string]any{"name": "mine", "author": w.a.Id})
	otherPrivate := w.f.save("trails", map[string]any{"name": "theirs", "author": w.b.Id})
	status, body := w.send(token, "", "trail", ownPrivate.Id, "other")
	if status != http.StatusBadRequest || reportAnswerCode(t, body) != "own_content" {
		t.Errorf("own private trail = %d: %s", status, body)
	}
	status, body = w.send(token, "", "trail", otherPrivate.Id, "other")
	if status != http.StatusBadRequest || reportAnswerCode(t, body) != "target_unavailable" {
		t.Errorf("private trail of b = %d: %s", status, body)
	}

	settings, err := w.f.app.FindFirstRecordByData("settings", "user", w.a.GetString("user"))
	if err != nil {
		t.Fatal(err)
	}
	settings.Set("privacy", map[string]any{"account": "private"})
	if err := w.f.app.SaveNoValidate(settings); err != nil {
		t.Fatal(err)
	}
	status, body = w.send(token, "", "actor", w.a.Id, "other")
	if status != http.StatusBadRequest || reportAnswerCode(t, body) != "own_content" {
		t.Errorf("own private profile = %d: %s", status, body)
	}
	if got := len(w.reportRows()); got != 0 {
		t.Errorf("%d reports stored", got)
	}
}

func TestReportLookupFailureRefuses(t *testing.T) {
	breakSchema := func(t *testing.T, w *reportWorld, query string) {
		t.Helper()
		if _, err := w.f.app.DB().NewQuery(query).Execute(); err != nil {
			t.Fatal(err)
		}
	}

	t.Run("profile settings", func(t *testing.T) {
		w := newReportWorld(t)
		token := w.api.token(w.a)
		if status, body := w.send(token, "", "actor", w.b.Id, "spam"); status != http.StatusOK {
			t.Fatalf("control = %d: %s", status, body)
		}
		breakSchema(t, w, "ALTER TABLE settings RENAME COLUMN user TO renamed")

		wantStatus, want := w.send(token, "", "actor", "aaaaaaaaaaaaaaa", "other")
		status, body := w.send(token, "", "actor", w.b.Id, "other")
		if status != wantStatus || !bytes.Equal(body, want) || reportAnswerCode(t, body) != "target_unavailable" {
			t.Errorf("profile with a failing settings lookup = %d %s, want %d %s", status, body, wantStatus, want)
		}
		if got := len(w.reportRows()); got != 1 {
			t.Errorf("%d reports stored, want 1", got)
		}
	})

	t.Run("trails", func(t *testing.T) {
		w := newReportWorld(t)
		token := w.api.token(w.a)
		trail := w.f.save("trails", map[string]any{"name": "t", "author": w.b.Id, "public": true})
		breakSchema(t, w, "ALTER TABLE trails RENAME COLUMN public TO renamed")

		wantStatus, want := w.send(token, "", "trail", "aaaaaaaaaaaaaaa", "other")
		status, body := w.send(token, "", "trail", trail.Id, "other")
		if status != wantStatus || !bytes.Equal(body, want) || reportAnswerCode(t, body) != "target_unavailable" {
			t.Errorf("trail with a failing lookup = %d %s, want %d %s", status, body, wantStatus, want)
		}
		if got := len(w.reportRows()); got != 0 {
			t.Errorf("%d reports stored", got)
		}
	})
}

func TestReportSameIdTwoKinds(t *testing.T) {
	w := newReportWorld(t)
	trail := w.f.save("trails", map[string]any{"name": "t", "author": w.b.Id, "public": true})
	list := w.f.save("lists", map[string]any{"id": trail.Id, "name": "l", "author": w.b.Id, "public": true})
	if list.Id != trail.Id {
		t.Fatalf("ids differ: %s %s", list.Id, trail.Id)
	}

	for _, request := range []struct {
		actor *core.Record
		kind  string
	}{{w.a, "trail"}, {w.a, "list"}, {w.c, "trail"}} {
		if status, body := w.send(w.api.token(request.actor), "", request.kind, trail.Id, "spam"); status != http.StatusOK {
			t.Fatalf("%s by %s = %d: %s", request.kind, request.actor.GetString("preferred_username"), status, body)
		}
	}
	rows := w.reportRows()
	if len(rows) != 3 {
		t.Fatalf("%d reports, want 3", len(rows))
	}
	seen := map[string]bool{}
	for _, row := range rows {
		seen[row.GetString("reporter")+"/"+row.GetString("target_kind")] = true
	}
	if len(seen) != 3 {
		t.Errorf("reports are not separate: %v", seen)
	}
	if got, err := w.f.app.CountRecords("reports", dbx.HashExp{"target_id": trail.Id}); err != nil || got != 3 {
		t.Errorf("count %d, %v", got, err)
	}
}
