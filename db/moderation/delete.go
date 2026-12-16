package moderation

import (
	"database/sql"
	"errors"
	"fmt"

	"pocketbase/hooks"
	"pocketbase/util"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// What DeleteTarget did.
const (
	OutcomeDeleted        = "deleted"
	OutcomeTombstoned     = "tombstoned"
	OutcomeAlreadyDeleted = "already_deleted"
)

var (
	// ErrCaseChanged is returned for a remote copy whose numbers differ from
	// the ones the admin confirmed. The result carries the current numbers.
	ErrCaseChanged = errors.New("the numbers of the copy changed")
	// ErrNotDeletable is returned for kinds that are not content.
	ErrNotDeletable = errors.New("this kind of object can not be deleted here")
	// ErrNumbersMissing is returned when a remote copy is deleted without the
	// numbers the admin confirmed.
	ErrNumbersMissing = errors.New("a remote copy is deleted with the numbers that were shown")
	// ErrLocalAddress is returned when a lock for an address of this server is
	// asked for.
	ErrLocalAddress = errors.New("an address of this server can not be locked")
)

// maxRemovals bounds how often a copy that a running sync stores again is
// deleted again within one call.
const maxRemovals = 3

// DeleteResult is what a deletion did. Impact is set only with ErrCaseChanged.
type DeleteResult struct {
	Outcome  string  `json:"outcome"`
	Resolved int64   `json:"resolved"`
	Impact   *Impact `json:"impact,omitempty"`
}

// DeleteTarget deletes reported content and closes the open reports on it and
// on whatever goes with it.
//
// Content of this server is deleted the way its author deletes it, so other
// servers are told. A copy of remote content is deleted without telling its
// origin and its address is locked, after expected, the numbers the admin
// confirmed, were found to be what the copy has now; expected is not read for
// content of this server. Content that is gone is not an error: its open
// reports are closed all the same.
func DeleteTarget(app core.App, kind, iri string, expected *Impact) (*DeleteResult, error) {
	if !ValidKind(kind) {
		return nil, ErrUnknownKind
	}
	if kind == "actor" {
		return nil, ErrNotDeletable
	}
	unlock := lockTarget(kind, iri)
	defer unlock()

	record, author, err := hooks.FindReportedContent(app, kind, iri)
	if err != nil {
		return nil, err
	}
	// Anything that is local by its address or by its author counts as local,
	// so a lock never covers something of this server.
	if util.IsLocalIRI(iri) || (author != nil && author.GetBool("is_local")) {
		return deleteLocal(app, kind, iri, record)
	}
	return deleteRemote(app, kind, iri, expected)
}

func deleteLocal(app core.App, kind, iri string, record *core.Record) (*DeleteResult, error) {
	if record == nil {
		resolved, err := ResolveOpenForTarget(app, kind, iri, ActionDeleted)
		return &DeleteResult{Outcome: OutcomeAlreadyDeleted, Resolved: resolved}, err
	}
	targets, err := withChildren(app, kind, iri, record)
	if err != nil {
		return nil, err
	}
	if err := deleteRecord(app, record); err != nil {
		return nil, err
	}
	resolved, err := ResolveOpenForTargets(app, targets, ActionDeleted)
	return &DeleteResult{Outcome: OutcomeDeleted, Resolved: resolved}, err
}

func deleteRemote(app core.App, kind, iri string, expected *Impact) (*DeleteResult, error) {
	if util.IsLocalIRI(iri) {
		return nil, ErrLocalAddress
	}
	if expected == nil {
		return nil, ErrNumbersMissing
	}

	// The numbers and the lock are written together: once the lock exists,
	// nothing stores the copy again, and the numbers the admin confirmed are
	// the ones that were compared.
	var fresh *Impact
	err := app.RunInTransaction(func(tx core.App) error {
		record, author, err := hooks.FindReportedContent(tx, kind, iri)
		if err != nil {
			return err
		}
		authorIRI := ""
		if record != nil {
			current, err := impactOf(tx, kind, record)
			if err != nil {
				return err
			}
			if *current != *expected {
				fresh = current
				return ErrCaseChanged
			}
		}
		if author != nil {
			authorIRI = author.GetString("iri")
		} else if authorIRI, err = reportedAuthorIRI(tx, kind, iri); err != nil {
			return err
		}
		return insertTombstone(tx, kind, iri, authorIRI)
	})
	if errors.Is(err, ErrCaseChanged) {
		return &DeleteResult{Impact: fresh}, ErrCaseChanged
	}
	if err != nil {
		return nil, err
	}

	targets := []Target{{kind, iri}}
	removed := false
	settled := false
	for range maxRemovals {
		record, _, err := hooks.FindReportedContent(app, kind, iri)
		if err != nil {
			return nil, err
		}
		if record == nil {
			settled = true
			break
		}
		found, err := withChildren(app, kind, iri, record)
		if err != nil {
			return nil, err
		}
		targets = append(targets, found...)
		if err := deleteRecord(app, record); err != nil {
			return nil, err
		}
		removed = true
	}
	if !settled {
		if record, _, err := hooks.FindReportedContent(app, kind, iri); err != nil {
			return nil, err
		} else if record != nil {
			return nil, fmt.Errorf("%s %s was stored again while it was deleted", kind, iri)
		}
	}

	resolved, err := ResolveOpenForTargets(app, targets, ActionTombstoned)
	if err != nil {
		return nil, err
	}
	outcome := OutcomeAlreadyDeleted
	if removed {
		outcome = OutcomeTombstoned
	}
	return &DeleteResult{Outcome: outcome, Resolved: resolved}, nil
}

// deleteRecord deletes through the model, so everything that follows an
// author's own delete runs. An error of a hook that runs after the commit does
// not mean the record is still there, so the record is looked up again and only
// one that exists is a failure.
func deleteRecord(app core.App, record *core.Record) error {
	err := app.Delete(record)
	if err == nil {
		return nil
	}
	_, lookup := app.FindRecordById(record.Collection().Name, record.Id)
	if errors.Is(lookup, sql.ErrNoRows) {
		app.Logger().Warn("a hook failed after a record was deleted", "collection", record.Collection().Name,
			"record", record.Id, "error", err)
		return nil
	}
	if lookup != nil {
		return errors.Join(err, lookup)
	}
	return err
}

// withChildren returns the object and the reported kinds of content that its
// deletion takes with it.
func withChildren(app core.App, kind, iri string, record *core.Record) ([]Target, error) {
	targets := []Target{{kind, iri}}
	if kind != "trail" {
		return targets, nil
	}
	for _, child := range []struct{ kind, collection string }{{"comment", "comments"}, {"summit_log", "summit_logs"}} {
		rows, err := app.FindAllRecords(child.collection, dbx.HashExp{"trail": record.Id})
		if err != nil {
			return nil, err
		}
		for _, row := range rows {
			targets = append(targets, Target{child.kind, hooks.ReportTargetIRI(child.kind, row)})
		}
	}
	return targets, nil
}

// reportedAuthorIRI is the address of the account a report names as the owner
// of an object, or empty.
func reportedAuthorIRI(app core.App, kind, iri string) (string, error) {
	var authorIRI string
	err := app.DB().NewQuery(`SELECT a.iri FROM reports r JOIN activitypub_actors a ON a.id = r.target_actor
		WHERE r.target_kind = {:kind} AND r.target_iri = {:iri} ORDER BY r.created LIMIT 1`).
		Bind(dbx.Params{"kind": kind, "iri": iri}).Row(&authorIRI)
	if errors.Is(err, sql.ErrNoRows) {
		return "", nil
	}
	return authorIRI, err
}
