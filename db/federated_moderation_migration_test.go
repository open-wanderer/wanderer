package main

import (
	"strings"
	"testing"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/dbutils"
)

const federatedModerationMigrationFile = "1792400000_federated_moderation.go"

func federatedModerationMigration(t *testing.T) *core.Migration {
	t.Helper()
	for _, candidate := range core.AppMigrations.Items() {
		if candidate.File == federatedModerationMigrationFile {
			return candidate
		}
	}
	t.Fatalf("migration %s is not registered", federatedModerationMigrationFile)
	return nil
}

func blockCreateRule(t *testing.T, app core.App) string {
	t.Helper()
	blocks, err := app.FindCollectionByNameOrId("blocks")
	if err != nil {
		t.Fatal(err)
	}
	if blocks.CreateRule == nil {
		t.Fatal("blocks has no create rule")
	}
	return *blocks.CreateRule
}

// requireFederatedModerationSchema checks what Up must leave behind.
func requireFederatedModerationSchema(t *testing.T, app core.App) {
	t.Helper()
	reports, err := app.FindCollectionByNameOrId("reports")
	if err != nil {
		t.Fatal(err)
	}
	if source, _ := reports.Fields.GetByName("source").(*core.SelectField); source == nil || source.MaxSelect != 1 || !source.Hidden ||
		strings.Join(source.Values, ",") != "local,server" {
		t.Errorf("reports.source = %+v", source)
	}
	if uri, _ := reports.Fields.GetByName("uri").(*core.TextField); uri == nil || uri.Max != 2000 || !uri.Hidden {
		t.Errorf("reports.uri = %+v", uri)
	}
	if forwarded, _ := reports.Fields.GetByName("forwarded_to").(*core.TextField); forwarded == nil || forwarded.Max != 255 || !forwarded.Hidden {
		t.Errorf("reports.forwarded_to = %+v", forwarded)
	}
	if comment, _ := reports.Fields.GetByName("comment").(*core.TextField); comment == nil || comment.Required || comment.Max != 5000 {
		t.Errorf("reports.comment = %+v, want an optional text of at most 5000", comment)
	}
	index := dbutils.ParseIndex(reports.GetIndex("idx_reports_uri_target"))
	if !index.Unique || len(index.Columns) != 2 || index.Columns[0].Name != "uri" || index.Columns[1].Name != "target_iri" ||
		index.Where != "`uri` != ''" {
		t.Errorf("idx_reports_uri_target = %+v, want a unique index over uri and target_iri for reports with an uri", index)
	}

	blocks, err := app.FindCollectionByNameOrId("blocks")
	if err != nil {
		t.Fatal(err)
	}
	if iri, _ := blocks.Fields.GetByName("activity_iri").(*core.TextField); iri == nil || iri.Max != 2000 || !iri.Hidden || iri.Required {
		t.Errorf("blocks.activity_iri = %+v", iri)
	}

	for _, term := range []string{"source", "uri", "forwarded_to"} {
		if !strings.Contains(*reports.CreateRule, "@request.body."+term+":isset = false") {
			t.Errorf("reports create rule lacks the term for %s: %s", term, *reports.CreateRule)
		}
	}
	if !strings.Contains(*blocks.CreateRule, "@request.body.activity_iri:isset = false") {
		t.Errorf("blocks create rule lacks the term for activity_iri: %s", *blocks.CreateRule)
	}
}

