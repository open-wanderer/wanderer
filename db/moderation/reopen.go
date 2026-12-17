package moderation

import (
	"errors"
	"strings"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// errReopenCollision aborts the transaction of a reopen that lost to another.
var errReopenCollision = errors.New("another open report took the place")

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
func markOpen(txApp core.App, reportID, notifiedAt, created, lastMail string) error {
	mailed := notifiedAt
	if mailed == "" {
		mailed = lastMail
	}
	if mailed == "" {
		mailed = created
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
// so the case is back in the queue. It undoes nothing that was done to the
// content. A person can have one open report per object and category,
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
			if err := markOpen(txApp, row.ID, row.NotifiedAt, row.Created, lastMail); err != nil {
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
