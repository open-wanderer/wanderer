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

// Target names an object that was reported.
type Target struct{ Kind, IRI string }

// pairsPerStatement bounds the number of objects one statement names.
const pairsPerStatement = 200

// ResolveOpenForTarget closes every open report of one object and returns how
// many it closed. Closing nothing is not an error.
func ResolveOpenForTarget(app core.App, kind, iri, action string) (int64, error) {
	return ResolveOpenForTargets(app, []Target{{kind, iri}}, action)
}

// ResolveOpenForTargets closes every open report of the objects, all at once
// and with one time and one action, and returns how many it closed.
func ResolveOpenForTargets(app core.App, targets []Target, action string) (int64, error) {
	if !slices.Contains(actions, action) {
		return 0, fmt.Errorf("unknown action %q", action)
	}
	now := types.NowDateTime().String()
	var closed int64
	err := app.RunInTransaction(func(txApp core.App) error {
		for start := 0; start < len(targets); start += pairsPerStatement {
			chunk := make([]target, 0, pairsPerStatement)
			for _, key := range targets[start:min(start+pairsPerStatement, len(targets))] {
				chunk = append(chunk, target{key.Kind, key.IRI})
			}
			pairs, params := valuesOf(chunk)
			params["now"], params["action"] = now, action
			result, err := txApp.DB().NewQuery(`UPDATE reports SET status = 'resolved', resolved_at = {:now}, action = {:action}
				WHERE status = 'open' AND (target_kind, target_iri) IN (VALUES ` + pairs + `)`).Bind(params).Execute()
			if err != nil {
				return err
			}
			count, err := result.RowsAffected()
			if err != nil {
				return err
			}
			closed += count
		}
		return nil
	})
	if err != nil {
		return 0, err
	}
	return closed, nil
}

// ResolveOpenForActor closes every open report whose object belongs to the
// actor, the profile and everything they posted included, and returns how many
// it closed.
func ResolveOpenForActor(app core.App, actorID, action string) (int64, error) {
	if !slices.Contains(actions, action) {
		return 0, fmt.Errorf("unknown action %q", action)
	}
	result, err := app.DB().NewQuery(`UPDATE reports SET status = 'resolved', resolved_at = {:now}, action = {:action}
		WHERE status = 'open' AND target_actor = {:actor}`).
		Bind(dbx.Params{"now": types.NowDateTime().String(), "action": action, "actor": actorID}).Execute()
	if err != nil {
		return 0, err
	}
	return result.RowsAffected()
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
