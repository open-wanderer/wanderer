package suspension

import (
	"pocketbase/federation"
	"pocketbase/util"

	"github.com/meilisearch/meilisearch-go"
	"github.com/pocketbase/pocketbase/core"
)

// Change is what a save of an actor did to its hidden state.
type Change struct {
	// WasHidden and Hidden tell whether either side suspended the actor
	// before and after the save.
	WasHidden, Hidden bool
	// WasSuspended and Suspended tell the same for this server's suspension
	// alone.
	WasSuspended, Suspended bool
}

// ChangeOf compares an updated actor with the state it was loaded in.
func ChangeOf(actor *core.Record) Change {
	before := actor.Original()
	return Change{
		WasHidden:    util.ActorHidden(before),
		Hidden:       util.ActorHidden(actor),
		WasSuspended: !before.GetDateTime("suspended_at").IsZero(),
		Suspended:    !actor.GetDateTime("suspended_at").IsZero(),
	}
}

// KeepConcurrentChanges makes a save of an actor write only the fields that
// were changed on the record. Whoever loaded an actor earlier and saves it
// later, such as a profile view or an edit of the user, then can't write an
// old suspension back over a newer one. It has to run before the write, so
// bind it first on OnRecordUpdate of activitypub_actors.
func KeepConcurrentChanges() func(e *core.RecordEvent) error {
	return func(e *core.RecordEvent) error {
		e.Record.IgnoreUnchangedFields(true)
		return e.Next()
	}
}

// ApplyChange is the one place that reacts to a changed hidden state of an
// actor, whoever changed it: the service, an edit in the dashboard or the
// marker of the actor's own server. A new suspension of a local actor also
// ends the live connections of its user, and every server that knows a local
// actor is sent its document again when its suspension was set or cleared. The
// reactions run after the change is committed. A failure is logged with the actor's id and never returned, so
// it can't undo or fail the change; whatever it leaves behind is caught up
// later. Bind it on OnRecordAfterUpdateSuccess of activitypub_actors.
func ApplyChange(client meilisearch.ServiceManager) func(e *core.RecordEvent) error {
	return func(e *core.RecordEvent) error {
		change := ChangeOf(e.Record)
		if change.WasHidden != change.Hidden {
			updateSearch(e.App, client, e.Record.Id, change.Hidden)
		}
		if userID := e.Record.GetString("user"); userID != "" && !change.WasSuspended && change.Suspended {
			closeConnections(e.App, userID)
		}
		if change.WasSuspended != change.Suspended {
			announce(e.App, e.Record)
		}
		return e.Next()
	}
}

// announce sends the document of a local actor to every server that knows it.
// It is the audience of an account's deletion without this server's own inboxes.
// A failure is logged and leaves the change as it is.
func announce(app core.App, actor *core.Record) {
	if !actor.GetBool("is_local") || util.IsInstanceActor(actor) {
		return
	}
	recipients, err := federation.ActorDeleteRecipients(app, actor)
	if err != nil {
		app.Logger().Error("could not collect the recipients of an account update", "actor", actor.Id, "error", err)
		return
	}
	if err := federation.CreateActorUpdateActivity(app, actor, recipients); err != nil {
		app.Logger().Error("could not announce an account update", "actor", actor.Id, "error", err)
	}
}
