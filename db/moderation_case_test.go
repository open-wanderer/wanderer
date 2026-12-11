package main

import (
	"context"
	"database/sql"
	"encoding/json"
	"fmt"
	"net/http"
	"net/url"
	"reflect"
	"sort"
	"strconv"
	"strings"
	"testing"
	"time"

	"pocketbase/hooks"
	"pocketbase/moderation"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// caseWorld is a report world with the routes of the review page and a
// superuser to read them.
type caseWorld struct {
	*reportWorld
	moderationAPI *blockAPI
	admin         string
}

func newCaseWorld(t *testing.T) *caseWorld {
	t.Helper()
	w := newReportWorld(t)
	return &caseWorld{reportWorld: w, moderationAPI: newModerationAPI(t, w), admin: w.superuserToken()}
}

func (c *caseWorld) caseBody(kind, iri string) []byte {
	c.t.Helper()
	status, body := c.moderationAPI.do(http.MethodGet, "/moderation/api/case?kind="+kind+"&iri="+url.QueryEscape(iri), c.admin, nil)
	if status != http.StatusOK {
		c.t.Fatalf("case = %d: %s", status, body)
	}
	return body
}

func (c *caseWorld) load(kind, iri string) moderation.Case {
	c.t.Helper()
	var found moderation.Case
	body := c.caseBody(kind, iri)
	if err := json.Unmarshal(body, &found); err != nil {
		c.t.Fatalf("decode %s: %v", body, err)
	}
	return found
}

// setSnapshot rewrites the stored copy of one report.
func (c *caseWorld) setSnapshot(reportID string, edit func(map[string]any)) {
	c.t.Helper()
	var raw string
	if err := c.f.app.DB().NewQuery("SELECT snapshot FROM reports WHERE id = {:id}").Bind(dbx.Params{"id": reportID}).Row(&raw); err != nil {
		c.t.Fatal(err)
	}
	var snapshot map[string]any
	if err := json.Unmarshal([]byte(raw), &snapshot); err != nil {
		c.t.Fatal(err)
	}
	edit(snapshot)
	encoded, err := json.Marshal(snapshot)
	if err != nil {
		c.t.Fatal(err)
	}
	if _, err := c.f.app.DB().NewQuery("UPDATE reports SET snapshot = {:snapshot} WHERE id = {:id}").
		Bind(dbx.Params{"snapshot": string(encoded), "id": reportID}).Execute(); err != nil {
		c.t.Fatal(err)
	}
}

func (c *caseWorld) update(record *core.Record, values map[string]any) {
	c.t.Helper()
	for name, value := range values {
		record.Set(name, value)
	}
	if err := c.f.app.SaveNoValidate(record); err != nil {
		c.t.Fatal(err)
	}
}

func changedKeys(report moderation.Report) []string {
	keys := []string{}
	for _, field := range report.Changed {
		keys = append(keys, field.Key)
	}
	return keys
}

func fieldValue(t *testing.T, fields []moderation.Field, key string) any {
	t.Helper()
	for _, field := range fields {
		if field.Key == key {
			return field.Value
		}
	}
	return nil
}

// noMarkup fails for any string of the answer that looks like markup.
func noMarkup(t *testing.T, body []byte) {
	t.Helper()
	var decoded any
	if err := json.Unmarshal(body, &decoded); err != nil {
		t.Fatal(err)
	}
	var walk func(value any)
	walk = func(value any) {
		switch typed := value.(type) {
		case string:
			if strings.Contains(typed, "<p") || strings.Contains(typed, "<a ") || strings.Contains(typed, "<b>") || strings.Contains(typed, "</") {
				t.Errorf("the answer holds markup: %q", typed)
			}
		case []any:
			for _, item := range typed {
				walk(item)
			}
		case map[string]any:
			for _, item := range typed {
				walk(item)
			}
		}
	}
	walk(decoded)
}

func TestModerationCaseCompare(t *testing.T) {
	c := newCaseWorld(t)
	b := c.b

	// compared reports an item as a, lets edit change it, reports it again as
	// c, and checks that the first report shows the changed fields and the
	// second one nothing.
	compared := func(t *testing.T, kind string, item *core.Record, edit func(), wantKey string, wantValue any) moderation.Case {
		t.Helper()
		c.report(c.a, kind, item, "spam")
		iri := hooks.ReportTargetIRI(kind, item)
		first := c.load(kind, iri)
		if first.Reports[0].Compare != "same" || len(first.Reports[0].Changed) != 0 || len(first.Reports[0].MarkupOnly) != 0 {
			t.Fatalf("before the edit: %+v, want the content to be the same", first.Reports[0])
		}
		edit()
		c.report(c.c, kind, item, "spam")
		got := c.load(kind, iri)
		if len(got.Reports) != 2 {
			t.Fatalf("%d reports, want 2", len(got.Reports))
		}
		old, fresh := got.Reports[0], got.Reports[1]
		if old.Compare != "changed" || !reflect.DeepEqual(changedKeys(old), []string{wantKey}) {
			t.Fatalf("old report = %s %v, want changed [%s]", old.Compare, changedKeys(old), wantKey)
		}
		if got := old.Changed[0].Value; !reflect.DeepEqual(got, wantValue) {
			t.Errorf("%s at report time = %#v, want %#v", wantKey, got, wantValue)
		}
		if fresh.Compare != "same" || len(fresh.Changed) != 0 {
			t.Errorf("new report = %s %v, want the content to be the same", fresh.Compare, fresh.Changed)
		}
		return got
	}

	t.Run("trail", func(t *testing.T) {
		trail := c.f.save("trails", map[string]any{"name": "Ridge", "author": b.Id, "public": true,
			"description": "<p>Old <b>text</b></p>"})
		got := compared(t, "trail", trail, func() {
			c.update(trail, map[string]any{"description": "<p>New text</p>"})
		}, "description", "Old text")
		if value := fieldValue(t, got.Current.Fields, "description"); value != "New text" {
			t.Errorf("current description = %v, want the new text", value)
		}
	})

	t.Run("list", func(t *testing.T) {
		member := c.f.save("trails", map[string]any{"name": "Member", "author": b.Id, "public": true})
		list := c.f.save("lists", map[string]any{"name": "Weekend", "author": b.Id, "public": true, "description": "<p>one</p>"})
		got := compared(t, "list", list, func() {
			c.update(list, map[string]any{"trails": []string{member.Id}})
		}, "trail_count", float64(0))
		if value := fieldValue(t, got.Current.Fields, "trail_count"); value != float64(1) {
			t.Errorf("current trail_count = %v, want 1", value)
		}
	})

	t.Run("summit log", func(t *testing.T) {
		trail := c.f.save("trails", map[string]any{"name": "Parent", "author": c.c.Id, "public": true})
		log := c.f.save("summit_logs", map[string]any{"trail": trail.Id, "author": b.Id, "text": "<p>Foggy</p>"})
		compared(t, "summit_log", log, func() {
			c.update(log, map[string]any{"text": "<p>Clear</p>"})
		}, "text", "Foggy")
	})

	t.Run("comment", func(t *testing.T) {
		trail := c.f.save("trails", map[string]any{"name": "Parent", "author": c.c.Id, "public": true})
		comment := c.f.save("comments", map[string]any{"trail": trail.Id, "author": b.Id, "text": "<p>First</p>"})
		compared(t, "comment", comment, func() {
			c.update(comment, map[string]any{"text": "<p>Second</p>"})
		}, "text", "First")
	})

	t.Run("profile", func(t *testing.T) {
		settings, err := c.f.app.FindFirstRecordByData("settings", "user", b.GetString("user"))
		if err != nil {
			t.Fatal(err)
		}
		c.update(settings, map[string]any{"bio": "<p>Walker</p>"})
		compared(t, "actor", b, func() {
			c.update(settings, map[string]any{"bio": "<p>Climber</p>"})
		}, "summary", "Walker")
	})

	t.Run("a link target alone is a change of markup", func(t *testing.T) {
		trail := c.f.save("trails", map[string]any{"name": "Links", "author": b.Id, "public": true,
			"description": `<p>See <a href="https://good.example/x">the shop</a></p>`})
		c.report(c.a, "trail", trail, "other")
		c.update(trail, map[string]any{"description": `<p>See <a href="https://bad.example/x">the shop</a></p>`})

		got := c.load("trail", trail.GetString("iri"))
		report := got.Reports[0]
		if report.Compare != "changed" || !reflect.DeepEqual(report.MarkupOnly, []string{"description"}) || len(report.Changed) != 0 {
			t.Errorf("report = %s changed %v markup_only %v, want description as markup only", report.Compare, report.Changed, report.MarkupOnly)
		}
		if value := fieldValue(t, got.Current.Fields, "description"); value != "See the shop (https://bad.example/x)" {
			t.Errorf("current description = %q, want the text with the link target", value)
		}
		noMarkup(t, c.caseBody("trail", trail.GetString("iri")))
	})

	t.Run("a field that was cut is too long to compare", func(t *testing.T) {
		trail := c.f.save("trails", map[string]any{"name": "Long", "author": b.Id, "public": true, "description": "<p>start</p>"})
		c.report(c.a, "trail", trail, "other")
		first := c.load("trail", trail.GetString("iri"))
		c.setSnapshot(first.Reports[0].ID, func(snapshot map[string]any) {
			snapshot["description"] = "<p>start of a much longer text</p>"
			snapshot["truncated"] = []string{"description"}
		})

		report := c.load("trail", trail.GetString("iri")).Reports[0]
		if report.Compare != "changed" || !reflect.DeepEqual(report.TooLong, []string{"description"}) || len(report.Changed) != 0 {
			t.Errorf("report = %s changed %v too_long %v, want description as too long", report.Compare, report.Changed, report.TooLong)
		}

		c.setSnapshot(first.Reports[0].ID, func(snapshot map[string]any) {
			snapshot["description"] = "<p>start</p>"
			snapshot["truncated"] = []string{}
		})
		c.update(trail, map[string]any{"description": "<p>start of a much longer text</p>"})
		c.setSnapshot(first.Reports[0].ID, func(snapshot map[string]any) { snapshot["truncated"] = []string{"description"} })
		if report := c.load("trail", trail.GetString("iri")).Reports[0]; !reflect.DeepEqual(report.TooLong, []string{"description"}) {
			t.Errorf("too_long = %v, want description when only the saved copy was cut", report.TooLong)
		}
	})

	t.Run("a changed waypoint is a change of waypoints", func(t *testing.T) {
		trail := c.f.save("trails", map[string]any{"name": "Huts", "author": b.Id, "public": true})
		waypoint := c.f.save("waypoints", map[string]any{"trail": trail.Id, "name": "Hut", "description": "<p>Warm</p>",
			"lat": 46.5, "lon": 8.1, "distance_from_start": 100.0})
		c.report(c.a, "trail", trail, "other")
		c.update(waypoint, map[string]any{"description": "<p>Closed</p>"})

		got := c.load("trail", trail.GetString("iri"))
		if report := got.Reports[0]; !reflect.DeepEqual(changedKeys(report), []string{"waypoints"}) || report.Changed[0].Value != "1\nHut: Warm" {
			t.Errorf("report changed %v, want waypoints with the old description", report.Changed)
		}
		if value := fieldValue(t, got.Current.Fields, "waypoints"); value != "1\nHut: Closed" {
			t.Errorf("current waypoints = %q, want the number and a line per waypoint", value)
		}
	})

	t.Run("replaced photos are a change of photos", func(t *testing.T) {
		trail := c.f.save("trails", map[string]any{"name": "Photos", "author": b.Id, "public": true, "photos": []string{"one_abc.jpg"}})
		c.report(c.a, "trail", trail, "other")
		c.update(trail, map[string]any{"photos": []string{"two_def.jpg"}})

		got := c.load("trail", trail.GetString("iri"))
		if report := got.Reports[0]; !reflect.DeepEqual(changedKeys(report), []string{"photos"}) || report.Changed[0].Value != float64(1) {
			t.Errorf("report changed %v, want photos with the number at report time", report.Changed)
		}
		want := []moderation.File{{Collection: "trails", Record: trail.Id, File: "two_def.jpg"}}
		if !reflect.DeepEqual(got.Current.Photos, want) {
			t.Errorf("current photos = %v, want %v", got.Current.Photos, want)
		}
	})

	t.Run("the picture of a reporter", func(t *testing.T) {
		trail := c.f.save("trails", map[string]any{"name": "Pictured", "author": b.Id, "public": true})
		c.report(c.a, "trail", trail, "other")
		iri := trail.GetString("iri")
		id := c.load("trail", iri).Reports[0].ID
		if report := c.load("trail", iri).Reports[0]; report.Attachment != nil || report.AttachmentDropped {
			t.Errorf("report = %+v, want no picture", report)
		}
		if _, err := c.f.app.DB().NewQuery("UPDATE reports SET attachment = 'proof_abc.png' WHERE id = {:id}").Bind(dbx.Params{"id": id}).Execute(); err != nil {
			t.Fatal(err)
		}
		want := &moderation.File{Collection: "reports", Record: id, File: "proof_abc.png"}
		if report := c.load("trail", iri).Reports[0]; !reflect.DeepEqual(report.Attachment, want) {
			t.Errorf("attachment = %+v, want %+v", report.Attachment, want)
		}
		if _, err := c.f.app.DB().NewQuery("UPDATE reports SET attachment_dropped = 1 WHERE id = {:id}").Bind(dbx.Params{"id": id}).Execute(); err != nil {
			t.Fatal(err)
		}
		if report := c.load("trail", iri).Reports[0]; report.Attachment != nil || !report.AttachmentDropped {
			t.Errorf("report = %+v, want no picture and a note that it was dropped", report)
		}
	})

	t.Run("a report without a reporter is compared like any other", func(t *testing.T) {
		trail := c.f.save("trails", map[string]any{"name": "Anonymous", "author": b.Id, "public": true, "description": "<p>before</p>"})
		c.report(c.a, "trail", trail, "other")
		if _, err := c.f.app.DB().NewQuery("UPDATE reports SET reporter = '' WHERE target_id = {:id}").
			Bind(dbx.Params{"id": trail.Id}).Execute(); err != nil {
			t.Fatal(err)
		}
		c.update(trail, map[string]any{"description": "<p>after</p>"})

		report := c.load("trail", trail.GetString("iri")).Reports[0]
		if report.Reporter != nil || !reflect.DeepEqual(changedKeys(report), []string{"description"}) {
			t.Errorf("report = reporter %v, changed %v, want no reporter and a changed description", report.Reporter, report.Changed)
		}
	})
}

func TestModerationCaseGone(t *testing.T) {
	c := newCaseWorld(t)

	trail := c.f.save("trails", map[string]any{"name": "Ridge walk", "author": c.b.Id, "public": true, "description": "<p>Steep</p>"})
	c.report(c.a, "trail", trail, "spam")
	iri := trail.GetString("iri")
	if err := c.f.app.Delete(trail); err != nil {
		t.Fatal(err)
	}

	got := c.load("trail", iri)
	if got.Exists || got.WebsiteURL != "" || got.Reports[0].Compare != "gone" || len(got.Reports[0].Changed) != 0 {
		t.Fatalf("case = exists %v, link %q, compare %q, want content that is gone", got.Exists, got.WebsiteURL, got.Reports[0].Compare)
	}
	if !strings.Contains(string(c.caseBody("trail", iri)), `"current":null`) || got.Current != nil {
		t.Error("current is not null for content that is gone")
	}
	if got.LastSaved == nil || got.LastSaved.TakenAt == "" || fieldValue(t, got.LastSaved.Fields, "name") != "Ridge walk" ||
		fieldValue(t, got.LastSaved.Fields, "description") != "Steep" {
		t.Errorf("last_saved = %+v, want the saved copy", got.LastSaved)
	}
	if got.Title != "Ridge walk" || got.Author == nil || got.Author.Handle != "@b" {
		t.Errorf("title %q, author %+v, want them from the report", got.Title, got.Author)
	}

	t.Run("every saved copy was dropped", func(t *testing.T) {
		if _, err := c.f.app.DB().NewQuery("UPDATE reports SET snapshot = NULL").Execute(); err != nil {
			t.Fatal(err)
		}
		dropped := c.load("trail", iri)
		if dropped.LastSaved != nil || dropped.Exists || dropped.Reports[0].Compare != "dropped" {
			t.Errorf("case = last_saved %v, exists %v, compare %q, want nothing saved and dropped", dropped.LastSaved, dropped.Exists, dropped.Reports[0].Compare)
		}
		if _, err := c.f.app.DB().NewQuery("UPDATE reports SET snapshot = 'null'").Execute(); err != nil {
			t.Fatal(err)
		}
		if dropped = c.load("trail", iri); dropped.LastSaved != nil || dropped.Reports[0].Compare != "dropped" {
			t.Errorf("a snapshot of null = last_saved %v, compare %q, want dropped", dropped.LastSaved, dropped.Reports[0].Compare)
		}
	})

	t.Run("a copy that was dropped while the content exists", func(t *testing.T) {
		kept := c.f.save("trails", map[string]any{"name": "Kept", "author": c.b.Id, "public": true})
		c.report(c.c, "trail", kept, "spam")
		if _, err := c.f.app.DB().NewQuery("UPDATE reports SET snapshot = NULL WHERE target_id = {:id}").
			Bind(dbx.Params{"id": kept.Id}).Execute(); err != nil {
			t.Fatal(err)
		}
		got := c.load("trail", kept.GetString("iri"))
		if !got.Exists || got.Reports[0].Compare != "dropped" || got.Title != "Kept" || got.Current == nil {
			t.Errorf("case = exists %v, compare %q, title %q, want the current content and the title taken from it",
				got.Exists, got.Reports[0].Compare, got.Title)
		}
	})

	t.Run("content from before addresses were stored is found", func(t *testing.T) {
		old := c.f.save("trails", map[string]any{"name": "Old trail", "author": c.b.Id, "public": true})
		if _, err := c.f.app.DB().NewQuery("UPDATE trails SET iri = '' WHERE id = {:id}").Bind(dbx.Params{"id": old.Id}).Execute(); err != nil {
			t.Fatal(err)
		}
		c.report(c.a, "trail", old, "spam")
		var iri string
		if err := c.f.app.DB().NewQuery("SELECT target_iri FROM reports WHERE target_id = {:id}").Bind(dbx.Params{"id": old.Id}).Row(&iri); err != nil {
			t.Fatal(err)
		}
		if want := "https://example.com/api/v1/trail/" + old.Id; iri != want {
			t.Fatalf("target_iri = %q, want %q", iri, want)
		}
		if got := c.load("trail", iri); !got.Exists || got.Reports[0].Compare != "same" {
			t.Errorf("case = exists %v, compare %q, want the content found by its computed address", got.Exists, got.Reports[0].Compare)
		}
		forged := "https://example.com/api/v1/list/" + old.Id
		if _, err := c.f.app.DB().NewQuery("UPDATE reports SET target_iri = {:iri} WHERE target_id = {:id}").
			Bind(dbx.Params{"iri": forged, "id": old.Id}).Execute(); err != nil {
			t.Fatal(err)
		}
		if got := c.load("trail", forged); got.Exists {
			t.Error("an address that is not the computed one found content")
		}
	})
}

func TestModerationCasePrivate(t *testing.T) {
	c := newCaseWorld(t)
	trail := c.f.save("trails", map[string]any{"name": "Secret by now", "author": c.b.Id, "public": true})
	c.report(c.a, "trail", trail, "spam")
	c.update(trail, map[string]any{"public": false})

	got := c.load("trail", trail.GetString("iri"))
	if !got.Exists || got.Current == nil || fieldValue(t, got.Current.Fields, "public") != false {
		t.Fatalf("case = exists %v, current %+v, want the private trail with public false", got.Exists, got.Current)
	}
	if got.Reports[0].Compare != "changed" || !reflect.DeepEqual(changedKeys(got.Reports[0]), []string{"public"}) ||
		got.Reports[0].Changed[0].Value != true {
		t.Errorf("report = %s %v, want the visibility as the only change", got.Reports[0].Compare, got.Reports[0].Changed)
	}
}

func TestModerationCaseLinks(t *testing.T) {
	c := newCaseWorld(t)
	origin := "https://example.com"
	remote := c.remoteActor("rem")

	remoteTrail := c.f.save("trails", map[string]any{"name": "Far trail", "author": remote.Id, "public": true,
		"iri": "https://remote.example/trail/1"})
	trail := c.f.save("trails", map[string]any{"name": "Near trail", "author": c.c.Id, "public": true})
	list := c.f.save("lists", map[string]any{"name": "Weekend", "author": c.b.Id, "public": true})
	remoteList := c.f.save("lists", map[string]any{"name": "Far list", "author": remote.Id, "public": true,
		"iri": "https://remote.example/list/1"})
	log := c.f.save("summit_logs", map[string]any{"trail": trail.Id, "author": c.b.Id, "text": "log"})
	comment := c.f.save("comments", map[string]any{"trail": trail.Id, "author": c.b.Id, "text": "comment"})
	remoteComment := c.f.save("comments", map[string]any{"trail": remoteTrail.Id, "author": c.b.Id, "text": "on a far trail"})

	cases := []struct {
		name, kind  string
		item        *core.Record
		website     string
		dashboardOf *core.Record
		host        string
	}{
		{"trail", "trail", trail, origin + "/trail/view/@c/" + trail.Id, c.c, "example.com"},
		{"remote trail", "trail", remoteTrail, origin + "/trail/view/@rem@remote.example/" + remoteTrail.Id, nil, "remote.example"},
		{"list", "list", list, origin + "/lists/@b/" + list.Id, c.b, "example.com"},
		{"remote list", "list", remoteList, origin + "/lists/@rem@remote.example/" + remoteList.Id, nil, "remote.example"},
		{"summit log", "summit_log", log, origin + "/trail/view/@c/" + trail.Id, c.b, "example.com"},
		{"comment", "comment", comment, origin + "/trail/view/@c/" + trail.Id + "?t=2", c.b, "example.com"},
		{"comment on a remote trail", "comment", remoteComment, origin + "/trail/view/@rem@remote.example/" + remoteTrail.Id + "?t=2", c.b, "example.com"},
		{"profile", "actor", c.b, origin + "/profile/@b", c.b, "example.com"},
		{"remote profile", "actor", remote, origin + "/profile/@rem@remote.example", nil, "remote.example"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			c.report(c.a, tc.kind, tc.item, "spam")
			got := c.load(tc.kind, hooks.ReportTargetIRI(tc.kind, tc.item))
			if got.WebsiteURL != tc.website {
				t.Errorf("website_url = %q, want %q", got.WebsiteURL, tc.website)
			}
			wantDashboard := ""
			if tc.dashboardOf != nil {
				wantDashboard = "/_/#/collections?collection=users&record=" + tc.dashboardOf.GetString("user")
			}
			if got.Author == nil || got.Author.DashboardURL != wantDashboard {
				t.Errorf("dashboard_url = %+v, want %q", got.Author, wantDashboard)
			}
			if got.Host != tc.host || got.IsLocal != (tc.host == "example.com") {
				t.Errorf("host %q, is_local %v, want %q", got.Host, got.IsLocal, tc.host)
			}
			if got.Author == nil {
				t.Fatal("the case has no author")
			}
			for _, address := range []string{got.WebsiteURL, got.Author.DashboardURL} {
				if address != "" && !strings.HasPrefix(address, "http://") && !strings.HasPrefix(address, "https://") && !strings.HasPrefix(address, "/_/") {
					t.Errorf("address %q does not start with http://, https:// or /_/", address)
				}
			}
		})
	}

	t.Run("a remote profile with a picture", func(t *testing.T) {
		got := c.load("actor", remote.GetString("iri"))
		if got.PostedImageHost != "remote.example" || got.Current == nil || len(got.Current.Photos) != 0 {
			t.Errorf("host %q, photos %+v, want the host of the picture and no stored photo", got.PostedImageHost, got.Current)
		}
		if value := fieldValue(t, got.Current.Fields, "avatar"); value != nil {
			t.Errorf("fields hold the picture as %v, want it only as a photo", value)
		}
	})

	t.Run("a local profile has its picture stored here", func(t *testing.T) {
		user, err := c.f.app.FindRecordById("users", c.b.GetString("user"))
		if err != nil {
			t.Fatal(err)
		}
		c.update(user, map[string]any{"avatar": "face_abc.png"})
		got := c.load("actor", c.b.GetString("iri"))
		want := []moderation.File{{Collection: "users", Record: user.Id, File: "face_abc.png"}}
		if !reflect.DeepEqual(got.Current.Photos, want) || got.PostedImageHost != "" {
			t.Errorf("photos %+v, host %q, want %+v and no host", got.Current.Photos, got.PostedImageHost, want)
		}
	})

	t.Run("an account without a user has no dashboard address", func(t *testing.T) {
		gone := c.f.save("trails", map[string]any{"name": "Orphan", "author": c.a.Id, "public": true})
		c.report(c.b, "trail", gone, "other")
		if _, err := c.f.app.DB().NewQuery("UPDATE activitypub_actors SET user = '' WHERE id = {:id}").Bind(dbx.Params{"id": c.a.Id}).Execute(); err != nil {
			t.Fatal(err)
		}
		if got := c.load("trail", gone.GetString("iri")); got.Author == nil || got.Author.DashboardURL != "" {
			t.Errorf("author = %+v, want no dashboard address without a user", got.Author)
		}
	})
}

