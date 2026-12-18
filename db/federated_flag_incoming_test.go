package main

import (
	"encoding/json"
	"net/url"
	"slices"
	"strconv"
	"strings"
	"testing"

	"pocketbase/federation"
	"pocketbase/hooks"
	"pocketbase/moderation"
	"pocketbase/util"

	"github.com/pocketbase/pocketbase/core"
)

const flagServerIRI = "https://remote.example/actor"

// flagWorld is a report world that receives Flags from a server named
// remote.example.
type flagWorld struct {
	*digestWorld
	srv *core.Record
	n   int
}

func newFlagWorld(t *testing.T) *flagWorld {
	t.Helper()
	previous := util.FlagRateLimiter
	util.FlagRateLimiter = util.NewFlagRateLimiter()
	t.Cleanup(func() { util.FlagRateLimiter = previous })
	w := &flagWorld{digestWorld: newDigestWorld(t)}
	w.srv = w.instanceActor("remote.example")
	return w
}

func (w *flagWorld) instanceActor(host string) *core.Record {
	w.t.Helper()
	return w.f.save("activitypub_actors", map[string]any{"preferred_username": federation.InstanceActorUsername,
		"username": "Wanderer at " + host, "domain": host, "iri": "https://" + host + "/actor",
		"inbox": "https://" + host + "/inbox", "is_local": false, "actor_type": "instance", "public_key": "KEY"})
}

// address is the address a Flag uses for a record of this server.
func address(kind string, record *core.Record) string {
	if iri := record.GetString("iri"); iri != "" {
		return iri
	}
	return hooks.ComputedReportIRI(kind, record.Id)
}

// flag delivers a Flag signed by signer to recipient and returns its id. An
// empty content is left out of the Flag.
func (w *flagWorld) flag(signer, recipient *core.Record, content string, objects ...string) string {
	w.t.Helper()
	w.n++
	id := signer.GetString("iri") + "#flags/" + strconv.Itoa(w.n)
	return w.flagWithID(signer, recipient, id, content, objects...)
}

func (w *flagWorld) flagWithID(signer, recipient *core.Record, id, content string, objects ...string) string {
	w.t.Helper()
	if objects == nil {
		objects = []string{}
	}
	document := map[string]any{"id": id, "type": "Flag", "actor": signer.GetString("iri"), "object": objects}
	if content != "" {
		document["content"] = content
	}
	body, err := json.Marshal(document)
	if err != nil {
		w.t.Fatal(err)
	}
	activity, err := federation.UnmarshalInboxActivity(body)
	if err != nil {
		w.t.Fatal(err)
	}
	if err := federation.ProcessInboxActivity(w.f.app, signer, recipient, activity); err != nil {
		w.t.Fatalf("a Flag answered with %v", err)
	}
	return id
}

func (w *flagWorld) kinds() []string {
	w.t.Helper()
	var kinds []string
	if err := w.f.app.DB().NewQuery("SELECT target_kind FROM reports ORDER BY rowid").Column(&kinds); err != nil {
		w.t.Fatal(err)
	}
	return kinds
}

func (w *flagWorld) caseReports(kind, iri string) []moderation.Report {
	w.t.Helper()
	found, err := moderation.LoadCase(w.f.app, kind, iri)
	if err != nil {
		w.t.Fatal(err)
	}
	return found.Reports
}

func TestIncomingFlagReports(t *testing.T) {
	w := newFlagWorld(t)
	bob, carl := w.b, w.c
	items := w.items(bob, true)
	commentOfCarl := w.f.save("comments", map[string]any{"trail": items["trail"].Id, "author": carl.Id, "text": "comment of carl"})
	w.settle()

	t.Run("one report for each object", func(t *testing.T) {
		const comment = "Spam and abuse"
		id := w.flag(w.srv, bob, comment,
			address("actor", bob), address("trail", items["trail"]), address("list", items["list"]),
			address("summit_log", items["summit_log"]), address("comment", commentOfCarl))

		if got, want := w.kinds(), []string{"trail", "list", "summit_log", "comment"}; !slices.Equal(got, want) {
			t.Fatalf("reports of kinds %v, want %v", got, want)
		}
		authors := map[string]string{"trail": bob.Id, "list": bob.Id, "summit_log": bob.Id, "comment": carl.Id}
		records := map[string]*core.Record{"trail": items["trail"], "list": items["list"], "summit_log": items["summit_log"], "comment": commentOfCarl}
		for _, row := range w.reportRows() {
			kind := row.GetString("target_kind")
			for field, want := range map[string]string{
				"source": "server", "reporter": w.srv.Id, "category": "other", "comment": comment, "uri": id,
				"status": "open", "target_actor": authors[kind], "target_id": records[kind].Id,
				"target_iri": address(kind, records[kind]), "forwarded_to": "", "action": "",
			} {
				if got := row.GetString(field); got != want {
					t.Errorf("%s report: %s = %q, want %q", kind, field, got, want)
				}
			}
			if snapshot := row.GetString("snapshot"); len(snapshot) < 10 || strings.Contains(snapshot, "dropped") {
				t.Errorf("%s report: snapshot %q", kind, snapshot)
			}
			if row.GetBool("attachment_dropped") {
				t.Errorf("%s report: attachment_dropped is set", kind)
			}
			if reports := w.caseReports(kind, address(kind, records[kind])); len(reports) != 1 {
				t.Errorf("the case of the %s has %d reports, want 1", kind, len(reports))
			}
		}
	})

	t.Run("an actor alone", func(t *testing.T) {
		w.flag(w.srv, bob, "", address("actor", w.a))
		rows := w.reportRows()
		last := rows[len(rows)-1]
		if last.GetString("target_kind") != "actor" || last.GetString("target_id") != w.a.Id || last.GetString("comment") != "" {
			t.Fatalf("got %s %s %q", last.GetString("target_kind"), last.GetString("target_id"), last.GetString("comment"))
		}
	})

	t.Run("an actor next to content of someone else", func(t *testing.T) {
		before := len(w.reportRows())
		other := w.publicTrail(w.a, "trail of a")
		w.flag(w.srv, bob, "", address("actor", bob), address("trail", other))
		rows := w.reportRows()
		if len(rows) != before+2 {
			t.Fatalf("%d new reports, want 2", len(rows)-before)
		}
		got := []string{rows[len(rows)-2].GetString("target_kind"), rows[len(rows)-1].GetString("target_kind")}
		if !slices.Equal(got, []string{"actor", "trail"}) {
			t.Fatalf("new reports of kinds %v", got)
		}
	})
}

