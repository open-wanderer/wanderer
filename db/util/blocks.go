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

// ApplyBlockSideEffects removes what the blocker's block has to sever between
// the two actors: follows in both directions, trail and list shares in both
// directions, the notifications the blocker received from the blocked actor
// and the blocker's feed rows for the blocked actor's items. The blocked
// actor's own content stays untouched. Everything runs on the passed app, so a
// caller inside a transaction commits or rolls back the cleanup with its own
// writes.
func ApplyBlockSideEffects(app core.App, blocker, blocked string) error {
	pair := dbx.Params{"a": blocker, "b": blocked}

	// No Undo is sent: a block is not announced to the blocked actor.
	if _, err := app.DB().NewQuery(`
		DELETE FROM follows
		WHERE (follower = {:a} AND followee = {:b}) OR (follower = {:b} AND followee = {:a})
	`).Bind(pair).Execute(); err != nil {
		return err
	}

	// Shares go through Delete so the hooks that refresh the search index's
	// shares attribute run.
	for _, share := range []struct{ collection, object string }{
		{"trail_share", "trail"},
		{"list_share", "list"},
	} {
		filter := "(" + share.object + ".author = {:a} && actor = {:b}) || (" + share.object + ".author = {:b} && actor = {:a})"
		records, err := app.FindRecordsByFilter(share.collection, filter, "", -1, 0, pair)
		if err != nil {
			return err
		}
		for _, record := range records {
			if err := app.Delete(record); err != nil {
				return err
			}
		}
	}

	if _, err := app.DB().NewQuery(`DELETE FROM notifications WHERE recipient = {:a} AND author = {:b}`).
		Bind(pair).Execute(); err != nil {
		return err
	}

	// Feed rows have no author column, so the item tables say whose they are.
	// Some rows store type and item with JSON quotes.
	if _, err := app.DB().NewQuery(`
		DELETE FROM feed WHERE actor = {:a} AND (
			(TRIM(type, '"') = {:trail} AND TRIM(item, '"') IN (SELECT id FROM trails WHERE author = {:b}))
			OR (TRIM(type, '"') = {:list} AND TRIM(item, '"') IN (SELECT id FROM lists WHERE author = {:b}))
			OR (TRIM(type, '"') = {:log} AND TRIM(item, '"') IN (SELECT id FROM summit_logs WHERE author = {:b}))
		)
	`).Bind(dbx.Params{
		"a": blocker, "b": blocked,
		"trail": string(TrailFeed), "list": string(ListFeed), "log": string(SummitLogFeed),
	}).Execute(); err != nil {
		return err
	}

	return RebuildBlockedActors(app, blocker)
}
