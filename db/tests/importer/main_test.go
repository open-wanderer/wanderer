package importer_test

import (
	"os"
	"testing"

	"pocketbase/tests/testschema"
)

func TestMain(m *testing.M) {
	// No test may reach a real Valhalla; DEM tests point VALHALLA_URL at a fake.
	os.Setenv("VALHALLA_URL", "")
	code := m.Run()
	testschema.RemoveSnapshot()
	os.Exit(code)
}