// storeReport saves a report straight into the collection, with a stored
// creation time, so a test can have many reports and equal times.
func (c *caseWorld) storeReport(created string, values map[string]any) *core.Record {
	c.t.Helper()
	fields := map[string]any{"reporter": c.a.Id, "target_actor": c.b.Id, "target_kind": "trail", "target_id": "aaaaaaaaaaaaaaa",
		"category": "spam", "comment": "stored report", "status": "open"}
	for name, value := range values {
		fields[name] = value
	}
	record := c.f.save("reports", fields)
	if _, err := c.f.app.DB().NewQuery("UPDATE reports SET created = {:created} WHERE id = {:id}").
		Bind(dbx.Params{"created": created, "id": record.Id}).Execute(); err != nil {
		c.t.Fatal(err)
	}
	return record
}

func (c *caseWorld) queue(view string, offset int) moderation.QueuePage {
	c.t.Helper()
	status, body := c.moderationAPI.do(http.MethodGet, "/moderation/api/queue?view="+view+"&offset="+strconv.Itoa(offset), c.admin, nil)
	return decodeModeration[moderation.QueuePage](c.t, status, body, http.StatusOK)
}

func TestModerationQueuePaging(t *testing.T) {
	c := newCaseWorld(t)

	type row struct{ oldest, kind, iri string }
	var want []row
	for i := 0; i < 120; i++ {
		kind := "trail"
		if i%3 == 0 {
			kind = "list"
		}
		iri := fmt.Sprintf("https://example.com/api/v1/%s/t%03d", kind, i)
		created := fmt.Sprintf("2026-03-01 10:%02d:00.000Z", i/10)
		c.storeReport(created, map[string]any{"target_kind": kind, "target_iri": iri})
		want = append(want, row{strings.Replace(created, " ", "T", 1), kind, iri})
	}
	sort.Slice(want, func(i, j int) bool {
		a, b := want[i], want[j]
		if a.oldest != b.oldest {
			return a.oldest < b.oldest
		}
		if a.kind != b.kind {
			return a.kind < b.kind
		}
		return a.iri < b.iri
	})

	var seen []row
	var queries [3]int32
	counter := c.f.app.ConcurrentDB().(*dbx.DB)
	defer func() { counter.QueryLogFunc = nil }()
	for i, offset := range []int{0, 50, 100} {
		counter.QueryLogFunc = func(context.Context, time.Duration, string, *sql.Rows, error) { queries[i]++ }
		page := c.queue("open", offset)
		wantLen := map[int]int{0: 50, 50: 50, 100: 20}[offset]
		if len(page.Items) != wantLen || page.Total != 120 || page.Offset != offset || page.Limit != moderation.PageSize {
			t.Fatalf("offset %d: %d rows, total %d, offset %d, limit %d, want %d rows of 120", offset, len(page.Items), page.Total, page.Offset, page.Limit, wantLen)
		}
		for _, item := range page.Items {
			seen = append(seen, row{item.Oldest, item.Kind, item.IRI})
		}
	}
	counter.QueryLogFunc = nil
	if !reflect.DeepEqual(seen, want) {
		for i := range seen {
			if seen[i] != want[i] {
				t.Fatalf("row %d = %v, want %v: pages repeat or skip rows", i, seen[i], want[i])
			}
		}
		t.Fatalf("pages hold %d rows, want %d", len(seen), len(want))
	}
	t.Logf("queries per page: %v", queries)
	if queries[0] != queries[1] || queries[0] != queries[2] || queries[0] > 20 {
		t.Errorf("queries per page = %v, want the same small number for a page of 50 rows and of 20", queries)
	}

	if page := c.queue("open", 150); len(page.Items) != 0 || page.Total != 120 || page.Items == nil {
		t.Errorf("offset past the end = %d rows, total %d, want an empty list and total 120", len(page.Items), page.Total)
	}
	for _, offset := range []string{"-1", "abc", "1.5"} {
		if got := c.moderationAPI.status(http.MethodGet, "/moderation/api/queue?view=open&offset="+offset, c.admin, nil); got != http.StatusBadRequest {
			t.Errorf("offset %q = %d, want 400", offset, got)
		}
	}
}

