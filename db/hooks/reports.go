package hooks

import (
	"encoding/json"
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
// its owner.
func reportProfileViewable(app core.App, info *core.RequestInfo, actor *core.Record) error {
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

func reportSnapshot(target *reportTarget) map[string]any {
	snapshot := map[string]any{
		"version": 1,
		"kind":    target.kind,
		"id":      target.record.Id,
		"iri":     target.iri,
		"public":  target.record.GetBool("public"),
		"author": map[string]any{
			"id":       target.author.Id,
			"iri":      target.author.GetString("iri"),
			"handle":   reportActorHandle(target.author),
			"is_local": target.author.GetBool("is_local"),
		},
		"taken_at": time.Now().UTC().Format(time.RFC3339),
	}
	if target.kind == "trail" || target.kind == "list" {
		snapshot["name"] = target.record.GetString("name")
		snapshot["description"] = target.record.GetString("description")
	}
	return snapshot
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

		comment := strings.ReplaceAll(e.Record.GetString("comment"), "\r\n", "\n")
		e.Record.Set("comment", strings.TrimSpace(comment))

		snapshot := reportSnapshot(target)

		app := e.App
		defer func() { e.App = app }()
		return app.RunInTransaction(func(txApp core.App) error {
			e.Record.Set("reporter", reporter.Id)
			e.Record.Set("target_actor", target.author.Id)
			e.Record.Set("target_iri", target.iri)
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
