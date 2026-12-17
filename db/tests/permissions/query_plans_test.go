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

func TestPerActorLookupsUseIndexes(t *testing.T) {
	app := newRulesTestApp(t)

	for name, query := range map[string]string{
		"trails_filter row":     "SELECT * FROM trails_filter WHERE id = 'a'",
		"profile_feed of actor": "SELECT * FROM profile_feed WHERE actor = 'a' ORDER BY created DESC LIMIT 10",
		"notifications":         "SELECT * FROM notifications WHERE recipient = 'a' ORDER BY seen, created DESC LIMIT 10",
		"feed entries of item":  "SELECT * FROM feed WHERE item = 'a'",
		"outbox":                "SELECT * FROM activitypub_activities WHERE actor = 'a' AND type = 'Create' ORDER BY created DESC LIMIT 10",
		"activity by iri":       "SELECT * FROM activitypub_activities WHERE iri = 'a' LIMIT 1",
		"undo like":             "SELECT * FROM activitypub_activities WHERE actor = 'a' AND object = 'b' AND type = 'Like' LIMIT 1",
	} {
		var plan []struct {
			Detail string `db:"detail"`
		}
		if err := app.DB().NewQuery("EXPLAIN QUERY PLAN " + query).All(&plan); err != nil {
			t.Fatalf("%s: %v", name, err)
		}
		for _, step := range plan {
			if strings.HasPrefix(step.Detail, "SCAN ") && !strings.Contains(step.Detail, "COVERING INDEX") &&
				!strings.HasPrefix(step.Detail, "SCAN CONSTANT ROW") && step.Detail != "SCAN p" {
				t.Errorf("%s scans a table: %q in %+v", name, step.Detail, plan)
			}
		}
	}
}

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
	viewQuery := func(name string) string {
		t.Helper()
		collection, err := app.FindCollectionByNameOrId(name)
		if err != nil {
			t.Fatal(err)
		}
		return collection.ViewQuery
	}
	listRule := func() string {
		t.Helper()
		collection, err := app.FindCollectionByNameOrId("profile_feed")
		if err != nil {
			t.Fatal(err)
		}
		return *collection.ListRule
	}

	if got := countIndexes(); got != len(indexes) {
		t.Fatalf("fresh install has %d of %d indexes", got, len(indexes))
	}
	upFilter, upFeed, upRule := viewQuery("trails_filter"), viewQuery("profile_feed"), listRule()

	for i := len(files) - 1; i >= 0; i-- {
		migration := byFile[files[i]]
		if migration == nil {
			t.Fatalf("%s is not registered", files[i])
		}
		if err := app.RunInTransaction(migration.Down); err != nil {
			t.Fatalf("down %s: %v", files[i], err)
		}
	}
	if got := countIndexes(); got != 0 {
		t.Errorf("down left %d indexes behind", got)
	}
	if strings.Contains(viewQuery("trails_filter"), "CROSS JOIN (") || !strings.Contains(viewQuery("profile_feed"), "ROW_NUMBER()") ||
		strings.Contains(listRule(), "?!=") {
		t.Error("down did not restore the previous views and rule")
	}

	for i := 0; i < 2; i++ {
		for _, file := range files {
			if err := app.RunInTransaction(byFile[file].Up); err != nil {
				t.Fatalf("up %s: %v", file, err)
			}
		}
	}
	if got := countIndexes(); got != len(indexes) {
		t.Errorf("reapplied up has %d of %d indexes", got, len(indexes))
	}
	if viewQuery("trails_filter") != upFilter || viewQuery("profile_feed") != upFeed || listRule() != upRule {
		t.Error("reapplied up differs from a fresh install")
	}

	// A migration that redefines profile_feed may run before this one on an
	// upgrade; neither direction may overwrite its definition.
	feed, err := app.FindCollectionByNameOrId("profile_feed")
	if err != nil {
		t.Fatal(err)
	}
	later := upFeed + "\nWHERE feed.type != 'hidden'"
	laterRule := "actor.user = @request.auth.id"
	feed.ViewQuery = later
	feed.ListRule = &laterRule
	if err := app.Save(feed); err != nil {
		t.Fatal(err)
	}
	profileFeedMigration := byFile["1796950002_profile_feed_per_actor_lookup.go"]
	for _, run := range []func(core.App) error{profileFeedMigration.Up, profileFeedMigration.Down} {
		if err := app.RunInTransaction(run); err != nil {
			t.Fatal(err)
		}
		if viewQuery("profile_feed") != later || listRule() != laterRule {
			t.Errorf("a later profile_feed definition was overwritten: %q, rule %q", viewQuery("profile_feed"), listRule())
		}
	}
}
