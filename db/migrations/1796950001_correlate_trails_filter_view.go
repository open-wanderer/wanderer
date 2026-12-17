package migrations

import (
	"github.com/pocketbase/pocketbase/core"
	m "github.com/pocketbase/pocketbase/migrations"
)

const trailsFilterPublicIndex = "idx_trails_public_filter"

// The view is read one actor at a time. Correlated subqueries are evaluated
// only for the matched actor row, so the author and share indexes do the
// work; the public extremes come from a partial index. Each subquery yields
// NULL when its source is empty, and MAX/MIN over the union skip NULLs.
const correlatedTrailsFilterViewQuery = `SELECT
    a.id,
    a.user,
    COALESCE(printf("%.2f", (SELECT MAX(v) FROM (
        SELECT p.max_distance AS v
        UNION ALL SELECT MAX(distance) FROM trails WHERE author = a.id
        UNION ALL SELECT MAX(t.distance) FROM trail_share ts JOIN trails t ON t.id = ts.trail WHERE ts.actor = a.id
    ))), 0) AS max_distance,
    COALESCE(printf("%.2f", (SELECT MAX(v) FROM (
        SELECT p.max_elevation_gain AS v
        UNION ALL SELECT MAX(elevation_gain) FROM trails WHERE author = a.id
        UNION ALL SELECT MAX(t.elevation_gain) FROM trail_share ts JOIN trails t ON t.id = ts.trail WHERE ts.actor = a.id
    ))), 0) AS max_elevation_gain,
    COALESCE(printf("%.2f", (SELECT MAX(v) FROM (
        SELECT p.max_elevation_loss AS v
        UNION ALL SELECT MAX(elevation_loss) FROM trails WHERE author = a.id
        UNION ALL SELECT MAX(t.elevation_loss) FROM trail_share ts JOIN trails t ON t.id = ts.trail WHERE ts.actor = a.id
    ))), 0) AS max_elevation_loss,
    COALESCE(printf("%.2f", (SELECT MAX(v) FROM (
        SELECT p.max_duration AS v
        UNION ALL SELECT MAX(duration) FROM trails WHERE author = a.id
        UNION ALL SELECT MAX(t.duration) FROM trail_share ts JOIN trails t ON t.id = ts.trail WHERE ts.actor = a.id
    ))), 0) AS max_duration,
    COALESCE(printf("%.2f", (SELECT MIN(v) FROM (
        SELECT p.min_distance AS v
        UNION ALL SELECT MIN(distance) FROM trails WHERE author = a.id
        UNION ALL SELECT MIN(t.distance) FROM trail_share ts JOIN trails t ON t.id = ts.trail WHERE ts.actor = a.id
    ))), 0) AS min_distance,
    COALESCE(printf("%.2f", (SELECT MIN(v) FROM (
        SELECT p.min_elevation_gain AS v
        UNION ALL SELECT MIN(elevation_gain) FROM trails WHERE author = a.id
        UNION ALL SELECT MIN(t.elevation_gain) FROM trail_share ts JOIN trails t ON t.id = ts.trail WHERE ts.actor = a.id
    ))), 0) AS min_elevation_gain,
    COALESCE(printf("%.2f", (SELECT MIN(v) FROM (
        SELECT p.min_elevation_loss AS v
        UNION ALL SELECT MIN(elevation_loss) FROM trails WHERE author = a.id
        UNION ALL SELECT MIN(t.elevation_loss) FROM trail_share ts JOIN trails t ON t.id = ts.trail WHERE ts.actor = a.id
    ))), 0) AS min_elevation_loss,
    COALESCE(printf("%.2f", (SELECT MIN(v) FROM (
        SELECT p.min_duration AS v
        UNION ALL SELECT MIN(duration) FROM trails WHERE author = a.id
        UNION ALL SELECT MIN(t.duration) FROM trail_share ts JOIN trails t ON t.id = ts.trail WHERE ts.actor = a.id
    ))), 0) AS min_duration
FROM activitypub_actors a
CROSS JOIN (
    SELECT
        MAX(distance) AS max_distance, MIN(distance) AS min_distance,
        MAX(elevation_gain) AS max_elevation_gain, MIN(elevation_gain) AS min_elevation_gain,
        MAX(elevation_loss) AS max_elevation_loss, MIN(elevation_loss) AS min_elevation_loss,
        MAX(duration) AS max_duration, MIN(duration) AS min_duration
    FROM trails
    WHERE public = TRUE
) p
WHERE a.user != ""`

