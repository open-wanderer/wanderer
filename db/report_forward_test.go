package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"slices"
	"strings"
	"testing"

	"pocketbase/federation"

	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/hook"
)

// forwardWorld is a report world whose server knows people and content of
// other servers, with every delivery recorded and a log that can be read.
type forwardWorld struct {
	*reportWorld
	log *announceRecorder
	buf *bytes.Buffer
	mux http.Handler
}

func newForwardWorld(t *testing.T) *forwardWorld {
	t.Helper()
	w := &forwardWorld{reportWorld: newReportWorld(t), buf: &bytes.Buffer{}}
	w.log = &announceRecorder{answers: map[string]func() (*http.Response, error){}}
	t.Cleanup(federation.SetDeliveryClientForTesting(&http.Client{Transport: w.log}))
	if err := federation.InitInstanceActor(w.f.app); err != nil {
		t.Fatal(err)
	}

	w.f.app.OnRecordCreateRequest("reports").Bind(&hook.Handler[*core.RecordRequestEvent]{
		Priority: -100,
		Func: func(e *core.RecordRequestEvent) error {
			e.App = capturingLogApp(e.App, w.buf)
			return e.Next()
		},
	})

	router, err := apis.NewRouter(w.f.app)
	if err != nil {
		t.Fatal(err)
	}
	registerRoutes(&core.ServeEvent{App: w.f.app, Router: router}, nil)
	if w.mux, err = router.BuildMux(); err != nil {
		t.Fatal(err)
	}
	return w
}

func (w *forwardWorld) remotePerson(name, host string, withInbox bool) *core.Record {
	w.t.Helper()
	inbox := ""
	if withInbox {
		inbox = "https://" + host + "/users/" + name + "/inbox"
	}
	return w.f.save("activitypub_actors", map[string]any{"preferred_username": name, "username": name, "domain": host,
		"iri": "https://" + host + "/users/" + name, "inbox": inbox, "is_local": false, "actor_type": "person", "public_key": "KEY"})
}

// forward sends a report as the reporter and lets the delivery finish.
func (w *forwardWorld) forward(reporter *core.Record, kind, id, category, forward string) (int, []byte) {
	w.t.Helper()
	fields := map[string]string{"target_kind": kind, "target_id": id, "category": category, "comment": "Please have a look"}
	if forward != "" {
		fields["forward"] = forward
	}
	status, body := w.reportPost(w.api.token(reporter), "", fields, nil)
	w.settle()
	return status, body
}

func (w *forwardWorld) reportOf(targetID string) *core.Record {
	w.t.Helper()
	for _, report := range w.reportRows() {
		if report.GetString("target_id") == targetID {
			return report
		}
	}
	w.t.Fatalf("no report names %s", targetID)
	return nil
}

func (w *forwardWorld) hostFor(token, kind, id string) (int, string) {
	w.t.Helper()
	request := httptest.NewRequest(http.MethodGet, "/report/forward-host?kind="+kind+"&id="+id, nil)
	if token != "" {
		request.Header.Set("Authorization", token)
	}
	response := httptest.NewRecorder()
	w.mux.ServeHTTP(response, request)
	var answer struct {
		Host string `json:"host"`
	}
	if response.Code == http.StatusOK {
		if err := json.Unmarshal(response.Body.Bytes(), &answer); err != nil {
			w.t.Fatalf("the answer %q is not JSON: %v", response.Body.String(), err)
		}
	}
	return response.Code, answer.Host
}

// flagObjects returns the addresses the only recorded Flag names.
func (w *forwardWorld) flagObjects(inbox string) []string {
	w.t.Helper()
	sent := w.log.all()
	if len(sent) != 1 {
		w.t.Fatalf("%d deliveries, want 1", len(sent))
	}
	if sent[0].inbox != inbox {
		w.t.Fatalf("delivered to %s, want %s", sent[0].inbox, inbox)
	}
	var flag map[string]any
	if err := json.Unmarshal(sent[0].body, &flag); err != nil {
		w.t.Fatal(err)
	}
	if flag["type"] != "Flag" {
		w.t.Fatalf("the delivery is a %v, want a Flag", flag["type"])
	}
	return jsonStrings(w.t, flag["object"])
}

