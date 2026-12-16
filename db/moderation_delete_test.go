package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"regexp"
	"slices"
	"sort"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"pocketbase/federation"
	"pocketbase/hooks"
	"pocketbase/moderation"
	"pocketbase/routes"

	"github.com/meilisearch/meilisearch-go"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase"
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
)

// requestLog keeps what a stand-in server received, one line per request.
type requestLog struct {
	mu    sync.Mutex
	lines []string
}

func (l *requestLog) add(line string) {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.lines = append(l.lines, line)
}

func (l *requestLog) reset() {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.lines = nil
}

func (l *requestLog) all() []string {
	l.mu.Lock()
	defer l.mu.Unlock()
	return slices.Clone(l.lines)
}

// deliverySink is the log of the world that acts right now. The delivery
// client is shared by every app of the process, so worlds that act one after
// the other take turns with activate.
var deliverySink atomic.Pointer[requestLog]

type deliveryTransport struct{}

func (deliveryTransport) RoundTrip(r *http.Request) (*http.Response, error) {
	body, _ := io.ReadAll(r.Body)
	if log := deliverySink.Load(); log != nil {
		log.add(r.Method + " " + r.URL.String() + " " + string(body))
	}
	return &http.Response{StatusCode: http.StatusAccepted, Body: io.NopCloser(strings.NewReader("")),
		Header: http.Header{}, Request: r}, nil
}

// deleteWorld is an app on the real schema with every event hook bound, the
// records API and the review routes served, and everything that leaves the
// process recorded: deliveries to other servers, requests of the search index
// and mails.
type deleteWorld struct {
	t          *testing.T
	f          *recordHooksFixture
	mux        http.Handler
	admin      string
	search     *requestLog
	deliveries *requestLog
	mails      atomic.Int32
}

func newDeleteWorld(t *testing.T) *deleteWorld {
	t.Helper()
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", "fde406459dc1f6ca6f348e1f44a9a2af")
	w := &deleteWorld{t: t, f: newRecordHooksFixture(t), search: &requestLog{}, deliveries: &requestLog{}}

	t.Cleanup(federation.SetDeliveryClientForTesting(&http.Client{Transport: deliveryTransport{}}))
	w.activate()
	server := httptest.NewServer(http.HandlerFunc(func(rw http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		if r.Method != http.MethodGet {
			w.search.add(r.Method + " " + r.URL.Path + " " + string(body))
		}
		rw.Header().Set("Content-Type", "application/json")
		if r.Method == http.MethodGet {
			rw.Write([]byte(`{"uid":1,"status":"succeeded"}`))
			return
		}
		rw.WriteHeader(http.StatusAccepted)
		rw.Write([]byte(`{"taskUid":1,"status":"enqueued"}`))
	}))
	t.Cleanup(server.Close)
	setupEventHandlers(&pocketbase.PocketBase{App: w.f.app}, meilisearch.New(server.URL))
	t.Cleanup(func() { w.settle() })
	w.f.app.OnMailerSend().BindFunc(func(e *core.MailerEvent) error {
		w.mails.Add(1)
		return nil
	})

	router, err := apis.NewRouter(w.f.app)
	if err != nil {
		t.Fatal(err)
	}
	routes.RegisterModeration(&core.ServeEvent{App: w.f.app, Router: router})
	if w.mux, err = router.BuildMux(); err != nil {
		t.Fatal(err)
	}

	admin := w.f.save("_superusers", map[string]any{"email": "root@example.com", "password": "test-password"})
	if w.admin, err = admin.NewAuthToken(); err != nil {
		t.Fatal(err)
	}
	return w
}

// activate records the deliveries of everything that happens in this world
// from now on. Deliveries still running belong to the world that was active.
func (w *deleteWorld) activate() {
	w.settle()
	deliverySink.Store(w.deliveries)
}

func (w *deleteWorld) settle() {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if err := federation.WaitForDeliveries(ctx); err != nil {
		w.t.Error(err)
	}
}

