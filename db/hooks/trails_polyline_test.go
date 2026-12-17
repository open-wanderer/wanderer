package hooks

import (
	"testing"

	"github.com/pocketbase/pocketbase/core"
	pbtests "github.com/pocketbase/pocketbase/tests"
	"pocketbase/services/gpxfile"
)

func newPolylineTrailsApp(t *testing.T) *pbtests.TestApp {
	t.Helper()
	app, err := pbtests.NewTestApp(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(app.Cleanup)

	trails := core.NewBaseCollection("trails")
	trails.Fields.Add(
		&core.TextField{Name: "name"},
		&core.FileField{Name: "gpx", MaxSelect: 1, MaxSize: 10 << 20},
	)
	if err := app.Save(trails); err != nil {
		t.Fatal(err)
	}
	return app
}

func TestShouldSavePolyline(t *testing.T) {
	app := newPolylineTrailsApp(t)
	collection, err := app.FindCollectionByNameOrId("trails")
	if err != nil {
		t.Fatal(err)
	}

	stored := func(t *testing.T) *core.Record {
		t.Helper()
		record := core.NewRecord(collection)
		record.Set("name", "t")
		record.Set("gpx", "stored.gpx")
		if err := app.SaveNoValidate(record); err != nil {
			t.Fatal(err)
		}
		reloaded, err := app.FindRecordById("trails", record.Id)
		if err != nil {
			t.Fatal(err)
		}
		return reloaded
	}

	t.Run("create unmarked", func(t *testing.T) {
		if !shouldSavePolyline(core.NewRecord(collection), true) {
			t.Fatal("an unmarked create must recompute")
		}
	})
	t.Run("create marked", func(t *testing.T) {
		record := core.NewRecord(collection)
		gpxfile.MarkDerived(record)
		if shouldSavePolyline(record, true) {
			t.Fatal("a marked create already carries the request's geometry")
		}
	})
	t.Run("update with unchanged gpx", func(t *testing.T) {
		if shouldSavePolyline(stored(t), false) {
			t.Fatal("nothing to recompute when the gpx did not change")
		}
	})
	t.Run("update with changed gpx unmarked", func(t *testing.T) {
		record := stored(t)
		record.Set("gpx", "")
		if !shouldSavePolyline(record, false) {
			t.Fatal("a changed gpx without a request derivation must recompute")
		}
	})
	t.Run("update with changed gpx marked", func(t *testing.T) {
		record := stored(t)
		record.Set("gpx", "")
		gpxfile.MarkDerived(record)
		if shouldSavePolyline(record, false) {
			t.Fatal("a marked update already carries the request's geometry")
		}
	})
}
