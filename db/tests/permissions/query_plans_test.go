package permissions_test

import (
	"encoding/json"
	"net/http"
	"net/url"
	"slices"
	"strings"
	"testing"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

type queryPlanFixture struct {
	app *core.BaseApp
}

func (f queryPlanFixture) user(t *testing.T, name string, privacy string) (*core.Record, *core.Record) {
	t.Helper()
	user := saveRulesTestRecord(t, f.app, "users", map[string]any{
		"username": name, "password": "test-password", "email": name + "@example.com",
	})
	saveRulesTestRecord(t, f.app, "settings", map[string]any{
		"user": user.Id, "language": "en", "unit": "metric", "mapFocus": "trails",
		"privacy": map[string]any{"account": privacy},
	})
	actor := saveRulesTestRecord(t, f.app, "activitypub_actors", map[string]any{
		"username": name, "preferred_username": name, "domain": "example.com", "user": user.Id,
		"is_local": true, "public_key": "test-key",
		"iri": "https://example.com/" + name, "inbox": "https://example.com/" + name + "/inbox",
	})
	return user, actor
}

func (f queryPlanFixture) trail(t *testing.T, author *core.Record, public bool, distance, gain, loss, duration float64) *core.Record {
	t.Helper()
	return saveRulesTestRecord(t, f.app, "trails", map[string]any{
		"name": "trail", "author": author.Id, "public": public,
		"distance": distance, "elevation_gain": gain, "elevation_loss": loss, "duration": duration,
	})
}

type trailsFilterRow struct {
	MaxDistance      string `db:"max_distance"`
	MinDistance      string `db:"min_distance"`
	MaxElevationGain string `db:"max_elevation_gain"`
	MinElevationGain string `db:"min_elevation_gain"`
	MaxElevationLoss string `db:"max_elevation_loss"`
	MinElevationLoss string `db:"min_elevation_loss"`
	MaxDuration      string `db:"max_duration"`
	MinDuration      string `db:"min_duration"`
}

func readTrailsFilter(t *testing.T, app core.App, actor *core.Record) trailsFilterRow {
	t.Helper()
	var row trailsFilterRow
	if err := app.DB().NewQuery("SELECT * FROM trails_filter WHERE id = {:id}").
		Bind(dbx.Params{"id": actor.Id}).One(&row); err != nil {
		t.Fatal(err)
	}
	return row
}

func TestTrailsFilterCombinesOwnSharedAndPublicTrails(t *testing.T) {
	app := newRulesTestApp(t)
	f := queryPlanFixture{app}
	_, owner := f.user(t, "owner", "public")
	_, other := f.user(t, "other", "public")
	_, bystander := f.user(t, "bystander", "public")

	empty := trailsFilterRow{"0.00", "0.00", "0.00", "0.00", "0.00", "0.00", "0.00", "0.00"}
	if got := readTrailsFilter(t, app, owner); got != empty {
		t.Fatalf("without trails = %+v, want %+v", got, empty)
	}

	f.trail(t, other, true, 1000, 100, 100, 600)
	f.trail(t, other, true, 5000, 500, 500, 3600)
	// The owner's own private trail sets the maxima and the shared one the
	// minima; neither may reach the bystander.
	f.trail(t, owner, false, 9000, 900, 800, 7200)
	shared := f.trail(t, other, false, 200, 10, 20, 60)
	saveRulesTestRecord(t, app, "trail_share", map[string]any{
		"trail": shared.Id, "actor": owner.Id, "permission": "view",
	})
	f.trail(t, other, false, 1, 1, 1, 1)

	if got, want := readTrailsFilter(t, app, owner), (trailsFilterRow{
		"9000.00", "200.00", "900.00", "10.00", "800.00", "20.00", "7200.00", "60.00",
	}); got != want {
		t.Errorf("owner = %+v, want %+v", got, want)
	}
	if got, want := readTrailsFilter(t, app, bystander), (trailsFilterRow{
		"5000.00", "1000.00", "500.00", "100.00", "500.00", "100.00", "3600.00", "600.00",
	}); got != want {
		t.Errorf("bystander = %+v, want %+v", got, want)
	}
}

func TestProfileFeedListsPublicItemsOfOneActor(t *testing.T) {
	app := newRulesTestApp(t)
	mux := newRulesTestMux(t, app)
	f := queryPlanFixture{app}
	privateUser, privateActor := f.user(t, "private", "private")
	stranger, publicActor := f.user(t, "public", "public")

	publicTrail := f.trail(t, publicActor, true, 1, 1, 1, 1)
	f.trail(t, publicActor, false, 1, 1, 1, 1)
	publicList := saveRulesTestRecord(t, app, "lists", map[string]any{
		"name": "list", "author": publicActor.Id, "public": true,
	})
	saveRulesTestRecord(t, app, "lists", map[string]any{
		"name": "hidden", "author": publicActor.Id, "public": false,
	})
	privateTrail := f.trail(t, privateActor, true, 1, 1, 1, 1)

	feedIDs := func(auth *core.Record, actor *core.Record) []string {
		t.Helper()
		path := "/api/collections/profile_feed/records?sort=-created&filter=" + url.QueryEscape("actor='"+actor.Id+"'")
		response := rulesTestRequest(t, mux, auth, http.MethodGet, path, nil)
		if response.Code != http.StatusOK {
			t.Fatalf("list profile_feed: status %d: %s", response.Code, response.Body.String())
		}
		var result struct {
			Items []struct {
				ID string `json:"id"`
			} `json:"items"`
		}
		if err := json.Unmarshal(response.Body.Bytes(), &result); err != nil {
			t.Fatal(err)
		}
		var ids []string
		for _, item := range result.Items {
			ids = append(ids, item.ID)
		}
		slices.Sort(ids)
		return ids
	}

	want := []string{"list" + publicList.Id, "trail" + publicTrail.Id}
	slices.Sort(want)
	for name, auth := range map[string]*core.Record{"anonymous": nil, "logged in": privateUser} {
		if got := feedIDs(auth, publicActor); !slices.Equal(got, want) {
			t.Errorf("%s, public actor = %v, want %v", name, got, want)
		}
	}
	for name, auth := range map[string]*core.Record{"anonymous": nil, "another user": stranger} {
		if got := feedIDs(auth, privateActor); len(got) != 0 {
			t.Errorf("%s sees the private actor's feed: %v", name, got)
		}
	}
	if got := feedIDs(privateUser, privateActor); !slices.Equal(got, []string{"trail" + privateTrail.Id}) {
		t.Errorf("private owner = %v", got)
	}
}

// seedQueryPlanData fills the tables with enough rows for SQLite's sampled
// statistics to resemble a real instance; on empty tables the planner falls
// back to defaults and plans can differ from production.
func seedQueryPlanData(t *testing.T, app core.App) {
	t.Helper()
	for _, statement := range []string{
		`WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i < 2000)
		 INSERT INTO activitypub_actors (id, user, is_local, iri, preferred_username, domain)
		 SELECT printf('a%014d', i), CASE WHEN i <= 200 THEN printf('u%014d', i) ELSE '' END, i <= 200,
		        printf('https://example.com/a/%d', i), printf('a%d', i), 'example.com' FROM n`,
		`WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i < 5000)
		 INSERT INTO trails (id, author, public, distance, elevation_gain, elevation_loss, duration)
		 SELECT printf('t%014d', i), printf('a%014d', 1 + i % 2000), i % 3 != 0, i * 10, i % 900, i % 800, i * 2 FROM n`,
		`WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i < 500)
		 INSERT INTO lists (id, author, public) SELECT printf('l%014d', i), printf('a%014d', 1 + i % 200), 1 FROM n`,
		`WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i < 5000)
		 INSERT INTO notifications (id, recipient, seen, created)
		 SELECT printf('n%014d', i), printf('a%014d', 1 + i % 50), i % 2, printf('2026-01-01 00:00:%02d.000Z', i % 60) FROM n`,
		`WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i < 5000)
		 INSERT INTO feed (id, actor, type, item) SELECT printf('f%014d', i), printf('a%014d', 1 + i % 200), 'trail', printf('t%014d', i) FROM n`,
		`WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i < 5000)
		 INSERT INTO activitypub_activities (id, actor, type, iri)
		 SELECT printf('v%014d', i), printf('https://example.com/a/%d', 1 + i % 2000), CASE i % 3 WHEN 0 THEN 'Create' WHEN 1 THEN 'Like' ELSE 'Follow' END,
		        printf('https://example.com/activities/%d', i) FROM n`,
		`PRAGMA analysis_limit = 400`,
		`PRAGMA optimize = 0x10002`,
	} {
		if _, err := app.DB().NewQuery(statement).Execute(); err != nil {
			t.Fatalf("%s: %v", statement, err)
		}
	}
}

func queryPlan(t *testing.T, app core.App, query string) []string {
	t.Helper()
	var plan []struct {
		Detail string `db:"detail"`
	}
	if err := app.DB().NewQuery("EXPLAIN QUERY PLAN " + query).All(&plan); err != nil {
		t.Fatalf("%s: %v", query, err)
	}
	details := make([]string, len(plan))
	for i, step := range plan {
		details[i] = step.Detail
	}
	return details
}

func TestPerActorLookupsUseIndexes(t *testing.T) {
	app := newRulesTestApp(t)
	seedQueryPlanData(t, app)

	const actor, remoteActor = "a00000000000042", "https://example.com/a/42"
	for name, query := range map[string]string{
		"trails_filter row":     "SELECT * FROM trails_filter WHERE id = '" + actor + "'",
		"profile_feed of actor": "SELECT * FROM profile_feed WHERE actor = '" + actor + "' ORDER BY created DESC LIMIT 10",
		"notifications":         "SELECT * FROM notifications WHERE recipient = '" + actor + "' ORDER BY seen ASC, created DESC LIMIT 10",
		"feed entries of item":  "SELECT * FROM feed WHERE item = 't00000000000042'",
		"outbox":                "SELECT * FROM activitypub_activities WHERE actor = '" + remoteActor + "' AND type = 'Create' ORDER BY created DESC LIMIT 10",
		"activity by iri":       "SELECT * FROM activitypub_activities WHERE iri = 'https://example.com/activities/42' LIMIT 1",
		"undo like":             "SELECT * FROM activitypub_activities WHERE actor = '" + remoteActor + "' AND object = 'b' AND type = 'Like' LIMIT 1",
	} {
		plan := queryPlan(t, app, query)
		for _, step := range plan {
			scansTable := strings.HasPrefix(step, "SCAN ") && step != "SCAN p" && step != "SCAN CONSTANT ROW" &&
				!strings.Contains(step, "INDEX idx_trails_public_filter")
			if scansTable {
				t.Errorf("%s scans a table: %q in %q", name, step, plan)
			}
			// profile_feed merges two branches and sorts only the actor's
			// own rows; the other lists can be read in index order.
			if name != "profile_feed of actor" && strings.Contains(step, "TEMP B-TREE") {
				t.Errorf("%s sorts in a temporary b-tree: %q", name, plan)
			}
		}
	}

	if plan := queryPlan(t, app, "SELECT * FROM trails_filter WHERE id = '"+actor+"'"); !slices.ContainsFunc(plan, func(step string) bool {
		return strings.Contains(step, "idx_trails_public_filter")
	}) {
		t.Errorf("trails_filter does not read the public extremes from the partial index: %q", plan)
	}

	// The nodeinfo count, built the same way as in routes/nodeinfo.go, must
	// keep its plan: an index led by public misleads it into a slower one.
	var nodeinfoPlan []struct {
		Detail string `db:"detail"`
	}
	nodeinfo := app.DB().Select("COUNT(*) AS c").From("trails t").
		InnerJoin("activitypub_actors aa", dbx.NewExp("t.author = aa.id")).
		Where(dbx.NewExp("t.public = 1 AND aa.is_local = 1")).Build()
	if err := app.DB().NewQuery("EXPLAIN QUERY PLAN " + nodeinfo.SQL()).All(&nodeinfoPlan); err != nil {
		t.Fatal(err)
	}
	for _, step := range nodeinfoPlan {
		if strings.Contains(step.Detail, "idx_trails_public_filter") {
			t.Errorf("the nodeinfo count uses the trails_filter index: %+v", nodeinfoPlan)
		}
	}
}

const rowNumberProfileFeedQuery = `SELECT
    (ROW_NUMBER() OVER ()) as id,
    a.id as actor,
    feed.item,
    feed.type,
    feed.created
FROM
    (
        SELECT author as actor, id as item, 'list' as type, created FROM lists WHERE lists.public = TRUE
        UNION
        SELECT author as actor, id as item, 'trail' as type, created FROM trails WHERE trails.public = TRUE
    ) feed
    JOIN activitypub_actors a ON a.id = feed.actor
ORDER BY feed.created desc;`

func TestLookupMigrationsRoundTrip(t *testing.T) {
	app := newRulesTestApp(t)
	files := []string{
		"1796950000_add_lookup_indexes.go",
		"1796950001_correlate_trails_filter_view.go",
		"1796950002_profile_feed_per_actor_lookup.go",
	}
	byFile := map[string]*core.Migration{}
	for _, migration := range core.AppMigrations.Items() {
		byFile[migration.File] = migration
	}
	for _, file := range files {
		if byFile[file] == nil {
			t.Fatalf("%s is not registered", file)
		}
	}
	indexes := []string{
		"idx_notifications_recipient_seen_created", "idx_feed_item",
		"idx_activitypub_activities_actor_type_created", "idx_activitypub_activities_iri",
		"idx_lists_author", "idx_trails_public_filter",
	}
	countIndexes := func() int {
		t.Helper()
		var count int
		names := make([]any, len(indexes))
		for i, name := range indexes {
			names[i] = name
		}
		if err := app.DB().Select("COUNT(*)").From("sqlite_master").
			Where(dbx.And(dbx.HashExp{"type": "index"}, dbx.In("name", names...))).Row(&count); err != nil {
			t.Fatal(err)
		}
		return count
	}
	collection := func(name string) *core.Collection {
		t.Helper()
		collection, err := app.FindCollectionByNameOrId(name)
		if err != nil {
			t.Fatal(err)
		}
		return collection
	}
	setProfileFeed := func(query string) {
		t.Helper()
		feed := collection("profile_feed")
		feed.ViewQuery = query
		if err := app.Save(feed); err != nil {
			t.Fatal(err)
		}
	}
	run := func(file string, up bool) {
		t.Helper()
		migration := byFile[file].Down
		if up {
			migration = byFile[file].Up
		}
		if err := app.RunInTransaction(migration); err != nil {
			t.Fatalf("%s (up %v): %v", file, up, err)
		}
	}

	if got := countIndexes(); got != len(indexes) {
		t.Fatalf("fresh install has %d of %d indexes", got, len(indexes))
	}
	upFilter := collection("trails_filter").ViewQuery
	rule := *collection("profile_feed").ListRule

	for i := len(files) - 1; i >= 0; i-- {
		run(files[i], false)
	}
	if got := countIndexes(); got != 0 {
		t.Errorf("down left %d indexes behind", got)
	}
	if collection("trails_filter").ViewQuery == upFilter {
		t.Error("down did not restore the previous trails_filter view")
	}

	// Start profile_feed from the definition this migration replaces, which
	// a later migration on the branch may have changed already.
	setProfileFeed(rowNumberProfileFeedQuery)
	for i := 0; i < 2; i++ {
		for _, file := range files {
			run(file, true)
		}
	}
	if got := countIndexes(); got != len(indexes) {
		t.Errorf("reapplied up has %d of %d indexes", got, len(indexes))
	}
	if collection("trails_filter").ViewQuery != upFilter {
		t.Error("reapplied up differs from a fresh install")
	}
	perActor := collection("profile_feed").ViewQuery
	if strings.Contains(perActor, "ROW_NUMBER()") || !strings.Contains(perActor, "UNION ALL") {
		t.Errorf("up did not replace the row-number profile_feed: %s", perActor)
	}
	if got := *collection("profile_feed").ListRule; got != rule {
		t.Errorf("profile_feed rule changed from %q to %q", rule, got)
	}
	run(files[2], false)
	if !strings.Contains(collection("profile_feed").ViewQuery, "ROW_NUMBER()") {
		t.Error("down did not restore the row-number profile_feed")
	}

	// A migration that redefines profile_feed may run before this one on an
	// upgrade; neither direction may overwrite its definition.
	later := perActor + "\nWHERE feed.type != 'hidden'"
	setProfileFeed(later)
	for _, up := range []bool{true, false} {
		run(files[2], up)
		if got := collection("profile_feed").ViewQuery; got != later {
			t.Errorf("a later profile_feed definition was overwritten (up %v): %s", up, got)
		}
	}
}
