package migrations

import (
	"github.com/pocketbase/pocketbase/core"
	m "github.com/pocketbase/pocketbase/migrations"
)

type lookupIndex struct {
	collection string
	name       string
	columns    string
}

// Each index backs a lookup that otherwise scans the whole table:
//   - notifications: the list every logged-in page load renders
//   - feed: removing an item's entries when it changes or is deleted
//   - activitypub_activities: the outbox, Undo of a Like, and IRI dedup of
//     inbound Follow and Undo
//   - lists: an actor's public lists in profile_feed
var lookupIndexes = []lookupIndex{
	{"notifications", "idx_notifications_recipient_seen_created", "`recipient`, `seen`, `created`"},
	{"feed", "idx_feed_item", "`item`"},
	{"activitypub_activities", "idx_activitypub_activities_actor_type_created", "`actor`, `type`, `created`"},
	{"activitypub_activities", "idx_activitypub_activities_iri", "`iri`"},
	{"lists", "idx_lists_author", "`author`"},
}

func init() {
	m.Register(func(app core.App) error {
		for _, index := range lookupIndexes {
			collection, err := app.FindCollectionByNameOrId(index.collection)
			if err != nil {
				return err
			}
			collection.AddIndex(index.name, false, index.columns, "")
			if err := app.Save(collection); err != nil {
				return err
			}
		}
		return nil
	}, func(app core.App) error {
		for _, index := range lookupIndexes {
			collection, err := app.FindCollectionByNameOrId(index.collection)
			if err != nil {
				return err
			}
			collection.RemoveIndex(index.name)
			if err := app.Save(collection); err != nil {
				return err
			}
		}
		return nil
	})
}
