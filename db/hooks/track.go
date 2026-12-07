package hooks

import (
	"github.com/pocketbase/pocketbase/core"

	"pocketbase/services/trackfile"
)

// TrackHandler writes, replaces or clears the stored track before the save. A
// failed or oversized track never fails the save.
func TrackHandler() func(e *core.RecordEvent) error {
	return func(e *core.RecordEvent) error {
		trackfile.Apply(e.App, e.Record)
		return e.Next()
	}
}

// BindTrackHooks binds TrackHandler as a model hook, so API saves, federation
// ingest, remote sync, trail merge and the importer share one writer (D-02). It
// must run after the request hook's stash, which a model hook always does.
func BindTrackHooks(app core.App) {
	app.OnRecordCreate("trails", "summit_logs").BindFunc(TrackHandler())
	app.OnRecordUpdate("trails", "summit_logs").BindFunc(TrackHandler())
}
