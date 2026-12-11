package moderation

import (
	"errors"
	"fmt"
	"slices"
	"time"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/types"
)

// What was done to the object when its reports were closed.
const (
	ActionDismissed  = "dismissed"
	ActionDeleted    = "deleted"
	ActionTombstoned = "tombstoned"
	ActionSuspended  = "suspended"
)

// ErrBadSeenUntil is returned for a time that is not in the stored form.
var ErrBadSeenUntil = errors.New("seen_until is not a stored time")

var actions = []string{ActionDismissed, ActionDeleted, ActionTombstoned, ActionSuspended}

// storedTimeLayout is how dates are stored, so a bound time compares with a
// created column as text.
const storedTimeLayout = "2006-01-02 15:04:05.000Z"

// ResolveOpenForTarget closes every open report of one object and returns how
// many it closed. Closing nothing is not an error.
func ResolveOpenForTarget(app core.App, kind, iri, action string) (int64, error) {
	if !slices.Contains(actions, action) {
		return 0, fmt.Errorf("unknown action %q", action)
	}
	return closeOpen(app.DB(), kind, iri, action, "")
}

// Dismiss closes the open reports of one object that were created at or before
// seenUntil and returns how many it closed and how many are still open. A
// report that arrived after the admin loaded the case stays open.
func Dismiss(app core.App, kind, iri, seenUntil string) (resolved, stillOpen int64, err error) {
	seen, err := time.Parse(storedTimeLayout, seenUntil)
	if err != nil {
		return 0, 0, ErrBadSeenUntil
	}
	err = app.RunInTransaction(func(txApp core.App) error {
		if resolved, err = closeOpen(txApp.DB(), kind, iri, ActionDismissed, seen.UTC().Format(storedTimeLayout)); err != nil {
			return err
		}
		return txApp.DB().NewQuery(`SELECT COUNT(*) FROM reports WHERE target_kind = {:kind}
			AND target_iri = {:iri} AND status = 'open'`).
			Bind(dbx.Params{"kind": kind, "iri": iri}).Row(&stillOpen)
	})
	if err != nil {
		return 0, 0, err
	}
	return resolved, stillOpen, nil
}

// CountOpenForActor returns how many open reports name the actor as the author
// of their object, the profile and everything they posted included.
func CountOpenForActor(app core.App, actorID string) (int64, error) {
	var count int64
	err := app.DB().NewQuery("SELECT COUNT(*) FROM reports WHERE status = 'open' AND target_actor = {:actor}").
		Bind(dbx.Params{"actor": actorID}).Row(&count)
	return count, err
}

// closeOpen closes the open reports of one object with the given action, only
// those created at or before createdUntil when that is not empty.
func closeOpen(db dbx.Builder, kind, iri, action, createdUntil string) (int64, error) {
	query := `UPDATE reports SET status = 'resolved', resolved_at = {:now}, action = {:action}
		WHERE target_kind = {:kind} AND target_iri = {:iri} AND status = 'open'`
	params := dbx.Params{"now": types.NowDateTime().String(), "action": action, "kind": kind, "iri": iri}
	if createdUntil != "" {
		query += " AND created <= {:until}"
		params["until"] = createdUntil
	}
	result, err := db.NewQuery(query).Bind(params).Execute()
	if err != nil {
		return 0, err
	}
	return result.RowsAffected()
}
