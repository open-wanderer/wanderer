package permissions_test

import (
	"os"
	"testing"

	"pocketbase/tests/testschema"
)

func TestMain(m *testing.M) {
	code := m.Run()
	testschema.RemoveSnapshot()
	os.Exit(code)
}
