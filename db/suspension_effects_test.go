package main

import (
	"bufio"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"pocketbase/suspension"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// recipientRound lets the author reach the recipient the two ways that do not
// need the recipient's own content: a share of the author's trail and a
// mention in a new trail.
func (w *interactionWorld) recipientRound(author, recipient *core.Record, label string) {
	w.t.Helper()
	own := w.trail(author, label+" own")
	token := w.api.token(author)
	mention := `<p><a class="mention" href="` + recipient.GetString("iri") + `">@` + recipient.GetString("preferred_username") + `</a></p>`
	requests := []struct {
		path string
		body map[string]any
	}{
		{"/api/collections/trail_share/records", map[string]any{"trail": own.Id, "actor": recipient.Id, "permission": "view"}},
		{"/api/collections/trails/records", map[string]any{"name": label + " mention", "author": author.Id, "public": true, "description": mention}},
	}
	for _, request := range requests {
		if status, raw := w.api.do(http.MethodPost, request.path, token, request.body); status != http.StatusOK {
			w.t.Fatalf("%s answered %d: %s", request.path, status, raw)
		}
	}
	w.settle()
}

func (w *interactionWorld) notificationsFrom(recipient, author *core.Record) []string {
	w.t.Helper()
	var ids []string
	err := w.f.app.DB().NewQuery("SELECT id FROM notifications WHERE recipient = {:r} AND author = {:a} ORDER BY id").
		Bind(dbx.Params{"r": recipient.Id, "a": author.Id}).Column(&ids)
	if err != nil {
		w.t.Fatal(err)
	}
	return ids
}

func TestSuspensionNotifications(t *testing.T) {
	w := newInteractionWorld(t)
	a, b, c := w.a, w.b, w.c

	// What an active account causes for another one, measured on c and a.
	notificationsBefore, mailsBefore := w.notifications(a), w.mails.Load()
	w.interactionRound(c, a, "control")
	baselineRows := w.notifications(a) - notificationsBefore
	baselineMails := int(w.mails.Load() - mailsBefore)
	if baselineRows == 0 || baselineMails == 0 {
		t.Fatalf("the harness sees no notifications for an active account: rows=%d mails=%d", baselineRows, baselineMails)
	}
	followsBefore := w.notifications(a)
	if status := w.api.status(http.MethodPost, "/api/collections/follows/records", w.api.token(c),
		map[string]any{"follower": c.Id, "followee": a.Id, "status": "accepted"}); status != http.StatusOK {
		t.Fatalf("follow by an active account answered %d", status)
	}
	w.settle()
	if w.notifications(a) == followsBefore {
		t.Fatal("a follow by an active account notifies nobody")
	}
	recipientBefore, recipientMailsBefore := w.notifications(b), w.mails.Load()
	w.recipientRound(c, b, "control")
	recipientRows := w.notifications(b) - recipientBefore
	recipientMails := int(w.mails.Load() - recipientMailsBefore)
	if recipientRows == 0 || recipientMails == 0 {
		t.Fatalf("the harness sees no notifications for an active recipient: rows=%d mails=%d", recipientRows, recipientMails)
	}

	// b acts on a while active; those rows are the old ones.
	w.interactionRound(b, a, "before")
	oldRows := w.notificationsFrom(a, b)
	if len(oldRows) == 0 {
		t.Fatal("b caused no notification for a before the suspension")
	}

	setSuspension(t, w.f.app, b, true, false)

	// The suspended account's follow, like, comment, mention, summit log and
	// share create nothing: no row and no mail.
	notificationsBefore, mailsBefore = w.notifications(a), w.mails.Load()
	w.interactionRound(b, a, "suspended")
	if status := w.api.status(http.MethodPost, "/api/collections/follows/records", w.api.token(b),
		map[string]any{"follower": b.Id, "followee": a.Id, "status": "accepted"}); status != http.StatusOK {
		t.Fatalf("follow by the suspended account answered %d", status)
	}
	w.settle()
	if got := w.notifications(a) - notificationsBefore; got != 0 {
		t.Errorf("a suspended account caused %d notifications", got)
	}
	if got := w.mails.Load() - mailsBefore; got != 0 {
		t.Errorf("a suspended account caused %d mails", got)
	}
	// The old rows stay, and the recipient still lists them.
	if got := w.notificationsFrom(a, b); strings.Join(got, ",") != strings.Join(oldRows, ",") {
		t.Errorf("rows of the suspended account changed from %v to %v", oldRows, got)
	}
	_, total := w.api.items("/api/collections/notifications/records?filter="+`author%3D%22`+b.Id+`%22`, w.api.token(a))
	if total != len(oldRows) {
		t.Errorf("a lists %d notifications of the suspended account, want the %d from before", total, len(oldRows))
	}

	// A suspended recipient still gets the rows others cause, but no mail.
	recipientBefore, recipientMailsBefore = w.notifications(b), w.mails.Load()
	w.recipientRound(c, b, "to the suspended")
	if got := w.notifications(b) - recipientBefore; got != recipientRows {
		t.Errorf("a suspended recipient got %d notifications, an active one %d", got, recipientRows)
	}
	if got := w.mails.Load() - recipientMailsBefore; got != 0 {
		t.Errorf("a suspended recipient got %d mails", got)
	}

	// After the lift both work again.
	setSuspension(t, w.f.app, b, false, false)
	notificationsBefore, mailsBefore = w.notifications(a), w.mails.Load()
	w.interactionRound(b, a, "lifted")
	if got := w.notifications(a) - notificationsBefore; got != baselineRows {
		t.Errorf("after the lift the account caused %d notifications, want %d", got, baselineRows)
	}
	if got := int(w.mails.Load() - mailsBefore); got != baselineMails {
		t.Errorf("after the lift the account caused %d mails, want %d", got, baselineMails)
	}
	recipientBefore, recipientMailsBefore = w.notifications(b), w.mails.Load()
	w.recipientRound(c, b, "to the lifted")
	if got := w.notifications(b) - recipientBefore; got != recipientRows {
		t.Errorf("after the lift the recipient got %d notifications, want %d", got, recipientRows)
	}
	if got := int(w.mails.Load() - recipientMailsBefore); got != recipientMails {
		t.Errorf("after the lift the recipient got %d mails, want %d", got, recipientMails)
	}
}

// sseClient is one open realtime connection of a real HTTP server.
type sseClient struct {
	events chan string
	cancel context.CancelFunc
}

// openSSE connects, subscribes to the trails collection with the token and
// reports every event name until the stream ends; then the channel is closed.
func openSSE(t *testing.T, server *httptest.Server, token string) *sseClient {
	t.Helper()
	ctx, cancel := context.WithCancel(context.Background())
	t.Cleanup(cancel)
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, server.URL+"/api/realtime", nil)
	if err != nil {
		t.Fatal(err)
	}
	response, err := server.Client().Do(request)
	if err != nil {
		t.Fatal(err)
	}
	client := &sseClient{events: make(chan string, 16), cancel: cancel}
	connected := make(chan string, 1)
	go func() {
		defer response.Body.Close()
		defer close(client.events)
		scanner := bufio.NewScanner(response.Body)
		name := ""
		for scanner.Scan() {
			line := scanner.Text()
			switch {
			case strings.HasPrefix(line, "event:"):
				name = strings.TrimSpace(strings.TrimPrefix(line, "event:"))
			case strings.HasPrefix(line, "data:") && name == "PB_CONNECT":
				var data struct {
					ClientID string `json:"clientId"`
				}
				_ = json.Unmarshal([]byte(strings.TrimPrefix(line, "data:")), &data)
				connected <- data.ClientID
			case line == "" && name != "":
				if name != "PB_CONNECT" {
					client.events <- name
				}
				name = ""
			}
		}
	}()
	var clientID string
	select {
	case clientID = <-connected:
	case <-time.After(5 * time.Second):
		t.Fatal("the realtime connection announced no client id")
	}
	payload, _ := json.Marshal(map[string]any{"clientId": clientID, "subscriptions": []string{"trails"}})
	post, err := http.NewRequest(http.MethodPost, server.URL+"/api/realtime", strings.NewReader(string(payload)))
	if err != nil {
		t.Fatal(err)
	}
	post.Header.Set("Content-Type", "application/json")
	if token != "" {
		post.Header.Set("Authorization", token)
	}
	answer, err := server.Client().Do(post)
	if err != nil {
		t.Fatal(err)
	}
	answer.Body.Close()
	if answer.StatusCode != http.StatusNoContent {
		t.Fatalf("subscribe answered %d", answer.StatusCode)
	}
	return client
}

