package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"testing"
	"time"

	"pocketbase/util"

	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/logger"
	"github.com/pocketbase/pocketbase/tools/subscriptions"
)

// reportUser returns the auth record behind an actor.
func (w *reportWorld) reportUser(actor *core.Record) *core.Record {
	w.t.Helper()
	user, err := w.f.app.FindRecordById("users", actor.GetString("user"))
	if err != nil {
		w.t.Fatal(err)
	}
	return user
}

// reportWaitFor polls until the condition holds, since file deletion and
// request logging are not part of the request.
func reportWaitFor(condition func() bool) bool {
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		if condition() {
			return true
		}
		time.Sleep(25 * time.Millisecond)
	}
	return condition()
}

func TestReportAccountDeletion(t *testing.T) {
	w := newReportWorld(t)
	remote := w.remoteActor("r")
	trailOfB := w.publicTrail(w.b, "trail of b")
	trailOfA := w.publicTrail(w.a, "trail of a")
	image := &reportFile{"attachment", "evidence.png", "image/png", reportPNGBytes(t)}

	status, body := w.reportPostParts(w.api.token(w.a), reportTrailFields(trailOfB), image)
	if status != http.StatusOK {
		t.Fatalf("a to b = %d: %s", status, body)
	}
	for name, request := range map[string]struct {
		token, kind, id string
	}{
		"c to a": {w.api.token(w.c), "trail", trailOfA.Id},
		"a to r": {w.api.token(w.a), "actor", remote.Id},
		"c to b": {w.api.token(w.c), "actor", w.b.Id},
	} {
		if status, body := w.send(request.token, "", request.kind, request.id, "spam"); status != http.StatusOK {
			t.Fatalf("%s = %d: %s", name, status, body)
		}
	}
	if got := len(w.reportRows()); got != 4 {
		t.Fatalf("%d reports, want 4", got)
	}
	if got := len(w.reportStoredFiles()); got != 1 {
		t.Fatalf("%d attachment files, want 1", got)
	}
	reportsOf := func(actor *core.Record) int {
		return w.count("SELECT COUNT(*) FROM reports WHERE reporter = '" + actor.Id + "' OR target_actor = '" + actor.Id + "'")
	}

	if err := w.f.app.Delete(w.reportUser(w.b)); err != nil {
		t.Fatalf("deleting the reported author: %v", err)
	}
	if got := reportsOf(w.b); got != 0 {
		t.Errorf("%d reports of the deleted author remain", got)
	}
	if got := len(w.reportRows()); got != 2 {
		t.Errorf("%d reports after deleting b, want 2", got)
	}
	if !reportWaitFor(func() bool { return len(w.reportStoredFiles()) == 0 }) {
		t.Errorf("the attachment of a deleted report is still stored: %v", w.reportStoredFiles())
	}

	if err := util.DeleteRemoteActor(w.f.app, remote); err != nil {
		t.Fatalf("deleting the reported remote actor: %v", err)
	}
	if got := len(w.reportRows()); got != 1 {
		t.Errorf("%d reports after deleting r, want 1", got)
	}

	if err := w.f.app.Delete(w.reportUser(w.a)); err != nil {
		t.Fatalf("deleting the reporter: %v", err)
	}
	if got := len(w.reportRows()); got != 0 {
		t.Errorf("%d reports after deleting a, want 0", got)
	}

	t.Run("the reported content can go", func(t *testing.T) {
		w := newReportWorld(t)
		trail := w.f.save("trails", map[string]any{"name": "Soon gone", "author": w.b.Id, "public": true,
			"description": "<p>text of the report</p>"})
		status, body := w.reportPostParts(w.api.token(w.a), reportTrailFields(trail),
			&reportFile{"attachment", "evidence.png", "image/png", reportPNGBytes(t)})
		if status != http.StatusOK {
			t.Fatalf("report = %d: %s", status, body)
		}
		before := w.reportRows()[0]

		if err := w.f.app.Delete(trail); err != nil {
			t.Fatal(err)
		}
		rows := w.reportRows()
		if len(rows) != 1 {
			t.Fatalf("%d reports after deleting the trail, want 1", len(rows))
		}
		for _, field := range []string{"target_id", "target_iri", "snapshot", "comment", "reporter", "target_actor", "attachment"} {
			if got, want := fmt.Sprint(rows[0].Get(field)), fmt.Sprint(before.Get(field)); got != want {
				t.Errorf("%s changed after the trail was deleted: %s, was %s", field, got, want)
			}
		}
		if got := reportSnapshotOf(t, rows[0])["name"]; got != "Soon gone" {
			t.Errorf("snapshot name = %v", got)
		}
		if got := len(w.reportStoredFiles()); got != 1 {
			t.Errorf("%d attachment files, want 1", got)
		}
	})
}

