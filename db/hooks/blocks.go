package hooks

import (
	"pocketbase/util"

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
