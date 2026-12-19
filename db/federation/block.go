package federation

import (
	"database/sql"
	"errors"
	"fmt"
	"net/url"
	"strings"
	"unicode/utf8"

	"pocketbase/util"

	pub "github.com/go-ap/activitypub"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/security"
)

// ErrInboxBusy tells that an incoming activity was not taken because its
// sender or all senders together reached a limit. It is answered with 429, so
// the sending server delivers it again later.
var ErrInboxBusy = errors.New("inbox busy")

// NewBlockActivityIRI returns the id of a Block by the actor with the given
// address. The id is not dereferenceable; it only lets the Undo name its Block.
func NewBlockActivityIRI(blockerIRI string) string {
	return blockerIRI + "#blocks/" + security.RandomString(15)
}

// blockParties returns the local blocker and the remote blocked actor of a
// block that has to be told to another server, or nil, nil when it has not:
// the block carries no Block id, the blocked actor is local or an instance
// actor, it has no inbox, or one of the two actors is gone.
func blockParties(app core.App, block *core.Record) (blocker, blocked *core.Record, err error) {
	if block.GetString("activity_iri") == "" {
		return nil, nil, nil
	}
	find := func(id string) (*core.Record, error) {
		actor, err := app.FindRecordById("activitypub_actors", id)
		if errors.Is(err, sql.ErrNoRows) {
			return nil, nil
		}
		return actor, err
	}
	if blocker, err = find(block.GetString("blocker")); err != nil || blocker == nil {
		return nil, nil, err
	}
	if blocked, err = find(block.GetString("blocked")); err != nil || blocked == nil {
		return nil, nil, err
	}
	if !blocker.GetBool("is_local") || util.IsInstanceActor(blocker) ||
		blocked.GetBool("is_local") || util.IsInstanceActor(blocked) || blocked.GetString("inbox") == "" {
		return nil, nil, nil
	}
	return blocker, blocked, nil
}

// blockActivity builds the Block of a block row. Its audience is set by hand
// and delivered to the one inbox the caller names; the recipient helpers of
// the activity library drop the audience of a Block.
func blockActivity(blocker, blocked *core.Record, id string) *pub.Activity {
	block := pub.ActivityNew(pub.IRI(id), pub.BlockType, pub.IRI(blocked.GetString("iri")))
	block.Actor = pub.IRI(blocker.GetString("iri"))
	block.To = pub.ItemCollection{pub.IRI(blocked.GetString("iri"))}
	return block
}

// SendBlock tells the server of a remote blocked user about a block, once it
// has committed. Nothing is sent for a block without a stored Block id or
// whose blocked actor is local, an instance actor or has no inbox. The Block is
// neither stored nor logged.
func SendBlock(app core.App, block *core.Record) error {
	blocker, blocked, err := blockParties(app, block)
	if err != nil || blocker == nil {
		return err
	}
	activity := blockActivity(blocker, blocked, block.GetString("activity_iri"))
	return PostActivityQuietly(app, blocker, activity, []string{blocked.GetString("inbox")}, nil)
}

// SendUndoBlock takes back the Block of a block that was deleted. Its id is the
// id of the Block followed by /undo and it embeds the Block. The same blocks as
// for SendBlock qualify, so a block from before Blocks were sent sends nothing.
func SendUndoBlock(app core.App, block *core.Record) error {
	blocker, blocked, err := blockParties(app, block)
	if err != nil || blocker == nil {
		return err
	}
	id := block.GetString("activity_iri")
	undo := pub.UndoNew(pub.IRI(id+"/undo"), blockActivity(blocker, blocked, id))
	undo.Actor = pub.IRI(blocker.GetString("iri"))
	undo.To = pub.ItemCollection{pub.IRI(blocked.GetString("iri"))}
	return PostActivityQuietly(app, blocker, undo, []string{blocked.GetString("inbox")}, nil)
}

// maxStoredBlockIRILength is the limit of blocks.activity_iri.
const maxStoredBlockIRILength = 2000

