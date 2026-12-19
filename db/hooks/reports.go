package hooks

import (
	"encoding/json"
	"fmt"
	"net/url"
	"os"
	"pocketbase/federation"
	"pocketbase/util"
	"strings"
	"time"

	validation "github.com/go-ozzo/ozzo-validation/v4"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/spf13/cast"
)

const (
	reportUnavailableCode    = "target_unavailable"
	reportUnavailableMessage = "This item can't be reported."
	reportRateLimitedCode    = "report_rate_limited"
	reportDuplicateCode      = "report_duplicate"
	maxReportIRILength       = 2000

	// reportStoredTimeFormat is the layout of a stored date, so a bound time
	// compares with the created column as text.
	reportStoredTimeFormat = "2006-01-02 15:04:05.000Z"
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

// ActorHandle is the @user@host form of an actor, the way reports store it.
func ActorHandle(actor *core.Record) string {
	return reportActorHandle(actor)
}

func reportRefusal(code, message string) error {
	return validation.Errors{"report": validation.NewError(code, message)}
}

func reportUnavailable() error {
	return reportRefusal(reportUnavailableCode, reportUnavailableMessage)
}

// checkReportLimits refuses a report once the reporter has stored
// util.MaxReportsPerHour of them within the last hour. The hour is counted from
// stored rows, so a restart does not reset it and refused attempts don't count.
// A database error is returned as it is.
func checkReportLimits(app core.App, reporterID string) error {
	var count int
	err := app.DB().NewQuery("SELECT COUNT(*) FROM reports WHERE reporter = {:reporter} AND created > {:since}").
		Bind(dbx.Params{
			"reporter": reporterID,
			"since":    time.Now().UTC().Add(-time.Hour).Format(reportStoredTimeFormat),
		}).Row(&count)
	if err != nil {
		return err
	}
	if count >= util.MaxReportsPerHour {
		return reportRefusal(reportRateLimitedCode, "You sent too many reports. Try again later.")
	}
	return nil
}

// findOpenReport refuses a report when the reporter already has an open one for
// the same object and category. Objects are the same when kind and stored
// address are equal byte for byte; the comment plays no part.
func findOpenReport(app core.App, reporterID, kind, iri, category string) error {
	found, err := openReportExists(app, reporterID, kind, iri, category)
	if err != nil {
		return err
	}
	if found {
		return reportDuplicate()
	}
	return nil
}

func reportDuplicate() error {
	return reportRefusal(reportDuplicateCode, "You already reported this in this category.")
}

func openReportExists(app core.App, reporterID, kind, iri, category string) (bool, error) {
	var count int
	err := app.DB().NewQuery("SELECT COUNT(*) FROM reports WHERE reporter = {:reporter} AND target_kind = {:kind}" +
		" AND target_iri = {:iri} AND category = {:category} AND status = 'open'").
		Bind(dbx.Params{"reporter": reporterID, "kind": kind, "iri": iri, "category": category}).Row(&count)
	return count > 0, err
}

// reportTargetIRI returns the stored address of the reported object. Content
// that has none, such as a record created on this server before addresses were
// stored, gets the address this server would give it, so the index over open
// reports always compares a real address. The result is cut to the length of
// the column.
func reportTargetIRI(kind string, record *core.Record) string {
	iri := record.GetString("iri")
	if iri == "" {
		iri = ComputedReportIRI(kind, record.Id)
	}
	if runes := []rune(iri); len(runes) > maxReportIRILength {
		iri = string(runes[:maxReportIRILength])
	}
	return iri
}

// ComputedReportIRI is the address this server gives content that has none
// stored.
func ComputedReportIRI(kind, id string) string {
	return strings.TrimRight(os.Getenv("ORIGIN"), "/") + "/api/v1/" + reportPathKinds[kind] + "/" + id
}

// reportTarget is a reported object with the actor that owns it.
type reportTarget struct {
	kind           string
	record, author *core.Record
	iri            string
}

// resolveReportTarget loads the reported object and the actor that owns it. It
// returns an error unless the requester can view the object, so every failing
// step, a database error included, ends in the same refusal.
func resolveReportTarget(app core.App, info *core.RequestInfo, kind, id string) (*reportTarget, error) {
	collection, ok := util.ReportKindCollections[kind]
	if !ok || id == "" {
		return nil, fmt.Errorf("report kind %q is not available", kind)
	}
	record, err := app.FindRecordById(collection, id)
	if err != nil {
		return nil, err
	}
	if ok, err := app.CanAccessRecord(record, info, record.Collection().ViewRule); err != nil || !ok {
		return nil, fmt.Errorf("report target is not viewable: %v", err)
	}

	author := record
	if kind != "actor" {
		if author, err = app.FindRecordById("activitypub_actors", record.GetString("author")); err != nil {
			return nil, err
		}
	}
	if util.IsInstanceActor(author) {
		return nil, fmt.Errorf("instance actors can't be reported")
	}
	if kind == "actor" {
		if err := reportProfileViewable(app, info, record); err != nil {
			return nil, err
		}
	}
	return &reportTarget{kind: kind, record: record, author: author, iri: reportTargetIRI(kind, record)}, nil
}

// reportProfileViewable applies the privacy rule of the profile route to a
// local profile: a private or unreadable setting hides it from everybody but
// its owner. A suspended profile of either kind can't be reported.
func reportProfileViewable(app core.App, info *core.RequestInfo, actor *core.Record) error {
	if util.ActorHidden(actor) {
		return fmt.Errorf("profile is suspended")
	}
	if !actor.GetBool("is_local") {
		return nil
	}
	settings, err := reportProfileSettings(app, actor)
	if err != nil {
		return err
	}
	if info.Auth != nil && actor.GetString("user") == info.Auth.Id {
		return nil
	}
	privacy := settings.GetString("privacy")
	if privacy == "" {
		return nil
	}
	result := map[string]any{}
	if err := json.Unmarshal([]byte(privacy), &result); err != nil {
		return fmt.Errorf("unreadable privacy setting: %w", err)
	}
	if result["account"] == "private" {
		return fmt.Errorf("profile is private")
	}
	return nil
}

func reportProfileSettings(app core.App, actor *core.Record) (*core.Record, error) {
	user := actor.GetString("user")
	if user == "" {
		return nil, fmt.Errorf("local actor without a user")
	}
	return app.FindFirstRecordByData("settings", "user", user)
}

// ReportForwardHost returns the lowercase host of the server a report of the
// object could be forwarded to, or "" when it can't be. That is the server of
// the object's author, and only when the author is a person of another server
// whose inbox is on that server and everything the report would name is
// public, which is checked with the rights of a visitor who is not signed in.
func ReportForwardHost(app core.App, info *core.RequestInfo, kind, id string) string {
	if _, ok := reportPathKinds[kind]; !ok {
		return ""
	}
	target, err := resolveReportTarget(app, info, kind, id)
	if err != nil {
		return ""
	}
	if _, err := resolveReportTarget(app, &core.RequestInfo{}, kind, id); err != nil {
		return ""
	}
	author := target.author
	if author.GetBool("is_local") || util.IsInstanceActor(author) || author.GetString("inbox") == "" {
		return ""
	}
	// The Flag goes to the author's inbox, and the user is told the host of
	// the author's IRI, so the two must be the same server.
	if !util.InboxBelongsToActor(author.GetString("iri"), author.GetString("inbox")) {
		return ""
	}
	address, err := url.Parse(author.GetString("iri"))
	if err != nil {
		return ""
	}
	return strings.ToLower(address.Hostname())
}

// forwardReport sends a Flag for a stored report to the server of the reported
// author and records that server once it has accepted the Flag. A report that
// can't be delivered stays as it is.
func forwardReport(app core.App, report *core.Record, target *reportTarget, host string) {
	out := federation.OutgoingFlag{
		ReportID:    report.Id,
		AuthorIRI:   target.author.GetString("iri"),
		AuthorInbox: target.author.GetString("inbox"),
		Comment:     report.GetString("comment"),
	}
	if target.kind != "actor" {
		out.Objects = []string{target.iri}
	}
	id := report.Id
	err := federation.SendFlag(app, out, func() {
		_, err := app.NonconcurrentDB().NewQuery("UPDATE reports SET forwarded_to = {:host} WHERE id = {:id}").
			Bind(dbx.Params{"host": host, "id": id}).Execute()
		if err != nil {
			app.Logger().Error("A forwarded report could not be marked as sent", "error", err)
		}
	})
	if err != nil {
		app.Logger().Error("A report could not be forwarded", "error", err)
	}
}

// checkReportInput validates what the reporter wrote before the target is looked
// up, so an invalid report costs no snapshot. The answer is the one that storing
// the record would give.
func checkReportInput(e *core.RecordRequestEvent) error {
	failed := validation.Errors{}
	fields := e.Record.Collection().Fields
	for _, name := range []string{"category", "comment", "attachment"} {
		field := fields.GetByName(name)
		// The stored comment is optional and longer than a user may write,
		// because a report from another server needs both.
		if comment, ok := field.(*core.TextField); ok && name == "comment" {
			local := *comment
			local.Required = true
			local.Max = 1000
			field = &local
		}
		if err := field.ValidateValue(e.Request.Context(), e.App, e.Record); err != nil {
			failed[name] = err
		}
	}
	return failed.Filter()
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
		// The cap depends on the reporter alone, so it can't reveal anything
		// about the target and a capped user costs no lookups.
		if err := checkReportLimits(e.App, reporter.Id); err != nil {
			return err
		}
		comment := strings.ReplaceAll(e.Record.GetString("comment"), "\r\n", "\n")
		e.Record.Set("comment", strings.TrimSpace(comment))
		if err := checkReportInput(e); err != nil {
			return err
		}
		info, err := e.RequestInfo()
		if err != nil {
			return reportUnavailable()
		}
		target, err := resolveReportTarget(e.App, info, e.Record.GetString("target_kind"), e.Record.GetString("target_id"))
		if err != nil {
			return reportUnavailable()
		}
		if target.author.Id == reporter.Id {
			return reportRefusal("own_content", "You can't report your own content.")
		}

		forwardHost := ""
		if cast.ToBool(info.Body["forward"]) {
			forwardHost = ReportForwardHost(e.App, info, target.kind, e.Record.GetString("target_id"))
		}

		category := e.Record.GetString("category")
		if err := findOpenReport(e.App, reporter.Id, target.kind, target.iri, category); err != nil {
			return err
		}

		snapshot, err := buildReportSnapshot(e.App, info, target)
		if err != nil {
			return reportUnavailable()
		}

		app := e.App
		defer func() { e.App = app }()
		err = app.RunInTransaction(func(txApp core.App) error {
			// Only these checks decide: the request hook itself is not
			// transactional, so parallel requests all pass the ones above.
			if err := checkReportLimits(txApp, reporter.Id); err != nil {
				return err
			}
			if err := findOpenReport(txApp, reporter.Id, target.kind, target.iri, category); err != nil {
				return err
			}
			// A suspension that committed since the target was resolved has
			// already closed the reports it saw; one stored now would stay open
			// unseen.
			if hidden, err := util.ActorHiddenByID(txApp, target.author.Id); err != nil || hidden {
				return reportUnavailable()
			}

			// The create rule does not match field modifiers such as status+,
			// so every server-owned field is overwritten here.
			e.Record.Set("reporter", reporter.Id)
			e.Record.Set("target_actor", target.author.Id)
			e.Record.Set("target_iri", target.iri)
			e.Record.Set("snapshot", snapshot)
			e.Record.Set("status", "open")
			e.Record.Set("resolved_at", "")
			e.Record.Set("action", "")
			e.Record.Set("notified_at", "")
			e.Record.Set("attachment_dropped", false)
			e.Record.Set("source", "local")
			e.Record.Set("uri", "")
			e.Record.Set("forwarded_to", "")
			e.App = txApp
			if err := e.Next(); err != nil {
				// A violation of the unique index only says "not unique", so the
				// lookup tells whether a duplicate caused the failure.
				if found, lookupErr := openReportExists(txApp, reporter.Id, target.kind, target.iri, category); lookupErr == nil && found {
					return reportDuplicate()
				}
				return err
			}
			return nil
		})
		if err != nil {
			return err
		}
		if forwardHost != "" {
			forwardReport(app, e.Record, target, forwardHost)
		}
		return nil
	}
}

// EnrichReport hides every field of a report from everybody but superusers, so
// neither the response of a create nor any read through the records API shows
// what was reported. The fields come from the collection, so a field added
// later is hidden too.
func EnrichReport() func(e *core.RecordEnrichEvent) error {
	return func(e *core.RecordEnrichEvent) error {
		if e.RequestInfo == nil || !e.RequestInfo.HasSuperuserAuth() {
			for _, field := range e.Record.Collection().Fields {
				if name := field.GetName(); name != "id" && name != "created" {
					e.Record.Hide(name)
				}
			}
		}
		return e.Next()
	}
}