func TestModerationQueueRows(t *testing.T) {
	c := newCaseWorld(t)
	b := c.b

	trail := c.f.save("trails", map[string]any{"name": "Ridge walk", "author": b.Id, "public": true})
	list := c.f.save("lists", map[string]any{"name": "Weekend", "author": b.Id, "public": true})
	log := c.f.save("summit_logs", map[string]any{"trail": trail.Id, "author": b.Id, "text": "<p>Great <b>day</b></p>"})
	long := strings.Repeat("abcdefghij", 13)
	comment := c.f.save("comments", map[string]any{"trail": trail.Id, "author": b.Id, "text": "<p>" + long + "</p>"})
	for kind, item := range map[string]*core.Record{"trail": trail, "list": list, "summit_log": log, "comment": comment, "actor": b} {
		c.report(c.a, kind, item, "spam")
	}

	open := c.queue("open", 0)
	titles := map[string]string{}
	for _, item := range open.Items {
		titles[item.Kind] = item.Title
		if !item.Exists || item.Locked || item.Author == nil || item.Author.ID != b.Id || item.ReportCount != 1 {
			t.Errorf("%s row = %+v, want an existing, unlocked row of @b with one report", item.Kind, item)
		}
	}
	profile := b.GetString("username")
	if profile == "" {
		profile = b.GetString("preferred_username")
	}
	for kind, want := range map[string]string{"trail": "Ridge walk", "list": "Weekend", "summit_log": "Great day",
		"comment": long[:120] + "…", "actor": profile} {
		if titles[kind] != want {
			t.Errorf("title of %s = %q, want %q", kind, titles[kind], want)
		}
	}

	t.Run("content that is gone", func(t *testing.T) {
		if err := c.f.app.Delete(list); err != nil {
			t.Fatal(err)
		}
		for _, item := range c.queue("open", 0).Items {
			if (item.Kind == "list") == item.Exists {
				t.Errorf("%s row exists = %v after the list was deleted", item.Kind, item.Exists)
			}
			if item.Kind == "list" && item.Title != "Weekend" {
				t.Errorf("title of the deleted list = %q, want the saved name", item.Title)
			}
		}
	})

	t.Run("a dropped copy is named from the content", func(t *testing.T) {
		if _, err := c.f.app.DB().NewQuery("UPDATE reports SET snapshot = NULL WHERE target_kind IN ('trail', 'list')").Execute(); err != nil {
			t.Fatal(err)
		}
		for _, item := range c.queue("open", 0).Items {
			switch item.Kind {
			case "trail":
				if item.Title != "Ridge walk" {
					t.Errorf("title of the trail = %q, want it taken from the trail", item.Title)
				}
			case "list":
				if item.Title != "" {
					t.Errorf("title of the deleted list = %q, want none", item.Title)
				}
			}
		}
	})

	t.Run("one open and one resolved report", func(t *testing.T) {
		mixed := c.f.save("trails", map[string]any{"name": "Mixed", "author": b.Id, "public": true})
		c.report(c.a, "trail", mixed, "spam")
		c.report(c.c, "trail", mixed, "harassment")
		if _, err := c.f.app.DB().NewQuery("UPDATE reports SET status = 'resolved', resolved_at = {:now}, action = 'dismissed' WHERE reporter = {:reporter} AND target_id = {:id}").
			Bind(dbx.Params{"now": "2026-03-02 10:00:00.000Z", "reporter": c.c.Id, "id": mixed.Id}).Execute(); err != nil {
			t.Fatal(err)
		}
		var found *moderation.QueueRow
		for _, item := range c.queue("open", 0).Items {
			if item.IRI == mixed.GetString("iri") {
				found = &item
			}
		}
		if found == nil || found.ReportCount != 1 || strings.Join(found.Categories, ",") != "spam" {
			t.Errorf("open row = %+v, want one report, spam", found)
		}
		for _, item := range c.queue("resolved", 0).Items {
			if item.IRI == mixed.GetString("iri") {
				t.Errorf("%+v is in the resolved view while a report is open", item)
			}
		}
	})

	t.Run("the resolved view", func(t *testing.T) {
		locked := c.f.save("trails", map[string]any{"name": "Locked", "author": b.Id, "public": true})
		plain := c.f.save("trails", map[string]any{"name": "Plain", "author": b.Id, "public": true})
		c.report(c.a, "trail", locked, "spam")
		c.report(c.a, "trail", plain, "spam")
		c.f.save("tombstones", map[string]any{"iri": locked.GetString("iri"), "kind": "trail", "author_iri": b.GetString("iri")})
		if _, err := moderation.ResolveOpenForTarget(c.f.app, "trail", locked.GetString("iri"), moderation.ActionTombstoned); err != nil {
			t.Fatal(err)
		}
		if _, err := moderation.ResolveOpenForTarget(c.f.app, "trail", plain.GetString("iri"), moderation.ActionDismissed); err != nil {
			t.Fatal(err)
		}
		byTitle := map[string]moderation.QueueRow{}
		for _, item := range c.queue("resolved", 0).Items {
			byTitle[item.Title] = item
		}
		if got := byTitle["Locked"]; got.Action != moderation.ActionTombstoned || !got.Locked || got.ResolvedAt == "" || !got.Exists {
			t.Errorf("locked row = %+v, want tombstoned, locked and resolved", got)
		}
		if got := byTitle["Plain"]; got.Action != moderation.ActionDismissed || got.Locked || got.ResolvedAt == "" {
			t.Errorf("plain row = %+v, want dismissed, not locked and resolved", got)
		}
	})

	t.Run("the same address under two kinds", func(t *testing.T) {
		const iri = "https://example.com/api/v1/trail/shared"
		c.storeReport("2026-03-03 10:00:00.000Z", map[string]any{"target_kind": "trail", "target_iri": iri})
		c.storeReport("2026-03-03 10:00:00.000Z", map[string]any{"target_kind": "list", "target_iri": iri})
		kinds := []string{}
		for _, item := range c.queue("open", 0).Items {
			if item.IRI == iri {
				kinds = append(kinds, item.Kind)
			}
		}
		if !reflect.DeepEqual(kinds, []string{"list", "trail"}) {
			t.Errorf("kinds = %v, want two rows, list and trail", kinds)
		}
	})

	t.Run("a report without a reporter and one without an author", func(t *testing.T) {
		const iri = "https://remote.example/trail/anonymous"
		c.storeReport("2026-03-04 10:00:00.000Z", map[string]any{"reporter": "", "target_actor": "", "target_iri": iri})
		for _, item := range c.queue("open", 0).Items {
			if item.IRI == iri {
				if item.Author != nil || item.ReportCount != 1 || item.Exists || item.Title != "" {
					t.Errorf("row = %+v, want one report, no author, no content and no title", item)
				}
				return
			}
		}
		t.Error("the report without a reporter is not in the queue")
	})
}

