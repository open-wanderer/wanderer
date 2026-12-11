package migrations

import (
	"strings"

	"github.com/pocketbase/pocketbase/core"
	m "github.com/pocketbase/pocketbase/migrations"
)

// Moderators resolve a report with an outcome, so a report stores which one:
// action says what was done, notified_at when the reporter was told, and
// attachment_dropped that the attached picture was deleted from the server.
//
// A tombstone keeps the address of removed content so that a remote copy which
// arrives again is not stored a second time. It is read and written by the
// server only (every rule is nil) and holds no relation, so deleting an
// account never depends on it.
//
// The new report columns are server-owned: the create rule refuses them, and
// the create hook sets them as well because field modifiers such as action+
// are not matched by the isset terms. The terms are appended to the rule that
// is stored, so any other term in it stays.
func init() {
	m.Register(addModeration1792200000, removeModeration1792200000)
}

var moderationReportFields = []string{"action", "notified_at", "attachment_dropped"}

func moderationTerm(field string) string {
	return "@request.body." + field + ":isset = false"
}

func addModeration1792200000(app core.App) error {
	if _, err := app.FindCollectionByNameOrId("tombstones"); err != nil {
		tombstones := core.NewBaseCollection("tombstones")
		tombstones.Fields.Add(
			&core.TextField{Name: "iri", Required: true, Max: 2000},
			&core.SelectField{Name: "kind", MaxSelect: 1, Values: []string{"trail", "list", "summit_log", "comment"}},
			&core.TextField{Name: "author_iri", Max: 2000},
			&core.AutodateField{Name: "created", OnCreate: true},
		)
		tombstones.AddIndex("idx_tombstones_iri", true, "`iri`", "")
		if err := app.Save(tombstones); err != nil {
			return err
		}
	}

	reports, err := app.FindCollectionByNameOrId("reports")
	if err != nil {
		return err
	}
	if reports.Fields.GetByName("action") == nil {
		reports.Fields.Add(&core.SelectField{Name: "action", MaxSelect: 1,
			Values: []string{"dismissed", "deleted", "tombstoned", "suspended"}})
	}
	if reports.Fields.GetByName("notified_at") == nil {
		reports.Fields.Add(&core.DateField{Name: "notified_at"})
	}
	if reports.Fields.GetByName("attachment_dropped") == nil {
		reports.Fields.Add(&core.BoolField{Name: "attachment_dropped"})
	}
	if reports.GetIndex("idx_reports_status_resolved") == "" {
		reports.AddIndex("idx_reports_status_resolved", false, "`status`, `resolved_at`", "")
	}
	if reports.GetIndex("idx_reports_target") == "" {
		reports.AddIndex("idx_reports_target", false, "`target_kind`, `target_iri`", "")
	}
	if reports.CreateRule != nil {
		rule := *reports.CreateRule
		for _, field := range moderationReportFields {
			if strings.Contains(rule, moderationTerm(field)) {
				continue
			}
			if strings.Contains(rule, "||") && !strings.HasPrefix(rule, "(") {
				rule = "(" + rule + ")"
			}
			rule += " && " + moderationTerm(field)
		}
		reports.CreateRule = &rule
	}
	return app.Save(reports)
}

func removeModeration1792200000(app core.App) error {
	if reports, err := app.FindCollectionByNameOrId("reports"); err == nil {
		if reports.CreateRule != nil {
			rule := *reports.CreateRule
			for _, field := range moderationReportFields {
				rule = strings.ReplaceAll(rule, " && "+moderationTerm(field), "")
			}
			reports.CreateRule = &rule
		}
		reports.RemoveIndex("idx_reports_status_resolved")
		reports.RemoveIndex("idx_reports_target")
		for _, field := range moderationReportFields {
			reports.Fields.RemoveByName(field)
		}
		if err := app.Save(reports); err != nil {
			return err
		}
	}
	if tombstones, err := app.FindCollectionByNameOrId("tombstones"); err == nil {
		return app.Delete(tombstones)
	}
	return nil
}
