package migrations

import (
	"github.com/pocketbase/pocketbase/core"
	m "github.com/pocketbase/pocketbase/migrations"
	"github.com/pocketbase/pocketbase/tools/types"
)

// A report names the reporter, the reported content and the author of that
// content. Only superusers can read or change a report: every rule but create
// is nil. The content is referenced by plain text (kind, id and address), so a
// report outlives the content, while the two actor relations cascade and
// remove the report together with either account.
//
// The unique index covers open reports only, so a resolved report no longer
// stops its reporter from reporting the same content in the same category
// again. The create rule keeps clients away from the server-owned columns; the
// create hook sets them and does not trust the rule alone, because field
// modifiers such as status+ are not matched by the isset terms.
func init() {
	m.Register(createReports1792100000, dropReports1792100000)
}

func createReports1792100000(app core.App) error {
	if _, err := app.FindCollectionByNameOrId("reports"); err == nil {
		return nil
	}
	actors, err := app.FindCollectionByNameOrId("activitypub_actors")
	if err != nil {
		return err
	}
	collection := core.NewBaseCollection("reports")
	collection.Fields.Add(
		&core.RelationField{Name: "reporter", CollectionId: actors.Id, MaxSelect: 1, CascadeDelete: true},
		&core.RelationField{Name: "target_actor", CollectionId: actors.Id, MaxSelect: 1, CascadeDelete: true},
		&core.SelectField{Name: "target_kind", Required: true, MaxSelect: 1,
			Values: []string{"trail", "list", "summit_log", "comment", "actor"}},
		&core.TextField{Name: "target_id", Required: true, Max: 64},
		&core.TextField{Name: "target_iri", Required: true, Max: 2000},
		&core.SelectField{Name: "category", Required: true, MaxSelect: 1,
			Values: []string{"spam", "illegal", "harassment", "sexual", "other"}},
		&core.TextField{Name: "comment", Required: true, Max: 1000},
		&core.FileField{Name: "attachment", MaxSelect: 1, MaxSize: 10485760, Protected: true,
			MimeTypes: []string{"image/jpeg", "image/png", "image/webp"}},
		&core.JSONField{Name: "snapshot", MaxSize: 1048576},
		&core.SelectField{Name: "status", Required: true, MaxSelect: 1, Values: []string{"open", "resolved"}},
		&core.DateField{Name: "resolved_at"},
		&core.AutodateField{Name: "created", OnCreate: true},
	)
	collection.AddIndex("idx_reports_open_unique", true, "`reporter`, `target_kind`, `target_iri`, `category`", "`status` = 'open'")
	collection.AddIndex("idx_reports_reporter_created", false, "`reporter`, `created`", "")
	collection.AddIndex("idx_reports_target_actor", false, "`target_actor`", "")
	collection.CreateRule = types.Pointer(`@request.auth.id != "" && @request.body.snapshot:isset = false` +
		` && @request.body.status:isset = false && @request.body.resolved_at:isset = false` +
		` && @request.body.reporter:isset = false && @request.body.target_iri:isset = false` +
		` && @request.body.target_actor:isset = false`)
	return app.Save(collection)
}

func dropReports1792100000(app core.App) error {
	collection, err := app.FindCollectionByNameOrId("reports")
	if err != nil {
		return nil
	}
	return app.Delete(collection)
}
