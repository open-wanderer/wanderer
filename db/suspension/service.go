package suspension

import (
	"errors"

	"pocketbase/moderation"
	"pocketbase/util"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/types"
)

// Outcomes of Suspend and Unsuspend. The second of each pair says that the
// account was already in the state asked for and nothing changed.
const (
	OutcomeSuspended        = "suspended"
	OutcomeAlreadySuspended = "already_suspended"
	OutcomeUnsuspended      = "unsuspended"
	OutcomeNotSuspended     = "not_suspended"
)

var (
	// ErrReportsChanged is returned when the number of open reports against
	// an account is not the one the moderator was shown. Nothing was changed;
	// the Result that comes with it holds the current number.
	ErrReportsChanged = errors.New("the number of open reports changed")
	// ErrInstanceActor is returned for the actor that stands for the server.
	ErrInstanceActor = errors.New("the instance actor can't be suspended")
)

// Result describes what Suspend or Unsuspend did.
type Result struct {
	Outcome string
	// Resolved is the number of reports Suspend closed.
	Resolved int64
	// OpenReports is the current number of open reports when
	// ErrReportsChanged is returned.
	OpenReports int64
}

// Suspend hides an actor and everything it posted and closes every open
// report against it, all in one transaction. When the actor is not suspended
// yet and the number of its open reports is not expectedReports, nothing
// changes and ErrReportsChanged is returned with the current number. Suspending
// a suspended actor keeps the first time, closes what was reported meanwhile
// and has no other effect. The suspension the actor's own server announced is
// not touched.
func Suspend(app core.App, actorID string, expectedReports int64) (*Result, error) {
	var result *Result
	err := app.RunInTransaction(func(txApp core.App) error {
		actor, err := txApp.FindRecordById("activitypub_actors", actorID)
		if err != nil {
			return err
		}
		if util.IsInstanceActor(actor) {
			return ErrInstanceActor
		}

		outcome := OutcomeAlreadySuspended
		if actor.GetDateTime("suspended_at").IsZero() {
			open, err := moderation.CountOpenForActor(txApp, actorID)
			if err != nil {
				return err
			}
			if open != expectedReports {
				result = &Result{OpenReports: open}
				return ErrReportsChanged
			}
			actor.Set("suspended_at", types.NowDateTime())
			if err := txApp.SaveNoValidate(actor); err != nil {
				return err
			}
			outcome = OutcomeSuspended
		}

		resolved, err := moderation.ResolveOpenForActor(txApp, actorID, moderation.ActionSuspended)
		if err != nil {
			return err
		}
		result = &Result{Outcome: outcome, Resolved: resolved}
		return nil
	})
	if err != nil {
		if errors.Is(err, ErrReportsChanged) && result != nil {
			return result, err
		}
		return nil, err
	}
	return result, nil
}

// Unsuspend lifts the suspension of this server and nothing else: the actor
// stays hidden while its own server holds a suspension. Closed reports stay
// closed.
func Unsuspend(app core.App, actorID string) (*Result, error) {
	var result *Result
	err := app.RunInTransaction(func(txApp core.App) error {
		actor, err := txApp.FindRecordById("activitypub_actors", actorID)
		if err != nil {
			return err
		}
		if actor.GetDateTime("suspended_at").IsZero() {
			result = &Result{Outcome: OutcomeNotSuspended}
			return nil
		}
		actor.Set("suspended_at", "")
		if err := txApp.SaveNoValidate(actor); err != nil {
			return err
		}
		result = &Result{Outcome: OutcomeUnsuspended}
		return nil
	})
	if err != nil {
		return nil, err
	}
	return result, nil
}
