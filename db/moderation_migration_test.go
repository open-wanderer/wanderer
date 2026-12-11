package main

import (
	"encoding/json"
	"slices"
	"strings"
	"testing"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/dbutils"
)

const moderationMigrationFile = "1792200000_moderation_actions.go"

func moderationMigration(t *testing.T) *core.Migration {
	t.Helper()
	for _, candidate := range core.AppMigrations.Items() {
		if candidate.File == moderationMigrationFile {
			return candidate
		}
	}
	t.Fatalf("migration %s is not registered", moderationMigrationFile)
	return nil
}

func reportCreateRule(t *testing.T, app core.App) string {
	t.Helper()
	reports, err := app.FindCollectionByNameOrId("reports")
	if err != nil {
		t.Fatal(err)
	}
	if reports.CreateRule == nil {
		t.Fatal("reports has no create rule")
	}
	return *reports.CreateRule
}

// seedReports stores two reports, one open and one resolved, straight to the
// table.
func seedReports(t *testing.T, app *core.BaseApp) {
	t.Helper()
	f := &recordHooksFixture{t: t, app: app}
	reporter, author := f.localActor("reporter"), f.localActor("reported")
	for _, status := range []string{"open", "resolved"} {
		err := reportRow(t, f, map[string]any{"reporter": reporter.Id, "target_actor": author.Id, "target_kind": "trail",
			"target_id": "aaaaaaaaaaaaaaa", "target_iri": "https://example.com/api/v1/trail/aaaaaaaaaaaaaaa",
			"category": "spam", "comment": status, "status": status})
		if err != nil {
			t.Fatal(err)
		}
	}
}

// requireModerationSchema checks what Up must leave behind.
func requireModerationSchema(t *testing.T, app core.App) {
	t.Helper()
	requireReportSchema(t, app)

	tombstones, err := app.FindCollectionByNameOrId("tombstones")
	if err != nil {
		t.Fatal(err)
	}
	if iri, _ := tombstones.Fields.GetByName("iri").(*core.TextField); iri == nil || !iri.Required || iri.Max != 2000 {
		t.Errorf("tombstones.iri = %+v, want a required text of at most 2000", iri)
	}
	if kind, _ := tombstones.Fields.GetByName("kind").(*core.SelectField); kind == nil || kind.MaxSelect != 1 ||
		!slices.Equal(kind.Values, []string{"trail", "list", "summit_log", "comment"}) {
		t.Errorf("tombstones.kind = %+v", kind)
	}
	if author, _ := tombstones.Fields.GetByName("author_iri").(*core.TextField); author == nil {
		t.Errorf("tombstones.author_iri = %+v", author)
	}
	if created, _ := tombstones.Fields.GetByName("created").(*core.AutodateField); created == nil || !created.OnCreate {
		t.Errorf("tombstones.created = %+v", created)
	}
	if index := dbutils.ParseIndex(tombstones.GetIndex("idx_tombstones_iri")); !index.Unique || len(index.Columns) != 1 ||
		index.Columns[0].Name != "iri" {
		t.Errorf("idx_tombstones_iri = %+v, want a unique index over iri", index)
	}
	for kind, rule := range map[string]*string{"list": tombstones.ListRule, "view": tombstones.ViewRule,
		"create": tombstones.CreateRule, "update": tombstones.UpdateRule, "delete": tombstones.DeleteRule} {
		if rule != nil {
			t.Errorf("tombstones %s rule = %q, want nil", kind, *rule)
		}
	}
	for _, field := range tombstones.Fields {
		if relation, ok := field.(*core.RelationField); ok {
			t.Errorf("tombstones.%s is a relation, so deleting an account could fail on it", relation.Name)
		}
	}

	reports, err := app.FindCollectionByNameOrId("reports")
	if err != nil {
		t.Fatal(err)
	}
	if action, _ := reports.Fields.GetByName("action").(*core.SelectField); action == nil || action.MaxSelect != 1 || action.Required ||
		!slices.Equal(action.Values, []string{"dismissed", "deleted", "tombstoned", "suspended"}) {
		t.Errorf("reports.action = %+v", action)
	}
	if notified, _ := reports.Fields.GetByName("notified_at").(*core.DateField); notified == nil || notified.Required {
		t.Errorf("reports.notified_at = %+v", notified)
	}
	if dropped, _ := reports.Fields.GetByName("attachment_dropped").(*core.BoolField); dropped == nil {
		t.Errorf("reports.attachment_dropped = %+v", dropped)
	}
	for name, columns := range map[string][]string{
		"idx_reports_status_resolved": {"status", "resolved_at"},
		"idx_reports_target":          {"target_kind", "target_iri"},
	} {
		index := dbutils.ParseIndex(reports.GetIndex(name))
		var got []string
		for _, column := range index.Columns {
			got = append(got, column.Name)
		}
		if index.Unique || !slices.Equal(got, columns) {
			t.Errorf("%s = %+v, want a plain index over %v", name, index, columns)
		}
	}
	for _, term := range []string{"@request.body.action:isset = false", "@request.body.notified_at:isset = false",
		"@request.body.attachment_dropped:isset = false"} {
		if !strings.Contains(*reports.CreateRule, term) {
			t.Errorf("create rule lacks %s: %s", term, *reports.CreateRule)
		}
	}
}

