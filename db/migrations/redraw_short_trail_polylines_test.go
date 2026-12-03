package migrations

import (
	"fmt"
	"testing"

	"github.com/pocketbase/pocketbase/core"
)

func TestRedrawShortTrailPolylinesClearsOnlyLinesThatChange(t *testing.T) {
	app := core.NewBaseApp(core.BaseAppConfig{DataDir: t.TempDir()})
	if err := app.Bootstrap(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = app.ResetBootstrapState() })
	collection := core.NewBaseCollection("trails")
	collection.Fields.Add(&core.TextField{Name: "name"}, &core.TextField{Name: "gpx"}, &core.TextField{Name: "polyline"}, &core.NumberField{Name: "bounding_box_diagonal"}, &core.DateField{Name: "updated"})
	if err := app.Save(collection); err != nil {
		t.Fatal(err)
	}
	if err := redrawShortTrailPolylines1791800007(app); err != nil {
		t.Fatalf("migration on an empty table: %v", err)
	}

	trails := []struct {
		name, gpx string
		diagonal  float64
		cleared   bool
	}{
		{"short", "short.gpx", 1200, true},
		{"just under 25 km", "below.gpx", 24999, true},
		{"25 km", "at.gpx", 25000, false},
		{"long", "long.gpx", 80000, false},
		{"no gpx", "", 1200, false},
	}
	var updated []string
	for i, trail := range trails {
		record := core.NewRecord(collection)
		record.Id = fmt.Sprintf("%015d", i+1)
		record.Set("name", trail.name)
		record.Set("gpx", trail.gpx)
		record.Set("polyline", "old line")
		record.Set("bounding_box_diagonal", trail.diagonal)
		record.Set("updated", "2020-01-02 03:04:05.000Z")
		if err := app.SaveNoValidate(record); err != nil {
			t.Fatal(err)
		}
		updated = append(updated, record.GetString("updated"))
	}

	hooks := 0
	app.OnRecordAfterUpdateSuccess().BindFunc(func(e *core.RecordEvent) error {
		hooks++
		return e.Next()
	})
	if err := redrawShortTrailPolylines1791800007(app); err != nil {
		t.Fatal(err)
	}
	if hooks != 0 {
		t.Fatalf("migration fired %d record update hooks", hooks)
	}

	var wantBackfill []string
	for i, trail := range trails {
		stored, err := app.FindRecordById("trails", fmt.Sprintf("%015d", i+1))
		if err != nil {
			t.Fatal(err)
		}
		want := "old line"
		if trail.cleared {
			want = ""
			wantBackfill = append(wantBackfill, stored.Id)
		}
		if got := stored.GetString("polyline"); got != want {
			t.Fatalf("%s: polyline %q, want %q", trail.name, got, want)
		}
		if stored.GetString("name") != trail.name || stored.GetString("gpx") != trail.gpx || stored.GetFloat("bounding_box_diagonal") != trail.diagonal || stored.GetString("updated") != updated[i] {
			t.Fatalf("%s: migration changed a column other than polyline", trail.name)
		}
	}

	var backfill []string
	if err := app.DB().NewQuery("SELECT id FROM trails WHERE (polyline IS NULL OR polyline = '') AND gpx != '' ORDER BY id").Column(&backfill); err != nil {
		t.Fatal(err)
	}
	if fmt.Sprint(backfill) != fmt.Sprint(wantBackfill) {
		t.Fatalf("startup backfill would draw %v, want %v", backfill, wantBackfill)
	}
}
