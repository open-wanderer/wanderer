package hooks

import (
	"fmt"
	"os"
	"pocketbase/util"
	"strings"
	"time"

	validation "github.com/go-ozzo/ozzo-validation/v4"
	"github.com/pocketbase/pocketbase/core"
)

const (
	reportUnavailableCode    = "target_unavailable"
	reportUnavailableMessage = "This item can't be reported."
	maxReportIRILength       = 2000
)

// reportPathKinds names the segment each kind of local object uses in its
// address.
var reportPathKinds = map[string]string{
	"trail":      "trail",
	"list":       "list",
	"summit_log": "summit-log",
	"comment":    "comment",
	"actor":      "actor",
}

// reportServerFields are the columns only the server writes. The create rule
// keeps them out of a request by name, but not when a field modifier such as
// status+ is used, so the create hook overwrites all of them.
var reportServerFields = []string{"reporter", "target_actor", "target_iri", "snapshot", "status", "resolved_at"}

func reportRefusal(code, message string) error {
	return validation.Errors{"report": validation.NewError(code, message)}
}

func reportUnavailable() error {
	return reportRefusal(reportUnavailableCode, reportUnavailableMessage)
}

// reportTargetIRI returns the stored address of the reported object. Content
// that has none, such as a record created on this server before addresses were
// stored, gets the address this server would give it, so the index over open
// reports always compares a real address. The result is cut to the length of
// the column.
func reportTargetIRI(kind string, record *core.Record) string {
	iri := record.GetString("iri")
	if iri == "" {
		iri = strings.TrimRight(os.Getenv("ORIGIN"), "/") + "/api/v1/" + reportPathKinds[kind] + "/" + record.Id
	}
	if runes := []rune(iri); len(runes) > maxReportIRILength {
		iri = string(runes[:maxReportIRILength])
	}
	return iri
}

// reportActorHandle is the user@host form of an actor.
func reportActorHandle(actor *core.Record) string {
	host := actor.GetString("domain")
	if host == "" {
		host = strings.TrimPrefix(strings.TrimPrefix(actor.GetString("iri"), "https://"), "http://")
		host, _, _ = strings.Cut(host, "/")
	}
	return actor.GetString("preferred_username") + "@" + host
}

// resolveReportTarget loads the reported object and the actor that owns it.
func resolveReportTarget(app core.App, kind, id string) (target, author *core.Record, err error) {
	if kind != "trail" || id == "" {
		return nil, nil, fmt.Errorf("report kind %q is not available", kind)
	}
	if target, err = app.FindRecordById(util.ReportKindCollections[kind], id); err != nil {
		return nil, nil, err
	}
	if author, err = app.FindRecordById("activitypub_actors", target.GetString("author")); err != nil {
		return nil, nil, err
	}
	return target, author, nil
}

func reportSnapshot(kind string, target, author *core.Record) map[string]any {
	return map[string]any{
		"version": 1,
		"kind":    kind,
		"id":      target.Id,
		"iri":     reportTargetIRI(kind, target),
		"public":  target.GetBool("public"),
		"author": map[string]any{
			"id":       author.Id,
			"iri":      author.GetString("iri"),
			"handle":   reportActorHandle(author),
			"is_local": author.GetBool("is_local"),
		},
		"taken_at":    time.Now().UTC().Format(time.RFC3339),
		"name":        target.GetString("name"),
		"description": target.GetString("description"),
	}
}

// CreateReportHandler handles OnRecordCreateRequest of reports. Whatever goes
// wrong while resolving the target, including a database error, is answered
// with the one refusal a missing target gets, so the answer does not reveal
// whether a private record exists. The reporter, the author, the address, the
// snapshot and the status come from the server. Nobody is notified.
func CreateReportHandler() func(e *core.RecordRequestEvent) error {
	return func(e *core.RecordRequestEvent) error {
		if e.Auth == nil {
			return reportUnavailable()
		}
		reporter, err := e.App.FindFirstRecordByData("activitypub_actors", "user", e.Auth.Id)
		if err != nil {
			return reportUnavailable()
		}
		kind := e.Record.GetString("target_kind")
		target, author, err := resolveReportTarget(e.App, kind, e.Record.GetString("target_id"))
		if err != nil {
			return reportUnavailable()
		}
		info, err := e.RequestInfo()
		if err != nil {
			return reportUnavailable()
		}
		if ok, err := e.App.CanAccessRecord(target, info, target.Collection().ViewRule); err != nil || !ok {
			return reportUnavailable()
		}
		if author.Id == reporter.Id {
			return reportRefusal("own_content", "You can't report your own content.")
		}

		comment := strings.ReplaceAll(e.Record.GetString("comment"), "\r\n", "\n")
		e.Record.Set("comment", strings.TrimSpace(comment))

		snapshot := reportSnapshot(kind, target, author)

		app := e.App
		defer func() { e.App = app }()
		return app.RunInTransaction(func(txApp core.App) error {
			e.Record.Set("reporter", reporter.Id)
			e.Record.Set("target_actor", author.Id)
			e.Record.Set("target_iri", reportTargetIRI(kind, target))
			e.Record.Set("snapshot", snapshot)
			e.Record.Set("status", "open")
			e.Record.Set("resolved_at", "")
			e.App = txApp
			return e.Next()
		})
	}
}

// EnrichReport hides every field of a report from everybody but superusers, so
// neither the response of a create nor any read through the records API shows
// what was reported.
func EnrichReport() func(e *core.RecordEnrichEvent) error {
	return func(e *core.RecordEnrichEvent) error {
		if e.RequestInfo == nil || !e.RequestInfo.HasSuperuserAuth() {
			e.Record.Hide("reporter", "target_actor", "target_kind", "target_id", "target_iri", "category",
				"comment", "attachment", "snapshot", "status", "resolved_at")
		}
		return e.Next()
	}
}
