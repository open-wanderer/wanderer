package actorindexes_test

import (
	"slices"
	"strings"
	"testing"

	"github.com/pocketbase/pocketbase/core"
)

// Rolling back the summit logs must hand the per-actor view back, so that the
// rollback of the per-actor migration still recognizes it.
func TestProfileFeedRollsBackThroughThePerActorView(t *testing.T) {
	app := newApp(t)
	migrations := sortedMigrations()
	applyMigrations(t, app, migrations)

	down := func(file string) string {
		t.Helper()
		i := slices.IndexFunc(migrations, func(m *core.Migration) bool { return m.File == file })
		if i < 0 {
			t.Fatalf("migration %s not registered", file)
		}
		if err := app.RunInTransaction(migrations[i].Down); err != nil {
			t.Fatalf("roll back %s: %v", file, err)
		}
		collection, err := app.FindCollectionByNameOrId("profile_feed")
		if err != nil {
			t.Fatal(err)
		}
		return collection.ViewQuery
	}

	perActor := down("1797000000_profile_feed_summit_logs.go")
	if strings.Contains(perActor, "summit_logs") || strings.Contains(perActor, "ROW_NUMBER") {
		t.Fatalf("view after rolling back summit logs = %q, want the per-actor view without summit logs", perActor)
	}

	rowNumber := down("1796950002_profile_feed_per_actor_lookup.go")
	if !strings.Contains(rowNumber, "ROW_NUMBER() OVER ()") {
		t.Fatalf("view after rolling back the per-actor lookup = %q, want the row number view", rowNumber)
	}
}
