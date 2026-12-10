package util

import (
	"testing"

	"github.com/pocketbase/pocketbase/core"
)

// newBlocksUtilTestApp builds an app with a minimal blocks collection and the
// feed collection InsertIntoFeed writes to.
func newBlocksUtilTestApp(t *testing.T) *core.BaseApp {
	t.Helper()
	app := newFeedUtilTestApp(t)

	blocks := core.NewBaseCollection("blocks")
	blocks.Fields.Add(
		&core.TextField{Name: "blocker"},
		&core.TextField{Name: "blocked"},
	)
	if err := app.Save(blocks); err != nil {
		t.Fatalf("create blocks collection: %v", err)
	}
	return app
}

func addTestBlock(t *testing.T, app core.App, blocker, blocked string) {
	t.Helper()
	collection, err := app.FindCollectionByNameOrId("blocks")
	if err != nil {
		t.Fatal(err)
	}
	record := core.NewRecord(collection)
	record.Set("blocker", blocker)
	record.Set("blocked", blocked)
	if err := app.Save(record); err != nil {
		t.Fatal(err)
	}
}

// breakBlocksLookup leaves the blocks table in place but makes every lookup
// fail, the way a locked or damaged database would.
func breakBlocksLookup(t *testing.T, app core.App) {
	t.Helper()
	if _, err := app.DB().NewQuery("ALTER TABLE blocks RENAME COLUMN blocker TO renamed").Execute(); err != nil {
		t.Fatal(err)
	}
}

func TestLookupBlockSeparatesNoRowFromFailure(t *testing.T) {
	t.Run("row", func(t *testing.T) {
		app := newBlocksUtilTestApp(t)
		addTestBlock(t, app, "a", "b")
		if blocks, err := LookupBlock(app, "a", "b"); err != nil || !blocks {
			t.Fatalf("LookupBlock(a, b) = %v, %v; want true, nil", blocks, err)
		}
	})

	t.Run("no row", func(t *testing.T) {
		app := newBlocksUtilTestApp(t)
		addTestBlock(t, app, "a", "b")
		if blocks, err := LookupBlock(app, "b", "a"); err != nil || blocks {
			t.Fatalf("LookupBlock(b, a) = %v, %v; want false, nil", blocks, err)
		}
		if BlocksActor(app, "b", "a") || EitherBlocks(app, "c", "d") {
			t.Fatal("a pair without a row reads as blocked")
		}
		if !EitherBlocks(app, "b", "a") {
			t.Fatal("EitherBlocks misses the reverse direction")
		}
	})

	t.Run("missing table", func(t *testing.T) {
		app := newBlocksUtilTestApp(t)
		if _, err := app.DB().NewQuery("DROP TABLE blocks").Execute(); err != nil {
			t.Fatal(err)
		}
		if blocks, err := LookupBlock(app, "a", "b"); err != nil || blocks {
			t.Fatalf("LookupBlock without a table = %v, %v; want false, nil", blocks, err)
		}
		if BlocksActor(app, "a", "b") || EitherBlocks(app, "a", "b") {
			t.Fatal("a database that has no blocks table reads as blocked")
		}
	})

	t.Run("failed read", func(t *testing.T) {
		app := newBlocksUtilTestApp(t)
		breakBlocksLookup(t, app)
		if _, err := LookupBlock(app, "a", "b"); err == nil {
			t.Fatal("LookupBlock hid a failed read")
		}
		if !BlocksActor(app, "a", "b") || !EitherBlocks(app, "a", "b") {
			t.Fatal("a check that could not run counts as not blocked")
		}
	})

	t.Run("empty ids", func(t *testing.T) {
		app := newBlocksUtilTestApp(t)
		breakBlocksLookup(t, app)
		if BlocksActor(app, "", "b") || BlocksActor(app, "a", "") {
			t.Fatal("an empty id reads as blocked")
		}
	})
}

func TestInsertIntoFeedFailsClosedWhenBlockLookupFails(t *testing.T) {
	app := newBlocksUtilTestApp(t)
	breakBlocksLookup(t, app)

	record, err := InsertIntoFeed(app, "follower", "author", "item", TrailFeed)
	if err != nil || record != nil {
		t.Fatalf("InsertIntoFeed = %v, %v; want no record and no error", record, err)
	}
	if n := countFeedRows(t, app, "follower", "item"); n != 0 {
		t.Fatalf("feed rows = %d, want none", n)
	}

	// An author's own items never depend on the lookup.
	record, err = InsertIntoFeed(app, "author", "author", "item", TrailFeed)
	if err != nil || record == nil {
		t.Fatalf("own item = %v, %v; want a record", record, err)
	}
}
