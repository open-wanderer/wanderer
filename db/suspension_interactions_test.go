package main

import (
	"encoding/json"
	"fmt"
	"net/http"
	"sort"
	"strings"
	"testing"

	"pocketbase/federation"
	"pocketbase/hooks"
	"pocketbase/moderation"
	"pocketbase/suspension"
	"pocketbase/util"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// dumpTable lists every row of a table, id and update time included, as sorted
// lines of column values.
func dumpTable(t *testing.T, app core.App, table string) []string {
	t.Helper()
	var rows []dbx.NullStringMap
	if err := app.DB().NewQuery("SELECT * FROM " + table).All(&rows); err != nil {
		t.Fatal(err)
	}
	lines := make([]string, 0, len(rows))
	for _, row := range rows {
		keys := make([]string, 0, len(row))
		for key := range row {
			keys = append(keys, key)
		}
		sort.Strings(keys)
		line := make([]string, 0, len(keys))
		for _, key := range keys {
			line = append(line, key+"="+row[key].String)
		}
		lines = append(lines, strings.Join(line, " | "))
	}
	sort.Strings(lines)
	return lines
}

func countRows(t *testing.T, app core.App, query string, params ...dbx.Params) int {
	t.Helper()
	q := app.DB().NewQuery(query)
	if len(params) > 0 {
		q.Bind(params[0])
	}
	var n int
	if err := q.Row(&n); err != nil {
		t.Fatal(err)
	}
	return n
}

// hiddenTarget is a trail or an account that a suspension hides, in the two
// ways it can be suspended.
type hiddenTarget struct {
	name    string
	author  *core.Record
	suspend func(w *interactionWorld)
}

func (w *interactionWorld) remoteAuthor(name string) *core.Record {
	w.t.Helper()
	return w.f.save("activitypub_actors", map[string]any{"preferred_username": name, "username": name,
		"domain": "remote.example", "iri": "https://remote.example/users/" + name, "is_local": false,
		"inbox": "https://remote.example/users/" + name + "/inbox"})
}

func (w *interactionWorld) superuserToken() string {
	w.t.Helper()
	admin := w.f.save("_superusers", map[string]any{"email": "root@example.com", "password": "test-password"})
	token, err := admin.NewAuthToken()
	if err != nil {
		w.t.Fatal(err)
	}
	return token
}

func TestSuspensionRefusesInteractions(t *testing.T) {
	w := newInteractionWorld(t)
	a, b, c := w.a, w.b, w.c
	remote := w.remoteAuthor("r")
	admin := w.superuserToken()

	targets := []hiddenTarget{
		{"suspended here", b, func(*interactionWorld) { setSuspension(t, w.f.app, b, true, false) }},
		{"suspended by its origin", remote, func(*interactionWorld) { setSuspension(t, w.f.app, remote, false, true) }},
	}
	kinds := []struct {
		name, path string
		// body builds the request for a trail or an account as the target.
		body func(actor *core.Record, target string) map[string]any
		// followee tells that the target is an account, not a trail.
		followee bool
		// rows counts what a stored request leaves behind.
		table string
	}{
		{"comment", "/api/collections/comments/records", func(actor *core.Record, target string) map[string]any {
			return map[string]any{"trail": target, "author": actor.Id, "text": "<p>nice</p>"}
		}, false, "comments"},
		{"summit log", "/api/collections/summit_logs/records", func(actor *core.Record, target string) map[string]any {
			return map[string]any{"trail": target, "author": actor.Id, "text": "<p>done</p>", "date": "2026-01-01 00:00:00.000Z"}
		}, false, "summit_logs"},
		{"like", "/api/collections/trail_like/records", func(actor *core.Record, target string) map[string]any {
			return map[string]any{"trail": target, "actor": actor.Id}
		}, false, "trail_like"},
		{"follow", "/api/collections/follows/records", func(actor *core.Record, target string) map[string]any {
			return map[string]any{"follower": actor.Id, "followee": target, "status": "accepted"}
		}, true, "follows"},
	}

	// A request that works, to show the answers below are about the target.
	own := w.trail(c, "open trail")
	for _, kind := range kinds {
		target := own.Id
		if kind.followee {
			target = c.Id
		}
		if status, raw := w.api.do(http.MethodPost, kind.path, w.api.token(a), kind.body(a, target)); status != http.StatusOK {
			t.Fatalf("control %s answered %d: %s", kind.name, status, raw)
		}
	}
	w.settle()

	for _, hidden := range targets {
		hidden := hidden
		trail := w.trail(hidden.author, hidden.name+" trail")
		before := map[string]int{}
		for _, kind := range kinds {
			before[kind.table] = countRows(t, w.f.app, "SELECT COUNT(*) FROM "+kind.table)
		}
		hidden.suspend(w)

		for _, kind := range kinds {
			kind := kind
			t.Run(hidden.name+"/"+kind.name, func(t *testing.T) {
				hiddenID, missingID := trail.Id, core.GenerateDefaultRandomId()
				if kind.followee {
					hiddenID = hidden.author.Id
				}
				// Whoever was refused is somebody who has not interacted with the
				// target before, so no unique index gets in the way.
				actor := b
				if hidden.author == b {
					actor = c
				}
				token := w.api.token(actor)
				missingStatus, missingBody := w.api.do(http.MethodPost, kind.path, token, kind.body(actor, missingID))
				hiddenStatus, hiddenBody := w.api.do(http.MethodPost, kind.path, token, kind.body(actor, hiddenID))
				if missingStatus != http.StatusBadRequest {
					t.Fatalf("a request for an id that does not exist answered %d: %s, so the comparison proves nothing", missingStatus, missingBody)
				}
				mask := func(body []byte) string {
					return normalized(strings.NewReplacer(missingID, "ID", hiddenID, "ID").Replace(string(body)))
				}
				if hiddenStatus != missingStatus || mask(hiddenBody) != mask(missingBody) {
					t.Errorf("the hidden target answered %d %s, a target that does not exist answers %d %s",
						hiddenStatus, hiddenBody, missingStatus, missingBody)
				}
				w.settle()
				if got := countRows(t, w.f.app, "SELECT COUNT(*) FROM "+kind.table); got != before[kind.table] {
					t.Errorf("%d rows of %s were stored for a hidden target", got-before[kind.table], kind.table)
				}
				if !kind.followee {
					if got := countRows(t, w.f.app, "SELECT like_count FROM trails WHERE id = {:id}", dbx.Params{"id": trail.Id}); got != 0 {
						t.Errorf("like_count of the hidden trail is %d", got)
					}
				}

				// A superuser is not refused.
				if kind.name == "like" || kind.name == "follow" {
					status, raw := w.api.do(http.MethodPost, kind.path, admin, kind.body(actor, hiddenID))
					if status != http.StatusOK {
						t.Errorf("a superuser was refused with %d: %s", status, raw)
					}
					w.settle()
				}
			})
		}

		setSuspension(t, w.f.app, hidden.author, false, false)
	}
}

func TestSuspensionTrailViewable(t *testing.T) {
	w := newInteractionWorld(t)
	a, b, c := w.a, w.b, w.c
	aUser, cUser := a.GetString("user"), c.GetString("user")

	public := w.trail(b, "public")
	private := w.f.save("trails", map[string]any{"name": "private", "author": b.Id})
	w.f.save("trail_share", map[string]any{"trail": private.Id, "actor": a.Id, "permission": "view"})
	w.f.save("trail_link_share", map[string]any{"trail": private.Id, "token": "link-token", "permission": "view"})

	viewable := func() map[string]bool {
		app := w.f.app
		return map[string]bool{
			"public trail":          util.TrailViewableByUser(app, public, aUser, ""),
			"shared with a":         util.TrailViewableByUser(app, private, aUser, ""),
			"link token":            util.TrailViewableByUser(app, private, cUser, "link-token"),
			"own trail":             util.TrailViewableByUser(app, private, b.GetString("user"), ""),
			"private without share": util.TrailViewableByUser(app, private, cUser, ""),
		}
	}
	want := map[string]bool{"public trail": true, "shared with a": true, "link token": true, "own trail": true, "private without share": false}
	if got := viewable(); fmt.Sprint(got) != fmt.Sprint(want) {
		t.Fatalf("before the suspension: %v, want %v", got, want)
	}
	setSuspension(t, w.f.app, b, true, false)
	for name, got := range viewable() {
		if got {
			t.Errorf("%s is viewable while its author is suspended", name)
		}
	}
	setSuspension(t, w.f.app, b, false, false)
	if got := viewable(); fmt.Sprint(got) != fmt.Sprint(want) {
		t.Fatalf("after the lift: %v, want %v", got, want)
	}
}

func TestSuspensionChangesNoData(t *testing.T) {
	w := newCaseWorld(t)
	a, b, c := w.a, w.b, w.c
	remote := w.remoteAuthor("r")

	// b's own content and everything others attached to it.
	trail := w.trail(b, "trail of b")
	list := w.f.save("lists", map[string]any{"name": "list of b", "author": b.Id, "public": true, "trails": []string{trail.Id}})
	comment := w.f.save("comments", map[string]any{"trail": trail.Id, "author": b.Id, "text": "comment of b"})
	w.f.save("summit_logs", map[string]any{"trail": trail.Id, "author": b.Id, "text": "log of b"})
	w.f.save("trail_like", map[string]any{"trail": trail.Id, "actor": b.Id})
	w.f.save("follows", map[string]any{"follower": b.Id, "followee": a.Id, "status": "accepted"})
	w.f.save("follows", map[string]any{"follower": b.Id, "followee": remote.Id, "status": "accepted"})
	w.f.save("trail_share", map[string]any{"trail": w.f.save("trails", map[string]any{"name": "private of b", "author": b.Id}).Id,
		"actor": a.Id, "permission": "view"})
	w.f.save("list_share", map[string]any{"list": w.f.save("lists", map[string]any{"name": "private list of b", "author": b.Id}).Id,
		"actor": a.Id, "permission": "view"})
	w.f.save("api_tokens", map[string]any{"name": "key", "user": b.GetString("user")})
	// Content of the others on b's trail, and notifications in both directions.
	w.interactionRound(c, b, "on b")
	w.interactionRound(b, a, "from b")
	w.interactionRound(a, b, "to b")
	w.settle()

	tables := []string{"follows", "comments", "summit_logs", "trail_like", "trail_share", "list_share", "lists", "trails",
		"notifications", "settings", "api_tokens", "trail_link_share", "waypoints"}
	snapshot := func() map[string][]string {
		w.settle()
		state := map[string][]string{}
		for _, table := range tables {
			state[table] = dumpTable(t, w.f.app, table)
		}
		return state
	}
	sameState := func(when string, before, after map[string][]string) {
		t.Helper()
		for _, table := range tables {
			if strings.Join(before[table], "\n") != strings.Join(after[table], "\n") {
				t.Errorf("%s changed %s:\nbefore (%d):\n  %s\nafter (%d):\n  %s", table, when,
					len(before[table]), strings.Join(before[table], "\n  "), len(after[table]), strings.Join(after[table], "\n  "))
			}
		}
	}
	for _, table := range []string{"follows", "comments", "summit_logs", "trail_like", "trail_share", "list_share", "lists", "notifications", "settings", "api_tokens"} {
		if len(dumpTable(t, w.f.app, table)) == 0 {
			t.Fatalf("the world holds no row of %s, so the comparison proves nothing", table)
		}
	}

	// Reports on the list and the comment of the suspended author.
	token := w.api.token(c)
	for _, report := range []struct{ kind, id string }{{"list", list.Id}, {"comment", comment.Id}} {
		if status, raw := w.send(token, "", report.kind, report.id, "spam"); status != http.StatusOK {
			t.Fatalf("report of a %s answered %d: %s", report.kind, status, raw)
		}
	}
	w.settle()
	sameAsReported := func(when string) {
		t.Helper()
		for kind, record := range map[string]*core.Record{"list": list, "comment": comment} {
			found, err := moderation.LoadCase(w.f.app, kind, hooks.ReportTargetIRI(kind, record))
			if err != nil {
				t.Fatal(err)
			}
			if len(found.Reports) != 1 || found.Reports[0].Compare != "same" || !found.Exists {
				t.Errorf("the case of the %s %s says %+v, want the content to be the same as at the time of the report", kind, when, found.Reports)
			}
		}
	}
	sameAsReported("before the suspension")

	before := snapshot()
	open, err := moderation.CountOpenForActor(w.f.app, b.Id)
	if err != nil {
		t.Fatal(err)
	}
	if open != 2 {
		t.Fatalf("%d open reports against b, want 2", open)
	}
	if _, err := suspension.Suspend(w.f.app, b.Id, open); err != nil {
		t.Fatal(err)
	}
	suspension.WaitForIndexing()
	sameState("while the account is suspended", before, snapshot())
	sameAsReported("while the account is suspended")

	if _, err := suspension.Unsuspend(w.f.app, b.Id); err != nil {
		t.Fatal(err)
	}
	suspension.WaitForIndexing()
	sameState("after the suspension is lifted", before, snapshot())
	sameAsReported("after the suspension is lifted")
}

func TestSuspensionAdminDelete(t *testing.T) {
	for _, suspended := range []bool{false, true} {
		t.Run(fmt.Sprintf("suspended=%v", suspended), func(t *testing.T) { adminDeletesUser(t, suspended) })
	}
}

func adminDeletesUser(t *testing.T, suspended bool) {
	w := newDeleteWorld(t)
	b, c := w.localAccount("b"), w.localAccount("c")
	follower := w.remoteActor("follower", "follower.example")
	followee := w.remoteActor("followee", "followee.example")
	sharedWith := w.remoteActor("shared", "shared.example")
	w.follow(follower, b)
	w.follow(b, followee)
	w.peerInstance("peer.example")

	trail := w.f.save("trails", map[string]any{"name": "trail of b", "author": b.Id, "public": true})
	otherTrail := w.f.save("trails", map[string]any{"name": "trail of c", "author": c.Id, "public": true})
	w.f.save("lists", map[string]any{"name": "list of b", "author": b.Id, "public": true, "trails": []string{trail.Id}})
	w.comment(otherTrail, b, "comment of b")
	w.comment(trail, c, "comment of c")
	w.f.save("summit_logs", map[string]any{"trail": otherTrail.Id, "author": b.Id, "text": "log of b"})
	w.f.save("trail_like", map[string]any{"trail": otherTrail.Id, "actor": b.Id})
	w.f.save("trail_like", map[string]any{"trail": trail.Id, "actor": c.Id})
	w.f.save("follows", map[string]any{"follower": c.Id, "followee": b.Id, "status": "accepted"})
	w.f.save("follows", map[string]any{"follower": b.Id, "followee": c.Id, "status": "accepted"})
	w.f.save("trail_share", map[string]any{"trail": w.f.save("trails", map[string]any{"name": "shared", "author": b.Id}).Id,
		"actor": sharedWith.Id, "permission": "view"})
	w.f.save("blocks", map[string]any{"blocker": b.Id, "blocked": c.Id})
	w.f.save("blocks", map[string]any{"blocker": c.Id, "blocked": b.Id})
	w.report("trail", otherTrail, b, "spam")
	w.report("trail", trail, c, "spam")
	w.settle()

	recipients, err := federation.ActorDeleteRecipients(w.f.app, b)
	if err != nil {
		t.Fatal(err)
	}
	if len(recipients) < 3 {
		t.Fatalf("the account has %d recipients before the suspension, want the follower, the followee, the peer and the share", len(recipients))
	}

	if suspended {
		open, err := moderation.CountOpenForActor(w.f.app, b.Id)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := suspension.Suspend(w.f.app, b.Id, open); err != nil {
			t.Fatal(err)
		}
		suspension.WaitForIndexing()
		if hidden, err := util.UserSuspended(w.f.app, b.GetString("user")); err != nil || !hidden {
			t.Fatalf("the account is not suspended: %v %v", hidden, err)
		}
		after, err := federation.ActorDeleteRecipients(w.f.app, b)
		if err != nil {
			t.Fatal(err)
		}
		if strings.Join(sortedCopy(after), ",") != strings.Join(sortedCopy(recipients), ",") {
			t.Fatalf("the suspension changed the recipients from %v to %v", recipients, after)
		}
	}

	w.settle()
	w.deliveries.reset()
	status, raw := w.call(http.MethodDelete, "/api/collections/users/records/"+b.GetString("user"), w.admin, nil)
	if status != http.StatusNoContent {
		t.Fatalf("the superuser's delete of a suspended user answered %d: %s", status, raw)
	}
	w.settle()

	// Nothing of the user is left.
	for _, row := range []struct{ name, query string }{
		{"user", "SELECT COUNT(*) FROM users WHERE id = {:user}"},
		{"actor", "SELECT COUNT(*) FROM activitypub_actors WHERE id = {:actor}"},
		{"trails", "SELECT COUNT(*) FROM trails WHERE author = {:actor}"},
		{"lists", "SELECT COUNT(*) FROM lists WHERE author = {:actor}"},
		{"comments", "SELECT COUNT(*) FROM comments WHERE author = {:actor}"},
		{"summit logs", "SELECT COUNT(*) FROM summit_logs WHERE author = {:actor}"},
		{"likes", "SELECT COUNT(*) FROM trail_like WHERE actor = {:actor}"},
		{"likes on its trails", "SELECT COUNT(*) FROM trail_like WHERE trail NOT IN (SELECT id FROM trails)"},
		{"follows", "SELECT COUNT(*) FROM follows WHERE follower = {:actor} OR followee = {:actor}"},
		{"blocks", "SELECT COUNT(*) FROM blocks WHERE blocker = {:actor} OR blocked = {:actor}"},
		{"reports", "SELECT COUNT(*) FROM reports WHERE reporter = {:actor} OR target_actor = {:actor}"},
		{"shares", "SELECT COUNT(*) FROM trail_share WHERE trail NOT IN (SELECT id FROM trails)"},
		{"settings", "SELECT COUNT(*) FROM settings WHERE user = {:user}"},
	} {
		if n := w.count(row.query, dbx.Params{"user": b.GetString("user"), "actor": b.Id}); n != 0 {
			t.Errorf("%d rows of %s are left", n, row.name)
		}
	}

	// One Delete of the account reaches each recipient it had before the
	// suspension, and nobody else.
	delivered := map[string]int{}
	for _, line := range w.deliveries.all() {
		method, rest, _ := strings.Cut(line, " ")
		inbox, body, _ := strings.Cut(rest, " ")
		var activity struct {
			Type   string `json:"type"`
			Object any    `json:"object"`
		}
		if method != http.MethodPost || json.Unmarshal([]byte(body), &activity) != nil {
			continue
		}
		if activity.Type == "Delete" && activity.Object == b.GetString("iri") {
			delivered[inbox]++
		}
	}
	// Recipients on this server are delivered to without a request.
	remoteRecipients := []string{}
	for _, inbox := range recipients {
		if !strings.HasPrefix(inbox, "https://example.com/") {
			remoteRecipients = append(remoteRecipients, inbox)
		}
	}
	if len(remoteRecipients) < 3 {
		t.Fatalf("%d remote recipients before the suspension: %v", len(remoteRecipients), recipients)
	}
	for _, inbox := range remoteRecipients {
		if delivered[inbox] != 1 {
			t.Errorf("%s received %d Delete activities of the account, want 1", inbox, delivered[inbox])
		}
	}
	for inbox := range delivered {
		if !contains(remoteRecipients, inbox) {
			t.Errorf("%s received a Delete of the account without being a recipient before the suspension", inbox)
		}
	}
}

func sortedCopy(values []string) []string {
	out := append([]string(nil), values...)
	sort.Strings(out)
	return out
}

func contains(values []string, value string) bool {
	for _, v := range values {
		if v == value {
			return true
		}
	}
	return false
}