func TestModerationState(t *testing.T) {
	c := newCaseWorld(t)
	state := func() map[string]any {
		status, body := c.moderationAPI.do(http.MethodGet, "/moderation/api/state", c.admin, nil)
		return decodeModeration[map[string]any](t, status, body, http.StatusOK)
	}
	if got := state(); got["open_count"] != float64(0) || got["smtp_enabled"] != false {
		t.Errorf("empty state = %v, want no open cases and mail off", got)
	}

	trail := c.f.save("trails", map[string]any{"name": "One", "author": c.b.Id, "public": true})
	c.report(c.a, "trail", trail, "spam")
	c.report(c.c, "trail", trail, "other")
	list := c.f.save("lists", map[string]any{"name": "Two", "author": c.b.Id, "public": true})
	c.report(c.a, "list", list, "spam")
	c.f.app.Settings().SMTP.Enabled = true
	if got := state(); got["open_count"] != float64(2) || got["smtp_enabled"] != true {
		t.Errorf("state = %v, want two open cases and mail on", got)
	}
	c.f.app.Settings().SMTP.Enabled = false

	if _, err := moderation.ResolveOpenForTarget(c.f.app, "list", list.GetString("iri"), moderation.ActionDismissed); err != nil {
		t.Fatal(err)
	}
	if got := state(); got["open_count"] != float64(1) || got["smtp_enabled"] != false {
		t.Errorf("state = %v, want one open case and mail off", got)
	}
}
