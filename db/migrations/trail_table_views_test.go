package migrations

import (
	"testing"

	"github.com/pocketbase/pocketbase/core"
)

func TestTrailTableViewsRollback(t *testing.T) {
	app := core.NewBaseApp(core.BaseAppConfig{DataDir: t.TempDir()})
	if err := app.Bootstrap(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = app.ResetBootstrapState() })
	for _, step := range []func(core.App) error{createTrailTableViews, dropTrailTableViews, createTrailTableViews} {
		if err := app.RunInTransaction(step); err != nil {
			t.Fatal(err)
		}
	}
}