// localAccount creates a user through the user hook, so it has a real actor
// with keys, an inbox and a settings row.
func (w *deleteWorld) localAccount(name string) *core.Record {
	w.t.Helper()
	user := w.f.save("users", map[string]any{"email": name + "@example.com", "username": name,
		"password": "test-password", "verified": true})
	actor, err := w.f.app.FindFirstRecordByData("activitypub_actors", "user", user.Id)
	if err != nil {
		w.t.Fatal(err)
	}
	return actor
}

func (w *deleteWorld) remoteActor(name, host string) *core.Record {
	w.t.Helper()
	return w.f.save("activitypub_actors", map[string]any{"preferred_username": name, "username": name,
		"domain": host, "iri": "https://" + host + "/users/" + name, "is_local": false,
		"inbox": "https://" + host + "/users/" + name + "/inbox", "public_key": "KEY"})
}

func (w *deleteWorld) follow(follower, followee *core.Record) {
	w.t.Helper()
	w.f.save("follows", map[string]any{"follower": follower.Id, "followee": followee.Id, "status": "accepted"})
}

// peerInstance makes another server an accepted peer of this one.
func (w *deleteWorld) peerInstance(host string) {
	w.t.Helper()
	local := w.f.save("activitypub_actors", map[string]any{"preferred_username": "instance", "is_local": true,
		"actor_type": "instance", "iri": "https://example.com/api/v1/activitypub/instance",
		"inbox": "https://example.com/api/v1/activitypub/instance/inbox"})
	peer := w.f.save("activitypub_actors", map[string]any{"preferred_username": "instance", "domain": host,
		"is_local": false, "actor_type": "instance", "iri": "https://" + host + "/actor", "inbox": "https://" + host + "/inbox"})
	w.follow(peer, local)
}

func (w *deleteWorld) token(actor *core.Record) string {
	w.t.Helper()
	user, err := w.f.app.FindRecordById("users", actor.GetString("user"))
	if err != nil {
		w.t.Fatal(err)
	}
	token, err := user.NewAuthToken()
	if err != nil {
		w.t.Fatal(err)
	}
	return token
}

// call sends one request and does not use the test, so goroutines can use it.
func (w *deleteWorld) call(method, path, token string, body any) (int, []byte) {
	var payload []byte
	if body != nil {
		payload, _ = json.Marshal(body)
	}
	request := httptest.NewRequest(method, path, bytes.NewReader(payload))
	if body != nil {
		request.Header.Set("Content-Type", "application/json")
	}
	if token != "" {
		request.Header.Set("Authorization", token)
	}
	response := httptest.NewRecorder()
	w.mux.ServeHTTP(response, request)
	return response.Code, response.Body.Bytes()
}

type deleteAnswer struct {
	Outcome  string             `json:"outcome"`
	Resolved int64              `json:"resolved"`
	Code     string             `json:"code"`
	Impact   *moderation.Impact `json:"impact"`
}

// moderate asks the review page to delete an object.
func (w *deleteWorld) moderate(kind string, target *core.Record, expected *moderation.Impact) (int, deleteAnswer) {
	status, raw := w.call(http.MethodPost, "/moderation/api/delete", w.admin, map[string]any{
		"kind": kind, "iri": hooks.ReportTargetIRI(kind, target), "expected": expected})
	var answer deleteAnswer
	json.Unmarshal(raw, &answer)
	return status, answer
}

// comment stores a comment with the address a comment made through the API gets.
func (w *deleteWorld) comment(trail, author *core.Record, text string) *core.Record {
	w.t.Helper()
	id := core.GenerateDefaultRandomId()
	return w.f.save("comments", map[string]any{"id": id, "trail": trail.Id, "author": author.Id, "text": text,
		"iri": "https://example.com/api/v1/comment/" + id})
}

// report stores an open report of an object by a reporter.
func (w *deleteWorld) report(kind string, target, reporter *core.Record, category string) *core.Record {
	w.t.Helper()
	values := map[string]any{"target_kind": kind, "target_id": target.Id, "target_iri": hooks.ReportTargetIRI(kind, target),
		"category": category, "comment": "reported", "status": "open", "reporter": reporter.Id}
	if author := target.GetString("author"); author != "" {
		values["target_actor"] = author
	}
	return w.f.save("reports", values)
}

