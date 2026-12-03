package migrations

import (
	"github.com/pocketbase/pocketbase/core"
	m "github.com/pocketbase/pocketbase/migrations"
)

// Lines used to be simplified with 50 m at any size. Below a 25 km diagonal the
// tolerance is now finer, so the startup backfill draws those lines again.
func init() {
	m.Register(redrawShortTrailPolylines1791800007, nil)
}

func redrawShortTrailPolylines1791800007(app core.App) error {
	_, err := app.DB().NewQuery("UPDATE trails SET polyline = '' WHERE gpx != '' AND bounding_box_diagonal < 25000").Execute()
	return err
}
