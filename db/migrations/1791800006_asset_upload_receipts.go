package migrations

import (
	"errors"

	"github.com/pocketbase/pocketbase/core"
	m "github.com/pocketbase/pocketbase/migrations"
)

func init() {
	m.Register(func(app core.App) error {
		// No PocketBase collection: receipts aren't records or exportable via
		// the records API. Only deleting the actor cascades; removing assets
		// or links must leave the key spent.
		_, err := app.DB().NewQuery(`CREATE TABLE _asset_upload_receipts (
			actor_id TEXT NOT NULL REFERENCES activitypub_actors(id) ON DELETE CASCADE,
			key_hash TEXT NOT NULL,
			target_hash TEXT NOT NULL,
			payload_hash TEXT NOT NULL,
			asset_id TEXT NOT NULL,
			file_hash TEXT NOT NULL,
			link_ids TEXT NOT NULL,
			PRIMARY KEY (actor_id, key_hash)
		) WITHOUT ROWID`).Execute()
		return err
	}, func(core.App) error {
		return errors.New("upload receipts cannot be dropped safely while clients may retry committed uploads")
	})
}
