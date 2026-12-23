package util

import (
	"database/sql"
	"errors"
	"slices"
	"strings"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/security"
)

// MaxBlocksPerUser bounds the cached id list: 2000 ids of 15 characters and
// their separators fit the 40000 character limit of user_blocked_actors.actors.
const MaxBlocksPerUser = 2000

// ViewerBlockField is the custom field that tells a viewer which block of theirs
// covers the author of a record.
const ViewerBlockField = "viewer_block"

// LookupBlock reports whether the blocker actor blocks the blocked actor. No
// row, and no blocks table on databases that are still migrating, mean not
// blocked; any other failure is returned, so a caller that cannot afford to
// guess can refuse the request.
func LookupBlock(app core.App, blocker, blocked string) (bool, error) {
	if blocker == "" || blocked == "" {
		return false, nil
	}
	var one int
	err := app.DB().NewQuery("SELECT 1 FROM blocks WHERE blocker = {:a} AND blocked = {:b} LIMIT 1").
		Bind(dbx.Params{"a": blocker, "b": blocked}).Row(&one)
	switch {
	case err == nil:
		return true, nil
	case errors.Is(err, sql.ErrNoRows), !app.HasTable("blocks"):
		return false, nil
	}
	return false, err
}

// ViewerBlock is the viewer's own block row of an actor.
type ViewerBlock struct {
	ID      string `db:"id"`
	Blocked string `db:"blocked"`
	Created string `db:"created"`
}

// viewerBlocksKey holds a request's block lookup on its auth record. PocketBase
// never exports keys with this prefix, and expands of one request share the
// auth record, so they share the lookup.
const viewerBlocksKey = "@pbInternalViewerBlocks"

// ViewerBlocks returns the blocks of the signed-in user's actor, keyed by the
// blocked actor. Other viewers, and databases without a blocks table, have
// none; any other failure is returned so the request can fail instead of
// answering as if nothing were blocked.
//
// Enrichment of one request runs on one goroutine, so the lookup is kept
// without a lock. A realtime connection keeps its auth record for as long as it
// lives, so there every message looks the blocks up again.
func ViewerBlocks(app core.App, info *core.RequestInfo) (map[string]ViewerBlock, error) {
	none := map[string]ViewerBlock{}
	if info == nil || info.Auth == nil || info.Auth.Collection().Name != "users" {
		return none, nil
	}
	memoize := info.Context != core.RequestInfoContextRealtime
	if memoize {
		if cached, ok := info.Auth.GetRaw(viewerBlocksKey).(map[string]ViewerBlock); ok {
			return cached, nil
		}
	}

	var rows []ViewerBlock
	err := app.DB().NewQuery(`
		SELECT b.id, b.blocked, b.created FROM blocks b
		JOIN activitypub_actors a ON a.id = b.blocker
		WHERE a.user = {:user}
		LIMIT {:limit}
	`).Bind(dbx.Params{"user": info.Auth.Id, "limit": MaxBlocksPerUser}).All(&rows)
	if err != nil {
		if !app.HasTable("blocks") {
			return none, nil
		}
		return nil, err
	}

	blocks := make(map[string]ViewerBlock, len(rows))
	for _, row := range rows {
		blocks[row.Blocked] = row
	}
	if memoize {
		info.Auth.SetRaw(viewerBlocksKey, blocks)
	}
	return blocks, nil
}

// StampViewerBlock adds the viewer's block of the author to the record as the
// custom field viewer_block, holding the id and creation time of the block row.
// A block overwrites a viewer_block the record carried before, such as one sent
// in a request body; for any other record the field is not exported, because
// custom data stays off for it.
func StampViewerBlock(app core.App, info *core.RequestInfo, record *core.Record, authorID string) error {
	blocks, err := ViewerBlocks(app, info)
	if err != nil {
		return err
	}
	block, ok := blocks[authorID]
	if !ok {
		return nil
	}
	record.WithCustomData(true)
	record.Set(ViewerBlockField, map[string]string{"id": block.ID, "created": block.Created})
	return nil
}

// BlocksActor is LookupBlock for callers that guard a delivery: a check that
// could not run counts as a block, so a failed read suppresses one
// notification or parks one follow instead of letting it through.
func BlocksActor(app core.App, blocker, blocked string) bool {
	blocks, err := LookupBlock(app, blocker, blocked)
	return blocks || err != nil
}

// EitherBlocks reports whether either actor blocks the other, failing closed
// like BlocksActor.
func EitherBlocks(app core.App, a, b string) bool {
	return BlocksActor(app, a, b) || BlocksActor(app, b, a)
}

