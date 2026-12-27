package main

import (
	"os"
	"path/filepath"
	"slices"
	"testing"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"
)

func TestUpgradeRedrawsTrailPolylines(t *testing.T) {
	app := newRealSchemaApp(t)
	content, err := os.ReadFile(filepath.Join("..", "fixtures", "gpx-corpus", "19-descent-out-and-back", "input.gpx"))
	if err != nil {
		t.Fatal(err)
	}
	collection, err := app.FindCollectionByNameOrId("trails")
	if err != nil {
		t.Fatal(err)
	}
	const oldUpdated = "2020-01-02 03:04:05.000Z"
	save := func(withGPX bool) string {
		t.Helper()
		record := core.NewRecord(collection)
		record.Set("name", "Trail")
		if withGPX {
			file, err := filesystem.NewFileFromBytes(content, "track.gpx")
			if err != nil {
				t.Fatal(err)
			}
			record.Set("gpx", file)
		}
		if err := app.SaveNoValidate(record); err != nil {
			t.Fatal(err)
		}
		if _, err := app.DB().NewQuery("UPDATE trails SET polyline = 'old line', updated = {:updated} WHERE id = {:id}").
			Bind(dbx.Params{"updated": oldUpdated, "id": record.Id}).Execute(); err != nil {
			t.Fatal(err)
		}
		return record.Id
	}
	drawn, noGPX := save(true), save(false)

	const file = "1796950003_redraw_trail_polylines.go"
	i := slices.IndexFunc(core.AppMigrations.Items(), func(m *core.Migration) bool { return m.File == file })
	if i < 0 {
		t.Fatalf("%s is not registered", file)
	}
	if err := app.RunInTransaction(core.AppMigrations.Item(i).Up); err != nil {
		t.Fatal(err)
	}
	if got := backfillPolylines(app); !slices.Equal(got, []string{drawn}) {
		t.Fatalf("backfilled %v, want only %s", got, drawn)
	}

	for id, keepsLine := range map[string]bool{drawn: false, noGPX: true} {
		record, err := app.FindRecordById("trails", id)
		if err != nil {
			t.Fatal(err)
		}
		line := record.GetString("polyline")
		if line == "" || (line == "old line") != keepsLine {
			t.Errorf("trail %s: polyline %q, keeps its old line = %v", id, line, keepsLine)
		}
		if got := record.GetString("updated"); got != oldUpdated {
			t.Errorf("trail %s: updated changed to %q", id, got)
		}
	}
}
