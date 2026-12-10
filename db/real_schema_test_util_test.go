package main

import (
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"slices"
	"sort"
	"strings"
	"sync"
	"testing"
	"testing/fstest"

	"github.com/pocketbase/pocketbase/core"
)

const realSchemaTestOrigin = "https://example.com"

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
	t.Setenv("ORIGIN", realSchemaTestOrigin)
	app := newRealSchemaBaseApp(t.TempDir())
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

func newRealSchemaBaseApp(dir string) *core.BaseApp {
	app := core.NewBaseApp(core.BaseAppConfig{DataDir: dir})
	app.Settings().Logs.MaxDays = 0
	return app
}

// applyRealSchemaMigrations applies registered fixtures in (after, last].
// An empty bound leaves that end open.
func applyRealSchemaMigrations(t *testing.T, app *core.BaseApp, after, last string) {
	t.Helper()
	if err := runRealSchemaMigrations(app, after, last); err != nil {
		t.Fatal(err)
	}
}

func runRealSchemaMigrations(app *core.BaseApp, after, last string) error {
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
			return fmt.Errorf("apply %s: %w", migration.File, err)
		}
		if migration.File == last {
			return nil
		}
	}
	if last != "" {
		return fmt.Errorf("schema cutoff %s is not an applied app migration", last)
	}
	return nil
}

// Cache only the ability to copy a closed image, never a live app. The
// historical upgrade fixture still migrates its own staged data directory.
var exactReuseSchema = sync.OnceValues(buildExactReuseSchema)

func newExactReuseSchemaApp(t *testing.T) *core.BaseApp {
	t.Helper()
	t.Setenv("ORIGIN", realSchemaTestOrigin)
	copySchema, err := exactReuseSchema()
	if err != nil {
		t.Fatalf("build exact reuse schema: %v", err)
	}
	dir := t.TempDir()
	if err := copySchema(dir); err != nil {
		t.Fatal(err)
	}
	app := newRealSchemaBaseApp(dir)
	t.Cleanup(func() {
		if err := stopExactReuseSchemaApp(app); err != nil {
			t.Error(err)
		}
	})
	if err := app.Bootstrap(); err != nil {
		t.Fatal(err)
	}
	return app
}

func stopExactReuseSchemaApp(app *core.BaseApp) error {
	return errors.Join(app.OnTerminate().Trigger(&core.TerminateEvent{App: app}), app.ResetBootstrapState())
}

func buildExactReuseSchema() (_ func(string) error, err error) {
	dir, err := os.MkdirTemp("", "wanderer-exact-reuse-schema-")
	if err != nil {
		return nil, err
	}
	defer func() { err = errors.Join(err, os.RemoveAll(dir)) }()
	if err := func() (err error) {
		app := newRealSchemaBaseApp(dir)
		defer func() { err = errors.Join(err, stopExactReuseSchemaApp(app)) }()
		if err := app.Bootstrap(); err != nil {
			return err
		}
		return runRealSchemaMigrations(app, "", "")
	}(); err != nil {
		return nil, err
	}

	// SQLite checkpoints on the last close. Refuse a snapshot with leftover
	// sidecars instead of depending on replay or accidentally losing writes.
	source := os.DirFS(dir)
	image := fstest.MapFS{}
	if err := fs.WalkDir(source, ".", func(name string, entry fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if strings.HasSuffix(name, ".db-wal") || strings.HasSuffix(name, ".db-shm") || strings.HasSuffix(name, ".db-journal") {
			return fmt.Errorf("SQLite sidecar left after closing exact reuse schema: %s", name)
		}
		info, err := entry.Info()
		if err != nil {
			return err
		}
		file := &fstest.MapFile{Mode: info.Mode()}
		if !entry.IsDir() {
			if !info.Mode().IsRegular() {
				return fmt.Errorf("unexpected non-regular exact reuse schema file: %s", name)
			}
			file.Data, err = fs.ReadFile(source, name)
			if err != nil {
				return err
			}
		}
		image[name] = file
		return nil
	}); err != nil {
		return nil, err
	}
	// Keep the frozen bytes private to the copier. CopyFS creates independent
	// files and directories, including the auxiliary DB and migration marker.
	return func(dir string) error { return os.CopyFS(dir, image) }, nil
}

func TestExactReuseSchemaFixturesAreIsolated(t *testing.T) {
	const marker = "storage/assetcollect001/.photo-migration-committed"
	checkEmpty := func(f *assetUploadFixture) {
		t.Helper()
		f.counts(0, 0, 0, 0, 0, 0)
		for _, table := range []string{"users", "activitypub_actors", "trails"} {
			var count int
			if err := f.app.DB().Select("count(*)").From(table).Row(&count); err != nil || count != 0 {
				t.Fatalf("%s count=%d want 0, err=%v", table, count, err)
			}
		}
		var index string
		if err := f.app.DB().NewQuery(`SELECT name FROM sqlite_master
			WHERE type = 'index' AND tbl_name = 'assets' AND name = 'idx_assets_author_type_content_hash'`).Row(&index); err != nil {
			t.Fatalf("missing migrated photo reuse index: %v", err)
		}
		assets, err := f.app.FindCollectionByNameOrId("assets")
		if err != nil {
			t.Fatal(err)
		}
		for _, name := range []string{"trail_assets", "waypoint_assets", "summit_log_assets"} {
			links, err := f.app.FindCollectionByNameOrId(name)
			if err != nil {
				t.Fatal(err)
			}
			if field, ok := links.Fields.GetByName("asset").(*core.RelationField); !ok || field.CollectionId != assets.Id {
				t.Fatalf("%s.asset is not a relation to the migrated asset collection", name)
			}
		}
		var logs int
		if err := f.app.AuxDB().Select("count(*)").From("_logs").Row(&logs); err != nil || logs != 0 {
			t.Fatalf("auxiliary logs count=%d want 0, err=%v", logs, err)
		}
		if got, err := os.ReadFile(filepath.Join(f.app.DataDir(), marker)); err != nil || string(got) != "committed\n" {
			t.Fatalf("photo migration marker=%q, err=%v", got, err)
		}
	}

	a, b := newExactReuseFixture(t), newExactReuseFixture(t)
	checkEmpty(a)
	checkEmpty(b)

	owner := a.localActor("reuse-schema-owner")
	trail := a.reuseTrail(owner, true)
	asset := uploadedAsset(t, a.reusePost(a.token(owner), reuseTestName, map[string]string{
		"uploadKey": uploadTestKey, "trail": trail.Id, "reuseExactPhoto": "true",
	}))
	a.reuseLink("trail_assets", "trail", trail.Id, asset["id"].(string))
	a.assertStoredPNG(asset)
	a.counts(1, 1, 0, 0, 1, 1)

	checkEmpty(b)
	c := newExactReuseFixture(t) // The template must still be clean after A's upload.
	checkEmpty(c)
	for _, name := range []string{".", "data.db", "auxiliary.db", marker} {
		var seen []os.FileInfo
		for _, f := range []*assetUploadFixture{a, b, c} {
			info, err := os.Stat(filepath.Join(f.app.DataDir(), name))
			if err != nil {
				t.Fatal(err)
			}
			for _, previous := range seen {
				if os.SameFile(info, previous) {
					t.Fatalf("fixtures share the same %s", name)
				}
			}
			seen = append(seen, info)
		}
	}
}
