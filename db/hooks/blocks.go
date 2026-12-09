package hooks

import (
	"pocketbase/util"

	validation "github.com/go-ozzo/ozzo-validation/v4"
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

			e.App = txApp
			if err := e.Next(); err != nil {
				return err
			}
			return util.ApplyBlockSideEffects(txApp, blocker, blocked)
		})
	}
}
