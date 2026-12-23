package main

import (
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"testing"

	"github.com/pocketbase/pocketbase/core"
)

type auditDisposition string

const (
	// The ListRule hides rows whose subject is covered by one of the viewer's blocks.
	auditBlockClause auditDisposition = "blockClause"
	// The ListRule limits the rows to the viewer's own.
	auditOwnRows auditDisposition = "ownRows"
	// Clients read the collection for one follower and followee only.
	auditPairOnly auditDisposition = "pairOnly"
	// No client lists the collection with the viewer's auth.
	auditWriteOnly auditDisposition = "writeOnly"
)

// followsPairRule is the follows rule clients rely on: no block clause, only the suspension checks.
const followsPairRule = "follower.suspended_at = null && follower.origin_suspended != true && followee.suspended_at = null && followee.origin_suspended != true"

// auditRow explains one relation from a collection to activitypub_actors.
type auditRow struct {
	collection, field string
	disposition       auditDisposition
	// blockClause: the rule expression the block clause tests, and whether
	// show_blocked can lift it for one author.
	subject string
	reveal  bool
	// ownRows: a fragment the ListRule must contain.
	ownRule string
	// writeOnly: the collection has no list and view rule, so only superusers read it.
	superuserOnly bool
	reason        string
	coveredBy     string
}

// auditedRelations lists every relation to activitypub_actors. A client that
// lists a collection with the viewer's auth gets no row of a blocked author
// unless the rule says so, because the clients no longer filter on their own.
var auditedRelations = []auditRow{
	{collection: "trails", field: "author", disposition: auditBlockClause, subject: "author", reveal: true,
		reason:    "public and shared trails of a blocked author drop out of lists and expands",
		coveredBy: "TestBlockRuleTruthTable"},
	{collection: "lists", field: "author", disposition: auditBlockClause, subject: "author", reveal: true,
		reason:    "same clause as trails on the list author",
		coveredBy: "TestBlockRuleTruthTable"},
	{collection: "summit_logs", field: "author", disposition: auditBlockClause, subject: "author", reveal: true,
		reason:    "logs of a blocked author drop out of the logs of a trail and of the profile statistics",
		coveredBy: "TestBlockRuleTruthTable"},
	{collection: "comments", field: "author", disposition: auditBlockClause, subject: "author", reveal: true,
		reason:    "comments of a blocked author drop out of the comment thread and keep its paging",
		coveredBy: "TestBlockCommentThreadPagesOnlyVisibleComments"},
	{collection: "trail_like", field: "actor", disposition: auditBlockClause, subject: "actor", reveal: true,
		reason:    "likes by a blocked actor drop out of the like list of a trail",
		coveredBy: "TestBlockRuleTruthTable"},
	{collection: "profile_feed", field: "actor", disposition: auditBlockClause, subject: "actor", reveal: true,
		reason:    "the feed of a blocked profile is empty unless the profile is revealed",
		coveredBy: "TestBlockProfileFeedReveal"},
	{collection: "trail_share", field: "actor", disposition: auditBlockClause, subject: "trail.author",
		reason:    "a share row on a trail of a blocked author is hidden; the share is cut at block time as well",
		coveredBy: "TestBlockRuleTruthTable"},
	{collection: "list_share", field: "actor", disposition: auditBlockClause, subject: "list.author",
		reason:    "a share row on a list of a blocked author is hidden; the share is cut at block time as well",
		coveredBy: "TestBlockRuleTruthTable"},

	{collection: "feed", field: "actor", disposition: auditOwnRows, ownRule: "actor.user = @request.auth.id",
		reason:    "a user lists their own feed only; rows of a blocked author are deleted at block time and the item is gated on read",
		coveredBy: "TestBlockFeedItemGate"},
	{collection: "notifications", field: "recipient", disposition: auditOwnRows, ownRule: "@request.auth.id = recipient.user",
		reason:    "a user lists their own notifications only",
		coveredBy: "TestBlockSideEffects"},
	{collection: "notifications", field: "author", disposition: auditOwnRows, ownRule: "@request.auth.id = recipient.user",
		reason:    "notifications caused by a blocked author are deleted at block time and none are written afterwards",
		coveredBy: "TestBlockSilencesNotifications"},
	{collection: "blocks", field: "blocker", disposition: auditOwnRows, ownRule: "blocker.user = @request.auth.id",
		reason:    "a user lists their own blocks only",
		coveredBy: "TestBlockRuleTruthTable"},
	{collection: "blocks", field: "blocked", disposition: auditOwnRows, ownRule: "blocker.user = @request.auth.id",
		reason:    "the blocked actor is the other end of the user's own block row",
		coveredBy: "TestBlockRuleTruthTable"},

	{collection: "follows", field: "follower", disposition: auditPairOnly,
		reason:    "clients read it with follower and followee set, to show one follow state; follower lists come from the remote profile route",
		coveredBy: "TestViewerBlockFollowsPairOnly"},
	{collection: "follows", field: "followee", disposition: auditPairOnly,
		reason:    "same read as the follower field",
		coveredBy: "TestViewerBlockFollowsPairOnly"},

	{collection: "waypoints", field: "author", disposition: auditWriteOnly,
		reason:    "clients create, change and delete waypoints; they come back inside a direct trail read, which the notice covers; the shared path of its rule has the clause",
		coveredBy: "TestBlockShareGrantsNothing"},
	{collection: "reports", field: "reporter", disposition: auditWriteOnly, superuserOnly: true,
		reason:    "no list or view rule, only superusers read reports",
		coveredBy: "TestReportResponseHidesRecord"},
	{collection: "reports", field: "target_actor", disposition: auditWriteOnly, superuserOnly: true,
		reason:    "no list or view rule, only superusers read reports",
		coveredBy: "TestReportResponseHidesRecord"},
}