// next waits for an event, or for the end of the stream.
func (c *sseClient) next(wait time.Duration) (name string, ended, timedOut bool) {
	select {
	case name, ok := <-c.events:
		return name, !ok, false
	case <-time.After(wait):
		return "", false, true
	}
}

func TestSuspendClosesConnections(t *testing.T) {
	w := newCredWorld(t)
	a, c := w.newUser("a"), w.newUser("c")
	server := httptest.NewServer(w.api.mux)
	t.Cleanup(server.Close)

	forA := openSSE(t, server, a.token)
	forC := openSSE(t, server, c.token)
	forAnonymous := openSSE(t, server, "")

	publish := func(name string) {
		t.Helper()
		w.f.save("trails", map[string]any{"name": name, "author": c.actor.Id, "public": true})
	}
	expect := func(who string, client *sseClient) {
		t.Helper()
		if name, ended, timedOut := client.next(5 * time.Second); name != "trails" || ended || timedOut {
			t.Errorf("%s got event %q (stream ended: %v, timed out: %v), want a trails event", who, name, ended, timedOut)
		}
	}

	publish("before")
	expect("the user before the suspension", forA)
	expect("another user", forC)
	expect("an anonymous client", forAnonymous)

	if _, err := suspension.Suspend(w.f.app, a.actor.Id, 0); err != nil {
		t.Fatal(err)
	}
	if name, ended, timedOut := forA.next(5 * time.Second); !ended || timedOut {
		t.Fatalf("the stream of the suspended user goes on: event %q, timed out %v", name, timedOut)
	}

	publish("after")
	expect("another user after the suspension", forC)
	expect("an anonymous client after the suspension", forAnonymous)
	if name, ended, _ := forA.next(200 * time.Millisecond); name != "" || !ended {
		t.Errorf("the closed connection delivered %q", name)
	}

	// The user subscribes again after the lift.
	if _, err := suspension.Unsuspend(w.f.app, a.actor.Id); err != nil {
		t.Fatal(err)
	}
	suspension.WaitForIndexing()
	again := openSSE(t, server, a.token)
	publish("lifted")
	expect("the user after the lift", again)
}

