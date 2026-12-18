package federation

import (
	"database/sql"
	"errors"

	"pocketbase/util"

	pub "github.com/go-ap/activitypub"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/security"
)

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
