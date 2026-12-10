package main

import (
	"encoding/json"
	"slices"
	"strings"
	"testing"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/dbutils"
)

const reportMigrationFile = "1792100000_create_reports.go"

func reportMigration(t *testing.T) *core.Migration {
	t.Helper()
	for _, candidate := range core.AppMigrations.Items() {
		if candidate.File == reportMigrationFile {
			return candidate
		}
	}
	t.Fatalf("migration %s is not registered", reportMigrationFile)
	return nil
}

func reportCollectionJSON(t *testing.T, app core.App) string {
	t.Helper()
	collection, err := app.FindCollectionByNameOrId("reports")
	if err != nil {
		t.Fatal(err)
	}
	raw, err := json.Marshal(collection)
	if err != nil {
		t.Fatal(err)
	}
	return string(raw)
}

// requireReportSchema checks what Up must leave behind.
func requireReportSchema(t *testing.T, app core.App) {
	t.Helper()
	reports, err := app.FindCollectionByNameOrId("reports")
	if err != nil {
		t.Fatal(err)
	}
	types := map[string]string{
		"reporter": core.FieldTypeRelation, "target_actor": core.FieldTypeRelation,
		"target_kind": core.FieldTypeSelect, "target_id": core.FieldTypeText, "target_iri": core.FieldTypeText,
		"category": core.FieldTypeSelect, "comment": core.FieldTypeText, "attachment": core.FieldTypeFile,
		"snapshot": core.FieldTypeJSON, "status": core.FieldTypeSelect, "resolved_at": core.FieldTypeDate,
		"created": core.FieldTypeAutodate,
	}
	for name, kind := range types {
		field := reports.Fields.GetByName(name)
		if field == nil {
			t.Errorf("reports has no field %s", name)
			continue
		}
		if field.Type() != kind {
			t.Errorf("%s is a %s, want %s", name, field.Type(), kind)
		}
	}

	attachment, _ := reports.Fields.GetByName("attachment").(*core.FileField)
	if attachment == nil || !attachment.Protected || attachment.MaxSize != 10485760 || attachment.MaxSelect != 1 ||
		!slices.Equal(attachment.MimeTypes, []string{"image/jpeg", "image/png", "image/webp"}) {
		t.Errorf("attachment = %+v", attachment)
	}
	snapshot, _ := reports.Fields.GetByName("snapshot").(*core.JSONField)
	if snapshot == nil || snapshot.MaxSize != 1048576 {
		t.Errorf("snapshot = %+v", snapshot)
	}
	for _, name := range []string{"reporter", "target_actor"} {
		relation, _ := reports.Fields.GetByName(name).(*core.RelationField)
		if relation == nil || !relation.CascadeDelete || relation.Required {
			t.Errorf("%s = %+v, want an optional cascading relation", name, relation)
		}
	}
	if iri, _ := reports.Fields.GetByName("target_iri").(*core.TextField); iri == nil || !iri.Required {
		t.Errorf("target_iri = %+v, want a required text", iri)
	}

	for _, name := range []string{"idx_reports_open_unique", "idx_reports_reporter_created", "idx_reports_target_actor"} {
		if reports.GetIndex(name) == "" {
			t.Errorf("reports has no index %s", name)
		}
	}
	open := dbutils.ParseIndex(reports.GetIndex("idx_reports_open_unique"))
	if !open.Unique || open.Where != "`status` = 'open'" {
		t.Errorf("idx_reports_open_unique = %+v, want unique over open rows", open)
	}

	for kind, rule := range map[string]*string{"list": reports.ListRule, "view": reports.ViewRule,
		"update": reports.UpdateRule, "delete": reports.DeleteRule} {
		if rule != nil {
			t.Errorf("reports %s rule = %q, want nil", kind, *rule)
		}
	}
	if reports.CreateRule == nil {
		t.Fatal("reports has no create rule")
	}
	for _, term := range []string{`@request.auth.id != ""`, "@request.body.snapshot:isset = false",
		"@request.body.status:isset = false", "@request.body.resolved_at:isset = false",
		"@request.body.reporter:isset = false", "@request.body.target_iri:isset = false",
		"@request.body.target_actor:isset = false"} {
		if !strings.Contains(*reports.CreateRule, term) {
			t.Errorf("create rule lacks %s: %s", term, *reports.CreateRule)
		}
	}
}