func (w *deleteWorld) reportState(report *core.Record) (status, action string) {
	w.t.Helper()
	stored, err := w.f.app.FindRecordById("reports", report.Id)
	if err != nil {
		w.t.Fatal(err)
	}
	return stored.GetString("status"), stored.GetString("action")
}

func (w *deleteWorld) exists(collection string, record *core.Record) bool {
	w.t.Helper()
	_, err := w.f.app.FindRecordById(collection, record.Id)
	return err == nil
}

func (w *deleteWorld) count(query string, params ...dbx.Params) int {
	w.t.Helper()
	q := w.f.app.DB().NewQuery(query)
	if len(params) > 0 {
		q.Bind(params[0])
	}
	var n int
	if err := q.Row(&n); err != nil {
		w.t.Fatal(err)
	}
	return n
}

var (
	storedIDPattern = regexp.MustCompile(`\b[a-z0-9]{15}\b`)
	timePattern     = regexp.MustCompile(`\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:\d{2})?|\b1\d{9}\b`)
)

// normalized hides what differs between two runs of the same story: stored
// ids and times.
func normalized(s string) string {
	return storedIDPattern.ReplaceAllString(timePattern.ReplaceAllString(s, "TIME"), "ID")
}

func normalizedLines(lines []string) []string {
	out := make([]string, len(lines))
	for i, line := range lines {
		out[i] = normalized(line)
	}
	sort.Strings(out)
	return out
}

// dump lists the rows of a table as sorted lines of column values.
func (w *deleteWorld) dump(table string) []string {
	w.t.Helper()
	var rows []dbx.NullStringMap
	if err := w.f.app.DB().NewQuery("SELECT * FROM " + table).All(&rows); err != nil {
		w.t.Fatal(err)
	}
	lines := make([]string, 0, len(rows))
	for _, row := range rows {
		keys := make([]string, 0, len(row))
		for key := range row {
			if key != "id" && key != "created" && key != "updated" {
				keys = append(keys, key)
			}
		}
		sort.Strings(keys)
		var line []string
		for _, key := range keys {
			line = append(line, key+"="+row[key].String)
		}
		lines = append(lines, normalized(strings.Join(line, " | ")))
	}
	sort.Strings(lines)
	return lines
}

func sameLines(t *testing.T, label string, author, moderator []string) {
	t.Helper()
	if slices.Equal(author, moderator) {
		return
	}
	t.Errorf("%s differ between the author's delete and the moderator's:\nauthor (%d):\n  %s\nmoderator (%d):\n  %s",
		label, len(author), strings.Join(author, "\n  "), len(moderator), strings.Join(moderator, "\n  "))
}

// parityStory is the content one world holds for the comparison. Each object
// is deleted in at most one scenario, so a pair of worlds serves them all.
type parityStory struct {
	*deleteWorld
	alice, bob                                  *core.Record
	publicTrail, sharedTrail, listTrail         *core.Record
	list, remoteTrail, remoteComment, summit    *core.Record
	remoteFollower, shareRecipient, remoteOwner *core.Record
}

