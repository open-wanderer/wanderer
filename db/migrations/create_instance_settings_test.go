package migrations

import (
	"testing"

	"github.com/pocketbase/pocketbase/core"
)

func TestInstanceSettingsHoldsOneValidatedRecord(t *testing.T) {
	app := core.NewBaseApp(core.BaseAppConfig{DataDir: t.TempDir()})
	if err := app.Bootstrap(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = app.ResetBootstrapState() })
	if err := createInstanceSettings(app); err != nil {
		t.Fatal(err)
	}

	record, err := app.FindRecordById("instance_settings", instanceSettingsID)
	if err != nil {
		t.Fatal(err)
	}
	if err := app.Save(core.NewRecord(record.Collection())); err == nil {
		t.Error("a second record was accepted")
	}
	other := core.NewRecord(record.Collection())
	other.Id = "abcdefghijklmno"
	if err := app.Save(other); err == nil {
		t.Error("a record with another id was accepted")
	}

	for link, valid := range map[string]bool{
		"":                          true,
		"https://example.org/legal": true,
		"mailto:admin@example.org":  true,
		"javascript:alert(1)":       false,
		"example.org/legal":         false,
		"https://example.org/a b":   false,
	} {
		record.Set("imprint_url", link)
		if err := app.Save(record); (err == nil) != valid {
			t.Errorf("link %q: valid = %v, error = %v", link, valid, err)
		}
	}
}