// RemoteBlockerInboxes returns the inboxes of the actors on other servers that
// block the actor. Without a blocks table nobody blocks anybody. An inbox that
// is not on its blocker's server is left out: it may be somebody else's, and
// withholding the actor's deliveries from it would silence the actor there.
func RemoteBlockerInboxes(app core.App, actorID string) ([]string, error) {
	inboxes := []string{}
	if actorID == "" {
		return inboxes, nil
	}
	var rows []struct {
		IRI   string `db:"iri"`
		Inbox string `db:"inbox"`
	}
	err := app.DB().NewQuery(`
		SELECT DISTINCT a.iri, a.inbox FROM blocks b
		JOIN activitypub_actors a ON a.id = b.blocker
		WHERE b.blocked = {:id} AND a.is_local = FALSE AND a.inbox != ''
	`).Bind(dbx.Params{"id": actorID}).All(&rows)
	if err != nil {
		if !app.HasTable("blocks") {
			return []string{}, nil
		}
		return nil, err
	}
	for _, row := range rows {
		if InboxBelongsToActor(row.IRI, row.Inbox) && !slices.Contains(inboxes, row.Inbox) {
			inboxes = append(inboxes, row.Inbox)
		}
	}
	return inboxes, nil
}

// BlockedActorIDs returns the actors the blocker blocks, oldest block first.
func BlockedActorIDs(app core.App, blocker string) ([]string, error) {
	ids := []string{}
	err := app.DB().NewQuery("SELECT blocked FROM blocks WHERE blocker = {:b} ORDER BY created, rowid").
		Bind(dbx.Params{"b": blocker}).Column(&ids)
	return ids, err
}

// WithoutBlockers returns the actors that do not block the author, in input
// order. A search document lists the actors a record is shared with, and an
// actor that blocks the author must not find the record through that list.
func WithoutBlockers(app core.App, authorID string, actors []string) ([]string, error) {
	if authorID == "" || len(actors) == 0 {
		return actors, nil
	}
	blockers := []string{}
	err := app.DB().Select("blocker").From("blocks").
		Where(dbx.HashExp{"blocked": authorID}).
		AndWhere(dbx.In("blocker", stringsToAny(actors)...)).
		Column(&blockers)
	if err != nil {
		// Share saves of older migrations run before the blocks table exists.
		if !app.HasTable("blocks") {
			return actors, nil
		}
		return nil, err
	}
	if len(blockers) == 0 {
		return actors, nil
	}
	blocking := make(map[string]bool, len(blockers))
	for _, id := range blockers {
		blocking[id] = true
	}
	kept := make([]string, 0, len(actors))
	for _, id := range actors {
		if !blocking[id] {
			kept = append(kept, id)
		}
	}
	return kept, nil
}

func stringsToAny(values []string) []any {
	converted := make([]any, len(values))
	for i, value := range values {
		converted[i] = value
	}
	return converted
}

// RebuildBlockedActors rewrites the cached id list that block rules read for
// the blocker's user from the blocks rows. It does nothing when the blocker is
// a remote actor or when the actor or user is already gone: cascading deletes
// fire this after the deleted record has disappeared, and relations are not
// foreign keys, so an upsert for a deleted user would leave an orphan row.
//
// The read and the write run in one transaction, which the single database
// writer serializes: two rebuilds for the same blocker cannot interleave, so
// the last one to write has also read last. Inside an existing transaction the
// rebuild joins it.
func RebuildBlockedActors(app core.App, blockerActorID string) error {
	return app.RunInTransaction(func(txApp core.App) error {
		actor, err := txApp.FindRecordById("activitypub_actors", blockerActorID)
		if errors.Is(err, sql.ErrNoRows) {
			return nil
		} else if err != nil {
			return err
		}
		userID := actor.GetString("user")
		if userID == "" {
			return nil
		}
		if _, err := txApp.FindRecordById("users", userID); errors.Is(err, sql.ErrNoRows) {
			return nil
		} else if err != nil {
			return err
		}
		ids, err := BlockedActorIDs(txApp, blockerActorID)
		if err != nil {
			return err
		}
		// Raw SQL keeps record hooks out of a cache write.
		_, err = txApp.DB().NewQuery(`
			INSERT INTO user_blocked_actors (id, user, actors) VALUES ({:id}, {:u}, {:v})
			ON CONFLICT(user) DO UPDATE SET actors = excluded.actors
		`).Bind(dbx.Params{
			"id": security.RandomStringWithAlphabet(core.DefaultIdLength, core.DefaultIdAlphabet),
			"u":  userID,
			"v":  strings.Join(ids, ","),
		}).Execute()
		return err
	})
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