func newParityStory(t *testing.T) *parityStory {
	t.Helper()
	w := newDeleteWorld(t)
	s := &parityStory{deleteWorld: w}
	s.alice, s.bob = w.localAccount("alice"), w.localAccount("bob")
	s.remoteFollower = w.remoteActor("follower", "follower.example")
	s.shareRecipient = w.remoteActor("recipient", "recipient.example")
	s.remoteOwner = w.remoteActor("owner", "owner.example")
	w.follow(s.remoteFollower, s.alice)
	w.peerInstance("peer.example")

	s.publicTrail = w.f.save("trails", map[string]any{"name": "Public trail", "author": s.alice.Id, "public": true})
	s.sharedTrail = w.f.save("trails", map[string]any{"name": "Shared trail", "author": s.alice.Id, "public": false})
	w.f.save("trail_share", map[string]any{"trail": s.sharedTrail.Id, "actor": s.shareRecipient.Id, "permission": "view"})
	s.listTrail = w.f.save("trails", map[string]any{"name": "Listed trail", "author": s.alice.Id, "public": true})
	s.list = w.f.save("lists", map[string]any{"name": "A list", "author": s.alice.Id, "public": true,
		"trails": []string{s.listTrail.Id}})
	s.summit = w.f.save("summit_logs", map[string]any{"trail": s.listTrail.Id, "author": s.alice.Id, "text": "Reached it"})
	s.remoteTrail = w.f.save("trails", map[string]any{"name": "Remote trail", "author": s.remoteOwner.Id, "public": true,
		"iri": "https://owner.example/api/v1/trail/remote"})
	s.remoteComment = w.comment(s.remoteTrail, s.bob, "Nice")

	w.settle()
	w.search.reset()
	w.deliveries.reset()
	return s
}

// parityTargets are the objects of a story with the records API collection
// that holds them, and who owns them.
func (s *parityStory) parityTargets() map[string]struct {
	kind, collection string
	record, owner    *core.Record
} {
	type target = struct {
		kind, collection string
		record, owner    *core.Record
	}
	return map[string]target{
		"public trail":                      {"trail", "trails", s.publicTrail, s.alice},
		"trail shared with one remote user": {"trail", "trails", s.sharedTrail, s.alice},
		"list":                              {"list", "lists", s.list, s.alice},
		"comment on a remote trail":         {"comment", "comments", s.remoteComment, s.bob},
		"summit log":                        {"summit_log", "summit_logs", s.summit, s.alice},
	}
}

func (s *parityStory) state() map[string][]string {
	s.settle()
	return map[string][]string{
		"deliveries":    normalizedLines(s.deliveries.all()),
		"search calls":  normalizedLines(s.search.all()),
		"activities":    s.dump("activitypub_activities"),
		"feed":          s.dump("feed"),
		"notifications": s.dump("notifications"),
		"trails":        s.dump("trails"),
		"lists":         s.dump("lists"),
		"comments":      s.dump("comments"),
		"summit logs":   s.dump("summit_logs"),
		"shares":        s.dump("trail_share"),
	}
}

// Deleting reported content from its case does what its author's delete does:
// the same messages to the same servers, the same search calls, activities,
// feed rows and notifications.
func TestModerationDeleteParity(t *testing.T) {
	byAuthor, byModerator := newParityStory(t), newParityStory(t)
	reporter := byModerator.localAccount("carol")
	byAuthor.localAccount("carol")

	for name, authored := range byAuthor.parityTargets() {
		t.Run(name, func(t *testing.T) {
			moderated := byModerator.parityTargets()[name]
			byModerator.report(moderated.kind, moderated.record, reporter, "spam")

			byAuthor.deliveries.reset()
			byAuthor.search.reset()
			byModerator.deliveries.reset()
			byModerator.search.reset()

			byAuthor.activate()
			status, raw := byAuthor.call(http.MethodDelete, "/api/collections/"+authored.collection+"/records/"+authored.record.Id,
				byAuthor.token(authored.owner), nil)
			if status != http.StatusNoContent {
				t.Fatalf("author's delete = %d, want 204: %s", status, raw)
			}
			byModerator.activate()
			status, answer := byModerator.moderate(moderated.kind, moderated.record, nil)
			if status != http.StatusOK || answer.Outcome != moderation.OutcomeDeleted || answer.Resolved != 1 {
				t.Fatalf("moderator's delete = %d %+v, want 200 deleted with one report closed", status, answer)
			}

			moderator := byModerator.state()
			author := byAuthor.state()
			if len(author["deliveries"]) == 0 {
				t.Fatalf("the author's delete sent nothing, so the comparison proves nothing")
			}
			for _, label := range []string{"deliveries", "search calls", "activities", "feed", "notifications",
				"trails", "lists", "comments", "summit logs", "shares"} {
				sameLines(t, label, author[label], moderator[label])
			}
			if byModerator.mails.Load() != byAuthor.mails.Load() {
				t.Errorf("mails = %d, want %d as after the author's delete", byModerator.mails.Load(), byAuthor.mails.Load())
			}
		})
	}
}