func TestReportProbes(t *testing.T) {
	w := newReportWorld(t)
	items := w.items(w.b, true)

	type probe struct{ name, collection, query string }
	var probes []probe
	add := func(collection, name string, values url.Values) {
		probes = append(probes, probe{collection + " " + name, collection, values.Encode()})
	}
	filters := []string{
		`reports_via_reporter.id != ""`,
		`reports_via_target_actor.id != ""`,
		`reports_via_reporter.comment != ""`,
		`reports_via_target_actor.snapshot ~ "name"`,
		`reports_via_target_actor.status = "open"`,
		`reports_via_reporter.target_iri ~ "https"`,
		`reports_via_reporter.category = "spam"`,
	}
	sorts := []string{"reports_via_reporter.created", "-reports_via_target_actor.status"}
	prefixes := map[string][]string{
		"activitypub_actors": {""},
		"users":              {"", "activitypub_actors_via_user."},
	}
	for _, collection := range []string{"activitypub_actors", "trails", "lists", "summit_logs", "comments", "users"} {
		own, ok := prefixes[collection]
		if !ok {
			own = []string{"", "author."}
		}
		add(collection, `filter @collection.reports.id != ""`, url.Values{"filter": {`@collection.reports.id != ""`}})
		add(collection, `filter @collection.reports.comment ~ "spam"`, url.Values{"filter": {`@collection.reports.comment ~ "spam"`}})
		for _, prefix := range own {
			for _, filter := range filters {
				filter = prefix + filter
				add(collection, "filter "+filter, url.Values{"filter": {filter}})
			}
			for _, sort := range sorts {
				sort = strings.Replace(sort, "reports_via", prefix+"reports_via", 1)
				add(collection, "sort "+sort, url.Values{"sort": {sort}})
			}
			add(collection, "expand "+prefix, url.Values{"expand": {prefix + "reports_via_reporter," + prefix + "reports_via_target_actor"}})
		}
	}
	probes = append(probes,
		probe{"actor view expand", "activitypub_actors/" + w.b.Id, url.Values{"expand": {"reports_via_reporter,reports_via_target_actor"}}.Encode()},
		probe{"trail view expand", "trails/" + items["trail"].Id, url.Values{"expand": {"author.reports_via_target_actor"}}.Encode()},
	)

	viewers := []struct {
		name  string
		actor *core.Record
	}{{"reporter", w.a}, {"author", w.b}, {"other user", w.c}, {"anonymous", nil}}
	tokens := make([]string, len(viewers))
	for i, viewer := range viewers {
		tokens[i] = w.api.token(viewer.actor)
	}

	type answer struct {
		status int
		body   string
	}
	run := func() map[string]answer {
		answers := map[string]answer{}
		for i, viewer := range viewers {
			for _, p := range probes {
				path := "/api/collections/" + p.collection
				if !strings.Contains(p.collection, "/") {
					path += "/records"
				} else {
					path = "/api/collections/" + strings.Replace(p.collection, "/", "/records/", 1)
				}
				status, body := w.api.do(http.MethodGet, path+"?"+p.query, tokens[i], nil)
				answers[viewer.name+" "+p.name] = answer{status, string(body)}
			}
		}
		return answers
	}

	before := run()

	if status, body := w.send(tokens[0], "", "trail", items["trail"].Id, "spam"); status != http.StatusOK {
		t.Fatalf("report of the trail = %d: %s", status, body)
	}
	if status, body := w.send(tokens[0], "", "actor", w.b.Id, "other"); status != http.StatusOK {
		t.Fatalf("report of the profile = %d: %s", status, body)
	}
	if status, body := w.send(tokens[2], "", "actor", w.a.Id, "harassment"); status != http.StatusOK {
		t.Fatalf("report of the other profile = %d: %s", status, body)
	}
	after := run()

	rejected := 0
	for key, was := range before {
		now := after[key]
		if was != now {
			t.Errorf("%s answers differently once a report exists:\n  before %d %.200s\n  after  %d %.200s", key, was.status, was.body, now.status, now.body)
		}
		if strings.Contains(key, " filter ") || strings.Contains(key, " sort ") {
			if now.status == http.StatusOK && !strings.Contains(key, "anonymous") {
				t.Errorf("%s answers 200: %.200s", key, now.body)
			}
			if now.status >= 400 {
				rejected++
			}
		}
		for _, secret := range []string{"this is spam", "see this", "target_iri", `"snapshot"`, "reports_via"} {
			if strings.Contains(now.body, secret) && !strings.Contains(now.body, `"message"`) {
				t.Errorf("%s leaks %q: %.200s", key, secret, now.body)
			}
		}
	}
	if rejected < 100 {
		t.Errorf("only %d probes were refused, the matrix did not run", rejected)
	}

	t.Run("a superuser can use the same probes", func(t *testing.T) {
		superuser := w.superuserToken()
		for _, p := range []probe{
			{"actors by reporter", "activitypub_actors", url.Values{"filter": {`reports_via_reporter.id != ""`}}.Encode()},
			{"actors by target", "activitypub_actors", url.Values{"filter": {`reports_via_target_actor.status = "open"`}}.Encode()},
			{"trails of reported authors", "trails", url.Values{"filter": {`author.reports_via_target_actor.id != ""`}}.Encode()},
			{"collection join", "trails", url.Values{"filter": {`@collection.reports.id != ""`}}.Encode()},
		} {
			status, body := w.api.do(http.MethodGet, "/api/collections/"+p.collection+"/records?"+p.query, superuser, nil)
			var list struct {
				TotalItems int `json:"totalItems"`
			}
			if err := json.Unmarshal(body, &list); err != nil || status != http.StatusOK || list.TotalItems == 0 {
				t.Errorf("%s = %d, %d items: %.200s", p.name, status, list.TotalItems, body)
			}
		}
	})
}

