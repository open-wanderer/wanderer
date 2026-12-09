package util

import (
	"database/sql"
	"errors"
	"strings"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/security"
)

// MaxBlocksPerUser bounds the cached id list: 2000 ids of 15 characters and
// their separators fit the 40000 character limit of user_blocked_actors.actors.
const MaxBlocksPerUser = 2000

// BlocksActor reports whether the blocker actor blocks the blocked actor. Any
// failure counts as not blocked, because callers run before the blocks table
// exists on databases that are still migrating.
func BlocksActor(app core.App, blocker, blocked string) bool {
	if blocker == "" || blocked == "" {
		return false
	}
	var one int
	return app.DB().NewQuery("SELECT 1 FROM blocks WHERE blocker = {:a} AND blocked = {:b} LIMIT 1").
		Bind(dbx.Params{"a": blocker, "b": blocked}).Row(&one) == nil
}

// EitherBlocks reports whether either actor blocks the other.
func EitherBlocks(app core.App, a, b string) bool {
	return BlocksActor(app, a, b) || BlocksActor(app, b, a)
}

// BlockedActorIDs returns the actors the blocker blocks, oldest block first.
func BlockedActorIDs(app core.App, blocker string) ([]string, error) {
	ids := []string{}
	err := app.DB().NewQuery("SELECT blocked FROM blocks WHERE blocker = {:b} ORDER BY created, id").
		Bind(dbx.Params{"b": blocker}).Column(&ids)
	return ids, err
}

// RebuildBlockedActors rewrites the cached id list that block rules read for
// the blocker's user from the blocks rows. It does nothing when the blocker is
// a remote actor or when the actor or user is already gone: cascading deletes
// fire this after the deleted record has disappeared, and relations are not
// foreign keys, so an upsert for a deleted user would leave an orphan row.
func RebuildBlockedActors(app core.App, blockerActorID string) error {
	actor, err := app.FindRecordById("activitypub_actors", blockerActorID)
	if errors.Is(err, sql.ErrNoRows) {
		return nil
	} else if err != nil {
		return err
	}
	userID := actor.GetString("user")
	if userID == "" {
		return nil
	}
	if _, err := app.FindRecordById("users", userID); errors.Is(err, sql.ErrNoRows) {
		return nil
	} else if err != nil {
		return err
	}
	ids, err := BlockedActorIDs(app, blockerActorID)
	if err != nil {
		return err
	}
	// Raw SQL keeps record hooks out of a cache write.
	_, err = app.DB().NewQuery(`
		INSERT INTO user_blocked_actors (id, user, actors) VALUES ({:id}, {:u}, {:v})
		ON CONFLICT(user) DO UPDATE SET actors = excluded.actors
	`).Bind(dbx.Params{
		"id": security.RandomStringWithAlphabet(core.DefaultIdLength, core.DefaultIdAlphabet),
		"u":  userID,
		"v":  strings.Join(ids, ","),
	}).Execute()
	return err
}