func (w *deleteWorld) deliveredTo(inbox string) []string {
	var bodies []string
	for _, line := range w.deliveries.all() {
		if strings.HasPrefix(line, "POST "+inbox+" ") {
			bodies = append(bodies, strings.TrimPrefix(line, "POST "+inbox+" "))
		}
	}
	return bodies
}

// A trail with a comment and a summit log is deleted: the reports on all
// three are closed with one time, a report on a comment elsewhere stays open.
func TestModerationDeleteClosesReports(t *testing.T) {
	w := newDeleteWorld(t)
	alice, bob, carol := w.localAccount("alice"), w.localAccount("bob"), w.localAccount("carol")
	trail := w.f.save("trails", map[string]any{"name": "Trail", "author": alice.Id, "public": true})
	other := w.f.save("trails", map[string]any{"name": "Other", "author": bob.Id, "public": true})
	comment := w.comment(trail, bob, "A comment")
	log := w.f.save("summit_logs", map[string]any{"trail": trail.Id, "author": carol.Id, "text": "A log"})
	elsewhere := w.comment(other, alice, "Elsewhere")
	// Content from before addresses were stored has none; its reports carry
	// the address this server computes.
	if _, err := w.f.app.DB().NewQuery("UPDATE summit_logs SET iri = '' WHERE id = {:id}").Bind(dbx.Params{"id": log.Id}).Execute(); err != nil {
		t.Fatal(err)
	}
	log, err := w.f.app.FindRecordById("summit_logs", log.Id)
	if err != nil {
		t.Fatal(err)
	}

	onTrail := w.report("trail", trail, bob, "spam")
	onComment := w.report("comment", comment, carol, "harassment")
	onLog := w.report("summit_log", log, bob, "other")
	onElsewhere := w.report("comment", elsewhere, carol, "spam")
	if !strings.Contains(onLog.GetString("target_iri"), "/api/v1/summit-log/"+log.Id) {
		t.Fatalf("report of the log names %q, want the computed address", onLog.GetString("target_iri"))
	}

	status, answer := w.moderate("trail", trail, nil)
	if status != http.StatusOK || answer.Outcome != moderation.OutcomeDeleted || answer.Resolved != 3 {
		t.Fatalf("delete = %d %+v, want deleted with 3 reports closed", status, answer)
	}
	var closedAt []string
	for name, report := range map[string]*core.Record{"trail": onTrail, "comment": onComment, "log": onLog} {
		stored, err := w.f.app.FindRecordById("reports", report.Id)
		if err != nil {
			t.Fatal(err)
		}
		if stored.GetString("status") != "resolved" || stored.GetString("action") != "deleted" {
			t.Errorf("report on the %s = %s/%s, want resolved/deleted", name, stored.GetString("status"), stored.GetString("action"))
		}
		closedAt = append(closedAt, stored.GetString("resolved_at"))
	}
	if closedAt[0] == "" || closedAt[0] != closedAt[1] || closedAt[1] != closedAt[2] {
		t.Errorf("resolved_at = %v, want one time for all three", closedAt)
	}
	if status, action := w.reportState(onElsewhere); status != "open" || action != "" {
		t.Errorf("report on the comment elsewhere = %s/%s, want it left open", status, action)
	}
	if w.exists("comments", comment) || w.exists("summit_logs", log) || w.exists("trails", trail) {
		t.Error("the trail, its comment or its summit log is still stored")
	}
}

