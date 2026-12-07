package migrations

import (
	"github.com/pocketbase/pocketbase/core"
	m "github.com/pocketbase/pocketbase/migrations"
)

// trackFileLimit1791900000 is a frozen copy of the encoder's output cap, never an
// import of pocketbase/gpx: a migration must keep meaning what it meant when it ran.
const trackFileLimit1791900000 int64 = 64 << 20

// The track is derived server-side from the gpx. It is protected so it is read
// only through the dedicated route (D-07), and track_version records the format
// version it was written in. Both fields are added only when missing, so an
// upgrade from the release and from its -app twin applies the same migration.
func init() {
	m.Register(addTrackFields1791900000, removeTrackFields1791900000)
}

func addTrackFields1791900000(app core.App) error {
	for _, name := range []string{"trails", "summit_logs"} {
		collection, err := app.FindCollectionByNameOrId(name)
		if err != nil {
			return err
		}
		changed := false
		if collection.Fields.GetByName("track") == nil {
			collection.Fields.Add(&core.FileField{
				Name:      "track",
				MaxSelect: 1,
				MaxSize:   trackFileLimit1791900000,
				Protected: true,
				MimeTypes: []string{"application/gzip"},
			})
			changed = true
		}
		if collection.Fields.GetByName("track_version") == nil {
			collection.Fields.Add(&core.NumberField{Name: "track_version", OnlyInt: true})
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

func removeTrackFields1791900000(app core.App) error {
	for _, name := range []string{"trails", "summit_logs"} {
		collection, err := app.FindCollectionByNameOrId(name)
		if err != nil {
			return err
		}
		changed := false
		for _, field := range []string{"track", "track_version"} {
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
