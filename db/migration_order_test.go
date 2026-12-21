package main

import (
	"encoding/json"
	"maps"
	"slices"
	"testing"

	"github.com/pocketbase/pocketbase/core"
)

// collectionSchemas returns every collection as JSON without the values that
// differ between two databases of the same schema: timestamps, token secrets,
// the random field ids of views and the order of the indexes.
func collectionSchemas(t *testing.T, app core.App) map[string]string {
	t.Helper()
	collections, err := app.FindAllCollections()
	if err != nil {
		t.Fatal(err)
	}
	out := map[string]string{}
	for _, collection := range collections {
		raw, err := json.Marshal(collection)
		if err != nil {
			t.Fatal(err)
		}
		var schema map[string]any
		if err := json.Unmarshal(raw, &schema); err != nil {
			t.Fatal(err)
		}
		delete(schema, "created")
		delete(schema, "updated")
		for _, option := range schema {
			if token, ok := option.(map[string]any); ok {
				delete(token, "secret")
			}
		}
		if collection.IsView() {
			for _, field := range schema["fields"].([]any) {
				delete(field.(map[string]any), "id")
			}
		}
		indexes := slices.Clone([]string(collection.Indexes))
		slices.Sort(indexes)
		schema["indexes"] = indexes
		if raw, err = json.MarshalIndent(schema, "", " "); err != nil {
			t.Fatal(err)
		}
		out[collection.Name] = string(raw)
	}
	return out
}

// PocketBase applies every migration a database lacks, also one that sorts
// before migrations it already ran. A server that got the later ones first must
// end with the same schema.
func TestModerationMigrationsAppliedAfterLaterOnes(t *testing.T) {
	files := []string{blockMigrationFile, reportMigrationFile, moderationMigrationFile,
		suspensionMigrationFile, federatedModerationMigrationFile}
	app := newSchemaApp(t, files...)
	if _, err := app.FindCollectionByNameOrId("instance_settings"); err != nil {
		t.Fatal("the later migrations did not run first:", err)
	}
	if _, err := app.FindCollectionByNameOrId("blocks"); err == nil {
		t.Fatal("the moderation migrations ran already")
	}
	for _, migration := range core.AppMigrations.Items() {
		if !slices.Contains(files, migration.File) {
			continue
		}
		if err := app.RunInTransaction(migration.Up); err != nil {
			t.Fatal(migration.File, err)
		}
	}

	got, want := collectionSchemas(t, app), collectionSchemas(t, newRealSchemaApp(t))
	if names := slices.Sorted(maps.Keys(got)); !slices.Equal(names, slices.Sorted(maps.Keys(want))) {
		t.Errorf("collections %v, want %v", names, slices.Sorted(maps.Keys(want)))
	}
	for name, schema := range want {
		if got[name] != schema {
			t.Errorf("%s differs:\n got %s\nwant %s", name, got[name], schema)
		}
	}
}