// reportCollector reads everything a realtime client is sent.
type reportCollector struct {
	client   *subscriptions.DefaultClient
	mu       sync.Mutex
	messages []subscriptions.Message
	stop     chan struct{}
	done     chan struct{}
}

func (w *reportWorld) reportRealtime(auth *core.Record, topics ...string) *reportCollector {
	w.t.Helper()
	collector := &reportCollector{client: subscriptions.NewDefaultClient(), stop: make(chan struct{}), done: make(chan struct{})}
	collector.client.Set(apis.RealtimeClientAuthKey, auth)
	collector.client.Subscribe(topics...)
	w.f.app.SubscriptionsBroker().Register(collector.client)
	go func() {
		defer close(collector.done)
		for {
			select {
			case message := <-collector.client.Channel():
				collector.mu.Lock()
				collector.messages = append(collector.messages, message)
				collector.mu.Unlock()
			case <-collector.stop:
				return
			}
		}
	}()
	w.t.Cleanup(func() {
		close(collector.stop)
		<-collector.done
		w.f.app.SubscriptionsBroker().Unregister(collector.client.Id())
	})
	return collector
}

func (c *reportCollector) received() []subscriptions.Message {
	c.mu.Lock()
	defer c.mu.Unlock()
	return append([]subscriptions.Message(nil), c.messages...)
}

// actions returns the action of every message received.
func (c *reportCollector) actions() map[string]bool {
	actions := map[string]bool{}
	for _, message := range c.received() {
		var event struct {
			Action string `json:"action"`
		}
		if err := json.Unmarshal(message.Data, &event); err == nil {
			actions[event.Action] = true
		}
	}
	return actions
}

