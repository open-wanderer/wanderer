package hooks

import (
	"pocketbase/util"

	validation "github.com/go-ozzo/ozzo-validation/v4"
	"github.com/meilisearch/meilisearch-go"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// BlocksBlobHandler handles OnRecordAfterCreateSuccess and
// OnRecordAfterDeleteSuccess of blocks. It rebuilds the blocker's cached list
// of blocked actors, also when a cascading delete removes the row.
func BlocksBlobHandler() func(e *core.RecordEvent) error {
	return func(e *core.RecordEvent) error {
		if err := e.Next(); err != nil {
			return err
		}
		return util.RebuildBlockedActors(e.App, e.Record.GetString("blocker"))
	}
}

func blockRefusal(code, message string) error {
	return validation.Errors{"blocked": validation.NewError(code, message)}
}

// CreateBlockHandler handles OnRecordCreateRequest of blocks. It refuses
// blocks of oneself, of an instance actor and beyond the per-user cap, then
// saves the block and cleans up the relations between the two actors in one
// transaction, so a failed cleanup leaves no block behind. Neither actor is
// logged.
func CreateBlockHandler() func(e *core.RecordRequestEvent) error {
	return func(e *core.RecordRequestEvent) error {
		blocker := e.Record.GetString("blocker")
		blocked := e.Record.GetString("blocked")

		if blocker != "" && blocker == blocked {
			return blockRefusal("block_self", "You cannot block yourself.")
		}

		// A missing actor is left to the relation validation of the save.
		if actor, err := e.App.FindRecordById("activitypub_actors", blocked); err == nil && util.IsInstanceActor(actor) {
			return blockRefusal("block_instance_actor", "Instance actors cannot be blocked.")
		}

		app := e.App
		defer func() { e.App = app }()
		return app.RunInTransaction(func(txApp core.App) error {
			var count int
			if err := txApp.DB().NewQuery("SELECT COUNT(*) FROM blocks WHERE blocker = {:a}").
				Bind(dbx.Params{"a": blocker}).Row(&count); err != nil {
				return err
			}
			if count >= util.MaxBlocksPerUser {
				return blockRefusal("block_limit", "You can block up to 2000 users.")
			}

			// The create rule does not match field modifiers such as
			// activity_iri+, so the field is overwritten here.
			e.Record.Set("activity_iri", "")
			e.App = txApp
			if err := e.Next(); err != nil {
				return err
			}
			return util.ApplyBlockSideEffects(txApp, blocker, blocked)
		})
	}
}

// UnblockShareIndexHandler handles OnRecordAfterDeleteSuccess of blocks. While
// the block held, the blocker was left out of the shares of the blocked
// actor's trails and lists, so those documents are rewritten to list the
// blocker again for every share that still exists.
func UnblockShareIndexHandler(client meilisearch.ServiceManager) func(e *core.RecordEvent) error {
	return func(e *core.RecordEvent) error {
		if err := e.Next(); err != nil {
			return err
		}
		pair := dbx.Params{"blocker": e.Record.GetString("blocker"), "blocked": e.Record.GetString("blocked")}
		for _, target := range []struct{ collection, relation, index string }{
			{"trail_share", "trail", "trails"},
			{"list_share", "list", "lists"},
		} {
			shares, err := e.App.FindRecordsByFilter(target.collection,
				target.relation+".author = {:blocked} && actor = {:blocker}", "", -1, 0, pair)
			if err != nil {
				return err
			}
			for _, share := range shares {
				if err := syncShareIndex(e.App, target.collection, target.relation, target.index, share.GetString(target.relation), client); err != nil {
					return err
				}
			}
		}
		return nil
	}
}
