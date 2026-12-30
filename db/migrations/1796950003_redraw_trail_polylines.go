package migrations

import (
	"github.com/pocketbase/pocketbase/core"
	m "github.com/pocketbase/pocketbase/migrations"
)

// The startup backfill draws a cleared polyline again from the trail's GPX.
func init() {
	m.Register(redrawTrailPolylines1796950003, nil)
}

func redrawTrailPolylines1796950003(app core.App) error {
	_, err := app.DB().NewQuery("UPDATE trails SET polyline = '' WHERE gpx != ''").Execute()
	return err
}
