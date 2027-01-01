package migrations

import (
	"github.com/pocketbase/pocketbase/core"
	m "github.com/pocketbase/pocketbase/migrations"
)

// Likes and their Undos name who liked a trail that may be private, and a
// Delete whose cc lists inboxes beyond the followers collection names who
// held a copy, such as share recipients. None of them belong in the public
// listing of activitypub_activities. Nothing reads these rows back.
const hideLikeAndAddressedDeleteActivities1791800004 = `
	UPDATE activitypub_activities
	SET hidden = TRUE
	WHERE type = 'Like'
		OR (type = 'Undo' AND json_extract(object, '$.type') = 'Like')
		OR (type = 'Delete' AND json_type(cc) = 'array' AND json_array_length(cc) > 1)
`

func init() {
	m.Register(func(app core.App) error {
		_, err := app.DB().NewQuery(hideLikeAndAddressedDeleteActivities1791800004).Execute()
		return err
	}, func(app core.App) error {
		return nil
	})
}
