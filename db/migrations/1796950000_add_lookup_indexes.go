package migrations

import (
	"github.com/pocketbase/pocketbase/core"
	m "github.com/pocketbase/pocketbase/migrations"
)

type lookupIndex struct {
	name    string
	columns string
}

// Each index backs a lookup that otherwise scans the whole table:
//   - notifications: the list every logged-in page load renders, sorted by
//     +seen,-created
//   - feed: removing an item's entries when it changes or is deleted
//   - activitypub_activities: the outbox, Undo of a Like, and IRI dedup of
//     inbound Follow and Undo
//   - lists: an actor's public lists in profile_feed
//
// Saving a collection with changed indexes rebuilds all of its indexes, so
// each collection is saved once.
var lookupIndexes = map[string][]lookupIndex{
	"notifications": {
		{"idx_notifications_recipient_seen_created", "`recipient`, `seen`, `created` DESC"},
	},
	"feed": {
		{"idx_feed_item", "`item`"},
	},
	"activitypub_activities": {
		{"idx_activitypub_activities_actor_type_created", "`actor`, `type`, `created`"},
		{"idx_activitypub_activities_iri", "`iri`"},
	},
	"lists": {
		{"idx_lists_author", "`author`"},
	},
}

func init() {
	m.Register(func(app core.App) error {
		for name, indexes := range lookupIndexes {
			collection, err := app.FindCollectionByNameOrId(name)
			if err != nil {
				return err
			}
			for _, index := range indexes {
				collection.AddIndex(index.name, false, index.columns, "")
			}
			if err := app.Save(collection); err != nil {
				return err
			}
		}
		return nil
	}, func(app core.App) error {
		for name, indexes := range lookupIndexes {
			collection, err := app.FindCollectionByNameOrId(name)
			if err != nil {
				return err
			}
			for _, index := range indexes {
				collection.RemoveIndex(index.name)
			}
			if err := app.Save(collection); err != nil {
				return err
			}
		}
		return nil
	})
}
