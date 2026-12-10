package migrations

import (
	"github.com/pocketbase/pocketbase/core"
	m "github.com/pocketbase/pocketbase/migrations"
)

const assetUploadContentHashIndex = "idx_assets_author_type_content_hash"

func init() {
	m.Register(func(app core.App) error {
		assets, err := app.FindCollectionByNameOrId("assets")
		if err != nil {
			return err
		}
		// Guard malformed stored JSON; the lookup predicate must use the same expression.
		assets.AddIndex(assetUploadContentHashIndex, false,
			"author, type, (CASE WHEN json_valid(metadata) THEN json_extract(metadata, '$.content_hash') END)", "")
		return app.Save(assets)
	}, func(app core.App) error {
		assets, err := app.FindCollectionByNameOrId("assets")
		if err != nil {
			return err
		}
		assets.RemoveIndex(assetUploadContentHashIndex)
		return app.Save(assets)
	})
}
