package main

import (
	"pocketbase/tests/testschema"
	"testing"

	"github.com/pocketbase/pocketbase/core"
)

// newRealSchemaApp builds the full schema from the migrations, skipping only
// those that configure Meilisearch.
func newRealSchemaApp(t *testing.T) *core.BaseApp {
	t.Helper()
	t.Setenv("ORIGIN", "https://example.com")
	app := testschema.NewApp(t)
	app.Settings().Logs.MaxDays = 0
	return app
}