func TestFederatedModerationMigrationUpgrade(t *testing.T) {
	up := func(t *testing.T, app core.App) {
		t.Helper()
		if err := app.RunInTransaction(federatedModerationMigration(t).Up); err != nil {
			t.Fatalf("Up: %v", err)
		}
	}
	down := func(t *testing.T, app core.App) {
		t.Helper()
		if err := app.RunInTransaction(federatedModerationMigration(t).Down); err != nil {
			t.Fatalf("Down: %v", err)
		}
	}
	// A release that other branches build on can carry more terms in a rule
	// than the migration that created it.
	variant := func(t *testing.T, app core.App) {
		t.Helper()
		for _, name := range []string{"reports", "blocks"} {
			collection, err := app.FindCollectionByNameOrId(name)
			if err != nil {
				t.Fatal(err)
			}
			text := *collection.CreateRule + ` && @request.query.variant = ""`
			collection.CreateRule = &text
			if err := app.Save(collection); err != nil {
				t.Fatal(err)
			}
		}
	}
	seed := func(t *testing.T, app *core.BaseApp) map[string]int64 {
		t.Helper()
		seedBlockUpgrade(t, app)
		f := &recordHooksFixture{t: t, app: app}
		blocker, blocked := f.localActor("blocker"), f.localActor("blocked")
		f.save("blocks", map[string]any{"blocker": blocker.Id, "blocked": blocked.Id})
		seedReports(t, app)
		counts := map[string]int64{}
		for _, name := range []string{"users", "activitypub_actors", "trails", "lists", "summit_logs", "comments", "feed", "reports", "blocks"} {
			n, err := app.CountRecords(name)
			if err != nil {
				t.Fatal(err)
			}
			counts[name] = n
		}
		if counts["reports"] != 2 || counts["blocks"] != 1 {
			t.Fatalf("seed produced %v", counts)
		}
		return counts
	}

	for _, name := range []string{"vX", "variant"} {
		t.Run(name, func(t *testing.T) {
			app := newSchemaAppBefore(t, federatedModerationMigrationFile)
			counts := seed(t, app)
			if name == "variant" {
				variant(t, app)
			}
			reportsBefore, blocksBefore := collectionJSON(t, app, "reports"), collectionJSON(t, app, "blocks")
			reportRule, blockRule := reportCreateRule(t, app), blockCreateRule(t, app)

			up(t, app)

			requireFederatedModerationSchema(t, app)
			requireSameCounts(t, app, counts)
			if got := reportCreateRule(t, app); !strings.HasPrefix(got, reportRule) {
				t.Errorf("Up rewrote the reports create rule instead of adding to it:\n got %s\nwant it to start with %s", got, reportRule)
			}
			if got := blockCreateRule(t, app); !strings.HasPrefix(got, blockRule) {
				t.Errorf("Up rewrote the blocks create rule instead of adding to it:\n got %s\nwant it to start with %s", got, blockRule)
			}
			reports, err := app.FindFirstRecordByData("reports", "status", "open")
			if err != nil {
				t.Fatal(err)
			}
			if reports.GetString("comment") != "open" {
				t.Errorf("the comment of a stored report is %q after Up", reports.GetString("comment"))
			}

			down(t, app)

			if got := reportCreateRule(t, app); got != reportRule {
				t.Errorf("Down left the reports create rule as\n %s\nwant\n %s", got, reportRule)
			}
			if got := blockCreateRule(t, app); got != blockRule {
				t.Errorf("Down left the blocks create rule as\n %s\nwant\n %s", got, blockRule)
			}
			if name == "variant" {
				if !strings.Contains(reportCreateRule(t, app), `@request.query.variant = ""`) ||
					!strings.Contains(blockCreateRule(t, app), `@request.query.variant = ""`) {
					t.Error("Down removed a term of another branch")
				}
			}
			if got := collectionJSON(t, app, "reports"); got != reportsBefore {
				t.Errorf("Down did not restore reports:\n got %s\nwant %s", got, reportsBefore)
			}
			if got := collectionJSON(t, app, "blocks"); got != blocksBefore {
				t.Errorf("Down did not restore blocks:\n got %s\nwant %s", got, blocksBefore)
			}
			requireSameCounts(t, app, counts)

			up(t, app)
			requireFederatedModerationSchema(t, app)
		})
	}

	t.Run("twice", func(t *testing.T) {
		app := newSchemaAppBefore(t, federatedModerationMigrationFile)
		counts := seed(t, app)
		up(t, app)
		reports, blocks := collectionJSON(t, app, "reports"), collectionJSON(t, app, "blocks")
		up(t, app)
		if got := collectionJSON(t, app, "reports"); got != reports {
			t.Errorf("the second Up changed reports:\n got %s\nwant %s", got, reports)
		}
		if got := collectionJSON(t, app, "blocks"); got != blocks {
			t.Errorf("the second Up changed blocks:\n got %s\nwant %s", got, blocks)
		}
		requireSameCounts(t, app, counts)
	})

	t.Run("down", func(t *testing.T) {
		app := newSchemaAppBefore(t, federatedModerationMigrationFile)
		counts := seed(t, app)
		up(t, app)
		down(t, app)

		reports, err := app.FindCollectionByNameOrId("reports")
		if err != nil {
			t.Fatal(err)
		}
		for _, name := range []string{"source", "uri", "forwarded_to"} {
			if reports.Fields.GetByName(name) != nil {
				t.Errorf("reports.%s survives Down", name)
			}
		}
		if reports.GetIndex("idx_reports_uri_target") != "" {
			t.Error("idx_reports_uri_target survives Down")
		}
		if comment, _ := reports.Fields.GetByName("comment").(*core.TextField); comment == nil || !comment.Required || comment.Max != 1000 {
			t.Errorf("reports.comment = %+v after Down, want a required text of at most 1000", comment)
		}
		blocks, err := app.FindCollectionByNameOrId("blocks")
		if err != nil {
			t.Fatal(err)
		}
		if blocks.Fields.GetByName("activity_iri") != nil {
			t.Error("blocks.activity_iri survives Down")
		}
		requireReportSchema(t, app)
		requireSameCounts(t, app, counts)

		down(t, app)
	})
}