// collectionJSON is the stored definition of a collection without the time of
// its last save.
func collectionJSON(t *testing.T, app core.App, name string) string {
	t.Helper()
	collection, err := app.FindCollectionByNameOrId(name)
	if err != nil {
		t.Fatal(err)
	}
	raw, err := json.Marshal(collection)
	if err != nil {
		t.Fatal(err)
	}
	var fields map[string]any
	if err := json.Unmarshal(raw, &fields); err != nil {
		t.Fatal(err)
	}
	delete(fields, "updated")
	stable, err := json.Marshal(fields)
	if err != nil {
		t.Fatal(err)
	}
	return string(stable)
}

func TestModerationMigrationUpgrade(t *testing.T) {
	up := func(t *testing.T, app core.App) {
		t.Helper()
		if err := app.RunInTransaction(moderationMigration(t).Up); err != nil {
			t.Fatalf("Up: %v", err)
		}
	}
	// A release that other branches build on can carry more terms in a rule
	// than the migration that created it.
	variant := func(t *testing.T, app core.App) {
		t.Helper()
		reports, err := app.FindCollectionByNameOrId("reports")
		if err != nil {
			t.Fatal(err)
		}
		text := *reports.CreateRule + ` && @request.query.variant = ""`
		reports.CreateRule = &text
		if err := app.Save(reports); err != nil {
			t.Fatal(err)
		}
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
	seed := func(t *testing.T, app *core.BaseApp) map[string]int64 {
		t.Helper()
		seedBlockUpgrade(t, app)
		seedReports(t, app)
		counts := map[string]int64{}
		for _, name := range []string{"users", "activitypub_actors", "trails", "lists", "summit_logs", "comments", "feed", "reports"} {
			n, err := app.CountRecords(name)
			if err != nil {
				t.Fatal(err)
			}
			counts[name] = n
		}
		if counts["reports"] != 2 {
			t.Fatalf("seed produced %v", counts)
		}
		return counts
	}

	for _, name := range []string{"vX", "variant"} {
		t.Run(name, func(t *testing.T) {
			app := newSchemaAppBefore(t, moderationMigrationFile)
			counts := seed(t, app)
			if name == "variant" {
				variant(t, app)
			}
			rules := blockRules(t, app)
			createRule := reportCreateRule(t, app)

			up(t, app)

			requireModerationSchema(t, app)
			requireSameCounts(t, app, counts)
			for key, rule := range blockRules(t, app) {
				if rule != rules[key] {
					t.Errorf("%s changed:\n got %s\nwant %s", key, rule, rules[key])
				}
			}
			if got := reportCreateRule(t, app); !strings.HasPrefix(got, createRule) {
				t.Errorf("Up rewrote the create rule instead of adding to it:\n got %s\nwant it to start with %s", got, createRule)
			}

			if err := app.RunInTransaction(moderationMigration(t).Down); err != nil {
				t.Fatalf("Down: %v", err)
			}
			if got := reportCreateRule(t, app); got != createRule {
				t.Errorf("Down left the create rule as\n %s\nwant\n %s", got, createRule)
			}
			if name == "variant" && !strings.Contains(reportCreateRule(t, app), `@request.query.variant = ""`) {
				t.Error("Down removed a term of another branch")
			}
			requireSameCounts(t, app, counts)
			up(t, app)
			requireModerationSchema(t, app)
		})
	}

	t.Run("twice", func(t *testing.T) {
		app := newSchemaAppBefore(t, moderationMigrationFile)
		counts := seed(t, app)
		up(t, app)
		reports, tombstones := collectionJSON(t, app, "reports"), collectionJSON(t, app, "tombstones")
		up(t, app)
		if got := collectionJSON(t, app, "reports"); got != reports {
			t.Errorf("the second Up changed reports:\n got %s\nwant %s", got, reports)
		}
		if got := collectionJSON(t, app, "tombstones"); got != tombstones {
			t.Errorf("the second Up changed tombstones:\n got %s\nwant %s", got, tombstones)
		}
		requireSameCounts(t, app, counts)
	})

	t.Run("down", func(t *testing.T) {
		app := newSchemaAppBefore(t, moderationMigrationFile)
		counts := seed(t, app)
		before := collectionJSON(t, app, "reports")
		up(t, app)
		if err := app.RunInTransaction(moderationMigration(t).Down); err != nil {
			t.Fatalf("Down: %v", err)
		}
		if _, err := app.FindCollectionByNameOrId("tombstones"); err == nil {
			t.Error("the tombstones collection survives Down")
		}
		reports, err := app.FindCollectionByNameOrId("reports")
		if err != nil {
			t.Fatal(err)
		}
		for _, name := range []string{"action", "notified_at", "attachment_dropped"} {
			if reports.Fields.GetByName(name) != nil {
				t.Errorf("reports.%s survives Down", name)
			}
		}
		for _, name := range []string{"idx_reports_status_resolved", "idx_reports_target"} {
			if reports.GetIndex(name) != "" {
				t.Errorf("%s survives Down", name)
			}
		}
		requireReportSchema(t, app)
		requireSameCounts(t, app, counts)
		if got := collectionJSON(t, app, "reports"); got != before {
			t.Errorf("Down did not restore reports:\n got %s\nwant %s", got, before)
		}

		if err := app.RunInTransaction(moderationMigration(t).Down); err != nil {
			t.Errorf("a second Down: %v", err)
		}
	})
}

func TestModerationTombstonesAreUniquePerAddress(t *testing.T) {
	f := newRecordHooksFixture(t)
	save := func(iri string) error {
		collection, err := f.app.FindCollectionByNameOrId("tombstones")
		if err != nil {
			t.Fatal(err)
		}
		record := core.NewRecord(collection)
		record.Load(map[string]any{"iri": iri, "kind": "trail"})
		return f.app.Save(record)
	}
	if err := save("https://remote.example/trail/1"); err != nil {
		t.Fatal(err)
	}
	if err := save("https://remote.example/trail/1"); err == nil {
		t.Error("a second tombstone for the same address was stored")
	}
	if err := save("https://remote.example/trail/2"); err != nil {
		t.Errorf("a tombstone for another address: %v", err)
	}
	if err := save(""); err == nil {
		t.Error("a tombstone without an address was stored")
	}
}