func TestReportMigrationUpgrade(t *testing.T) {
	up := func(t *testing.T, app core.App) {
		t.Helper()
		if err := app.RunInTransaction(reportMigration(t).Up); err != nil {
			t.Fatalf("Up: %v", err)
		}
	}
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

	t.Run("vX", func(t *testing.T) {
		app := newSchemaAppBefore(t, reportMigrationFile)
		counts := seedBlockUpgrade(t, app)
		rules := blockRules(t, app)

		up(t, app)

		requireReportSchema(t, app)
		requireSameCounts(t, app, counts)
		for key, rule := range blockRules(t, app) {
			if rule != rules[key] {
				t.Errorf("%s changed:\n got %s\nwant %s", key, rule, rules[key])
			}
		}
	})

	t.Run("variant", func(t *testing.T) {
		app := newSchemaAppBefore(t, reportMigrationFile)
		counts := seedBlockUpgrade(t, app)
		widen(t, app)
		rules := blockRules(t, app)

		up(t, app)

		requireReportSchema(t, app)
		requireSameCounts(t, app, counts)
		for key, rule := range blockRules(t, app) {
			if rule != rules[key] {
				t.Errorf("%s changed:\n got %s\nwant %s", key, rule, rules[key])
			}
		}
	})

	t.Run("twice", func(t *testing.T) {
		app := newSchemaAppBefore(t, reportMigrationFile)
		counts := seedBlockUpgrade(t, app)
		up(t, app)
		first := reportCollectionJSON(t, app)
		up(t, app)
		if second := reportCollectionJSON(t, app); second != first {
			t.Errorf("the second Up changed the collection:\n got %s\nwant %s", second, first)
		}
		requireSameCounts(t, app, counts)
	})

	t.Run("down", func(t *testing.T) {
		app := newSchemaAppBefore(t, reportMigrationFile)
		counts := seedBlockUpgrade(t, app)
		up(t, app)
		if err := app.RunInTransaction(reportMigration(t).Down); err != nil {
			t.Fatalf("Down: %v", err)
		}
		if _, err := app.FindCollectionByNameOrId("reports"); err == nil {
			t.Error("the reports collection survives Down")
		}
		requireSameCounts(t, app, counts)

		up(t, app)
		requireReportSchema(t, app)
	})
}

// reportRow saves a report straight to the table, past every hook and rule.
func reportRow(t *testing.T, f *recordHooksFixture, values map[string]any) error {
	t.Helper()
	collection, err := f.app.FindCollectionByNameOrId("reports")
	if err != nil {
		t.Fatal(err)
	}
	record := core.NewRecord(collection)
	record.Load(values)
	return f.app.SaveNoValidate(record)
}

func TestReportOpenIndex(t *testing.T) {
	f := newRecordHooksFixture(t)
	a, b, c := f.localActor("a"), f.localActor("b"), f.localActor("c")
	base := func(overrides map[string]any) map[string]any {
		values := map[string]any{"reporter": a.Id, "target_actor": c.Id, "target_kind": "trail", "target_id": "aaaaaaaaaaaaaaa",
			"target_iri": "https://example.com/api/v1/trail/aaaaaaaaaaaaaaa", "category": "spam", "comment": "x", "status": "open"}
		for key, value := range overrides {
			values[key] = value
		}
		return values
	}

	if err := reportRow(t, f, base(nil)); err != nil {
		t.Fatal(err)
	}
	if err := reportRow(t, f, base(nil)); err == nil {
		t.Fatal("a second open report of the same reporter, kind, address and category was stored")
	}
	for name, overrides := range map[string]map[string]any{
		"another category": {"category": "illegal"},
		"another kind":     {"target_kind": "list"},
		"another reporter": {"reporter": b.Id},
		"already resolved": {"status": "resolved"},
	} {
		if err := reportRow(t, f, base(overrides)); err != nil {
			t.Errorf("%s: %v", name, err)
		}
	}

	first, err := f.app.FindFirstRecordByFilter("reports", "reporter = '"+a.Id+"' && category = 'spam' && status = 'open' && target_kind = 'trail'")
	if err != nil {
		t.Fatal(err)
	}
	first.Set("status", "resolved")
	if err := f.app.SaveNoValidate(first); err != nil {
		t.Fatal(err)
	}
	if err := reportRow(t, f, base(nil)); err != nil {
		t.Errorf("a report after the first was resolved: %v", err)
	}

	collection, err := f.app.FindCollectionByNameOrId("reports")
	if err != nil {
		t.Fatal(err)
	}
	empty := core.NewRecord(collection)
	empty.Load(base(map[string]any{"target_iri": "", "target_id": "bbbbbbbbbbbbbbb"}))
	if err := f.app.Validate(empty); err == nil {
		t.Error("a report with an empty target_iri passed validation")
	}
}
