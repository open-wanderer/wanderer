package hooks

import "github.com/pocketbase/pocketbase/core"

// WithWaypointAssetLinkTransaction keeps relation validation and the write in
// the same transaction, so a cascade cannot delete a relation between them.
func WithWaypointAssetLinkTransaction(e *core.RecordEvent) error {
	if e.App.IsTransactional() {
		return e.Next()
	}

	originalApp := e.App
	return originalApp.RunInTransaction(func(tx core.App) error {
		e.App = tx
		// Restore the app before completion so success hooks see the committed DB.
		defer func() { e.App = originalApp }()
		return e.Next()
	})
}
