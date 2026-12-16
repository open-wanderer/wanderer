// Package testschema gives tests an app with the full migrated schema without
// replaying every migration per test. The migrations run once per test binary
// into a snapshot directory; each app starts from a copy of that directory.
package testschema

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

	_ "pocketbase/migrations"

	"github.com/pocketbase/pocketbase/core"
)

// skipped migrations only configure the external Meilisearch indexes.
var skipped = []string{
	"1742167033_init_meilisearch.go",
	"1744651602_add_polyline.go",
	"1749831369_update_sortable_attributes.go",
}

type snapshot struct {
	once sync.Once
	dir  string
	err  error
}

var (
	mu        sync.Mutex
	snapshots = map[string]*snapshot{}
)

// NewApp returns a bootstrapped app whose data dir is a fresh copy of the
// migrated snapshot. The app's bootstrap state is reset when the test ends.
func NewApp(t testing.TB) *core.BaseApp {
	t.Helper()
	return newApp(t, "all", func(string) bool { return true })
}

// NewAppBefore is NewApp for the schema of the migrations whose file sorts
// before prefix, which is the database an upgrade to that migration starts
// from.
func NewAppBefore(t testing.TB, prefix string) *core.BaseApp {
	t.Helper()
	return newApp(t, "before\x00"+prefix, func(file string) bool { return file < prefix })
}

// NewAppWithout is NewApp for the schema without the migrations in files.
func NewAppWithout(t testing.TB, files ...string) *core.BaseApp {
	t.Helper()
	key := slices.Clone(files)
	slices.Sort(key)
	return newApp(t, "without\x00"+strings.Join(key, "\x00"), func(file string) bool {
		return !slices.Contains(files, file)
	})
}

// newApp copies the snapshot named key, building it once from the migrations
// that include accepts.
func newApp(t testing.TB, key string, include func(file string) bool) *core.BaseApp {
	t.Helper()
	mu.Lock()
	snap, ok := snapshots[key]
	if !ok {
		snap = &snapshot{}
		snapshots[key] = snap
	}
	mu.Unlock()
	snap.once.Do(func() { snap.dir, snap.err = buildSnapshot(include) })
	if snap.err != nil {
		t.Fatalf("build schema snapshot: %v", snap.err)
	}

	dir := t.TempDir()
	if err := os.CopyFS(dir, os.DirFS(snap.dir)); err != nil {
		t.Fatalf("copy schema snapshot: %v", err)
	}
	app := core.NewBaseApp(core.BaseAppConfig{DataDir: dir})
	if err := app.Bootstrap(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		if err := app.ResetBootstrapState(); err != nil {
			t.Error(err)
		}
	})
	return app
}

// Skipped reports whether the snapshot leaves out the migration in file.
func Skipped(file string) bool {
	return slices.Contains(skipped, file)
}

// RemoveSnapshot deletes the snapshot directories. Call it from TestMain after
// m.Run.
func RemoveSnapshot() {
	mu.Lock()
	defer mu.Unlock()
	for _, snap := range snapshots {
		if snap.dir != "" {
			_ = os.RemoveAll(snap.dir)
		}
	}
}

func buildSnapshot(include func(file string) bool) (string, error) {
	buildDir, err := os.MkdirTemp("", "testschema-build-")
	if err != nil {
		return "", err
	}
	defer os.RemoveAll(buildDir)

	// Pinned so the snapshot does not depend on which test builds it.
	previousOrigin, hadOrigin := os.LookupEnv("ORIGIN")
	os.Setenv("ORIGIN", "https://example.com")
	defer func() {
		if hadOrigin {
			os.Setenv("ORIGIN", previousOrigin)
		} else {
			os.Unsetenv("ORIGIN")
		}
	}()

	app := core.NewBaseApp(core.BaseAppConfig{DataDir: buildDir})
	if err := app.Bootstrap(); err != nil {
		return "", err
	}
	defer app.ResetBootstrapState()

	migrations := slices.Clone(core.AppMigrations.Items())
	sort.Slice(migrations, func(i, j int) bool {
		return migrations[i].File < migrations[j].File
	})
	for _, migration := range migrations {
		if Skipped(migration.File) || !include(migration.File) {
			continue
		}
		if err := app.RunInTransaction(migration.Up); err != nil {
			return "", fmt.Errorf("apply %s: %w", migration.File, err)
		}
	}

	dir, err := os.MkdirTemp("", "testschema-")
	if err != nil {
		return "", err
	}
	// VACUUM INTO writes a self-contained copy that includes the WAL contents.
	if _, err := app.DB().NewQuery("VACUUM INTO {:path}").Bind(map[string]any{"path": filepath.Join(dir, "data.db")}).Execute(); err != nil {
		os.RemoveAll(dir)
		return "", fmt.Errorf("snapshot data.db: %w", err)
	}
	if _, err := app.AuxDB().NewQuery("VACUUM INTO {:path}").Bind(map[string]any{"path": filepath.Join(dir, "auxiliary.db")}).Execute(); err != nil {
		os.RemoveAll(dir)
		return "", fmt.Errorf("snapshot auxiliary.db: %w", err)
	}
	// Migrations may store files, e.g. category images.
	storage := filepath.Join(buildDir, "storage")
	if _, err := os.Stat(storage); err == nil {
		if err := os.CopyFS(filepath.Join(dir, "storage"), os.DirFS(storage)); err != nil {
			os.RemoveAll(dir)
			return "", fmt.Errorf("snapshot storage: %w", err)
		}
	} else if !errors.Is(err, fs.ErrNotExist) {
		os.RemoveAll(dir)
		return "", err
	}
	return dir, nil
}
