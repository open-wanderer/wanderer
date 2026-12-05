package main

import (
	"slices"
	"sort"
	"testing"

	"github.com/pocketbase/pocketbase/core"
)

// newRealSchemaApp builds the full schema from the migrations, skipping only
// those that configure Meilisearch.
func newRealSchemaApp(t *testing.T) *core.BaseApp {
	t.Helper()
	return newRealSchemaAppThrough(t, "")
}

// newRealSchemaAppThrough includes the named app migration, or all app
// migrations when last is empty, with the same Meilisearch skips.
func newRealSchemaAppThrough(t *testing.T, last string) *core.BaseApp {
	t.Helper()
	t.Setenv("ORIGIN", "https://example.com")
	app := core.NewBaseApp(core.BaseAppConfig{DataDir: t.TempDir()})
	app.Settings().Logs.MaxDays = 0
	if err := app.Bootstrap(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		if err := app.OnTerminate().Trigger(&core.TerminateEvent{App: app}); err != nil {
			t.Error(err)
		}
		if err := app.ResetBootstrapState(); err != nil {
			t.Error(err)
		}
	})

	applyRealSchemaMigrations(t, app, "", last)
	return app
}

// applyRealSchemaMigrations applies registered fixtures in (after, last].
// An empty bound leaves that end open.
func applyRealSchemaMigrations(t *testing.T, app *core.BaseApp, after, last string) {
	t.Helper()
	migrations := slices.Clone(core.AppMigrations.Items())
	sort.Slice(migrations, func(i, j int) bool {
		return migrations[i].File < migrations[j].File
	})
	for _, migration := range migrations {
		if migration.File <= after {
			continue
		}
		if last != "" && migration.File > last {
			break
		}
		switch migration.File {
		case "1742167033_init_meilisearch.go", "1744651602_add_polyline.go", "1749831369_update_sortable_attributes.go":
			continue
		}
		if err := app.RunInTransaction(migration.Up); err != nil {
			t.Fatalf("apply %s: %v", migration.File, err)
		}
		if migration.File == last {
			return
		}
	}
	if last != "" {
		t.Fatalf("schema cutoff %s is not an applied app migration", last)
	}
}
