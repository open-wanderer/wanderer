package trackfile

import (
	"testing"

	"github.com/pocketbase/pocketbase/tools/filesystem"

	"pocketbase/gpx"
)

// PauseAfter exposes pauseAfter to the external test package.
var PauseAfter = pauseAfter

// StubNewTrackFile replaces the track encoder of Write for one test.
func StubNewTrackFile(t testing.TB, f func(*gpx.Result) (*filesystem.File, error)) {
	t.Helper()
	old := newTrackFile
	newTrackFile = f
	t.Cleanup(func() { newTrackFile = old })
}
