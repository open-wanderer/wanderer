package migrations

import (
	"strings"

	"github.com/pocketbase/pocketbase/core"
	m "github.com/pocketbase/pocketbase/migrations"
)

// Clients list the view filtered by actor. Without a window function, UNION
// or ORDER BY in the view, SQLite pushes that filter into both branches and
// reads only the actor's rows through the author indexes. The id combines
// type and item, which keeps it unique and stable across requests. Selecting
// the actor through the join keeps `actor` a relation field, which the list
// rule needs.
const perActorProfileFeedViewQuery = `SELECT
    (feed.type || feed.item) AS id,
    a.id AS actor,
    feed.item,
    feed.type,
    feed.created
FROM (
    SELECT author AS actor, id AS item, 'list' AS type, created
    FROM lists
    WHERE lists.public = TRUE
    UNION ALL
    SELECT author AS actor, id AS item, 'trail' AS type, created
    FROM trails
    WHERE trails.public = TRUE
) feed
JOIN activitypub_actors a ON a.id = feed.actor`

// A user has at most one settings record, so ?!= matches the same rows as !=.
// The plain operator makes PocketBase add a correlated NOT EXISTS that
// re-reads the whole view for every row; ?!= is a single join condition.
const perActorProfileFeedListRule = "actor.user.settings_via_user.privacy.account ?!= 'private' || actor.user = @request.auth.id"

const rowNumberProfileFeedViewQuery = `SELECT
    (ROW_NUMBER() OVER ()) as id,
    a.id as actor,
    feed.item,
    feed.type,
    feed.created
FROM
    (
        SELECT
            author as actor,
            id as item,
            'list' as type,
            created
        FROM
            lists
        WHERE lists.public = TRUE
        UNION
        SELECT
            author as actor,
            id as item,
            'trail' as type,
            created
        FROM trails
        WHERE trails.public = TRUE
    ) feed
    JOIN activitypub_actors a ON a.id = feed.actor
ORDER BY feed.created desc;`

const rowNumberProfileFeedListRule = "actor.user.settings_via_user.privacy.account != 'private' || actor.user = @request.auth.id"

// Each direction only replaces the view it expects to find. A later migration
// that redefines the view may already have been applied when this one runs,
// and its definition must be kept.
func init() {
	m.Register(func(app core.App) error {
		return replaceProfileFeedQuery(app, func(current string) bool {
			return strings.Contains(current, "ROW_NUMBER() OVER ()")
		}, perActorProfileFeedViewQuery, perActorProfileFeedListRule)
	}, func(app core.App) error {
		return replaceProfileFeedQuery(app, func(current string) bool {
			return strings.TrimSpace(current) == perActorProfileFeedViewQuery
		}, rowNumberProfileFeedViewQuery, rowNumberProfileFeedListRule)
	})
}

func replaceProfileFeedQuery(app core.App, replaces func(current string) bool, viewQuery, listRule string) error {
	collection, err := app.FindCollectionByNameOrId("profile_feed")
	if err != nil {
		return err
	}
	if !replaces(collection.ViewQuery) {
		return nil
	}
	collection.ViewQuery = viewQuery
	collection.ListRule = &listRule
	return app.Save(collection)
}