// Deleting twice, or after the author deleted, is not an error and closes
// what is still open.
func TestModerationDeleteAgain(t *testing.T) {
	w := newDeleteWorld(t)
	alice, bob := w.localAccount("alice"), w.localAccount("bob")

	t.Run("second request", func(t *testing.T) {
		trail := w.f.save("trails", map[string]any{"name": "Twice", "author": alice.Id, "public": true})
		w.report("trail", trail, bob, "spam")
		status, first := w.moderate("trail", trail, nil)
		if status != http.StatusOK || first.Outcome != moderation.OutcomeDeleted || first.Resolved != 1 {
			t.Fatalf("first = %d %+v, want deleted with 1 closed", status, first)
		}
		status, second := w.moderate("trail", trail, nil)
		if status != http.StatusOK || second.Outcome != moderation.OutcomeAlreadyDeleted || second.Resolved != 0 {
			t.Errorf("second = %d %+v, want already_deleted with 0 closed", status, second)
		}
	})

	t.Run("the author deleted first", func(t *testing.T) {
		trail := w.f.save("trails", map[string]any{"name": "Gone", "author": alice.Id, "public": true})
		report := w.report("trail", trail, bob, "spam")
		if status, _ := w.call(http.MethodDelete, "/api/collections/trails/records/"+trail.Id, w.token(alice), nil); status != http.StatusNoContent {
			t.Fatalf("author's delete = %d", status)
		}
		if status, action := w.reportState(report); status != "open" || action != "" {
			t.Fatalf("report after the author's delete = %s/%s, want it open", status, action)
		}
		status, answer := w.moderate("trail", trail, nil)
		if status != http.StatusOK || answer.Outcome != moderation.OutcomeAlreadyDeleted || answer.Resolved != 1 {
			t.Errorf("delete = %d %+v, want already_deleted with 1 closed", status, answer)
		}
		if status, action := w.reportState(report); status != "resolved" || action != "deleted" {
			t.Errorf("report = %s/%s, want resolved/deleted", status, action)
		}
	})

	t.Run("nothing is reported", func(t *testing.T) {
		trail := w.f.save("trails", map[string]any{"name": "Unreported", "author": alice.Id, "public": true})
		if status, _ := w.moderate("trail", trail, nil); status != http.StatusNotFound {
			t.Errorf("delete without a report = %d, want 404", status)
		}
		if !w.exists("trails", trail) {
			t.Error("the trail is gone")
		}
	})

	t.Run("refused requests", func(t *testing.T) {
		trail := w.f.save("trails", map[string]any{"name": "Kept", "author": alice.Id, "public": true})
		w.report("trail", trail, bob, "spam")
		profile := w.report("actor", alice, bob, "spam")
		for name, body := range map[string]map[string]any{
			"profile":      {"kind": "actor", "iri": profile.GetString("target_iri")},
			"unknown kind": {"kind": "waypoint", "iri": "x"},
			"no address":   {"kind": "trail", "iri": ""},
		} {
			if status, _ := w.call(http.MethodPost, "/moderation/api/delete", w.admin, body); status != http.StatusBadRequest {
				t.Errorf("%s = %d, want 400", name, status)
			}
		}
		if status, _ := w.call(http.MethodGet, "/moderation/api/impact?kind=actor&iri=x", w.admin, nil); status != http.StatusBadRequest {
			t.Errorf("impact of a profile = %d, want 400", status)
		}
		if !w.exists("trails", trail) || !w.exists("activitypub_actors", alice) {
			t.Error("a refused request deleted something")
		}
	})
}

