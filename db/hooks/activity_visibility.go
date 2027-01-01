package hooks

import (
	"pocketbase/federation"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/hook"
)

// SyncActivityVisibilityHandler hides the recorded activities of a local trail
// or list, and of the replies to it, when it goes private, and shows them again
// when it goes public. What was already delivered elsewhere stays there; only
// the public listing here changes.
//
// It wraps the database write of the update, so that both changes are stored in
// one transaction or not at all: a later save would not catch up on snapshots
// left listed, Original() agrees by then. The search index and deliveries
// follow in OnRecordAfterUpdateSuccess, once the transaction has committed.
//
// The priority puts it behind PocketBase's own handler (99), which uploads new
// files, so that no upload holds the transaction open.
func SyncActivityVisibilityHandler() *hook.Handler[*core.RecordEvent] {
	return &hook.Handler[*core.RecordEvent]{Func: syncActivityVisibility, Priority: 100}
}

func syncActivityVisibility(e *core.RecordEvent) error {
	public := e.Record.GetBool("public")
	if e.Record.Original().GetBool("public") == public {
		return e.Next()
	}

	author, err := e.App.FindRecordById("activitypub_actors", e.Record.GetString("author"))
	if err != nil {
		return err
	}
	if !author.GetBool("is_local") {
		return e.Next()
	}

	// The hooks after the update must not see the transaction's app.
	originalApp := e.App
	defer func() { e.App = originalApp }()
	return e.App.RunInTransaction(func(txApp core.App) error {
		e.App = txApp
		if err := federation.SetObjectActivitiesHidden(txApp, e.Record.GetString("iri"), !public); err != nil {
			return err
		}
		return e.Next()
	})
}
