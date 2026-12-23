package hooks

import (
	"net/http"
	"pocketbase/federation"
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

// EnrichViewerBlock handles OnRecordEnrich. It tells the signed-in viewer which
// of their blocks covers the author of the record, in every read that carries
// the record, also through an expand. Records of authors the viewer did not
// block stay untouched. subject picks the author the block is looked up for. A
// lookup that fails fails the read, so a viewer never gets an answer that hides
// a block.
//
// Answers to writes are left alone: they carry the viewer's own records, which
// the viewer cannot have blocked, and a lookup that fails after the save would
// report a saved record as failed.
func EnrichViewerBlock(subject func(*core.Record) string) func(e *core.RecordEnrichEvent) error {
	return func(e *core.RecordEnrichEvent) error {
		if e.RequestInfo != nil && e.RequestInfo.Method != http.MethodGet {
			return e.Next()
		}
		if err := util.StampViewerBlock(e.App, e.RequestInfo, e.Record, subject(e.Record)); err != nil {
			return err
		}
		return e.Next()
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
		blockedActor, err := e.App.FindRecordById("activitypub_actors", blocked)
		if err == nil && util.IsInstanceActor(blockedActor) {
			return blockRefusal("block_instance_actor", "Instance actors cannot be blocked.")
		}

		// Only a block of a remote user with an inbox is told to its server,
		// and only under an id that is minted now and stored with the row.
		activityIRI := ""
		if err == nil && !blockedActor.GetBool("is_local") && blockedActor.GetString("inbox") != "" {
			if blockerActor, err := e.App.FindRecordById("activitypub_actors", blocker); err == nil && blockerActor.GetBool("is_local") {
				activityIRI = federation.NewBlockActivityIRI(blockerActor.GetString("iri"))
			}
		}

		app := e.App
		defer func() { e.App = app }()
		err = app.RunInTransaction(func(txApp core.App) error {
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
			e.Record.Set("activity_iri", activityIRI)
			e.App = txApp
			if err := e.Next(); err != nil {
				return err
			}
			return util.ApplyBlockSideEffects(txApp, blocker, blocked)
		})
		if err != nil {
			return err
		}
		// The answer never depends on the other server: the block exists
		// whether or not it can be told.
		if err := federation.SendBlock(app, e.Record); err != nil {
			app.Logger().Error("sending a block failed", "error", err)
		}
		return nil
	}
}

// UnblockFederationHandler handles OnRecordAfterDeleteSuccess of blocks. It
// takes a block back at the server of the blocked user when the block was told
// to it. A failure never fails the delete.
func UnblockFederationHandler() func(e *core.RecordEvent) error {
	return func(e *core.RecordEvent) error {
		if err := e.Next(); err != nil {
			return err
		}
		if err := federation.SendUndoBlock(e.App, e.Record); err != nil {
			e.App.Logger().Error("taking back a block failed", "error", err)
		}
		return nil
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
