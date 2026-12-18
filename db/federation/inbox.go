package federation

import (
	"database/sql"
	"errors"
	"fmt"
	"time"

	"pocketbase/util"

	pub "github.com/go-ap/activitypub"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// ProcessInboxActivity dispatches an activity after its sender has been
// authenticated by the HTTP inbox or by the local delivery binding.
func ProcessInboxActivity(app core.App, actor, recipient *core.Record, activity pub.Activity) error {
	return ProcessReceivedInboxActivity(app, actor, recipient, activity, time.Now())
}

// ProcessReceivedInboxActivity dispatches a delivery using the time it reached
// the inbox, before any wait for the sender's key.
func ProcessReceivedInboxActivity(app core.App, actor, recipient *core.Record, activity pub.Activity, received time.Time) error {
	hiddenSender, hiddenRecipient, err := currentSuspension(app, actor, recipient)
	if err != nil {
		return err
	}
	if droppedWhileSuspended(hiddenSender, hiddenRecipient, activity) {
		return nil
	}
	if actor != nil && !actor.GetBool("is_local") {
		return processOrderedInboxActivity(app, actor, recipient, activity, received)
	}
	return dispatchInboxActivity(app, actor, recipient, activity)
}

// currentSuspension loads the stored rows of the sender and the recipient. The
// sender that verified the signature may have been read before it was
// suspended, and a delivery that waited for the sender's key can be older still.
func currentSuspension(app core.App, actor, recipient *core.Record) (*core.Record, *core.Record, error) {
	current := func(record *core.Record) (*core.Record, error) {
		if record == nil || record.Id == "" {
			return record, nil
		}
		stored, err := app.FindRecordById("activitypub_actors", record.Id)
		if errors.Is(err, sql.ErrNoRows) {
			return record, nil
		}
		return stored, err
	}
	sender, err := current(actor)
	if err != nil {
		return nil, nil, err
	}
	target, err := current(recipient)
	if err != nil {
		return nil, nil, err
	}
	return sender, target, nil
}

// droppedWhileSuspended tells whether a delivery is dropped without a trace,
// answered like any other so that nothing tells the sender. A suspended sender
// can only withdraw what it sent and update its own account; a suspended local
// recipient takes nothing new from other servers either. Dropping the message
// is all: no follow is rejected or removed, no Accept is sent, and what the
// sender did before stays as it is.
func droppedWhileSuspended(actor, recipient *core.Record, activity pub.Activity) bool {
	switch activity.Type {
	case pub.DeleteType, pub.UndoType:
		return false
	}
	if util.ActorHidden(actor) {
		return !updatesSender(actor, activity)
	}
	// A suspended account can still be blocked: the block is held for the
	// moment it returns.
	if activity.Type == pub.UpdateType || activity.Type == pub.BlockType || actor == nil || actor.GetBool("is_local") {
		return false
	}
	return recipient != nil && recipient.GetBool("is_local") && !util.IsInstanceActor(recipient) && util.ActorHidden(recipient)
}

// dispatchInboxActivity answers a locked object like any accepted message, so
// the sender neither retries nor learns that it was removed.
func dispatchInboxActivity(app core.App, actor, recipient *core.Record, activity pub.Activity) error {
	if err := routeInboxActivity(app, actor, recipient, activity); err != nil && !errors.Is(err, util.ErrTombstoned) {
		return err
	}
	return nil
}

func routeInboxActivity(app core.App, actor, recipient *core.Record, activity pub.Activity) error {
	switch activity.Type {
	case pub.FollowType:
		return ProcessFollowActivity(app, actor, activity)
	case pub.AcceptType:
		return ProcessAcceptActivity(app, actor, activity)
	case pub.UndoType:
		return ProcessUndoActivity(app, actor, activity)
	case pub.UpdateType, pub.CreateType:
		return ProcessCreateOrUpdateActivity(app, actor, recipient, activity)
	case pub.DeleteType:
		return ProcessDeleteActivity(app, actor, activity)
	case pub.AnnounceType:
		return ProcessAnnounceActivity(app, actor, activity)
	case pub.LikeType:
		return ProcessLikeActivity(app, actor, activity)
	case pub.FlagType:
		return ProcessFlagActivity(app, actor, recipient, activity)
	case pub.BlockType:
		return ProcessBlockActivity(app, actor, recipient, activity)
	}
	return nil
}

func deliverLocalActivity(app core.App, sender *core.Record, inbox string, body []byte) (bool, error) {
	recipient, err := app.FindFirstRecordByFilter("activitypub_actors", "is_local=true && inbox={:inbox}", dbx.Params{"inbox": inbox})
	if err != nil {
		return false, nil
	}
	// A caller-supplied actor object cannot establish local sender identity.
	stored, err := app.FindRecordById("activitypub_actors", sender.Id)
	if err != nil || !stored.GetBool("is_local") || stored.GetString("iri") != sender.GetString("iri") || stored.GetString("private_key") != sender.GetString("private_key") {
		return true, fmt.Errorf("local delivery sender is not bound to a local account")
	}
	activity, err := UnmarshalInboxActivity(body)
	if err != nil {
		return true, err
	}
	if activity.Actor == nil || activity.Actor.GetID().String() != stored.GetString("iri") {
		return true, fmt.Errorf("local delivery actor does not match its sender")
	}
	return true, ProcessInboxActivity(app, stored, recipient, activity)
}