func TestIncomingFlagDrops(t *testing.T) {
	w := newFlagWorld(t)
	bob := w.b
	trail := w.publicTrail(bob, "Ridge walk")
	trailIRI := address("trail", trail)
	origin := func() string {
		parsed, err := url.Parse(trailIRI)
		if err != nil {
			t.Fatal(err)
		}
		return parsed.Scheme + "://" + parsed.Host
	}()

	remoteAuthor := w.remoteActor("rita")
	remoteTrail := w.f.save("trails", map[string]any{"name": "remote", "author": remoteAuthor.Id, "public": true,
		"iri": "https://remote.example/trails/1"})
	remoteComment := w.f.save("comments", map[string]any{"trail": trail.Id, "author": remoteAuthor.Id, "text": "from afar",
		"iri": "https://remote.example/comments/1"})
	privateTrail := w.f.save("trails", map[string]any{"name": "private", "author": bob.Id, "public": false})
	sharedTrail := w.f.save("trails", map[string]any{"name": "shared", "author": bob.Id, "public": false})
	w.f.save("trail_share", map[string]any{"trail": sharedTrail.Id, "actor": w.a.Id, "permission": "view"})
	gone := w.publicTrail(bob, "gone")
	goneIRI := address("trail", gone)
	if err := w.f.app.Delete(gone); err != nil {
		t.Fatal(err)
	}
	suspendedTrail := w.publicTrail(w.c, "of a suspended author")
	setSuspension(t, w.f.app, w.c, true, false)

	hidden := w.account("hidden")
	settings, err := w.f.app.FindFirstRecordByData("settings", "user", hidden.GetString("user"))
	if err != nil {
		t.Fatal(err)
	}
	settings.Set("privacy", map[string]any{"account": "private"})
	if err := w.f.app.SaveNoValidate(settings); err != nil {
		t.Fatal(err)
	}
	if err := federation.InitInstanceActor(w.f.app); err != nil {
		t.Fatal(err)
	}
	local, err := federation.FindLocalInstanceActor(w.f.app)
	if err != nil {
		t.Fatal(err)
	}

	for name, iri := range map[string]string{
		"remote trail":                    address("trail", remoteTrail),
		"remote comment on a local trail": address("comment", remoteComment),
		"private trail":                   address("trail", privateTrail),
		"trail shared but not public":     address("trail", sharedTrail),
		"trail of a suspended author":     address("trail", suspendedTrail),
		"deleted trail":                   goneIRI,
		"waypoint":                        origin + "/api/v1/waypoint/abcdefghijklmno",
		"local instance actor":            local.GetString("iri"),
		"private profile":                 address("actor", hidden),
		"unknown path":                    origin + "/nothing/here",
		"trail on another host":           "https://other.example" + strings.TrimPrefix(trailIRI, origin),
	} {
		t.Run(name, func(t *testing.T) {
			util.FlagRateLimiter = util.NewFlagRateLimiter()
			// A neutral recipient: the delivery of a Flag to a suspended
			// account is dropped before it reaches the reports.
			w.flag(w.srv, w.a, "", iri)
			if rows := w.reportRows(); len(rows) != 0 {
				t.Fatalf("%d reports were stored", len(rows))
			}
		})
	}

	t.Run("a dropped object does not hold back the others", func(t *testing.T) {
		util.FlagRateLimiter = util.NewFlagRateLimiter()
		w.flag(w.srv, w.a, "", address("trail", privateTrail), address("trail", suspendedTrail), trailIRI)
		if got := w.kinds(); !slices.Equal(got, []string{"trail"}) {
			t.Fatalf("reports of kinds %v", got)
		}
	})
}

