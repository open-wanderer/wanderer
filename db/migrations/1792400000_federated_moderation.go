package migrations

import (
	"github.com/pocketbase/pocketbase/core"
	m "github.com/pocketbase/pocketbase/migrations"
)

// A report reaches this server from one of its own users or, as a Flag, from
// another server. source tells the two apart, uri holds the id of the Flag that
// brought the report, and forwarded_to names the server a user's report was
// forwarded to once that server had accepted it. All three belong to the server
// alone, so they are hidden from every client.
//
// One Flag may name several objects and a report is stored for each of them,
// so only the pair of uri and target_iri is unique, and only for reports that
// came with an id.
func init() {
	m.Register(upFederatedModeration1792400000, downFederatedModeration1792400000)
}

const reportsURIIndex1792400000 = "idx_reports_uri_target"

func upFederatedModeration1792400000(app core.App) error {
	reports, err := app.FindCollectionByNameOrId("reports")
	if err != nil {
		return err
	}
	if reports.Fields.GetByName("source") == nil {
		reports.Fields.Add(&core.SelectField{Name: "source", MaxSelect: 1, Hidden: true, Values: []string{"local", "server"}})
	}
	if reports.Fields.GetByName("uri") == nil {
		reports.Fields.Add(&core.TextField{Name: "uri", Max: 2000, Hidden: true})
	}
	if reports.Fields.GetByName("forwarded_to") == nil {
		reports.Fields.Add(&core.TextField{Name: "forwarded_to", Max: 255, Hidden: true})
	}
	if reports.GetIndex(reportsURIIndex1792400000) == "" {
		reports.AddIndex(reportsURIIndex1792400000, true, "`uri`, `target_iri`", "`uri` != ''")
	}
	return app.Save(reports)
}

func downFederatedModeration1792400000(app core.App) error {
	reports, err := app.FindCollectionByNameOrId("reports")
	if err != nil {
		return nil
	}
	reports.RemoveIndex(reportsURIIndex1792400000)
	reports.Fields.RemoveByName("source")
	reports.Fields.RemoveByName("uri")
	reports.Fields.RemoveByName("forwarded_to")
	return app.Save(reports)
}
