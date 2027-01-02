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
	var migrations core.MigrationsList
	migrations.Register(createTrailTableViews, dropTrailTableViews, "1797000001_create_trail_table_views.go")
	runner := core.NewMigrationsRunner(app, migrations)
	if _, err := runner.Up(); err != nil {
		t.Fatal(err)
	}
	users, err := app.FindCollectionByNameOrId("users")
	if err != nil {
		t.Fatal(err)
	}
	user := core.NewRecord(users)
	user.SetEmail("alice@example.org")
	user.SetPassword("test-password")
	if err := app.Save(user); err != nil {
		t.Fatal(err)
	}
	views, err := app.FindCollectionByNameOrId("trail_table_views")
	if err != nil {
		t.Fatal(err)
	}
	view := core.NewRecord(views)
	view.Set("user", user.Id)
	view.Set("name", "Winter")
	view.Set("layout", `{"version":1,"columns":[{"id":"name","visible":true}]}`)
	view.Set("revision", 1)
	if err := app.Save(view); err != nil {
		t.Fatal(err)
	}
	if _, err := runner.Down(1); err != nil {
		t.Fatal(err)
	}
	if _, err := app.FindCollectionByNameOrId("trail_table_views"); err == nil {
		t.Fatal("collection survived rollback")
	}
	if _, err := app.FindRecordById("users", user.Id); err != nil {
		t.Fatal(err)
	}
	if _, err := runner.Up(); err != nil {
		t.Fatal(err)
	}
}