func TestReportRealtime(t *testing.T) {
	w := newReportWorld(t)
	trail := w.publicTrail(w.b, "trail of b")

	admin := w.f.save("_superusers", map[string]any{"email": "realtime@example.com", "password": "test-password"})
	adminToken, err := admin.NewAuthToken()
	if err != nil {
		t.Fatal(err)
	}

	reporter := w.reportRealtime(w.reportUser(w.a), "reports/*")
	author := w.reportRealtime(w.reportUser(w.b), "reports/*")
	other := w.reportRealtime(w.reportUser(w.c), "reports/*")
	anonymous := w.reportRealtime(nil, "reports/*")
	superuser := w.reportRealtime(admin, "reports/*")

	status, body := w.reportPost(w.api.token(w.a), "", reportTrailFields(trail), nil)
	if status != http.StatusOK {
		t.Fatalf("report = %d: %s", status, body)
	}
	var created struct {
		Id string `json:"id"`
	}
	if err := json.Unmarshal(body, &created); err != nil {
		t.Fatal(err)
	}
	for _, collector := range []*reportCollector{reporter, author, other, anonymous, superuser} {
		collector.client.Subscribe("reports/" + created.Id)
	}

	path := "/api/collections/reports/records/" + created.Id
	if status, body := w.api.do(http.MethodPatch, path, adminToken, map[string]string{"status": "resolved"}); status != http.StatusOK {
		t.Fatalf("update = %d: %s", status, body)
	}
	if status, body := w.api.do(http.MethodDelete, path, adminToken, nil); status != http.StatusNoContent {
		t.Fatalf("delete = %d: %s", status, body)
	}
	w.settle()

	// The superuser proves that messages flow; silence of the others means
	// something only after that.
	if !reportWaitFor(func() bool { return len(superuser.actions()) == 3 }) {
		t.Fatalf("the superuser received the actions %v, want create, update and delete", superuser.actions())
	}
	time.Sleep(300 * time.Millisecond)
	for name, collector := range map[string]*reportCollector{"reporter": reporter, "author": author,
		"another user": other, "anonymous": anonymous} {
		if got := collector.received(); len(got) != 0 {
			t.Errorf("%s received %d realtime messages, first: %s %.200s", name, len(got), got[0].Name, got[0].Data)
		}
	}
}

func TestReportLogs(t *testing.T) {
	w := newReportWorld(t)
	w.f.app.Settings().Logs.MaxDays = 5

	reporterActor := w.account("zq-reporter-9c1e")
	trail := w.f.save("trails", map[string]any{"name": "zq-trail-name-55d2", "author": w.b.Id, "public": true,
		"description": "<p>zq-description-1b8e</p>"})
	token := w.api.token(reporterActor)
	reporterUser := w.reportUser(reporterActor)

	requests := 0
	post := func(fields map[string]string, file *reportFile) int {
		requests++
		status, _ := w.reportPostParts(token, fields, file)
		return status
	}
	fields := reportTrailFields(trail)
	fields["comment"] = "zq-comment-7f3a91 and more words"
	image := &reportFile{"attachment", "zq-photo-3d7b.png", "image/png", reportPNGBytes(t)}
	if status := post(fields, image); status != http.StatusOK {
		t.Fatalf("report = %d", status)
	}
	if status := post(fields, image); status != http.StatusBadRequest {
		t.Fatalf("repeat = %d", status)
	}
	own := w.f.save("trails", map[string]any{"name": "zq-own-trail", "author": reporterActor.Id, "public": true})
	ownFields := reportTrailFields(own)
	ownFields["comment"] = "zq-comment-7f3a91"
	if status := post(ownFields, nil); status != http.StatusBadRequest {
		t.Fatalf("own content = %d", status)
	}
	hidden := w.f.save("trails", map[string]any{"name": "zq-hidden-trail", "author": w.b.Id, "public": false})
	hiddenFields := reportTrailFields(hidden)
	hiddenFields["comment"] = "zq-comment-7f3a91"
	if status := post(hiddenFields, nil); status != http.StatusBadRequest {
		t.Fatalf("hidden target = %d", status)
	}
	w.f.app.Logger().Info("zq-control-line")

	flush := func() []string {
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		if err := w.f.app.Logger().Handler().(*logger.BatchHandler).WriteAll(ctx); err != nil {
			t.Fatal(err)
		}
		var rows []struct {
			Message string `db:"message"`
			Data    string `db:"data"`
		}
		if err := w.f.app.AuxDB().NewQuery("SELECT message, data FROM _logs").All(&rows); err != nil {
			t.Fatal(err)
		}
		lines := make([]string, len(rows))
		for i, row := range rows {
			lines[i] = row.Message + " " + row.Data
		}
		return lines
	}
	var lines []string
	reportWaitFor(func() bool {
		lines = flush()
		requestLines := 0
		for _, line := range lines {
			if strings.Contains(line, "/api/collections/reports/records") {
				requestLines++
			}
		}
		return requestLines >= requests
	})

	control, requestLines := 0, 0
	for _, line := range lines {
		if strings.Contains(line, "zq-control-line") {
			control++
		}
		if strings.Contains(line, "POST /api/collections/reports/records") {
			requestLines++
		}
		for _, secret := range []string{
			"zq-comment-7f3a91", "zq-reporter-9c1e", "zq-trail-name-55d2", "zq-description-1b8e", "zq-photo-3d7b",
			"zq-hidden-trail", "zq-own-trail", reporterActor.Id, reporterUser.Id, reporterUser.GetString("email"),
			trail.Id, hidden.Id, "target_iri", `"snapshot"`,
		} {
			if strings.Contains(line, secret) {
				t.Errorf("a log line contains %q: %.300s", secret, line)
			}
		}
	}
	if control != 1 {
		t.Errorf("the control line was found %d times, want 1; logging does not work", control)
	}
	if requestLines != requests {
		t.Errorf("%d request lines for %d requests; the requests were not logged", requestLines, requests)
	}
}

