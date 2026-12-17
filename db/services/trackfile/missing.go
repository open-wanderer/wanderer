package trackfile

import (
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// ResetMissing clears the track of r and sets track_version to 0, but only
// while the row still holds the track name that was read, and reports whether a
// row changed. Call it when the object of that name is gone from storage. Only
// the first call for a name changes a row, and the empty track answers later
// requests without touching storage.
//
// Like Write it runs no hooks and leaves `updated` alone. The next start's
// Backfill selects the row by its version and rebuilds the track.
func ResetMissing(app core.App, r *core.Record, name string) (bool, error) {
	if name == "" || r.Collection().Fields.GetByName("track") == nil {
		return false, nil
	}
	res, err := app.NonconcurrentDB().Update(
		r.Collection().Name,
		dbx.Params{"track": "", "track_version": 0},
		dbx.HashExp{"id": r.Id, "track": name},
	).Execute()
	if err != nil {
		return false, err
	}
	rows, err := res.RowsAffected()
	if err != nil {
		return false, err
	}
	return rows > 0, nil
}
