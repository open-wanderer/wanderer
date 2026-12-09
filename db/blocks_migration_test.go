package main

import (
	"slices"
	"sort"
	"strings"
	"testing"

	"github.com/pocketbase/pocketbase/core"
)

// newSchemaAppBefore builds the schema from the migrations whose file sorts
// before the prefix, which is the database an upgrade starts from.
func newSchemaAppBefore(t *testing.T, prefix string) *core.BaseApp {
	t.Helper()
	t.Setenv("ORIGIN", "https://example.com")
	app := core.NewBaseApp(core.BaseAppConfig{DataDir: t.TempDir()})
	app.Settings().Logs.MaxDays = 0
	if err := app.Bootstrap(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		if err := app.ResetBootstrapState(); err != nil {
			t.Error(err)
		}
	})

	migrations := slices.Clone(core.AppMigrations.Items())
	sort.Slice(migrations, func(i, j int) bool { return migrations[i].File < migrations[j].File })
	for _, migration := range migrations {
		if migration.File >= prefix {
			break
		}
		switch migration.File {
		case "1742167033_init_meilisearch.go", "1744651602_add_polyline.go", "1749831369_update_sortable_attributes.go":
			continue
		}
		if err := app.RunInTransaction(migration.Up); err != nil {
			t.Fatalf("apply %s: %v", migration.File, err)
		}
	}
	return app
}

const blockMigrationFile = "1792000000_user_blocking.go"

func blockMigration(t *testing.T) *core.Migration {
	t.Helper()
	for _, candidate := range core.AppMigrations.Items() {
		if candidate.File == blockMigrationFile {
			return candidate
		}
	}
	t.Fatalf("migration %s is not registered", blockMigrationFile)
	return nil
}

var blockEditedCollections = []string{"trails", "lists", "summit_logs", "comments", "trail_like", "waypoints", "profile_feed", "trail_share", "list_share"}

// blockRules returns the list and view rule of every collection the migration
// edits; a nil rule is kept apart from an empty one.
func blockRules(t *testing.T, app core.App) map[string]string {
	t.Helper()
	out := map[string]string{}
	for _, name := range blockEditedCollections {
		collection, err := app.FindCollectionByNameOrId(name)
		if err != nil {
			t.Fatal(err)
		}
		for kind, rule := range map[string]*string{"list": collection.ListRule, "view": collection.ViewRule} {
			if rule == nil {
				out[name+"."+kind] = "<nil>"
			} else {
				out[name+"."+kind] = "=" + *rule
			}
		}
	}
	return out
}

func fieldNames(t *testing.T, app core.App, collection string) []string {
	t.Helper()
	c, err := app.FindCollectionByNameOrId(collection)
	if err != nil {
		t.Fatal(err)
	}
	return c.Fields.FieldNames()
}

// seedBlockUpgrade fills a pre-phase database with the kinds of rows the
// migration must leave alone and returns the row count of every table.
func seedBlockUpgrade(t *testing.T, app *core.BaseApp) map[string]int64 {
	t.Helper()
	f := &recordHooksFixture{t: t, app: app}
	a, b := f.localActor("a"), f.localActor("b")
	ta := f.save("trails", map[string]any{"name": "ta", "author": a.Id, "public": true})
	tb := f.save("trails", map[string]any{"name": "tb", "author": b.Id})
	la := f.save("lists", map[string]any{"name": "la", "author": a.Id, "public": true, "trails": []string{ta.Id}})
	lb := f.save("lists", map[string]any{"name": "lb", "author": b.Id})
	sl := f.save("summit_logs", map[string]any{"trail": ta.Id, "author": b.Id, "text": "log"})
	f.save("comments", map[string]any{"trail": ta.Id, "author": b.Id, "text": "comment"})
	f.save("trail_like", map[string]any{"trail": ta.Id, "actor": b.Id})
	f.save("trail_share", map[string]any{"trail": tb.Id, "actor": a.Id, "permission": "view"})
	f.save("list_share", map[string]any{"list": lb.Id, "actor": a.Id, "permission": "view"})
	f.save("feed", map[string]any{"actor": a.Id, "type": "trail", "item": ta.Id})
	f.save("feed", map[string]any{"actor": b.Id, "type": "summit_log", "item": sl.Id})
	f.save("feed", map[string]any{"actor": b.Id, "type": "list", "item": la.Id})

	counts := map[string]int64{}
	for _, name := range []string{"users", "activitypub_actors", "trails", "lists", "summit_logs", "comments", "trail_like", "trail_share", "list_share", "feed", "follows", "notifications"} {
		n, err := app.CountRecords(name)
		if err != nil {
			t.Fatal(err)
		}
		counts[name] = n
	}
	if counts["trails"] != 2 || counts["feed"] != 3 {
		t.Fatalf("seed produced %v", counts)
	}
	return counts
}

