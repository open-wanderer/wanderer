package util

import (
	"database/sql"
	"errors"

	validation "github.com/go-ozzo/ozzo-validation/v4"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/router"
)

// SuspendedMessage is the text a suspended person is told, and the code under
// data.account.code that clients recognise it by.
const (
	SuspendedMessage = "This account is suspended."
	SuspendedCode    = "account_suspended"
)

// An actor is hidden while this server's moderators have suspended it
// (suspended_at) or while the server it lives on says its account is suspended
// (origin_suspended). Both sides are kept apart, so lifting one never lifts the
// other.
const hiddenActorCondition = "suspended_at != '' OR origin_suspended = 1"

// HiddenActorsSQL selects the ids of all hidden actors, for raw statements. A
// partial index with the same condition serves it, so it stays cheap on an
// instance that holds many remote accounts.
const HiddenActorsSQL = "SELECT id FROM activitypub_actors WHERE " + hiddenActorCondition

// ActorHidden reports whether an activitypub_actors record is suspended by
// either side.
func ActorHidden(actor *core.Record) bool {
	return actor != nil && (!actor.GetDateTime("suspended_at").IsZero() || actor.GetBool("origin_suspended"))
}

// ActorHiddenByID is ActorHidden for an actor id. An empty or unknown id is
// not hidden; a lookup that fails is returned so the caller can decide how to
// fail.
func ActorHiddenByID(app core.App, actorID string) (bool, error) {
	if actorID == "" {
		return false, nil
	}
	return queryHidden(app, "SELECT 1 FROM activitypub_actors WHERE id = {:id} AND ("+hiddenActorCondition+") LIMIT 1",
		dbx.Params{"id": actorID})
}

// UserSuspended reports whether the local actor of a user is hidden. A user
// without an actor is not suspended.
func UserSuspended(app core.App, userID string) (bool, error) {
	if userID == "" {
		return false, nil
	}
	return queryHidden(app, "SELECT 1 FROM activitypub_actors WHERE user = {:user} AND ("+hiddenActorCondition+") LIMIT 1",
		dbx.Params{"user": userID})
}

func queryHidden(app core.App, query string, params dbx.Params) (bool, error) {
	var one int
	err := app.DB().NewQuery(query).Bind(params).Row(&one)
	switch {
	case err == nil:
		return true, nil
	case errors.Is(err, sql.ErrNoRows):
		return false, nil
	}
	return false, err
}

// SuspendedRefusal is the answer to a suspended user who is known by right
// credentials: 403, with the code in the shape of a field error so that it
// survives PocketBase's error handling and reaches the client as
// data.account.code.
func SuspendedRefusal() error {
	return router.NewForbiddenError(SuspendedMessage, validation.Errors{
		"account": validation.NewError(SuspendedCode, SuspendedMessage),
	})
}
