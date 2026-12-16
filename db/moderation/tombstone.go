package moderation

import (
	"database/sql"
	"errors"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// ErrCaseOpen is returned when a lock can not be lifted because a report on the
// object is open.
var ErrCaseOpen = errors.New("a report on this object is open")

// insertTombstone locks an address. A lock that exists is kept as it is.
func insertTombstone(app core.App, kind, iri, authorIRI string) error {
	_, err := app.FindFirstRecordByData("tombstones", "iri", iri)
	if err == nil {
		return nil
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return err
	}
	collection, err := app.FindCollectionByNameOrId("tombstones")
	if err != nil {
		return err
	}
	lock := core.NewRecord(collection)
	lock.Set("iri", iri)
	lock.Set("kind", kind)
	lock.Set("author_iri", authorIRI)
	return app.Save(lock)
}

// AllowAgain lifts the lock of an address, so the object can be stored again
// when it is next visited, synced or sent. It fetches nothing. It reports
// whether a lock was there; a report that is still open refuses it.
func AllowAgain(app core.App, kind, iri string) (lifted bool, err error) {
	if !ValidKind(kind) {
		return false, ErrUnknownKind
	}
	if kind == "actor" {
		return false, ErrNotDeletable
	}
	unlock := lockTarget(kind, iri)
	defer unlock()

	err = app.RunInTransaction(func(tx core.App) error {
		var open int
		err := tx.DB().NewQuery(`SELECT COUNT(*) FROM reports WHERE status = 'open'
			AND target_kind = {:kind} AND target_iri = {:iri}`).
			Bind(dbx.Params{"kind": kind, "iri": iri}).Row(&open)
		if err != nil {
			return err
		}
		if open > 0 {
			return ErrCaseOpen
		}
		result, err := tx.DB().NewQuery("DELETE FROM tombstones WHERE iri = {:iri}").
			Bind(dbx.Params{"iri": iri}).Execute()
		if err != nil {
			return err
		}
		count, err := result.RowsAffected()
		lifted = count > 0
		return err
	})
	if err != nil {
		return false, err
	}
	return lifted, nil
}