func requireSameCounts(t *testing.T, app core.App, want map[string]int64) {
	t.Helper()
	for name, n := range want {
		got, err := app.CountRecords(name)
		if err != nil {
			t.Fatal(err)
		}
		if got != n {
			t.Errorf("%s rows = %d after the migration, want %d", name, got, n)
		}
	}
}

// requireBlockSchema checks what Up must leave behind.
func requireBlockSchema(t *testing.T, app core.App, usersBefore []string) {
	t.Helper()
	blocks, err := app.FindCollectionByNameOrId("blocks")
	if err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"blocker", "blocked", "created"} {
		if blocks.Fields.GetByName(name) == nil {
			t.Errorf("blocks has no field %s", name)
		}
	}
	for _, name := range []string{"idx_blocks_blocker_blocked", "idx_blocks_blocked_blocker"} {
		if blocks.GetIndex(name) == "" {
			t.Errorf("blocks has no index %s", name)
		}
	}
	for kind, rule := range map[string]*string{"list": blocks.ListRule, "view": blocks.ViewRule, "delete": blocks.DeleteRule, "create": blocks.CreateRule} {
		if rule == nil || !strings.Contains(*rule, "@request.auth.id") {
			t.Errorf("blocks %s rule = %v, want one tied to the signed-in user", kind, rule)
		}
	}
	if blocks.UpdateRule != nil {
		t.Errorf("blocks update rule = %q, want nil", *blocks.UpdateRule)
	}

	cache, err := app.FindCollectionByNameOrId("user_blocked_actors")
	if err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"user", "actors"} {
		if cache.Fields.GetByName(name) == nil {
			t.Errorf("user_blocked_actors has no field %s", name)
		}
	}
	if cache.GetIndex("idx_user_blocked_actors_user") == "" {
		t.Error("user_blocked_actors has no unique index on user")
	}
	for kind, rule := range map[string]*string{"list": cache.ListRule, "view": cache.ViewRule, "create": cache.CreateRule, "update": cache.UpdateRule, "delete": cache.DeleteRule} {
		if rule != nil {
			t.Errorf("user_blocked_actors %s rule = %q, want nil", kind, *rule)
		}
	}
	if got := fieldNames(t, app, "users"); !slices.Equal(got, usersBefore) {
		t.Errorf("users fields changed: %v, want %v", got, usersBefore)
	}
}

