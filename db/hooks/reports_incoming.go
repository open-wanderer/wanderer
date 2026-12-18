package hooks

import (
	"strings"

	"pocketbase/federation"
	"pocketbase/util"

	"github.com/pocketbase/pocketbase/core"
)

// StoreFlagReports stores one open report for each public object of this server
// that a Flag from another server names. The reporter is the account that
// signed the Flag, which is the sending server's instance actor. An object that
// is unknown, not public or can't be reported is skipped without telling the
// sender, and the others are still stored.
func StoreFlagReports(app core.App, report federation.FlagReport) error {
	if report.Signer == nil {
		return nil
	}
	collection, err := app.FindCollectionByNameOrId("reports")
	if err != nil {
		return err
	}
	anonymous := &core.RequestInfo{}

	var targets []*reportTarget
	for _, iri := range report.Objects {
		kind := flagReportKind(iri)
		if kind == "" || !util.IsLocalIRI(iri) {
			continue
		}
		record, _, err := FindReportedContent(app, kind, iri)
		if err != nil || record == nil {
			continue
		}
		target, err := resolveReportTarget(app, anonymous, kind, record.Id)
		if err != nil {
			continue
		}
		targets = append(targets, target)
	}

	// A Flag names the author first and then the content. The author only gets
	// a report of their own when no content of theirs is named.
	authorsOfContent := map[string]bool{}
	for _, target := range targets {
		if target.kind != "actor" {
			authorsOfContent[target.author.Id] = true
		}
	}

	comment := strings.TrimSpace(strings.ReplaceAll(report.Comment, "\r\n", "\n"))
	for _, target := range targets {
		if target.kind == "actor" && authorsOfContent[target.record.Id] {
			continue
		}
		snapshot, err := buildReportSnapshot(app, anonymous, target)
		if err != nil {
			continue
		}
		stored := core.NewRecord(collection)
		stored.Set("reporter", report.Signer.Id)
		stored.Set("target_kind", target.kind)
		stored.Set("target_id", target.record.Id)
		stored.Set("target_iri", target.iri)
		stored.Set("target_actor", target.author.Id)
		stored.Set("snapshot", snapshot)
		stored.Set("category", "other")
		stored.Set("comment", comment)
		stored.Set("source", "server")
		stored.Set("uri", report.URI)
		stored.Set("status", "open")
		if err := app.Save(stored); err != nil {
			app.Logger().Debug("A report from another server was not stored", "error", err)
		}
	}
	return nil
}

// flagReportKind is the report kind of the object an address names, or "" for
// an address that names nothing a report can be about.
func flagReportKind(iri string) string {
	switch util.ObjectKindFromIRI(iri) {
	case util.ObjectKindTrail:
		return "trail"
	case util.ObjectKindList:
		return "list"
	case util.ObjectKindSummitLog:
		return "summit_log"
	case util.ObjectKindComment:
		return "comment"
	case util.ObjectKindActor:
		return "actor"
	}
	return ""
}