func TestReportSilence(t *testing.T) {
	w := newReportWorld(t)
	items := w.items(w.b, true)
	w.settle()

	author := w.api.token(w.b)
	paths := map[string]string{
		"own trail":     "/api/collections/trails/records/" + items["trail"].Id,
		"own comments":  "/api/collections/comments/records?" + url.Values{"filter": {`trail = "` + items["trail"].Id + `"`}}.Encode(),
		"notifications": "/api/collections/notifications/records",
		"feed":          "/api/collections/feed/records",
		"profile":       "/api/collections/activitypub_actors/records/" + w.b.Id,
		"account":       "/api/collections/users/records/" + w.b.GetString("user"),
	}
	type answer struct {
		status int
		body   string
	}
	read := func() map[string]answer {
		answers := map[string]answer{}
		for name, path := range paths {
			status, body := w.api.do(http.MethodGet, path, author, nil)
			answers[name] = answer{status, string(body)}
		}
		return answers
	}
	snapshot := func() []int {
		return []int{w.notifications(w.b), int(w.mails.Load()), w.count("SELECT COUNT(*) FROM activitypub_activities"),
			w.count("SELECT COUNT(*) FROM feed"), w.count("SELECT COUNT(*) FROM notifications")}
	}

	before, counts := read(), snapshot()
	for name, answer := range before {
		if answer.status != http.StatusOK {
			t.Fatalf("baseline %s = %d: %.200s", name, answer.status, answer.body)
		}
	}

	reporter := w.api.token(w.a)
	for i, kind := range []string{"trail", "list", "summit_log", "comment", "actor"} {
		if status, body := w.send(reporter, "", kind, items[kind].Id, []string{"spam", "illegal", "harassment", "sexual", "other"}[i]); status != http.StatusOK {
			t.Fatalf("report of %s = %d: %s", kind, status, body)
		}
	}
	w.settle()

	after := read()
	for name, was := range before {
		if now := after[name]; now != was {
			t.Errorf("%s answers differently after five reports:\n  before %d %.300s\n  after  %d %.300s", name, was.status, was.body, now.status, now.body)
		}
	}
	if got := snapshot(); fmt.Sprint(got) != fmt.Sprint(counts) {
		t.Errorf("notifications of b, mails, activities, feed rows and notifications: %v, was %v", got, counts)
	}
}

func TestReportLookupsFailClosed(t *testing.T) {
	w := newReportWorld(t)
	trail := w.publicTrail(w.b, "trail of b")
	token := w.api.token(w.a)
	if status, body := w.send(token, "", "trail", trail.Id, "other"); status != http.StatusOK {
		t.Fatalf("control = %d: %s", status, body)
	}

	if _, err := w.f.app.DB().NewQuery("ALTER TABLE activitypub_actors RENAME COLUMN user TO renamed").Execute(); err != nil {
		t.Fatal(err)
	}
	status, body := w.send(token, "", "trail", trail.Id, "spam")
	if status == http.StatusOK {
		t.Fatalf("report with a failing reporter lookup = %d: %s", status, body)
	}
	if !bytes.Contains(body, []byte("target_unavailable")) {
		t.Errorf("answer = %s", body)
	}
	if got := len(w.reportRows()); got != 1 {
		t.Errorf("%d reports, want 1", got)
	}
}
