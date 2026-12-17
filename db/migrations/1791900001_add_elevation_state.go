package migrations

import (
	"github.com/pocketbase/pocketbase/core"
	m "github.com/pocketbase/pocketbase/migrations"
)

// elevation_dem: the stored gain and loss come from terrain heights, and the
// stored track carries them unless it was rebuilt from the file, which keeps the
// flag. file_has_elevation: the stored gpx has heights of its own. Both are
// visible so clients can pick the elevation action from the record itself; the
// request hook discards client-sent values. Existing rows need no backfill
// because false/false means "never corrected". Fields are added only when
// missing, so the release and -app images upgrade through the same migration.
func init() {
	m.Register(addElevationState1791900001, removeElevationState1791900001)
}

func addElevationState1791900001(app core.App) error {
	for _, name := range []string{"trails", "summit_logs"} {
		collection, err := app.FindCollectionByNameOrId(name)
		if err != nil {
			return err
		}
		changed := false
		if collection.Fields.GetByName("elevation_dem") == nil {
			collection.Fields.Add(&core.BoolField{Name: "elevation_dem"})
			changed = true
		}
		if collection.Fields.GetByName("file_has_elevation") == nil {
			collection.Fields.Add(&core.BoolField{Name: "file_has_elevation"})
			changed = true
		}
		if !changed {
			continue
		}
		if err := app.Save(collection); err != nil {
			return err
		}
	}
	return nil
}

func removeElevationState1791900001(app core.App) error {
	for _, name := range []string{"trails", "summit_logs"} {
		collection, err := app.FindCollectionByNameOrId(name)
		if err != nil {
			return err
		}
		changed := false
		for _, field := range []string{"elevation_dem", "file_has_elevation"} {
			if collection.Fields.GetByName(field) != nil {
				collection.Fields.RemoveByName(field)
				changed = true
			}
		}
		if !changed {
			continue
		}
		if err := app.Save(collection); err != nil {
			return err
		}
	}
	return nil
}
