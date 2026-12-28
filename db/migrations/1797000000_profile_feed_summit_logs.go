package migrations

import (
	"github.com/pocketbase/pocketbase/core"
	m "github.com/pocketbase/pocketbase/migrations"
)

// Summit logs on public trails join the profile feed. The id is built from the
// type and the item instead of a row number, so that an entry keeps its id
// when newer entries arrive and a client paging through the feed can tell
// entries apart.
//
// A log that a merge copied to another trail is left out when its author did
// not run the merge: they did not post it there, and it is not announced to
// their followers either.
//
// Clients list the view filtered by actor. Without a window function, UNION
// or ORDER BY in the view, SQLite pushes that filter into every branch and
// reads only the actor's rows through the author indexes. Selecting the actor
// through the join keeps `actor` a relation field, which the list rule needs.
const profileFeedViewQuery1797000000 = `SELECT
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
    UNION ALL
    SELECT summit_logs.author AS actor, summit_logs.id AS item, 'summit_log' AS type, summit_logs.created
    FROM summit_logs
    JOIN trails ON trails.id = summit_logs.trail
    WHERE trails.public = TRUE AND summit_logs.federation_suppressed = FALSE
) feed
JOIN activitypub_actors a ON a.id = feed.actor`

const profileFeedViewQueryOld1797000000 = `SELECT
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

func init() {
	m.Register(func(app core.App) error {
		return setProfileFeed1797000000(app, profileFeedViewQuery1797000000)
	}, func(app core.App) error {
		return setProfileFeed1797000000(app, profileFeedViewQueryOld1797000000)
	})
}

func setProfileFeed1797000000(app core.App, query string) error {
	collection, err := app.FindCollectionByNameOrId("profile_feed")
	if err != nil {
		return err
	}

	collection.ViewQuery = query

	return app.Save(collection)
}
