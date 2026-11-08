package util

import (
	"database/sql"
	"errors"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

var ErrThumbnailAssetNotLinked = errors.New("asset is not linked to trail")

// SelectTrailThumbnail marks one linked asset, or clears the mark if assetID
// is empty. The optional check authorizes selection and any writes using
// the transaction app; either link may be nil. A caller already in a
// transaction must propagate any error to roll back the change.
func SelectTrailThumbnail(app core.App, trailID, assetID string, check func(tx core.App, selected, current *core.Record) error) error {
	return app.RunInTransaction(func(tx core.App) error {
		var selected *core.Record
		if assetID != "" {
			var err error
			selected, err = tx.FindFirstRecordByFilter("trail_assets", "trail={:trail} && asset={:asset}", dbx.Params{"trail": trailID, "asset": assetID})
			if errors.Is(err, sql.ErrNoRows) {
				return ErrThumbnailAssetNotLinked
			}
			if err != nil {
				return err
			}
		}
		current, err := tx.FindFirstRecordByFilter("trail_assets", "trail={:trail} && is_thumbnail=true", dbx.Params{"trail": trailID})
		if err != nil && !errors.Is(err, sql.ErrNoRows) {
			return err
		}
		if check != nil {
			if err := check(tx, selected, current); err != nil {
				return err
			}
		}
		if current != nil && selected != nil && current.Id == selected.Id {
			return nil
		}
		if current != nil {
			current.Set("is_thumbnail", false)
			if err := tx.Save(current); err != nil {
				return err
			}
		}
		if selected != nil {
			selected.Set("is_thumbnail", true)
			return tx.Save(selected)
		}
		return nil
	})
}