func TestBlockMigrationUpgrade(t *testing.T) {
	// widen appends a clause to every non-empty rule of the four content
	// collections, as a chain that differs from dev's would have left them.
	widen := func(t *testing.T, app core.App) {
		t.Helper()
		for _, name := range []string{"trails", "lists", "summit_logs", "comments"} {
			collection, err := app.FindCollectionByNameOrId(name)
			if err != nil {
				t.Fatal(err)
			}
			for _, rule := range []**string{&collection.ListRule, &collection.ViewRule} {
				if *rule != nil && **rule != "" {
					text := **rule + ` || id = "zzzzzzzzzzzzzzz"`
					*rule = &text
				}
			}
			if err := app.Save(collection); err != nil {
				t.Fatal(err)
			}
		}
	}

	up := func(t *testing.T, app core.App) {
		t.Helper()
		if err := app.RunInTransaction(blockMigration(t).Up); err != nil {
			t.Fatalf("Up: %v", err)
		}
	}

	t.Run("vX", func(t *testing.T) {
		app := newSchemaAppBefore(t, blockMigrationFile)
		counts := seedBlockUpgrade(t, app)
		usersBefore := fieldNames(t, app, "users")
		pre := blockRules(t, app)

		up(t, app)

		requireBlockSchema(t, app, usersBefore)
		requireSameCounts(t, app, counts)
		after := blockRules(t, app)
		for key, rule := range pre {
			if rule == "<nil>" {
				if after[key] != rule {
					t.Errorf("%s was nil and became %s", key, after[key])
				}
				continue
			}
			if !strings.Contains(after[key], "user_blocked_actors") && !strings.HasSuffix(key, "trail_like.view") && !strings.HasSuffix(key, "profile_feed.view") {
				t.Errorf("%s carries no block clause after Up: %s", key, after[key])
			}
			// Waypoint rules only get the share guard and keep their shape.
			if strings.Contains(after[key], "user_blocked_actors") && !strings.HasPrefix(key, "waypoints.") && !strings.HasPrefix(after[key], "=(") {
				t.Errorf("%s is not wrapped: %s", key, after[key])
			}
		}
	})

	t.Run("variant", func(t *testing.T) {
		app := newSchemaAppBefore(t, blockMigrationFile)
		counts := seedBlockUpgrade(t, app)
		usersBefore := fieldNames(t, app, "users")
		widen(t, app)

		// A rule whose share expression was edited away: the share term is
		// swapped for another condition, so there is nothing to guard.
		const share = "trail_share_via_trail.actor.user ?= @request.auth.id"
		trails, err := app.FindCollectionByNameOrId("trails")
		if err != nil {
			t.Fatal(err)
		}
		if trails.ListRule == nil || !strings.Contains(*trails.ListRule, share) {
			t.Fatalf("trails list rule has no share term to edit away: %v", trails.ListRule)
		}
		edited := strings.ReplaceAll(*trails.ListRule, share, `author.user = @request.auth.id`)
		trails.ListRule = &edited
		if err := app.Save(trails); err != nil {
			t.Fatal(err)
		}
		pre := blockRules(t, app)

		up(t, app)

		requireBlockSchema(t, app, usersBefore)
		requireSameCounts(t, app, counts)
		after := blockRules(t, app)
		for _, name := range []string{"trails", "lists", "summit_logs", "comments"} {
			for _, kind := range []string{"list", "view"} {
				key := name + "." + kind
				if pre[key] == "<nil>" || pre[key] == "=" {
					continue
				}
				if !strings.Contains(after[key], `id = "zzzzzzzzzzzzzzz"`) {
					t.Errorf("%s lost the variant clause: %s", key, after[key])
				}
				if !strings.Contains(after[key], "user_blocked_actors") {
					t.Errorf("%s carries no block clause: %s", key, after[key])
				}
			}
		}
		if !strings.Contains(after["trails.list"], "author.user = @request.auth.id") {
			t.Errorf("the edited trails list rule changed beyond the wrapper: %s", after["trails.list"])
		}
	})

	t.Run("idempotent", func(t *testing.T) {
		app := newSchemaAppBefore(t, blockMigrationFile)
		seedBlockUpgrade(t, app)
		up(t, app)
		first := blockRules(t, app)
		up(t, app)
		second := blockRules(t, app)
		for key, rule := range first {
			if second[key] != rule {
				t.Errorf("%s changed on the second Up:\n got %s\nwant %s", key, second[key], rule)
			}
		}
	})

	t.Run("down", func(t *testing.T) {
		for _, variant := range []bool{false, true} {
			name := "plain"
			if variant {
				name = "variant"
			}
			t.Run(name, func(t *testing.T) {
				app := newSchemaAppBefore(t, blockMigrationFile)
				seedBlockUpgrade(t, app)
				usersBefore := fieldNames(t, app, "users")
				if variant {
					widen(t, app)
				}
				pre := blockRules(t, app)

				up(t, app)
				if err := app.RunInTransaction(blockMigration(t).Down); err != nil {
					t.Fatalf("Down: %v", err)
				}

				for key, rule := range blockRules(t, app) {
					if rule != pre[key] {
						t.Errorf("%s after Down:\n got %s\nwant %s", key, rule, pre[key])
					}
				}
				for _, name := range []string{"blocks", "user_blocked_actors"} {
					if _, err := app.FindCollectionByNameOrId(name); err == nil {
						t.Errorf("collection %s survives Down", name)
					}
				}
				if got := fieldNames(t, app, "users"); !slices.Equal(got, usersBefore) {
					t.Errorf("users fields after Down: %v, want %v", got, usersBefore)
				}
			})
		}
	})
}
