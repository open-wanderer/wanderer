package suspension

import (
	"pocketbase/util"

	"github.com/pocketbase/pocketbase/core"
)

// RedactedActor returns a copy of an actor that shows nothing but its handle:
// name, bio and picture are blank and the custom field suspended is true. The
// copy is for a response only and is never saved.
func RedactedActor(actor *core.Record) *core.Record {
	redacted := actor.Clone()
	redactInPlace(redacted)
	return redacted
}

// EnrichActor blanks name, bio and picture of a hidden actor in every response
// that carries it, also when it is reached through an expand. It changes the
// record of the response only, and superusers get the stored values so that
// saving what the dashboard shows never writes the blanks.
func EnrichActor() func(e *core.RecordEnrichEvent) error {
	return func(e *core.RecordEnrichEvent) error {
		if e.RequestInfo != nil && e.RequestInfo.HasSuperuserAuth() {
			return e.Next()
		}
		if util.ActorHidden(e.Record) {
			redactInPlace(e.Record)
		}
		return e.Next()
	}
}

func redactInPlace(record *core.Record) {
	record.WithCustomData(true)
	if handle := record.GetString("preferred_username"); handle != "" {
		record.Set("username", handle)
	}
	record.Set("summary", "")
	record.Set("icon", "")
	record.Set("suspended", true)
}

// EnrichAnonymousUser takes avatar and bio from the public view of a suspended
// user. The user name is the handle and stays.
func EnrichAnonymousUser() func(e *core.RecordEnrichEvent) error {
	return func(e *core.RecordEnrichEvent) error {
		if e.RequestInfo != nil && e.RequestInfo.HasSuperuserAuth() {
			return e.Next()
		}
		suspended, err := util.UserSuspended(e.App, e.Record.Id)
		if err != nil {
			return err
		}
		if suspended {
			e.Record.Set("avatar", "")
			e.Record.Set("bio", "")
		}
		return e.Next()
	}
}
