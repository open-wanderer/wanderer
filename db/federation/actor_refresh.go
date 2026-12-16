package federation

import (
	"context"
	"database/sql"
	"errors"
	"hash/fnv"
	"sync"
	"time"

	"pocketbase/util"

	pub "github.com/go-ap/activitypub"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// actorUpdateTimeout bounds the fetch of an account's document that an
// incoming Update triggers.
const actorUpdateTimeout = 10 * time.Second

// actorRefreshLocks serialises refreshes of one account, so that of two
// documents fetched one after the other the later one is also saved last. A
// stripe is shared by unrelated accounts, which only makes them wait.
var actorRefreshLocks [64]sync.Mutex

func actorRefreshLock(iri string) *sync.Mutex {
	hash := fnv.New32a()
	hash.Write([]byte(iri))
	return &actorRefreshLocks[hash.Sum32()%uint32(len(actorRefreshLocks))]
}

// RefreshActor fetches the document of a stored or unknown remote account
// from its own address, whether or not the cached one is still fresh, and
// saves it the way every other fetch does.
func RefreshActor(app core.App, ctx context.Context, iri string) (*core.Record, error) {
	lock := actorRefreshLock(iri)
	lock.Lock()
	defer lock.Unlock()

	actor, err := app.FindFirstRecordByFilter("activitypub_actors", "iri={:iri}", dbx.Params{"iri": iri})
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return nil, err
	}
	if actor != nil && !actor.GetBool("is_local") {
		// Only this copy forgets when it was fetched, so a document that can't
		// be read leaves the stored row as it is.
		actor.Set("last_fetched", time.Time{})
		return assembleActor(app, ctx, actor, false)
	}
	return GetActorByIRI(app, ctx, iri, false)
}

// isAccountType tells the object types an actor document can have.
func isAccountType(t pub.ActivityVocabularyType) bool {
	switch t {
	case pub.PersonType, pub.ApplicationType, pub.GroupType, pub.OrganizationType, pub.ServiceType:
		return true
	}
	return false
}

// concernsAccount tells whether the object of an Update is an account, which
// the Update of a trail, a list or a comment is not. A bare address of another
// software's account only shows as one when this server stores that account.
func concernsAccount(app core.App, activity pub.Activity) bool {
	if pub.IsNil(activity.Object) {
		return false
	}
	if isAccountType(activity.Object.GetType()) {
		return true
	}
	iri := activity.Object.GetID().String()
	switch util.ObjectKindFromIRI(iri) {
	case util.ObjectKindActor:
		return true
	case util.ObjectKindUnknown:
		if pub.IsIRI(activity.Object) {
			_, err := app.FindFirstRecordByData("activitypub_actors", "iri", iri)
			return err == nil
		}
	}
	return false
}

// updatesSender tells whether an Update is about the account that sent it.
func updatesSender(actor *core.Record, activity pub.Activity) bool {
	return activity.Type == pub.UpdateType && !pub.IsNil(activity.Object) &&
		actor != nil && actor.GetString("iri") != "" &&
		activity.Object.GetID().String() == actor.GetString("iri")
}

// processActorUpdate handles an Update whose object is an account. An account
// speaks only for itself: when the object is the sender, whose address the
// signature was verified for, the sender's own document is fetched again and
// applied, and nothing in the message is taken over. An Update about any other
// account is dropped without a request.
//
// The message only says that something changed. Whatever it embeds is not
// read, so a message that arrives late or out of order ends in the state of
// the document.
func processActorUpdate(app core.App, actor, recipient *core.Record, activity pub.Activity) error {
	if !updatesSender(actor, activity) || actor.GetBool("is_local") {
		return nil
	}

	ctx, cancel := context.WithTimeout(context.Background(), actorUpdateTimeout)
	defer cancel()
	if recipient != nil {
		ctx = context.WithValue(ctx, "actor", "actor:"+recipient.Id)
	}
	ctx = util.WithRateLimitBucket(ctx, "actor-update:"+actor.GetString("iri"))

	if _, err := RefreshActor(app, ctx, actor.GetString("iri")); err != nil {
		forgetActorFetch(app, actor)
		return err
	}
	return nil
}

// forgetActorFetch makes the next look at an account read its document again.
// Only the time is written, so a state that changed meanwhile stays.
func forgetActorFetch(app core.App, actor *core.Record) {
	_, err := app.DB().Update("activitypub_actors", dbx.Params{"last_fetched": ""}, dbx.HashExp{"id": actor.Id}).Execute()
	if err != nil {
		app.Logger().Warn("could not mark an actor document as stale", "actor", actor.Id, "error", err)
	}
}