// auditedRoutes lists the custom reads that clients use for content of other
// instances and for follower lists. Each keeps blocked authors out for the
// blocker by running the collection rules or by filtering the actor ids.
var auditedRoutes = []struct{ route, how, coveredBy string }{
	{"GET /remote/trail/{id}", "expanded summit logs and comments go through the collection view rules", "TestBlockRemoteRoutesReveal"},
	{"GET /remote/trail/{id}/comments", "the comment list rule runs in SQL before paging", "TestBlockRemoteRoutesReveal"},
	{"GET /remote/list/{id}", "expanded trails go through the trail view rule in expand context", "TestBlockRemoteRoutesReveal"},
	{"GET /remote/profile/{handle}/follows", "the page is filtered by actor id after the viewer's blocks are read", "TestRemoteProfileFollowsListHidesBlockedActors"},
}

func ptrString(value *string) string {
	if value == nil {
		return ""
	}
	return *value
}

// testFunctions returns the names of the top-level tests in the given package directories.
func testFunctions(t *testing.T, dirs ...string) map[string]bool {
	t.Helper()
	declared := regexp.MustCompile(`(?m)^func (Test\w+)\(`)
	names := map[string]bool{}
	for _, dir := range dirs {
		files, err := filepath.Glob(filepath.Join(dir, "*_test.go"))
		if err != nil {
			t.Fatal(err)
		}
		for _, file := range files {
			source, err := os.ReadFile(file)
			if err != nil {
				t.Fatal(err)
			}
			for _, match := range declared.FindAllStringSubmatch(string(source), -1) {
				names[match[1]] = true
			}
		}
	}
	return names
}

func TestBlockSurfaceAudit(t *testing.T) {
	f := newRecordHooksFixture(t)
	actors, err := f.app.FindCollectionByNameOrId("activitypub_actors")
	if err != nil {
		t.Fatal(err)
	}
	collections, err := f.app.FindAllCollections()
	if err != nil {
		t.Fatal(err)
	}

	found := map[string]*core.Collection{}
	for _, collection := range collections {
		if strings.HasPrefix(collection.Name, "_") {
			continue
		}
		for _, field := range collection.Fields {
			if relation, ok := field.(*core.RelationField); ok && relation.CollectionId == actors.Id {
				found[collection.Name+"."+relation.Name] = collection
			}
		}
	}

	audited := map[string]auditRow{}
	for _, row := range auditedRelations {
		key := row.collection + "." + row.field
		if _, twice := audited[key]; twice {
			t.Errorf("%s is audited twice", key)
		}
		audited[key] = row
	}
	for key := range found {
		if _, ok := audited[key]; !ok {
			t.Errorf("unaudited relation to activitypub_actors: %s; add it to auditedRelations with the rule that keeps blocked authors out", key)
		}
	}
	for key := range audited {
		if _, ok := found[key]; !ok {
			t.Errorf("audited relation %s no longer exists", key)
		}
	}

	known := testFunctions(t, ".", "routes")
	for _, row := range auditedRelations {
		key := row.collection + "." + row.field
		collection, ok := found[key]
		if !ok {
			continue
		}
		if row.reason == "" {
			t.Errorf("%s has no reason", key)
		}
		if !known[row.coveredBy] {
			t.Errorf("%s: coveredBy %q is not a test function", key, row.coveredBy)
		}
		rule := ""
		if collection.ListRule != nil {
			rule = *collection.ListRule
		}
		var want []string
		switch row.disposition {
		case auditBlockClause:
			want = []string{"@request.auth.user_blocked_actors_via_user.actors !~ " + row.subject}
			if row.reveal {
				want = append(want, "@request.query.show_blocked = "+row.subject)
			}
		case auditOwnRows:
			want = []string{row.ownRule}
		case auditPairOnly:
			if rule != followsPairRule {
				t.Errorf("%s: ListRule changed to %q; clients read it for one pair, so check that no block clause is needed and update this test", key, rule)
			}
		case auditWriteOnly:
			if row.superuserOnly && (collection.ListRule != nil || collection.ViewRule != nil) {
				t.Errorf("%s: the collection is expected to have no list and view rule, but has %q and %q", key, rule, ptrString(collection.ViewRule))
			}
		default:
			t.Errorf("%s: unknown disposition %q", key, row.disposition)
		}
		for _, fragment := range want {
			if !strings.Contains(rule, fragment) {
				t.Errorf("%s (%s): ListRule lacks %q: %s", key, row.disposition, fragment, rule)
			}
		}
	}

	routes := map[string]bool{}
	for _, route := range auditedRoutes {
		if routes[route.route] {
			t.Errorf("route %s is audited twice", route.route)
		}
		routes[route.route] = true
		if !known[route.coveredBy] {
			t.Errorf("%s: coveredBy %q is not a test function", route.route, route.coveredBy)
		}
	}
	if len(routes) == 0 {
		t.Error("no routes audited")
	}

	if t.Failed() {
		keys := make([]string, 0, len(found))
		for key := range found {
			keys = append(keys, key)
		}
		slices.Sort(keys)
		t.Logf("relations found: %v", keys)
	}
}