// ProcessBlockActivity stores a block of a local user by a remote one and
// severs what connects them: the follows in both directions and the shares.
// The blocked user still sees the blocker's public content and is told
// nothing, neither by an Undo of the follows nor by a Reject. A Block from a
// local or an instance actor is ignored; one that is not the sender's own, or
// whose object is not the receiving local user, is refused, and one past the
// limits is answered with ErrInboxBusy.
func ProcessBlockActivity(app core.App, actor, recipient *core.Record, activity pub.Activity) error {
	if actor == nil || actor.GetBool("is_local") || util.IsInstanceActor(actor) {
		return nil
	}
	if activity.Actor == nil || activity.Actor.GetID().String() != actor.GetString("iri") {
		return fmt.Errorf("block actor does not match its sender")
	}
	if recipient == nil || !recipient.GetBool("is_local") || util.IsInstanceActor(recipient) ||
		activity.Object == nil || activity.Object.GetID().String() != recipient.GetString("iri") {
		return fmt.Errorf("block object is not the receiving user")
	}
	if err := checkBlockRateLimit(actor.GetString("iri")); err != nil {
		return err
	}

	// The id is only useful to a later Undo, so one that this sender could not
	// have minted or that does not fit is left out.
	activityIRI := activity.GetID().String()
	if !sameHost(activityIRI, actor.GetString("iri")) || utf8.RuneCountInString(activityIRI) > maxStoredBlockIRILength {
		activityIRI = ""
	}

	collection, err := app.FindCollectionByNameOrId("blocks")
	if err != nil {
		return err
	}
	return app.RunInTransaction(func(txApp core.App) error {
		row, err := txApp.FindFirstRecordByFilter("blocks", "blocker = {:blocker} && blocked = {:blocked}",
			dbx.Params{"blocker": actor.Id, "blocked": recipient.Id})
		if errors.Is(err, sql.ErrNoRows) {
			row = core.NewRecord(collection)
			row.Set("blocker", actor.Id)
			row.Set("blocked", recipient.Id)
		} else if err != nil {
			return err
		}
		row.Set("activity_iri", activityIRI)
		if err := txApp.Save(row); err != nil {
			return err
		}
		return util.ApplyBlockSideEffects(txApp, actor.Id, recipient.Id)
	})
}

// checkBlockRateLimit counts a Block against its sending server's limit and
// the limit of all servers together.
func checkBlockRateLimit(senderIRI string) error {
	parsed, err := url.Parse(senderIRI)
	if err != nil || parsed.Host == "" {
		return fmt.Errorf("block sender has no host")
	}
	host := strings.ToLower(parsed.Host)
	if util.BlockRateLimiter.CheckRateLimit(host, host) != nil ||
		util.BlockTotalRateLimiter.CheckRateLimit(util.TotalRateLimitKey, util.TotalRateLimitKey) != nil {
		return ErrInboxBusy
	}
	return nil
}

// undoBlockByIRI removes the block that a remote user created with the Block
// whose id is named.
func undoBlockByIRI(app core.App, actor *core.Record, iri string, superseded func() bool) error {
	row, err := app.FindFirstRecordByFilter("blocks", "activity_iri = {:iri} && blocker = {:blocker}",
		dbx.Params{"iri": iri, "blocker": actor.Id})
	if err != nil {
		return err
	}
	return removeUndoneRecord(app, row, superseded)
}

// undoBlock removes the block a remote user created for a local user. The row is
// found by the two actors and kept when it holds a newer Block than the one
// the Undo names.
func undoBlock(app core.App, actor *core.Record, activity pub.Activity, superseded func() bool) error {
	if actor.GetBool("is_local") {
		return nil
	}
	block, ok := activity.Object.(*pub.Activity)
	if !ok || block == nil || block.Object == nil {
		return fmt.Errorf("undo object must be a block activity")
	}
	if block.Actor != nil && block.Actor.GetID().String() != actor.GetString("iri") {
		return fmt.Errorf("undo of a block that is not the sender's")
	}
	blocked, err := app.FindFirstRecordByData("activitypub_actors", "iri", block.Object.GetID().String())
	if err != nil {
		return err
	}
	row, err := app.FindFirstRecordByFilter("blocks", "blocker = {:blocker} && blocked = {:blocked}",
		dbx.Params{"blocker": actor.Id, "blocked": blocked.Id})
	if err != nil {
		return err
	}
	// A late Undo of an earlier Block must not lift the block a newer Block
	// made. Without an id on either side the pair decides.
	if id, current := block.GetID().String(), row.GetString("activity_iri"); id != "" && current != "" && id != current {
		return nil
	}
	return removeUndoneRecord(app, row, superseded)
}