// Eight moderators press delete at once: one deletes, the others find it gone,
// and every recipient gets one Delete.
func TestModerationDeleteParallel(t *testing.T) {
	s := newParityStory(t)
	s.report("trail", s.publicTrail, s.bob, "spam")

	const requests = 8
	answers := make([]deleteAnswer, requests)
	statuses := make([]int, requests)
	var wg sync.WaitGroup
	start := make(chan struct{})
	for i := range requests {
		wg.Add(1)
		go func() {
			defer wg.Done()
			<-start
			status, raw := s.call(http.MethodPost, "/moderation/api/delete", s.admin,
				map[string]any{"kind": "trail", "iri": hooks.ReportTargetIRI("trail", s.publicTrail)})
			statuses[i] = status
			json.Unmarshal(raw, &answers[i])
		}()
	}
	close(start)
	wg.Wait()
	s.settle()

	deleted, already := 0, 0
	for i, answer := range answers {
		if statuses[i] != http.StatusOK {
			t.Errorf("request %d = %d, want 200", i, statuses[i])
		}
		switch answer.Outcome {
		case moderation.OutcomeDeleted:
			deleted++
		case moderation.OutcomeAlreadyDeleted:
			already++
		}
	}
	if deleted != 1 || already != requests-1 {
		t.Errorf("outcomes: %d deleted, %d already deleted, want 1 and %d", deleted, already, requests-1)
	}
	for _, inbox := range []string{s.remoteFollower.GetString("inbox"), "https://peer.example/inbox"} {
		if got := len(s.deliveredTo(inbox)); got != 1 {
			t.Errorf("deliveries to %s = %d, want 1", inbox, got)
		}
	}
	if got := s.count("SELECT COUNT(*) FROM activitypub_activities WHERE type = 'Delete'"); got != 1 {
		t.Errorf("stored Delete activities = %d, want 1", got)
	}
}

// A hook that fails after the commit does not undo the deletion; a failure
// before it leaves the record and every report as it was.
func TestModerationDeleteHookErrors(t *testing.T) {
	t.Run("after the delete", func(t *testing.T) {
		w := newDeleteWorld(t)
		alice, bob := w.localAccount("alice"), w.localAccount("bob")
		trail := w.f.save("trails", map[string]any{"name": "Trail", "author": alice.Id, "public": true})
		report := w.report("trail", trail, bob, "spam")
		w.f.app.OnRecordAfterDeleteSuccess("trails").BindFunc(func(e *core.RecordEvent) error {
			return errors.New("search could not be told")
		})
		status, answer := w.moderate("trail", trail, nil)
		if status != http.StatusOK || answer.Outcome != moderation.OutcomeDeleted || answer.Resolved != 1 {
			t.Fatalf("delete = %d %+v, want 200 deleted with 1 closed", status, answer)
		}
		if w.exists("trails", trail) {
			t.Error("the trail is still stored")
		}
		if status, _ := w.reportState(report); status != "resolved" {
			t.Errorf("report = %s, want resolved", status)
		}
	})

	t.Run("before the delete", func(t *testing.T) {
		w := newDeleteWorld(t)
		alice, bob := w.localAccount("alice"), w.localAccount("bob")
		trail := w.f.save("trails", map[string]any{"name": "Trail", "author": alice.Id, "public": true})
		report := w.report("trail", trail, bob, "spam")
		w.f.app.OnRecordDelete("trails").BindFunc(func(e *core.RecordEvent) error {
			return errors.New("refused")
		})
		if status, _ := w.moderate("trail", trail, nil); status != http.StatusInternalServerError {
			t.Errorf("delete = %d, want 500", status)
		}
		if !w.exists("trails", trail) {
			t.Error("the trail is gone")
		}
		if status, _ := w.reportState(report); status != "open" {
			t.Errorf("report = %s, want it open", status)
		}
	})
}

// Nobody is told that a moderator deleted something: no notification, no mail
// and no activity beyond what the author's own delete makes.
func TestModerationDeleteTellsNobody(t *testing.T) {
	w := newDeleteWorld(t)
	alice, bob := w.localAccount("alice"), w.localAccount("bob")
	trail := w.f.save("trails", map[string]any{"name": "Trail", "author": alice.Id, "public": true})
	w.report("trail", trail, bob, "spam")
	w.settle()

	before := w.dump("notifications")
	mails := w.mails.Load()
	if status, answer := w.moderate("trail", trail, nil); status != http.StatusOK || answer.Outcome != moderation.OutcomeDeleted {
		t.Fatalf("delete = %d %+v", status, answer)
	}
	w.settle()
	sameLines(t, "notifications", before, w.dump("notifications"))
	if got := w.mails.Load(); got != mails {
		t.Errorf("mails sent = %d, want %d", got, mails)
	}
}
