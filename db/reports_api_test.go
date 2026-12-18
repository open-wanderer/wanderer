package main

import (
	"bytes"
	"encoding/json"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"net/textproto"
	"net/url"
	"sort"
	"strings"
	"testing"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// reportWorld is the interaction world with the reports collection in reach.
type reportWorld struct {
	*interactionWorld
}

func newReportWorld(t *testing.T) *reportWorld {
	t.Helper()
	return &reportWorld{newInteractionWorld(t)}
}

type reportFile struct {
	field, name, contentType string
	data                     []byte
}

// reportPost sends a multipart create to the reports collection through the
// real router. A nil file sends no attachment.
func (w *reportWorld) reportPost(token, query string, fields map[string]string, file *reportFile) (int, []byte) {
	w.t.Helper()
	var body bytes.Buffer
	writer := multipart.NewWriter(&body)
	names := make([]string, 0, len(fields))
	for name := range fields {
		names = append(names, name)
	}
	sort.Strings(names)
	for _, name := range names {
		if err := writer.WriteField(name, fields[name]); err != nil {
			w.t.Fatal(err)
		}
	}
	if file != nil {
		header := textproto.MIMEHeader{}
		header.Set("Content-Disposition", `form-data; name="`+file.field+`"; filename="`+file.name+`"`)
		header.Set("Content-Type", file.contentType)
		part, err := writer.CreatePart(header)
		if err != nil {
			w.t.Fatal(err)
		}
		if _, err := part.Write(file.data); err != nil {
			w.t.Fatal(err)
		}
	}
	if err := writer.Close(); err != nil {
		w.t.Fatal(err)
	}
	path := "/api/collections/reports/records"
	if query != "" {
		path += "?" + query
	}
	request := httptest.NewRequest(http.MethodPost, path, &body)
	request.Header.Set("Content-Type", writer.FormDataContentType())
	if token != "" {
		request.Header.Set("Authorization", token)
	}
	response := httptest.NewRecorder()
	w.api.mux.ServeHTTP(response, request)
	return response.Code, response.Body.Bytes()
}

func (w *reportWorld) reportRows() []*core.Record {
	w.t.Helper()
	rows, err := w.f.app.FindAllRecords("reports")
	if err != nil {
		w.t.Fatal(err)
	}
	return rows
}

func (w *reportWorld) count(query string) int {
	w.t.Helper()
	var n int
	if err := w.f.app.DB().NewQuery(query).Row(&n); err != nil {
		w.t.Fatal(err)
	}
	return n
}

// reportTrailFields is the form of a plain report of one trail.
func reportTrailFields(trail *core.Record) map[string]string {
	return map[string]string{"target_kind": "trail", "target_id": trail.Id, "category": "spam", "comment": "this is spam"}
}

func (w *reportWorld) superuserToken() string {
	w.t.Helper()
	admin := w.f.save("_superusers", map[string]any{"email": "root@example.com", "password": "test-password"})
	token, err := admin.NewAuthToken()
	if err != nil {
		w.t.Fatal(err)
	}
	return token
}

func TestReportTracer(t *testing.T) {
	w := newReportWorld(t)
	trail := w.f.save("trails", map[string]any{"name": "Ridge walk", "author": w.b.Id, "public": true,
		"description": "<p>Take the left fork.</p>"})
	if trail.GetString("iri") == "" {
		t.Fatal("the trail hook stored no iri")
	}
	w.settle()

	notifications := w.notifications(w.b)
	activities := w.count("SELECT COUNT(*) FROM activitypub_activities")
	feed := w.count("SELECT COUNT(*) FROM feed")
	mails := w.mails.Load()
	posts := w.count("SELECT COUNT(*) FROM trail_like")
	token := w.api.token(w.a)

	fields := reportTrailFields(trail)
	fields["comment"] = "  line one\r\nline two  \r\n"
	status, body := w.reportPost(token, "", fields, nil)
	if status != http.StatusOK {
		t.Fatalf("report = %d: %s", status, body)
	}

	rows := w.reportRows()
	if len(rows) != 1 {
		t.Fatalf("%d reports stored, want 1", len(rows))
	}
	row := rows[0]
	for field, want := range map[string]string{
		"reporter":     w.a.Id,
		"target_actor": w.b.Id,
		"target_kind":  "trail",
		"target_id":    trail.Id,
		"target_iri":   trail.GetString("iri"),
		"category":     "spam",
		"comment":      "line one\nline two",
		"status":       "open",
	} {
		if got := row.GetString(field); got != want {
			t.Errorf("%s = %q, want %q", field, got, want)
		}
	}
	if !row.GetDateTime("resolved_at").IsZero() {
		t.Errorf("resolved_at = %v, want empty", row.GetDateTime("resolved_at"))
	}
	var snapshot map[string]any
	if err := json.Unmarshal([]byte(row.GetString("snapshot")), &snapshot); err != nil {
		t.Fatal(err)
	}
	if snapshot["name"] != "Ridge walk" || snapshot["description"] != "<p>Take the left fork.</p>" ||
		snapshot["kind"] != "trail" || snapshot["id"] != trail.Id || snapshot["iri"] != trail.GetString("iri") ||
		snapshot["public"] != true || snapshot["version"] != float64(1) || snapshot["taken_at"] == "" {
		t.Errorf("snapshot = %v", snapshot)
	}
	author, _ := snapshot["author"].(map[string]any)
	if author["id"] != w.b.Id || author["iri"] != w.b.GetString("iri") || author["is_local"] != true ||
		!strings.HasPrefix(author["handle"].(string), "@b@") {
		t.Errorf("snapshot author = %v", author)
	}

	// The author learns nothing.
	w.settle()
	if got := w.notifications(w.b); got != notifications {
		t.Errorf("notifications of the author: %d, want %d", got, notifications)
	}
	if got := w.mails.Load(); got != mails {
		t.Errorf("mails sent: %d, want %d", got, mails)
	}
	if got := w.count("SELECT COUNT(*) FROM activitypub_activities"); got != activities {
		t.Errorf("activities: %d, want %d", got, activities)
	}
	if got := w.count("SELECT COUNT(*) FROM feed"); got != feed {
		t.Errorf("feed rows: %d, want %d", got, feed)
	}
	if got := w.count("SELECT COUNT(*) FROM trail_like"); got != posts {
		t.Errorf("trail_like rows: %d, want %d", got, posts)
	}

	t.Run("refusals store nothing", func(t *testing.T) {
		refusals := map[string]struct {
			token  string
			fields map[string]string
			code   string
		}{
			"own content": {w.api.token(w.b), reportTrailFields(trail), "own_content"},
			"anonymous":   {"", reportTrailFields(trail), ""},
			"no id": {token, map[string]string{"target_kind": "trail", "category": "spam", "comment": "x"},
				"target_unavailable"},
			"unknown id": {token, map[string]string{"target_kind": "trail", "target_id": "aaaaaaaaaaaaaaa",
				"category": "spam", "comment": "x"}, "target_unavailable"},
			"kind outside the five": {token, map[string]string{"target_kind": "waypoint", "target_id": trail.Id,
				"category": "spam", "comment": "x"}, "target_unavailable"},
			"id of another kind": {token, map[string]string{"target_kind": "list", "target_id": trail.Id,
				"category": "spam", "comment": "x"}, "target_unavailable"},
			"no category": {token, map[string]string{"target_kind": "trail", "target_id": trail.Id,
				"comment": "x"}, ""},
			"category outside the five": {token, map[string]string{"target_kind": "trail", "target_id": trail.Id,
				"category": "rude", "comment": "x"}, ""},
			"no comment": {token, map[string]string{"target_kind": "trail", "target_id": trail.Id,
				"category": "other"}, ""},
		}
		for name, refusal := range refusals {
			status, body := w.reportPost(refusal.token, "", refusal.fields, nil)
			if status != http.StatusBadRequest {
				t.Errorf("%s: status %d, want 400: %s", name, status, body)
			}
			if refusal.code != "" {
				var answer struct {
					Data map[string]struct {
						Code string `json:"code"`
					} `json:"data"`
				}
				if err := json.Unmarshal(body, &answer); err != nil {
					t.Fatal(err)
				}
				if answer.Data["report"].Code != refusal.code {
					t.Errorf("%s: code %q, want %q: %s", name, answer.Data["report"].Code, refusal.code, body)
				}
			}
		}
		if got := len(w.reportRows()); got != 1 {
			t.Errorf("%d reports stored after the refusals, want 1", got)
		}
	})

	t.Run("a private trail of another user is not available", func(t *testing.T) {
		private := w.f.save("trails", map[string]any{"name": "Hidden", "author": w.c.Id, "public": false})
		fields := reportTrailFields(private)
		fields["category"] = "other"
		status, body := w.reportPost(token, "", fields, nil)
		if status != http.StatusBadRequest || !strings.Contains(string(body), "target_unavailable") {
			t.Errorf("status %d: %s", status, body)
		}
		if got := len(w.reportRows()); got != 1 {
			t.Errorf("%d reports stored, want 1", got)
		}
	})

	t.Run("a trail without an address gets this server's address", func(t *testing.T) {
		bare := w.f.save("trails", map[string]any{"name": "Bare", "author": w.b.Id, "public": true})
		bare.Set("iri", "")
		if err := w.f.app.UnsafeWithoutHooks().SaveNoValidate(bare); err != nil {
			t.Fatal(err)
		}
		fields := reportTrailFields(bare)
		fields["category"] = "illegal"
		status, body := w.reportPost(token, "", fields, nil)
		if status != http.StatusOK {
			t.Fatalf("report = %d: %s", status, body)
		}
		want := "https://example.com/api/v1/trail/" + bare.Id
		rows, err := w.f.app.FindRecordsByFilter("reports", "target_id = {:id}", "", 1, 0, dbx.Params{"id": bare.Id})
		if err != nil || len(rows) != 1 {
			t.Fatalf("rows %v, %v", rows, err)
		}
		if got := rows[0].GetString("target_iri"); got != want {
			t.Errorf("target_iri = %q, want %q", got, want)
		}
		var snapshot map[string]any
		if err := json.Unmarshal([]byte(rows[0].GetString("snapshot")), &snapshot); err != nil {
			t.Fatal(err)
		}
		if snapshot["iri"] != want {
			t.Errorf("snapshot iri = %v, want %q", snapshot["iri"], want)
		}
	})

	t.Run("a link share is forwarded to the view rule", func(t *testing.T) {
		query := url.Values{"share": {"nothing"}}.Encode()
		fields := reportTrailFields(trail)
		fields["category"] = "harassment"
		if status, body := w.reportPost(token, query, fields, nil); status != http.StatusOK {
			t.Errorf("report with a share parameter = %d: %s", status, body)
		}
	})
}

func TestReportServerFieldsRefused(t *testing.T) {
	w := newReportWorld(t)
	trail := w.f.save("trails", map[string]any{"name": "Ridge walk", "author": w.b.Id, "public": true})
	token := w.api.token(w.a)

	for field, value := range map[string]string{
		"snapshot":     `{"name":"forged"}`,
		"status":       "resolved",
		"resolved_at":  "2026-01-01 00:00:00.000Z",
		"reporter":     w.c.Id,
		"target_iri":   "https://example.com/forged",
		"target_actor": w.c.Id,

		"action":             "dismissed",
		"notified_at":        "2026-01-01 00:00:00.000Z",
		"attachment_dropped": "true",
	} {
		fields := reportTrailFields(trail)
		fields[field] = value
		status, body := w.reportPost(token, "", fields, nil)
		if status != http.StatusBadRequest {
			t.Errorf("%s by name: status %d, want 400: %s", field, status, body)
			continue
		}
		var answer struct {
			Data map[string]any `json:"data"`
		}
		if err := json.Unmarshal(body, &answer); err != nil {
			t.Fatal(err)
		}
		if len(answer.Data) != 0 {
			t.Errorf("%s by name: data = %v, want empty", field, answer.Data)
		}
	}
	if got := len(w.reportRows()); got != 0 {
		t.Fatalf("%d reports stored by plain name, want 0", got)
	}

	// The collection hides source, uri and forwarded_to, so a client's value
	// is dropped instead of refused. Field modifiers are not matched by the
	// rule either, so the hook has to win.
	for field, value := range map[string]string{
		"status+":       "resolved",
		"+status":       "resolved",
		"reporter+":     w.c.Id,
		"+reporter":     w.c.Id,
		"target_actor+": w.c.Id,
		"+target_actor": w.c.Id,
		"snapshot+":     `{"name":"forged"}`,
		"resolved_at+":  "2026-01-01 00:00:00.000Z",

		"action+":      "dismissed",
		"+action":      "dismissed",
		"notified_at+": "2026-01-01 00:00:00.000Z",
		"+notified_at": "2026-01-01 00:00:00.000Z",

		"source":        "server",
		"uri":           "https://remote.example/flags/1",
		"forwarded_to":  "remote.example",
		"source+":       "server",
		"+source":       "server",
		"uri+":          "https://remote.example/flags/1",
		"+uri":          "https://remote.example/flags/1",
		"forwarded_to+": "remote.example",
		"+forwarded_to": "remote.example",
	} {
		fields := reportTrailFields(trail)
		fields[field] = value
		status, body := w.reportPost(token, "", fields, nil)
		if status == http.StatusBadRequest {
			continue
		}
		if status != http.StatusOK {
			t.Errorf("%s: status %d: %s", field, status, body)
			continue
		}
		rows := w.reportRows()
		row := rows[len(rows)-1]
		if row.GetString("status") != "open" || row.GetString("reporter") != w.a.Id || row.GetString("target_actor") != w.b.Id ||
			!row.GetDateTime("resolved_at").IsZero() || !strings.Contains(row.GetString("snapshot"), `"name":"Ridge walk"`) {
			t.Errorf("%s: stored status %q, reporter %q, target_actor %q, resolved_at %v, snapshot %s", field, row.GetString("status"),
				row.GetString("reporter"), row.GetString("target_actor"), row.GetDateTime("resolved_at"), row.GetString("snapshot"))
		}
		if row.GetString("action") != "" || !row.GetDateTime("notified_at").IsZero() || row.GetBool("attachment_dropped") {
			t.Errorf("%s: stored action %q, notified_at %v, attachment_dropped %v", field, row.GetString("action"),
				row.GetDateTime("notified_at"), row.GetBool("attachment_dropped"))
		}
		if row.GetString("source") != "local" || row.GetString("uri") != "" || row.GetString("forwarded_to") != "" {
			t.Errorf("%s: stored source %q, uri %q, forwarded_to %q", field, row.GetString("source"), row.GetString("uri"),
				row.GetString("forwarded_to"))
		}
		if err := w.f.app.Delete(row); err != nil {
			t.Fatal(err)
		}
	}
}

func TestReportLocalCommentRules(t *testing.T) {
	w := newReportWorld(t)
	token := w.api.token(w.a)

	for name, test := range map[string]struct {
		comment string
		status  int
		code    string
	}{
		"empty":                {"", http.StatusBadRequest, "validation_required"},
		"only whitespace":      {" \r\n ", http.StatusBadRequest, "validation_required"},
		"1001 characters":      {strings.Repeat("x", 1001), http.StatusBadRequest, "validation_max_text_constraint"},
		"1000 characters":      {strings.Repeat("x", 1000), http.StatusOK, ""},
		"1000 wide characters": {strings.Repeat("\u00e4", 1000), http.StatusOK, ""},
	} {
		trail := w.f.save("trails", map[string]any{"name": name, "author": w.b.Id, "public": true})
		fields := reportTrailFields(trail)
		fields["comment"] = test.comment
		status, body := w.reportPost(token, "", fields, nil)
		if status != test.status {
			t.Errorf("%s: status %d, want %d: %s", name, status, test.status, body)
			continue
		}
		if test.code == "" {
			continue
		}
		var answer struct {
			Data map[string]struct {
				Code string `json:"code"`
			} `json:"data"`
		}
		if err := json.Unmarshal(body, &answer); err != nil {
			t.Fatal(err)
		}
		if answer.Data["comment"].Code != test.code {
			t.Errorf("%s: code %q, want %q: %s", name, answer.Data["comment"].Code, test.code, body)
		}
	}
}

func TestReportResponseHidesRecord(t *testing.T) {
	w := newReportWorld(t)
	trail := w.f.save("trails", map[string]any{"name": "Ridge walk", "author": w.b.Id, "public": true})
	token := w.api.token(w.a)

	fields := reportTrailFields(trail)
	fields["forward"] = "true"
	status, body := w.reportPost(token, "", fields, nil)
	if status != http.StatusOK {
		t.Fatalf("report = %d: %s", status, body)
	}
	var created map[string]any
	if err := json.Unmarshal(body, &created); err != nil {
		t.Fatal(err)
	}
	keys := make([]string, 0, len(created))
	for key := range created {
		keys = append(keys, key)
	}
	sort.Strings(keys)
	if got := strings.Join(keys, ","); got != "collectionId,collectionName,created,id" {
		t.Errorf("create response keys = %s", got)
	}

	id := created["id"].(string)
	path := "/api/collections/reports/records/" + id
	before := w.reportRows()[0].PublicExport()

	superuser := w.superuserToken()
	status, body = w.api.do(http.MethodGet, path, superuser, nil)
	if status != http.StatusOK {
		t.Fatalf("superuser GET = %d: %s", status, body)
	}
	var full map[string]any
	if err := json.Unmarshal(body, &full); err != nil {
		t.Fatal(err)
	}
	for _, field := range []string{"reporter", "target_actor", "target_kind", "target_id", "target_iri", "category",
		"comment", "attachment", "snapshot", "status", "resolved_at", "created", "action", "notified_at",
		"attachment_dropped"} {
		if _, ok := full[field]; !ok {
			t.Errorf("superuser read lacks %s", field)
		}
	}
	snapshot, _ := full["snapshot"].(map[string]any)
	if snapshot["name"] != "Ridge walk" {
		t.Errorf("snapshot read by the superuser = %v", full["snapshot"])
	}

	for name, actor := range map[string]*core.Record{"a": w.a, "b": w.b, "anonymous": nil} {
		viewer := w.api.token(actor)
		for _, request := range []struct{ method, path string }{
			{http.MethodGet, path},
			{http.MethodGet, "/api/collections/reports/records"},
			{http.MethodPatch, path},
			{http.MethodDelete, path},
		} {
			var payload any
			if request.method == http.MethodPatch {
				payload = map[string]string{"status": "resolved"}
			}
			if got := w.api.status(request.method, request.path, viewer, payload); got != http.StatusForbidden {
				t.Errorf("%s %s as %s = %d, want 403", request.method, request.path, name, got)
			}
		}
	}

	rows := w.reportRows()
	if len(rows) != 1 {
		t.Fatalf("%d reports, want 1", len(rows))
	}
	afterJSON, _ := json.Marshal(rows[0].PublicExport())
	beforeJSON, _ := json.Marshal(before)
	if !bytes.Equal(beforeJSON, afterJSON) {
		t.Errorf("the report changed:\n%s\n%s", beforeJSON, afterJSON)
	}

	t.Run("a field added later stays hidden", func(t *testing.T) {
		reports, err := w.f.app.FindCollectionByNameOrId("reports")
		if err != nil {
			t.Fatal(err)
		}
		reports.Fields.Add(&core.TextField{Name: "added_later"})
		if err := w.f.app.Save(reports); err != nil {
			t.Fatal(err)
		}
		other := w.f.save("trails", map[string]any{"name": "Other walk", "author": w.b.Id, "public": true})
		status, body := w.reportPost(token, "", reportTrailFields(other), nil)
		if status != http.StatusOK {
			t.Fatalf("report = %d: %s", status, body)
		}
		var answer map[string]any
		if err := json.Unmarshal(body, &answer); err != nil {
			t.Fatal(err)
		}
		if _, leaked := answer["added_later"]; leaked || len(answer) != 4 {
			t.Errorf("create response = %v, want only id, created, collectionId and collectionName", answer)
		}
	})
}
