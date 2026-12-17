package moderation

import (
	"database/sql"
	"errors"
	"strings"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// ErrNoReport is returned when no report has the id.
var ErrNoReport = errors.New("no report has this id")

// errReopenCollision aborts the transaction of a reopen that lost to another.
var errReopenCollision = errors.New("another open report took the place")

// ReopenResult tells what Reopen did. When Conflict is set, it is the id of the
// open report of the same person on the same object and category that keeps
// this one closed; Kind and IRI name the object.
type ReopenResult struct {
	Reopened    bool
	AlreadyOpen bool
	Conflict    string
	Kind        string
	IRI         string
}

type reopenRow struct {
	Status     string `db:"status"`
	Reporter   string `db:"reporter"`
	Kind       string `db:"target_kind"`
	IRI        string `db:"target_iri"`
	Category   string `db:"category"`
	NotifiedAt string `db:"notified_at"`
	Created    string `db:"created"`
}

// Reopen opens a resolved report again. It clears the outcome of the report and
// changes nothing else, so nothing that was done to the content is undone. The
// same person can have one open report per object and category: when another
// one exists, the report stays closed and the answer names the other.
func Reopen(app core.App, reportID string) (*ReopenResult, error) {
	var result *ReopenResult
	err := app.RunInTransaction(func(txApp core.App) error {
		var row reopenRow
		err := txApp.DB().NewQuery(`SELECT status, reporter, target_kind, target_iri, category,
			COALESCE(notified_at, '') AS notified_at, created FROM reports WHERE id = {:id}`).
			Bind(dbx.Params{"id": reportID}).One(&row)
		if errors.Is(err, sql.ErrNoRows) {
			return ErrNoReport
		}
		if err != nil {
			return err
		}
		result = &ReopenResult{Kind: row.Kind, IRI: row.IRI}
		if row.Status == "open" {
			result.AlreadyOpen = true
			return nil
		}
		if result.Conflict, err = findOpenTwin(txApp, reportID, row); err != nil || result.Conflict != "" {
			return err
		}

		lastMail, err := lastMailTime(txApp)
		if err != nil {
			return err
		}
		if err := markOpen(txApp, reportID, row, lastMail); err != nil {
			return err
		}
		result.Reopened = true
		return nil
	})
	if errors.Is(err, errReopenCollision) {
		var row reopenRow
		if err := app.DB().NewQuery(`SELECT status, reporter, target_kind, target_iri, category, '' AS notified_at, created
			FROM reports WHERE id = {:id}`).Bind(dbx.Params{"id": reportID}).One(&row); err != nil {
			return nil, err
		}
		twin, err := findOpenTwin(app, reportID, row)
		if err != nil {
			return nil, err
		}
		if twin == "" {
			return nil, errReopenCollision
		}
		return &ReopenResult{Conflict: twin, Kind: row.Kind, IRI: row.IRI}, nil
	}
	if err != nil {
		return nil, err
	}
	return result, nil
}

// findOpenTwin returns the id of another open report of the same reporter, on
// the same object and in the same category. A missing reporter is a value like
// any other.
func findOpenTwin(app core.App, reportID string, row reopenRow) (string, error) {
	var twin string
	err := app.DB().NewQuery(`SELECT id FROM reports WHERE status = 'open' AND reporter = {:reporter}
		AND target_kind = {:kind} AND target_iri = {:iri} AND category = {:category} AND id != {:id} LIMIT 1`).
		Bind(dbx.Params{"reporter": row.Reporter, "kind": row.Kind, "iri": row.IRI, "category": row.Category, "id": reportID}).Row(&twin)
	if errors.Is(err, sql.ErrNoRows) {
		return "", nil
	}
	return twin, err
}

// lastMailTime returns the time of the newest mail about reports, or an empty
// string when none was sent.
func lastMailTime(txApp core.App) (string, error) {
	var mailed string
	err := txApp.DB().NewQuery("SELECT COALESCE(MAX(notified_at), '') FROM reports").Row(&mailed)
	return mailed, err
}

// markOpen opens one resolved report and clears its outcome. A report that no
// mail has counted is marked as mailed, with lastMail, the time of the last mail
// before anything was reopened, or with its own creation time when there was
// none, so reopening it never makes a mail more likely.
func markOpen(txApp core.App, reportID string, row reopenRow, lastMail string) error {
	mailed := row.NotifiedAt
	if mailed == "" {
		mailed = lastMail
	}
	if mailed == "" {
		mailed = row.Created
	}
	_, err := txApp.DB().NewQuery(`UPDATE reports SET status = 'open', resolved_at = '', action = '', notified_at = {:mailed}
		WHERE id = {:id}`).Bind(dbx.Params{"mailed": mailed, "id": reportID}).Execute()
	if err != nil && strings.Contains(err.Error(), "UNIQUE constraint failed") {
		return errReopenCollision
	}
	return err
}

// ReopenCaseResult tells what ReopenCase did: how many reports it opened, or
// that the case already had an open report and nothing was changed.
type ReopenCaseResult struct {
	Reopened    int64
	AlreadyOpen bool
}

// ReopenCase opens the reports of an object that its last resolution closed,
// so the case is back in the queue. Like Reopen it undoes nothing that was done
// to the content. A person can have one open report per object and category,
// so of several reports of one person in one category only the newest is
// opened. A case with an open report is left as it is, also when a report
// arrives while the reports are opened.
func ReopenCase(app core.App, kind, iri string) (*ReopenCaseResult, error) {
	result := &ReopenCaseResult{}
	err := app.RunInTransaction(func(txApp core.App) error {
		params := dbx.Params{"kind": kind, "iri": iri}
		var open int64
		if err := txApp.DB().NewQuery(`SELECT COUNT(*) FROM reports WHERE target_kind = {:kind} AND target_iri = {:iri}
			AND status = 'open'`).Bind(params).Row(&open); err != nil {
			return err
		}
		if open > 0 {
			result.AlreadyOpen = true
			return nil
		}
		var rows []struct {
			ID         string `db:"id"`
			Reporter   string `db:"reporter"`
			Category   string `db:"category"`
			NotifiedAt string `db:"notified_at"`
			Created    string `db:"created"`
		}
		err := txApp.DB().NewQuery(`SELECT id, reporter, category, COALESCE(notified_at, '') AS notified_at, created
			FROM reports WHERE target_kind = {:kind} AND target_iri = {:iri} AND status = 'resolved'
			AND resolved_at = (SELECT MAX(resolved_at) FROM reports
				WHERE target_kind = {:kind} AND target_iri = {:iri} AND status = 'resolved')
			ORDER BY created DESC, id DESC`).Bind(params).All(&rows)
		if err != nil {
			return err
		}
		lastMail, err := lastMailTime(txApp)
		if err != nil {
			return err
		}
		taken := map[string]bool{}
		for _, row := range rows {
			key := row.Reporter + "\x00" + row.Category
			if taken[key] {
				continue
			}
			taken[key] = true
			if err := markOpen(txApp, row.ID, reopenRow{NotifiedAt: row.NotifiedAt, Created: row.Created}, lastMail); err != nil {
				return err
			}
			result.Reopened++
		}
		return nil
	})
	if errors.Is(err, errReopenCollision) {
		return &ReopenCaseResult{AlreadyOpen: true}, nil
	}
	if err != nil {
		return nil, err
	}
	return result, nil
}
