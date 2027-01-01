package migrations

import (
	"github.com/pocketbase/pocketbase/core"
	m "github.com/pocketbase/pocketbase/migrations"
	"github.com/pocketbase/pocketbase/tools/types"
)

// The summit logs a public timeline may show: those on public trails, which
// everyone may read, without the logs that someone else's merge copied to
// another trail. Their author did not post them there. The marker of these
// copies is hidden from clients, who therefore cannot filter by it themselves.
//
// `log` points to the summit log itself, so that clients can expand it.
const timelineSummitLogsViewQuery = `SELECT
    summit_logs.id,
    summit_logs.id AS log,
    summit_logs.author,
    summit_logs.trail,
    summit_logs.created
FROM summit_logs
JOIN trails ON trails.id = summit_logs.trail
WHERE trails.public = TRUE AND summit_logs.federation_suppressed = FALSE`

func init() {
	m.Register(func(app core.App) error {
		collection := core.NewViewCollection("timeline_summit_logs")
		collection.ViewQuery = timelineSummitLogsViewQuery
		collection.ListRule = types.Pointer("")
		return app.Save(collection)
	}, func(app core.App) error {
		collection, err := app.FindCollectionByNameOrId("timeline_summit_logs")
		if err != nil {
			return err
		}
		return app.Delete(collection)
	})
}
