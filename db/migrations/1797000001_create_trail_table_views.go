package migrations

import (
	"github.com/pocketbase/pocketbase/core"
	m "github.com/pocketbase/pocketbase/migrations"
	"github.com/pocketbase/pocketbase/tools/types"
)

func init() {
	m.Register(createTrailTableViews, dropTrailTableViews)
}

func createTrailTableViews(app core.App) error {
	users, err := app.FindCollectionByNameOrId("users")
	if err != nil {
		return err
	}
	c := core.NewBaseCollection("trail_table_views")
	// All writes go through the transactional routes, including default changes.
	c.ListRule = types.Pointer(`@request.auth.collectionName = "users" && user = @request.auth.id`)
	c.ViewRule = c.ListRule
	c.Fields.Add(
		&core.RelationField{Name: "user", CollectionId: users.Id, Required: true, MaxSelect: 1, CascadeDelete: true},
		&core.TextField{Name: "name", Required: true, Max: 100},
		&core.JSONField{Name: "layout", Required: true, MaxSize: 8192},
		&core.BoolField{Name: "is_default"},
		&core.NumberField{Name: "revision", Required: true, OnlyInt: true, Min: types.Pointer(1.0)},
		&core.AutodateField{Name: "created", OnCreate: true},
		&core.AutodateField{Name: "updated", OnCreate: true, OnUpdate: true},
	)
	c.AddIndex("idx_trail_table_views_name", true, "`user`, `name`", "")
	c.AddIndex("idx_trail_table_views_default", true, "`user`", "is_default = 1")
	return app.Save(c)
}

func dropTrailTableViews(app core.App) error {
	c, err := app.FindCollectionByNameOrId("trail_table_views")
	if err != nil {
		return err
	}
	return app.Delete(c)
}
