package util

import (
	"database/sql"
	"errors"
	"fmt"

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

// HiddenActorIDs returns which of the actor ids are hidden. Empty ids are not
// looked up.
func HiddenActorIDs(app core.App, ids []string) (map[string]bool, error) {
	hidden := map[string]bool{}
	args := make([]any, 0, len(ids))
	for _, id := range ids {
		if id != "" {
			args = append(args, id)
		}
	}
	if len(args) == 0 {
		return hidden, nil
	}
	var found []string
	err := app.DB().Select("id").From("activitypub_actors").
		Where(dbx.In("id", args...)).
		AndWhere(dbx.NewExp("(" + hiddenActorCondition + ")")).
		Column(&found)
	if err != nil {
		return nil, err
	}
	for _, id := range found {
		hidden[id] = true
	}
	return hidden, nil
}

// RecordAuthorHidden reports whether the author of a trail or a list is
// hidden. A record that does not exist, or has no author, is not.
func RecordAuthorHidden(app core.App, collection, id string) (bool, error) {
	switch collection {
	case "trails", "lists":
	default:
		return false, fmt.Errorf("%s have no author to look up", collection)
	}
	return queryHidden(app, "SELECT 1 FROM "+collection+" WHERE id = {:id} AND author IN ("+HiddenActorsSQL+") LIMIT 1",
		dbx.Params{"id": id})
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
