package hooks

import (
	"errors"

	"pocketbase/federation"
	"pocketbase/util"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

var (
	errFlagObjectSkipped   = errors.New("flag object skipped")
	errFlagObjectDuplicate = errors.New("flag object already reported")
)

// StoreFlagReports stores one open report for each public object of this server
// that a Flag from another server names. The reporter is the account that
// signed the Flag, which is the sending server's instance actor. An object that
// is unknown, not public or can't be reported is skipped without telling the
// sender, and the others are still stored. An object the sender already has an
// open report on, or that an earlier delivery of the same Flag stored, adds
// nothing. Nothing in a Flag hides, deletes or suspends anything.
func StoreFlagReports(app core.App, report federation.FlagReport) error {
	if report.Signer == nil {
		return nil
	}
	collection, err := app.FindCollectionByNameOrId("reports")
	if err != nil {
		return err
	}
	// An anonymous visitor's view is the public check: whatever it can't see
	// is not reported and not told apart from what does not exist.
	anonymous := &core.RequestInfo{}

	var targets []*reportTarget
	seen := map[string]bool{}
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
		if err != nil || seen[kind+"/"+record.Id] {
			continue
		}
		seen[kind+"/"+record.Id] = true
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

	for _, target := range targets {
		if target.kind == "actor" && authorsOfContent[target.record.Id] {
			continue
		}
		snapshot, err := buildReportSnapshot(app, anonymous, target)
		if err != nil {
			continue
		}
		err = app.RunInTransaction(func(tx core.App) error {
			// A suspension that committed since the target was resolved has
			// already closed the reports it saw; one stored now would stay open
			// unseen.
			if hidden, err := util.ActorHiddenByID(tx, target.author.Id); err != nil || hidden {
				return errFlagObjectSkipped
			}
			if flagReportExists(tx, report, target) {
				return errFlagObjectDuplicate
			}

			stored := core.NewRecord(collection)
			stored.Set("reporter", report.Signer.Id)
			stored.Set("target_kind", target.kind)
			stored.Set("target_id", target.record.Id)
			stored.Set("target_iri", target.iri)
			stored.Set("target_actor", target.author.Id)
			stored.Set("snapshot", snapshot)
			stored.Set("category", "other")
			stored.Set("comment", report.Comment)
			stored.Set("status", "open")
			stored.Set("resolved_at", "")
			stored.Set("action", "")
			stored.Set("notified_at", "")
			stored.Set("attachment_dropped", false)
			stored.Set("source", "server")
			stored.Set("uri", report.URI)
			stored.Set("forwarded_to", "")
			return tx.Save(stored)
		})
		switch {
		case err == nil, errors.Is(err, errFlagObjectSkipped), errors.Is(err, errFlagObjectDuplicate):
		case flagReportExists(app, report, target):
			// A parallel delivery stored it first and the unique index refused
			// this one.
		default:
			app.Logger().Debug("A report from another server was not stored", "error", err)
		}
	}
	return nil
}

// flagReportExists tells whether the Flag already has a report on the target:
// the same Flag delivered before, or an open report of the same sender.
func flagReportExists(app core.App, report federation.FlagReport, target *reportTarget) bool {
	if report.URI != "" {
		var count int
		err := app.DB().NewQuery("SELECT COUNT(*) FROM reports WHERE uri = {:uri} AND target_iri = {:iri}").
			Bind(dbx.Params{"uri": report.URI, "iri": target.iri}).Row(&count)
		if err != nil || count > 0 {
			return true
		}
	}
	found, err := openReportExists(app, report.Signer.Id, target.kind, target.iri, "other")
	return err != nil || found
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
