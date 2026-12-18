package migrations

import (
	"github.com/pocketbase/pocketbase/core"
	m "github.com/pocketbase/pocketbase/migrations"
	"github.com/pocketbase/pocketbase/tools/types"
)

// The web frontend reads the one record with this id.
const instanceSettingsID = "instancesetting"

func init() {
	m.Register(createInstanceSettings, func(app core.App) error {
		collection, err := app.FindCollectionByNameOrId("instance_settings")
		if err != nil {
			return err
		}
		return app.Delete(collection)
	})
}

func createInstanceSettings(app core.App) error {
	collection := core.NewBaseCollection("instance_settings")
	// Everything here is shown to visitors who are not logged in. Only
	// superusers can write.
	collection.ListRule = types.Pointer("")
	collection.ViewRule = types.Pointer("")

	// Accepting a single id keeps this to one record.
	id := collection.Fields.GetByName("id").(*core.TextField)
	id.Pattern = "^" + instanceSettingsID + "$"
	id.AutogeneratePattern = instanceSettingsID

	const linkPattern = `^(https?://|mailto:)\S+$`
	collection.Fields.Add(
		&core.TextField{Name: "name", Max: 60, Help: "Replaces \"wanderer\" in the welcome headline and the domain in the about heading."},
		&core.TextField{Name: "headline", Max: 120, Help: "Replaces the whole welcome headline."},
		&core.TextField{Name: "intro", Max: 500, Help: "Replaces the text below the headline."},
		&core.EditorField{Name: "about", MaxSize: 200000, Help: "About section of the landing page. Replaces about.md. Colors and alignment are not kept."},
		&core.TextField{Name: "announcement", Max: 1000, Help: "Banner at the top of every page. Markdown links and emphasis work. Leave empty to show no banner."},
		&core.TextField{Name: "imprint_url", Max: 2000, Pattern: linkPattern, Help: "Footer link on every page. Starts with https:// or mailto:"},
		&core.TextField{Name: "privacy_url", Max: 2000, Pattern: linkPattern, Help: "Footer link on every page. Starts with https:// or mailto:"},
		&core.TextField{Name: "terms_url", Max: 2000, Pattern: linkPattern, Help: "Footer link on every page. Starts with https:// or mailto:"},
		&core.TextField{Name: "contact_url", Max: 2000, Pattern: linkPattern, Help: "Footer link on every page. Starts with https:// or mailto:"},
		&core.BoolField{Name: "hide_app_section", Help: "Removes the mobile app section from the landing page."},
		&core.BoolField{Name: "hide_hosting_note", Help: "Removes the \"Run your own\" note from the landing page."},
		&core.JSONField{Name: "translations", MaxSize: 50000, Help: "Optional texts per language, for example {\"de\": {\"headline\": \"...\", \"intro\": \"...\", \"announcement\": \"...\"}}"},
	)
	if err := app.Save(collection); err != nil {
		return err
	}
	return app.Save(core.NewRecord(collection))
}