const localActorsTrailsFilterViewQuery = `WITH local_actors AS (
    SELECT id FROM activitypub_actors WHERE user != ""
),
pub AS (
    SELECT
        MAX(distance) AS max_distance,       MIN(distance) AS min_distance,
        MAX(elevation_gain) AS max_elevation_gain, MIN(elevation_gain) AS min_elevation_gain,
        MAX(elevation_loss) AS max_elevation_loss, MIN(elevation_loss) AS min_elevation_loss,
        MAX(duration) AS max_duration,       MIN(duration) AS min_duration
    FROM trails
    WHERE public = TRUE
)
SELECT
    a.id,
    a.user,
    COALESCE(printf("%.2f", MAX(t.max_distance)), 0) AS max_distance,
    COALESCE(printf("%.2f", MAX(t.max_elevation_gain)), 0) AS max_elevation_gain,
    COALESCE(printf("%.2f", MAX(t.max_elevation_loss)), 0) AS max_elevation_loss,
    COALESCE(printf("%.2f", MAX(t.max_duration)), 0) AS max_duration,
    COALESCE(printf("%.2f", MIN(t.min_distance)), 0) AS min_distance,
    COALESCE(printf("%.2f", MIN(t.min_elevation_gain)), 0) AS min_elevation_gain,
    COALESCE(printf("%.2f", MIN(t.min_elevation_loss)), 0) AS min_elevation_loss,
    COALESCE(printf("%.2f", MIN(t.min_duration)), 0) AS min_duration
FROM activitypub_actors a
LEFT JOIN (
    SELECT author AS actor_id,
        MAX(distance) AS max_distance, MIN(distance) AS min_distance,
        MAX(elevation_gain) AS max_elevation_gain, MIN(elevation_gain) AS min_elevation_gain,
        MAX(elevation_loss) AS max_elevation_loss, MIN(elevation_loss) AS min_elevation_loss,
        MAX(duration) AS max_duration, MIN(duration) AS min_duration
    FROM trails
    WHERE author IN (SELECT id FROM local_actors)
    GROUP BY author
    UNION ALL
    SELECT ts.actor AS actor_id,
        MAX(t.distance), MIN(t.distance),
        MAX(t.elevation_gain), MIN(t.elevation_gain),
        MAX(t.elevation_loss), MIN(t.elevation_loss),
        MAX(t.duration), MIN(t.duration)
    FROM trail_share ts
    JOIN trails t ON t.id = ts.trail
    WHERE ts.actor IN (SELECT id FROM local_actors)
    GROUP BY ts.actor
    UNION ALL
    SELECT a2.id AS actor_id,
        p.max_distance, p.min_distance,
        p.max_elevation_gain, p.min_elevation_gain,
        p.max_elevation_loss, p.min_elevation_loss,
        p.max_duration, p.min_duration
    FROM local_actors a2
    CROSS JOIN pub p
) t ON t.actor_id = a.id
WHERE a.user != ""
GROUP BY a.id;
`

func init() {
	m.Register(func(app core.App) error {
		trails, err := app.FindCollectionByNameOrId("trails")
		if err != nil {
			return err
		}
		// SQLite uses a partial index only for a query whose WHERE repeats the
		// index's condition, here the view's literal "public = TRUE". Queries
		// filtering on "public = 1" or a bound parameter, such as the nodeinfo
		// count, keep their plans. An index led by public would be offered to
		// those queries too and, with sampled statistics, chosen over a scan.
		trails.AddIndex(trailsFilterPublicIndex, false, "`distance`, `elevation_gain`, `elevation_loss`, `duration`", "public = TRUE")
		if err := app.Save(trails); err != nil {
			return err
		}

		filter, err := app.FindCollectionByNameOrId("trails_filter")
		if err != nil {
			return err
		}
		filter.ViewQuery = correlatedTrailsFilterViewQuery
		return app.Save(filter)
	}, func(app core.App) error {
		filter, err := app.FindCollectionByNameOrId("trails_filter")
		if err != nil {
			return err
		}
		filter.ViewQuery = localActorsTrailsFilterViewQuery
		if err := app.Save(filter); err != nil {
			return err
		}

		trails, err := app.FindCollectionByNameOrId("trails")
		if err != nil {
			return err
		}
		trails.RemoveIndex(trailsFilterPublicIndex)
		return app.Save(trails)
	})
}
