package importer_test

import (
	"os"
	"testing"
)

func TestMain(m *testing.M) {
	// No test may reach a real Valhalla; DEM tests point VALHALLA_URL at a fake.
	os.Setenv("VALHALLA_URL", "")
	os.Setenv("PUBLIC_VALHALLA_URL", "")
	os.Exit(m.Run())
}
