package main

import (
	"net/http"
	"strings"
	"testing"

	"pocketbase/util"

	"github.com/pocketbase/pocketbase/core"
)

const suspensionMigrationFile = "1792300000_actor_suspension.go"

func suspensionMigration(t *testing.T) *core.Migration {
	t.Helper()
	for _, candidate := range core.AppMigrations.Items() {
		if candidate.File == suspensionMigrationFile {
			return candidate
		}
	}
	t.Fatalf("migration %s is not registered", suspensionMigrationFile)
	return nil
}

// suspensionEdits is what the migration must leave in the rules: the paths a
// collection's rules follow to an actor, and whether the list and the view
// rule carry them.
var suspensionEdits = []struct {
	collection string
	paths      []string
	list, view bool
}{
	{"trails", []string{"author"}, true, true},
	{"lists", []string{"author"}, true, true},
	{"summit_logs", []string{"author", "trail.author"}, true, true},
	{"comments", []string{"author", "trail.author"}, true, true},
	{"waypoints", []string{"trail.author"}, true, true},
	{"trail_like", []string{"actor", "trail.author"}, true, false},
	{"trail_share", []string{"trail.author"}, true, true},
	{"list_share", []string{"list.author"}, true, true},
	{"profile_feed", []string{"actor"}, true, false},
	{"follows", []string{"follower", "followee"}, true, true},
}

// suspensionRules returns the list and view rule of every collection the
// migration edits; a nil rule is kept apart from an empty one.
func suspensionRules(t *testing.T, app core.App) map[string]string {
	t.Helper()
	out := map[string]string{}
	for _, edit := range suspensionEdits {
		collection, err := app.FindCollectionByNameOrId(edit.collection)
		if err != nil {
			t.Fatal(err)
		}
		for kind, rule := range map[string]*string{"list": collection.ListRule, "view": collection.ViewRule} {
			if rule == nil {
				out[edit.collection+"."+kind] = "<nil>"
			} else {
				out[edit.collection+"."+kind] = "=" + *rule
			}
		}
	}
	return out
}

func suspensionClause(paths []string) string {
	clauses := make([]string, len(paths))
	for i, path := range paths {
		clauses[i] = path + ".suspended_at = null && " + path + ".origin_suspended != true"
	}
	return strings.Join(clauses, " && ")
}

// requireSuspensionSchema checks what Up must leave behind.
func requireSuspensionSchema(t *testing.T, app core.App, before map[string]string) {
	t.Helper()
	actors, err := app.FindCollectionByNameOrId("activitypub_actors")
	if err != nil {
		t.Fatal(err)
	}
	if field, _ := actors.Fields.GetByName("suspended_at").(*core.DateField); field == nil || !field.Hidden {
		t.Errorf("activitypub_actors.suspended_at = %+v, want a hidden date", field)
	}
	if field, _ := actors.Fields.GetByName("origin_suspended").(*core.BoolField); field == nil || !field.Hidden {
		t.Errorf("activitypub_actors.origin_suspended = %+v, want a hidden bool", field)
	}
	index := actors.GetIndex("idx_activitypub_actors_hidden")
	where := strings.TrimPrefix(util.HiddenActorsSQL, "SELECT id FROM activitypub_actors WHERE ")
	if !strings.Contains(index, "WHERE "+where) {
		t.Errorf("the partial index is %q, want one with the condition of HiddenActorsSQL: %s", index, where)
	}
	if actors.ListRule == nil || *actors.ListRule != "" || actors.ViewRule == nil || *actors.ViewRule != "" ||
		actors.CreateRule != nil || actors.UpdateRule != nil || actors.DeleteRule != nil {
		t.Errorf("activitypub_actors rules changed: list %v view %v create %v update %v delete %v",
			actors.ListRule, actors.ViewRule, actors.CreateRule, actors.UpdateRule, actors.DeleteRule)
	}

	after := suspensionRules(t, app)
	for _, edit := range suspensionEdits {
		clause := suspensionClause(edit.paths)
		for kind, edited := range map[string]bool{"list": edit.list, "view": edit.view} {
			key := edit.collection + "." + kind
			switch {
			case before[key] == "<nil>":
				if after[key] != "<nil>" {
					t.Errorf("%s was nil and became %s", key, after[key])
				}
			case !edited:
				if after[key] != before[key] {
					t.Errorf("%s changed although it needs no clause:\n got %s\nwant %s", key, after[key], before[key])
				}
			case before[key] == "=":
				if after[key] != "="+clause {
					t.Errorf("%s = %s, want the clause alone", key, after[key])
				}
			default:
				if want := "=(" + strings.TrimPrefix(before[key], "=") + ") && " + clause; after[key] != want {
					t.Errorf("%s = %s\nwant %s", key, after[key], want)
				}
			}
		}
	}
}

