package migrations

import (
	"github.com/pocketbase/pocketbase/core"
	m "github.com/pocketbase/pocketbase/migrations"
	"github.com/pocketbase/pocketbase/tools/types"
)

// An anonymous request has an empty auth id, which equals the empty user of a
// remote actor. Every ownership comparison therefore requires a signed-in user.
func init() {
	m.Register(func(app core.App) error {
		return setOwnerRules1791800003(app, `@request.auth.id != "" && `)
	}, func(app core.App) error {
		return setOwnerRules1791800003(app, "")
	})
}

func setOwnerRules1791800003(app core.App, guard string) error {
	notifications, err := app.FindCollectionByNameOrId("notifications")
	if err != nil {
		return err
	}
	recipient := guard + `@request.auth.id = recipient.user`
	notifications.ListRule = types.Pointer(recipient)
	notifications.ViewRule = types.Pointer(recipient)
	if err := app.Save(notifications); err != nil {
		return err
	}

	instances, err := app.FindCollectionByNameOrId("plugin_instances")
	if err != nil {
		return err
	}
	owner := guard + `@request.auth.id = user.id`
	instances.ListRule = types.Pointer(owner)
	instances.ViewRule = types.Pointer(owner)
	instances.CreateRule = types.Pointer(owner)
	instances.UpdateRule = types.Pointer(`(` + owner + `) && @request.body.user:changed = false && @request.body.plugin_id:changed = false`)
	instances.DeleteRule = types.Pointer(owner)
	return app.Save(instances)
}