func TestReportForwardEligibility(t *testing.T) {
	w := newForwardWorld(t)
	reporter, local := w.a, w.b
	remote := w.remotePerson("r", "remote.example", true)
	remoteIRI := remote.GetString("iri")

	publicTrail := w.f.save("trails", map[string]any{"name": "Remote ridge", "author": remote.Id, "public": true, "iri": "https://remote.example/trail/1"})
	w.settle()

	sentFlags := func() int { return len(w.log.all()) }

	t.Run("public content of a remote author is sent with its author", func(t *testing.T) {
		w.log.reset()
		status, body := w.forward(reporter, "trail", publicTrail.Id, "spam", "true")
		if status != http.StatusOK {
			t.Fatalf("report = %d: %s", status, body)
		}
		if got := w.flagObjects("https://remote.example/users/r/inbox"); !slices.Equal(got, []string{remoteIRI, "https://remote.example/trail/1"}) {
			t.Fatalf("the Flag names %v", got)
		}
		if got := w.reportOf(publicTrail.Id).GetString("forwarded_to"); got != "remote.example" {
			t.Fatalf("forwarded_to = %q, want remote.example", got)
		}
	})

	t.Run("a list and a summit log of a remote author are sent the same way", func(t *testing.T) {
		list := w.f.save("lists", map[string]any{"name": "Remote list", "author": remote.Id, "public": true, "iri": "https://remote.example/list/1"})
		log := w.f.save("summit_logs", map[string]any{"trail": publicTrail.Id, "author": remote.Id, "text": "Remote log", "iri": "https://remote.example/summit-log/1"})
		publicTrail.Set("summit_logs", []string{log.Id})
		if err := w.f.app.SaveNoValidate(publicTrail); err != nil {
			t.Fatal(err)
		}
		for kind, object := range map[string]*core.Record{"list": list, "summit_log": log} {
			w.log.reset()
			if status, body := w.forward(reporter, kind, object.Id, "spam", "true"); status != http.StatusOK {
				t.Fatalf("%s report = %d: %s", kind, status, body)
			}
			if got := w.flagObjects("https://remote.example/users/r/inbox"); !slices.Equal(got, []string{remoteIRI, object.GetString("iri")}) {
				t.Errorf("%s: the Flag names %v", kind, got)
			}
			if got := w.reportOf(object.Id).GetString("forwarded_to"); got != "remote.example" {
				t.Errorf("%s: forwarded_to = %q", kind, got)
			}
		}
	})

	t.Run("a profile report names only the actor", func(t *testing.T) {
		w.log.reset()
		if status, body := w.forward(reporter, "actor", remote.Id, "spam", "true"); status != http.StatusOK {
			t.Fatalf("report = %d: %s", status, body)
		}
		if got := w.flagObjects("https://remote.example/users/r/inbox"); !slices.Equal(got, []string{remoteIRI}) {
			t.Fatalf("the Flag names %v, want only the actor", got)
		}
		if got := w.reportOf(remote.Id).GetString("forwarded_to"); got != "remote.example" {
			t.Fatalf("forwarded_to = %q", got)
		}
	})

	t.Run("a remote comment on a local trail goes to the commenter's server", func(t *testing.T) {
		other := w.remotePerson("r2", "remote2.example", true)
		onLocal := w.trail(local, "Local ridge")
		comment := w.f.save("comments", map[string]any{"trail": onLocal.Id, "author": other.Id, "text": "Remote comment", "iri": "https://remote2.example/comment/1"})
		w.settle()
		w.log.reset()
		if status, body := w.forward(reporter, "comment", comment.Id, "spam", "true"); status != http.StatusOK {
			t.Fatalf("report = %d: %s", status, body)
		}
		if got := w.flagObjects("https://remote2.example/users/r2/inbox"); !slices.Equal(got, []string{other.GetString("iri"), "https://remote2.example/comment/1"}) {
			t.Fatalf("the Flag names %v", got)
		}
		if got := w.reportOf(comment.Id).GetString("forwarded_to"); got != "remote2.example" {
			t.Fatalf("forwarded_to = %q", got)
		}
	})

	t.Run("nothing is sent for content that must stay here", func(t *testing.T) {
		shared := w.f.save("trails", map[string]any{"name": "Shared ridge", "author": remote.Id, "public": false, "iri": "https://remote.example/trail/shared"})
		w.f.save("trail_share", map[string]any{"trail": shared.Id, "actor": reporter.Id, "permission": "view"})
		ownedHere := w.trail(local, "Local only")
		noInbox := w.remotePerson("quiet", "quiet.example", false)
		quietTrail := w.f.save("trails", map[string]any{"name": "Quiet ridge", "author": noInbox.Id, "public": true, "iri": "https://quiet.example/trail/1"})
		// The actor document names an inbox on another server than the one
		// the user would be told about.
		elsewhere := w.f.save("activitypub_actors", map[string]any{"preferred_username": "far", "username": "far", "domain": "far.example",
			"iri": "https://far.example/users/far", "inbox": "https://other.example/users/victim/inbox", "is_local": false, "actor_type": "person", "public_key": "KEY"})
		farTrail := w.f.save("trails", map[string]any{"name": "Far ridge", "author": elsewhere.Id, "public": true, "iri": "https://far.example/trail/1"})
		w.settle()

		for name, target := range map[string]*core.Record{"private but shared": shared, "local author": ownedHere, "no inbox": quietTrail, "inbox on another server": farTrail} {
			w.log.reset()
			status, body := w.forward(reporter, "trail", target.Id, "spam", "true")
			if status != http.StatusOK {
				t.Fatalf("%s: report = %d: %s", name, status, body)
			}
			if sentFlags() != 0 {
				t.Errorf("%s: %d deliveries, want none", name, sentFlags())
			}
			stored := w.reportOf(target.Id)
			if stored.GetString("forwarded_to") != "" || stored.GetString("comment") != "Please have a look" {
				t.Errorf("%s: the stored report is %q / %q", name, stored.GetString("forwarded_to"), stored.GetString("comment"))
			}
		}
	})

	t.Run("without a forward choice nothing is sent", func(t *testing.T) {
		for i, choice := range []string{"", "false", "0", "yes please"} {
			trail := w.f.save("trails", map[string]any{"name": "Choice ridge", "author": remote.Id, "public": true, "iri": "https://remote.example/trail/choice" + string(rune('a'+i))})
			w.log.reset()
			if status, body := w.forward(reporter, "trail", trail.Id, "spam", choice); status != http.StatusOK {
				t.Fatalf("choice %q: report = %d: %s", choice, status, body)
			}
			if sentFlags() != 0 || w.reportOf(trail.Id).GetString("forwarded_to") != "" {
				t.Errorf("choice %q: %d deliveries", choice, sentFlags())
			}
		}
	})

	t.Run("a duplicate report sends no second Flag", func(t *testing.T) {
		w.log.reset()
		status, body := w.forward(reporter, "trail", publicTrail.Id, "spam", "true")
		if status != http.StatusBadRequest || !strings.Contains(string(body), "report_duplicate") {
			t.Fatalf("duplicate = %d: %s", status, body)
		}
		if sentFlags() != 0 {
			t.Fatalf("%d deliveries for a duplicate, want none", sentFlags())
		}
	})

	t.Run("a failed delivery leaves the report stored and the log empty", func(t *testing.T) {
		const inbox = "https://remote.example/users/r/inbox"
		for name, answer := range map[string]func() (*http.Response, error){
			"the server answers 500": func() (*http.Response, error) {
				return &http.Response{StatusCode: http.StatusInternalServerError, Header: http.Header{}, Body: io.NopCloser(strings.NewReader("broken"))}, nil
			},
			"the server can't be reached": func() (*http.Response, error) { return nil, errors.New("connection refused") },
		} {
			trail := w.f.save("trails", map[string]any{"name": "Failing ridge", "author": remote.Id, "public": true, "iri": "https://remote.example/trail/" + strings.ReplaceAll(name, " ", "-")})
			w.log.reset()
			w.log.answers[inbox] = answer
			w.buf.Reset()
			status, body := w.forward(reporter, "trail", trail.Id, "spam", "true")
			if status != http.StatusOK {
				t.Fatalf("%s: report = %d: %s", name, status, body)
			}
			if sentFlags() == 0 {
				t.Fatalf("%s: nothing was attempted", name)
			}
			stored := w.reportOf(trail.Id)
			if stored.GetString("forwarded_to") != "" || stored.GetString("status") != "open" {
				t.Errorf("%s: forwarded_to = %q, status = %q", name, stored.GetString("forwarded_to"), stored.GetString("status"))
			}
			if w.buf.Len() != 0 {
				t.Errorf("%s: the delivery logged %q", name, w.buf.String())
			}
		}
		delete(w.log.answers, inbox)
	})

	t.Run("the route names the host a report would go to", func(t *testing.T) {
		shared := w.f.save("trails", map[string]any{"name": "Shared route", "author": remote.Id, "public": false, "iri": "https://remote.example/trail/shared-route"})
		w.f.save("trail_share", map[string]any{"trail": shared.Id, "actor": reporter.Id, "permission": "view"})
		hidden := w.f.save("trails", map[string]any{"name": "Hidden route", "author": remote.Id, "public": false, "iri": "https://remote.example/trail/hidden-route"})
		ownedHere := w.trail(local, "Local route")
		token := w.api.token(reporter)

		if status, _ := w.hostFor("", "trail", publicTrail.Id); status != http.StatusUnauthorized {
			t.Errorf("anonymous = %d, want 401", status)
		}
		for name, tc := range map[string]struct{ kind, id, want string }{
			"public remote trail":     {"trail", publicTrail.Id, "remote.example"},
			"profile of a remote one": {"actor", remote.Id, "remote.example"},
			"private but shared":      {"trail", shared.Id, ""},
			"local author":            {"trail", ownedHere.Id, ""},
			"not viewable":            {"trail", hidden.Id, ""},
			"unknown kind":            {"waypoint", publicTrail.Id, ""},
			"unknown id":              {"trail", "doesnotexist00", ""},
			"empty id":                {"trail", "", ""},
		} {
			status, host := w.hostFor(token, tc.kind, tc.id)
			if status != http.StatusOK || host != tc.want {
				t.Errorf("%s: %d with host %q, want 200 with %q", name, status, host, tc.want)
			}
		}
	})
}