func TestSuspensionNodeInfo(t *testing.T) {
	w := newCredWorld(t)
	a, b := w.newUser("a"), w.newUser("b")
	for _, owner := range []*credUser{a, a, b, b, b} {
		w.f.save("trails", map[string]any{"name": "public", "author": owner.actor.Id, "public": true})
	}
	w.f.save("trails", map[string]any{"name": "private", "author": b.actor.Id})
	remote := w.f.save("activitypub_actors", map[string]any{"preferred_username": "r",
		"iri": "https://remote.example/users/r", "is_local": false})
	w.f.save("trails", map[string]any{"name": "remote", "author": remote.Id, "public": true})

	counts := func() (posts, users float64) {
		t.Helper()
		status, raw := w.api.do(http.MethodGet, "/.well-known/nodeinfo/2.1", "", nil)
		if status != http.StatusOK {
			t.Fatalf("nodeinfo answered %d: %s", status, raw)
		}
		var body struct {
			Usage struct {
				Users struct {
					Total float64 `json:"total"`
				} `json:"users"`
				LocalPosts float64 `json:"localPosts"`
			} `json:"usage"`
		}
		if err := json.Unmarshal(raw, &body); err != nil {
			t.Fatal(err)
		}
		return body.Usage.LocalPosts, body.Usage.Users.Total
	}

	posts, users := counts()
	if posts != 5 || users != 2 {
		t.Fatalf("nodeinfo before the suspension: localPosts=%v users=%v, want 5 and 2", posts, users)
	}
	w.suspend(b)
	if got, total := counts(); got != 2 || total != users {
		t.Errorf("nodeinfo while b is suspended: localPosts=%v users=%v, want 2 and %v", got, total, users)
	}
	w.lift(b)
	if got, total := counts(); got != posts || total != users {
		t.Errorf("nodeinfo after the lift: localPosts=%v users=%v, want %v and %v", got, total, posts, users)
	}
}
