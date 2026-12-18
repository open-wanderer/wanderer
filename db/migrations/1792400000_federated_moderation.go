package migrations

import (
	"strings"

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
//
// A Flag may carry no comment or a long one, so the comment is optional and
// holds up to 5000 characters; the report handler still holds a local report
// to a required comment of at most 1000. A block that came from another server
// keeps the id of the Block that created it in activity_iri, which the Undo
// that ends it refers to.
//
// The new fields are server-owned: the create rules refuse them, and the
// create hooks overwrite them as well because field modifiers such as uri+ are
// not matched by the isset terms. The terms are appended to the rule that is
// stored, so any other term in it stays.
func init() {
	m.Register(upFederatedModeration1792400000, downFederatedModeration1792400000)
}

const reportsURIIndex1792400000 = "idx_reports_uri_target"

var (
	reportsServerFields1792400000 = []string{"source", "uri", "forwarded_to"}
	blocksServerFields1792400000  = []string{"activity_iri"}
)

func issetTerm1792400000(field string) string {
	return "@request.body." + field + ":isset = false"
}

func addTerms1792400000(rule *string, fields []string) *string {
	if rule == nil {
		return nil
	}
	text := *rule
	for _, field := range fields {
		term := issetTerm1792400000(field)
		if strings.Contains(text, term) {
			continue
		}
		if strings.Contains(text, "||") && !strings.HasPrefix(text, "(") {
			text = "(" + text + ")"
		}
		text += " && " + term
	}
	return &text
}

func removeTerms1792400000(rule *string, fields []string) *string {
	if rule == nil {
		return nil
	}
	text := *rule
	for _, field := range fields {
		text = strings.ReplaceAll(text, " && "+issetTerm1792400000(field), "")
	}
	return &text
}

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
	if comment, _ := reports.Fields.GetByName("comment").(*core.TextField); comment != nil {
		comment.Required = false
		comment.Max = 5000
	}
	reports.CreateRule = addTerms1792400000(reports.CreateRule, reportsServerFields1792400000)
	if err := app.Save(reports); err != nil {
		return err
	}

	blocks, err := app.FindCollectionByNameOrId("blocks")
	if err != nil {
		return err
	}
	if blocks.Fields.GetByName("activity_iri") == nil {
		blocks.Fields.Add(&core.TextField{Name: "activity_iri", Max: 2000, Hidden: true})
	}
	blocks.CreateRule = addTerms1792400000(blocks.CreateRule, blocksServerFields1792400000)
	return app.Save(blocks)
}

func downFederatedModeration1792400000(app core.App) error {
	if reports, err := app.FindCollectionByNameOrId("reports"); err == nil {
		reports.CreateRule = removeTerms1792400000(reports.CreateRule, reportsServerFields1792400000)
		reports.RemoveIndex(reportsURIIndex1792400000)
		for _, field := range reportsServerFields1792400000 {
			reports.Fields.RemoveByName(field)
		}
		if comment, _ := reports.Fields.GetByName("comment").(*core.TextField); comment != nil {
			comment.Required = true
			comment.Max = 1000
		}
		if err := app.Save(reports); err != nil {
			return err
		}
	}
	if blocks, err := app.FindCollectionByNameOrId("blocks"); err == nil {
		blocks.CreateRule = removeTerms1792400000(blocks.CreateRule, blocksServerFields1792400000)
		blocks.Fields.RemoveByName("activity_iri")
		return app.Save(blocks)
	}
	return nil
}
