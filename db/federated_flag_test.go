package main

import (
	"encoding/json"
	"net/http"
	"net/url"
	"slices"
	"sort"
	"strings"
	"testing"

	"pocketbase/federation"
	"pocketbase/moderation"
	"pocketbase/util"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// newInteractionWorldAt is an interaction world of a server that answers to
// origin. ORIGIN stays set to it, so accounts and content get addresses on that
// server.
func newInteractionWorldAt(t *testing.T, origin string) *interactionWorld {
	t.Helper()
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", "fde406459dc1f6ca6f348e1f44a9a2af")
	f := newRecordHooksFixture(t)
	t.Setenv("ORIGIN", origin)
	w := &interactionWorld{t: t, f: f, api: newBlockAPI(t, f)}
	f.app.OnMailerSend().BindFunc(func(e *core.MailerEvent) error {
		w.mails.Add(1)
		return nil
	})
	return w
}

func activityRows(t *testing.T, app core.App) int {
	t.Helper()
	var n int
	if err := app.DB().NewQuery("SELECT COUNT(*) FROM activitypub_activities").Row(&n); err != nil {
		t.Fatal(err)
	}
	return n
}

func jsonStrings(t *testing.T, value any) []string {
	t.Helper()
	switch value := value.(type) {
	case string:
		return []string{value}
	case []any:
		out := make([]string, 0, len(value))
		for _, item := range value {
			text, ok := item.(string)
			if !ok {
				t.Fatalf("%v is not a list of addresses", value)
			}
			out = append(out, text)
		}
		return out
	}
	t.Fatalf("%v is not an address or a list of addresses", value)
	return nil
}

func TestFederatedFlagTracer(t *testing.T) {
	const (
		serverA = "https://example.com"
		serverB = "https://b.example"
		comment = "Reported from another server"
	)

	wa := newReportWorld(t)
	if err := federation.InitInstanceActor(wa.f.app); err != nil {
		t.Fatal(err)
	}
	instanceA, err := federation.FindLocalInstanceActor(wa.f.app)
	if err != nil {
		t.Fatal(err)
	}

	wb := newInteractionWorldAt(t, serverB)
	if err := federation.InitInstanceActor(wb.f.app); err != nil {
		t.Fatal(err)
	}
	bob := wb.account("bob")
	trailB := wb.trail(bob, "Ridge walk")
	trailIRI := trailB.GetString("iri")
	if !strings.HasPrefix(trailIRI, serverB+"/") || !strings.HasPrefix(bob.GetString("iri"), serverB+"/") {
		t.Fatalf("server B gave addresses %q and %q", trailIRI, bob.GetString("iri"))
	}
	wb.settle()

	// Server A knows bob and his trail as content of another server.
	t.Setenv("ORIGIN", serverA)
	lena := wa.account("lena")
	remoteBob := wa.f.save("activitypub_actors", map[string]any{"preferred_username": "bob", "username": "bob",
		"domain": "b.example", "iri": bob.GetString("iri"), "inbox": bob.GetString("inbox"), "is_local": false,
		"actor_type": "person", "public_key": "KEY"})
	remoteTrail := wa.f.save("trails", map[string]any{"name": "Ridge walk", "author": remoteBob.Id, "public": true, "iri": trailIRI})
	wa.settle()

	log := &announceRecorder{answers: map[string]func() (*http.Response, error){}}
	t.Cleanup(federation.SetDeliveryClientForTesting(&http.Client{Transport: log}))

	activitiesA, activitiesB := activityRows(t, wa.f.app), activityRows(t, wb.f.app)

	status, body := wa.reportPost(wa.api.token(lena), "", map[string]string{
		"target_kind": "trail", "target_id": remoteTrail.Id, "category": "spam", "comment": comment, "forward": "true",
	}, nil)
	if status != http.StatusOK {
		t.Fatalf("report = %d: %s", status, body)
	}
	wa.settle()

	sent := log.all()
	if len(sent) != 1 {
		t.Fatalf("%d deliveries, want 1", len(sent))
	}
	delivery := sent[0]
	if delivery.inbox != bob.GetString("inbox") {
		t.Fatalf("delivered to %s, want bob's inbox %s", delivery.inbox, bob.GetString("inbox"))
	}

	var flag map[string]any
	if err := json.Unmarshal(delivery.body, &flag); err != nil {
		t.Fatalf("the delivery is not JSON: %v", err)
	}
	keys := make([]string, 0, len(flag))
	for key := range flag {
		keys = append(keys, key)
	}
	sort.Strings(keys)
	if want := []string{"@context", "actor", "content", "id", "object", "to", "type"}; !slices.Equal(keys, want) {
		t.Fatalf("the Flag has the keys %v, want %v", keys, want)
	}
	instanceIRI := instanceA.GetString("iri")
	flagID, _ := flag["id"].(string)
	if flag["type"] != "Flag" || flag["actor"] != instanceIRI || flag["content"] != comment {
		t.Fatalf("unexpected Flag: %s", delivery.body)
	}
	reportA := wa.reportRows()
	if len(reportA) != 1 {
		t.Fatalf("%d reports on A, want 1", len(reportA))
	}
	if want := instanceIRI + "#flags/" + reportA[0].Id; flagID != want {
		t.Fatalf("Flag id = %q, want %q", flagID, want)
	}
	if got := jsonStrings(t, flag["object"]); !slices.Equal(got, []string{bob.GetString("iri"), trailIRI}) {
		t.Fatalf("the Flag names %v", got)
	}
	if got := jsonStrings(t, flag["to"]); !slices.Equal(got, []string{bob.GetString("iri")}) {
		t.Fatalf("the Flag is addressed to %v", got)
	}
	for _, leak := range []string{lena.GetString("iri"), "lena", "snapshot"} {
		if strings.Contains(string(delivery.body), leak) {
			t.Fatalf("the Flag contains %q: %s", leak, delivery.body)
		}
	}

	// Signed by the instance actor of A, checked the way server B checks it.
	inboxURL, err := url.Parse(delivery.inbox)
	if err != nil {
		t.Fatal(err)
	}
	delivery.req.Header.Set("X-Forwarded-Path", inboxURL.Path)
	t.Setenv("ORIGIN", serverB)
	valid, err := util.VerifySignature(wb.f.app, delivery.req, instanceA.GetString("public_key"), delivery.body, instanceIRI)
	if err != nil || !valid {
		t.Fatalf("signature of the instance actor rejected: valid=%v err=%v", valid, err)
	}

	// Server B takes the Flag as a report of A.
	senderOnB := wb.f.save("activitypub_actors", map[string]any{"preferred_username": federation.InstanceActorUsername,
		"username": "Wanderer at example.com", "domain": "example.com", "iri": instanceIRI, "inbox": instanceA.GetString("inbox"),
		"is_local": false, "actor_type": "instance", "public_key": instanceA.GetString("public_key")})
	activity, err := federation.UnmarshalInboxActivity(delivery.body)
	if err != nil {
		t.Fatal(err)
	}
	if err := federation.ProcessInboxActivity(wb.f.app, senderOnB, bob, activity); err != nil {
		t.Fatal(err)
	}
	reportB, err := wb.f.app.FindAllRecords("reports")
	if err != nil {
		t.Fatal(err)
	}
	if len(reportB) != 1 {
		t.Fatalf("%d reports on B, want 1", len(reportB))
	}
	for field, want := range map[string]string{
		"target_kind":  "trail",
		"target_id":    trailB.Id,
		"target_iri":   trailIRI,
		"target_actor": bob.Id,
		"reporter":     senderOnB.Id,
		"source":       "server",
		"category":     "other",
		"comment":      comment,
		"status":       "open",
		"uri":          flagID,
	} {
		if got := reportB[0].GetString(field); got != want {
			t.Errorf("report on B: %s = %q, want %q", field, got, want)
		}
	}

	reviewed, err := moderation.LoadCase(wb.f.app, "trail", trailIRI)
	if err != nil {
		t.Fatal(err)
	}
	if len(reviewed.Reports) != 1 || reviewed.Reports[0].Reporter == nil {
		t.Fatalf("case on B has %d reports", len(reviewed.Reports))
	}
	reporter := reviewed.Reports[0].Reporter
	if !reporter.IsServer || reporter.Host != "example.com" {
		t.Errorf("reporter on B = %+v, want the server example.com", reporter)
	}
	if reviewed.Reports[0].Source != "server" {
		t.Errorf("source in the case = %q, want server", reviewed.Reports[0].Source)
	}

	// The report of the user stays and says where it went.
	if got := reportA[0].GetString("source"); got != "local" {
		t.Errorf("source on A = %q, want local", got)
	}
	if got := reportA[0].GetString("forwarded_to"); got != "b.example" {
		t.Errorf("forwarded_to on A = %q, want b.example", got)
	}
	if got := reportA[0].GetString("comment"); got != comment {
		t.Errorf("comment on A = %q, want it unchanged", got)
	}
	if got := activityRows(t, wa.f.app); got != activitiesA {
		t.Errorf("A stored %d activities for the Flag", got-activitiesA)
	}
	if got := activityRows(t, wb.f.app); got != activitiesB {
		t.Errorf("B stored %d activities for the Flag", got-activitiesB)
	}
	var flags int
	for _, app := range []core.App{wa.f.app, wb.f.app} {
		var n int
		if err := app.DB().NewQuery("SELECT COUNT(*) FROM activitypub_activities WHERE type = {:t}").Bind(dbx.Params{"t": "Flag"}).Row(&n); err != nil {
			t.Fatal(err)
		}
		flags += n
	}
	if flags != 0 {
		t.Errorf("%d Flag activities were stored", flags)
	}
}