func TestIncomingFlagNothingLeft(t *testing.T) {
	w := newFlagWorld(t)
	trail := w.publicTrail(w.b, "Ridge walk")
	private := w.f.save("trails", map[string]any{"name": "private", "author": w.b.Id, "public": false})
	w.settle()

	w.flag(w.srv, w.b, "text", address("trail", private))
	w.flag(w.srv, w.b, "text")
	w.wantMails(0)
	if rows := w.reportRows(); len(rows) != 0 {
		t.Fatalf("%d reports were stored", len(rows))
	}

	w.flag(w.srv, w.b, "", address("trail", trail))
	rows := w.reportRows()
	if len(rows) != 1 || rows[0].GetString("comment") != "" {
		t.Fatalf("%d reports, comment %q", len(rows), rows[0].GetString("comment"))
	}
}

func TestIncomingFlagDuplicates(t *testing.T) {
	w := newFlagWorld(t)
	trail := w.publicTrail(w.b, "Ridge walk")
	iri := address("trail", trail)
	other, third := w.instanceActor("second.example"), w.instanceActor("third.example")

	id := w.flag(w.srv, w.b, "first", iri)
	w.flagWithID(w.srv, w.b, id, "first", iri)
	if rows := w.reportRows(); len(rows) != 1 {
		t.Fatalf("the same Flag twice stored %d reports", len(rows))
	}

	w.flag(w.srv, w.b, "again", iri)
	if rows := w.reportRows(); len(rows) != 1 || rows[0].GetString("comment") != "first" {
		t.Fatalf("a second Flag while the first report is open left %d reports", len(rows))
	}

	if _, err := w.f.app.DB().NewQuery("UPDATE reports SET status = 'resolved', action = 'dismissed'").Execute(); err != nil {
		t.Fatal(err)
	}
	w.flag(w.srv, w.b, "after the review", iri)
	if rows := w.reportRows(); len(rows) != 2 {
		t.Fatalf("a Flag after the review left %d reports, want 2", len(rows))
	}

	w.flag(other, w.b, "from the second server", iri)
	reports := w.caseReports("trail", iri)
	open := 0
	for _, report := range reports {
		if report.Status == "open" {
			open++
		}
	}
	if open != 2 {
		t.Fatalf("the case has %d open reports of %d, want 2 from two servers", open, len(reports))
	}

	before := len(w.reportRows())
	w.flag(third, w.b, "", iri, iri)
	w.flag(w.srv, w.b, "", iri+"/")
	if rows := w.reportRows(); len(rows) != before+1 {
		t.Fatalf("an address twice and an address with a slash stored %d reports, want 1", len(rows)-before)
	}
}

func TestIncomingFlagMail(t *testing.T) {
	local := newDigestWorld(t)
	localTrail := local.trail("Ridge walk")
	local.report(local.a, "trail", localTrail, "spam")
	local.wantMails(1)
	wantSubject := local.messages()[0].Message.Subject

	w := newFlagWorld(t)
	trail := w.trail("Ridge walk")
	private := w.f.save("trails", map[string]any{"name": "private", "author": w.b.Id, "public": false})
	w.settle()

	w.flag(w.srv, w.b, "", address("trail", private))
	w.wantMails(0)

	w.flag(w.srv, w.b, "", address("trail", trail))
	w.wantMails(1)
	w.wantSubject(wantSubject)

	w.flag(w.srv, w.b, "", address("trail", private))
	w.wantMails(1)
}

func TestIncomingFlagPersonSigner(t *testing.T) {
	w := newFlagWorld(t)
	trail := w.publicTrail(w.b, "Ridge walk")
	person := w.f.save("activitypub_actors", map[string]any{"preferred_username": "p", "username": "p",
		"domain": "pleroma.example", "iri": "https://pleroma.example/users/p", "inbox": "https://pleroma.example/users/p/inbox",
		"is_local": false, "actor_type": "person", "public_key": "KEY"})

	w.flagWithID(person, w.b, "https://pleroma.example/activities/1", "from a person", address("trail", trail))
	rows := w.reportRows()
	if len(rows) != 1 || rows[0].GetString("reporter") != person.Id || rows[0].GetString("source") != "server" {
		t.Fatalf("got %d reports", len(rows))
	}
	reports := w.caseReports("trail", address("trail", trail))
	if len(reports) != 1 || reports[0].Reporter == nil {
		t.Fatalf("the case has %d reports", len(reports))
	}
	reporter := reports[0].Reporter
	if reporter.IsServer || reporter.Handle != "@p@pleroma.example" || reporter.Host != "pleroma.example" {
		t.Fatalf("reporter = %+v", reporter)
	}
}