func suspensionJSON(t *testing.T, app core.App) map[string]string {
	t.Helper()
	out := map[string]string{"activitypub_actors": collectionJSON(t, app, "activitypub_actors")}
	for _, edit := range suspensionEdits {
		out[edit.collection] = collectionJSON(t, app, edit.collection)
	}
	return out
}

func requireJSONEqual(t *testing.T, label string, got, want map[string]string) {
	t.Helper()
	for name, json := range want {
		if got[name] != json {
			t.Errorf("%s: %s differs\n got %s\nwant %s", label, name, got[name], json)
		}
	}
}

func TestSuspensionMigrationUpgrade(t *testing.T) {
	up := func(t *testing.T, app core.App) {
		t.Helper()
		if err := app.RunInTransaction(suspensionMigration(t).Up); err != nil {
			t.Fatalf("Up: %v", err)
		}
	}
	down := func(t *testing.T, app core.App) {
		t.Helper()
		if err := app.RunInTransaction(suspensionMigration(t).Down); err != nil {
			t.Fatalf("Down: %v", err)
		}
	}
	// A chain that other branches build on can leave other texts in the
	// rules: a term joined by || at the top level, a term added with &&, a
	// rule that is one parenthesised group, and the empty rule with a term.
	variant := func(t *testing.T, app core.App) {
		t.Helper()
		for i, edit := range suspensionEdits {
			collection, err := app.FindCollectionByNameOrId(edit.collection)
			if err != nil {
				t.Fatal(err)
			}
			for kind, rule := range map[string]**string{"list": &collection.ListRule, "view": &collection.ViewRule} {
				if *rule == nil {
					continue
				}
				text := **rule
				switch {
				case text == "":
					text = `id != "" || id = "zzzzzzzzzzzzzzz"`
				case kind == "list":
					text += ` || id = "zzzzzzzzzzzzzzz"`
				case i%2 == 0:
					text = "(" + text + `) || id = "zzzzzzzzzzzzzzz"`
				case i%3 == 0:
					text = "(" + text + ")"
				default:
					text += ` && @request.query.variant = ""`
				}
				*rule = &text
			}
			if err := app.Save(collection); err != nil {
				t.Fatal(err)
			}
		}
	}

	for _, name := range []string{"vX", "variant"} {
		t.Run(name, func(t *testing.T) {
			app := newSchemaAppBefore(t, suspensionMigrationFile)
			counts := seedBlockUpgrade(t, app)
			if name == "variant" {
				variant(t, app)
			}
			rules := suspensionRules(t, app)
			snapshot := suspensionJSON(t, app)

			up(t, app)

			requireSuspensionSchema(t, app, rules)
			requireSameCounts(t, app, counts)
			if name == "variant" {
				for key, rule := range suspensionRules(t, app) {
					if strings.Contains(rules[key], "zzzzzzzzzzzzzzz") && !strings.Contains(rule, `id = "zzzzzzzzzzzzzzz"`) {
						t.Errorf("%s lost the term of another branch: %s", key, rule)
					}
					if strings.Contains(rules[key], "@request.query.variant") && !strings.Contains(rule, `@request.query.variant = ""`) {
						t.Errorf("%s lost the term of another branch: %s", key, rule)
					}
				}
			}

			down(t, app)

			for key, rule := range suspensionRules(t, app) {
				if rule != rules[key] {
					t.Errorf("%s after Down:\n got %s\nwant %s", key, rule, rules[key])
				}
			}
			requireJSONEqual(t, "after Down", suspensionJSON(t, app), snapshot)
			requireSameCounts(t, app, counts)

			up(t, app)
			requireSuspensionSchema(t, app, rules)
		})
	}

	t.Run("twice", func(t *testing.T) {
		app := newSchemaAppBefore(t, suspensionMigrationFile)
		counts := seedBlockUpgrade(t, app)
		up(t, app)
		first := suspensionJSON(t, app)
		up(t, app)
		requireJSONEqual(t, "after the second Up", suspensionJSON(t, app), first)
		requireSameCounts(t, app, counts)
	})

	t.Run("down", func(t *testing.T) {
		app := newSchemaAppBefore(t, suspensionMigrationFile)
		counts := seedBlockUpgrade(t, app)
		snapshot := suspensionJSON(t, app)
		up(t, app)
		down(t, app)

		actors, err := app.FindCollectionByNameOrId("activitypub_actors")
		if err != nil {
			t.Fatal(err)
		}
		for _, name := range []string{"suspended_at", "origin_suspended"} {
			if actors.Fields.GetByName(name) != nil {
				t.Errorf("activitypub_actors.%s survives Down", name)
			}
		}
		if actors.GetIndex("idx_activitypub_actors_hidden") != "" {
			t.Error("the partial index survives Down")
		}
		requireJSONEqual(t, "after Down", suspensionJSON(t, app), snapshot)
		requireSameCounts(t, app, counts)
		down(t, app)
		requireJSONEqual(t, "after a second Down", suspensionJSON(t, app), snapshot)
	})

	// The clause is appended with &&, which binds tighter than ||. A live rule
	// whose top level is an || must still lose every row of a suspended author.
	t.Run("an or at the top of a rule", func(t *testing.T) {
		app := newSchemaAppBefore(t, suspensionMigrationFile)
		seedBlockUpgrade(t, app)
		trails, err := app.FindCollectionByNameOrId("trails")
		if err != nil {
			t.Fatal(err)
		}
		const open = "public = true || public = false"
		trails.ListRule = &[]string{open}[0]
		if err := app.Save(trails); err != nil {
			t.Fatal(err)
		}
		up(t, app)

		f := &recordHooksFixture{t: t, app: app}
		suspended, err := app.FindFirstRecordByData("activitypub_actors", "preferred_username", "a")
		if err != nil {
			t.Fatal(err)
		}
		setSuspension(t, app, suspended, true, false)
		api := newBlockAPI(t, f)
		items, total := api.items("/api/collections/trails/records?perPage=50", "")
		if total != 1 || len(items) != 1 || items[0]["name"] != "tb" {
			t.Errorf("anonymous lists %v (total %d) with the author of ta suspended, want only tb", items, total)
		}
		if status := api.status(http.MethodGet, "/api/collections/trails/records", "", nil); status != http.StatusOK {
			t.Errorf("the list answers %d", status)
		}
		setSuspension(t, app, suspended, false, false)
		if _, total := api.items("/api/collections/trails/records?perPage=50", ""); total != 2 {
			t.Errorf("anonymous lists %d trails after the lift, want 2", total)
		}

		down(t, app)
		trails, err = app.FindCollectionByNameOrId("trails")
		if err != nil {
			t.Fatal(err)
		}
		if trails.ListRule == nil || *trails.ListRule != open {
			t.Errorf("trails list rule after Down = %v, want %q", trails.ListRule, open)
		}
	})
}
