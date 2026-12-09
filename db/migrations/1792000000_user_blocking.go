package migrations

import (
	"strings"

	"github.com/pocketbase/pocketbase/core"
	m "github.com/pocketbase/pocketbase/migrations"
	"github.com/pocketbase/pocketbase/tools/types"
)

// A block names the actor who blocks and the actor who is blocked. Rules cannot
// afford to join the blocks of every author on a list, so each user's blocked
// actor ids are cached as one comma-joined text in user_blocked_actors, a
// collection only superusers can read. Rules reach it through the unique
// back-relation of the auth record, which PocketBase compiles to a single
// LEFT JOIN, and a user without a row reads as having no blocks. The cache is
// rebuilt from the blocks rows whenever one is created or deleted.
func init() {
	m.Register(upUserBlocking1792000000, downUserBlocking1792000000)
}

const blockedActors1792000000 = "@request.auth.user_blocked_actors_via_user.actors"

// listClause hides rows whose FIELD actor the viewer blocks. The leading terms
// let anonymous viewers, viewers without blocks and requests that ask to see
// blocked content skip the comparison; without the anonymous term an empty
// auth id would match an empty value.
func listClause1792000000(field string) string {
	return `(@request.query.show_blocked = "1" || @request.auth.id = "" || ` +
		blockedActors1792000000 + ` = "" || ` + blockedActors1792000000 + ` !~ ` + field + `)`
}

type ruleWrap1792000000 struct {
	collection string
	list       string
}

// Collections whose rules receive a block clause, with the clause per rule.
func ruleWraps1792000000() []ruleWrap1792000000 {
	return []ruleWrap1792000000{
		{collection: "trails", list: listClause1792000000("author")},
	}
}

// wrapRule composes the clause onto whatever the live rule says, so the
// migration does not depend on the exact text earlier migrations left behind.
// A nil rule stays superuser-only and an already wrapped rule is left alone.
func wrapRule1792000000(rule *string, clause string) *string {
	if rule == nil || strings.Contains(*rule, "user_blocked_actors") {
		return rule
	}
	if *rule == "" {
		return types.Pointer(clause)
	}
	return types.Pointer("(" + *rule + ") && " + clause)
}

func unwrapRule1792000000(rule *string, clause string) *string {
	if rule == nil {
		return nil
	}
	if *rule == clause {
		return types.Pointer("")
	}
	suffix := ") && " + clause
	if !strings.HasPrefix(*rule, "(") || !strings.HasSuffix(*rule, suffix) {
		return rule
	}
	return types.Pointer(strings.TrimPrefix(strings.TrimSuffix(*rule, suffix), "("))
}

func upUserBlocking1792000000(app core.App) error {
	if err := createBlocks1792000000(app); err != nil {
		return err
	}
	if err := createUserBlockedActors1792000000(app); err != nil {
		return err
	}
	for _, wrap := range ruleWraps1792000000() {
		collection, err := app.FindCollectionByNameOrId(wrap.collection)
		if err != nil {
			return err
		}
		collection.ListRule = wrapRule1792000000(collection.ListRule, wrap.list)
		if err := app.Save(collection); err != nil {
			return err
		}
	}
	return nil
}

func createBlocks1792000000(app core.App) error {
	if _, err := app.FindCollectionByNameOrId("blocks"); err == nil {
		return nil
	}
	actors, err := app.FindCollectionByNameOrId("activitypub_actors")
	if err != nil {
		return err
	}
	collection := core.NewBaseCollection("blocks")
	collection.Fields.Add(
		&core.RelationField{Name: "blocker", CollectionId: actors.Id, Required: true, CascadeDelete: true, MaxSelect: 1},
		&core.RelationField{Name: "blocked", CollectionId: actors.Id, Required: true, CascadeDelete: true, MaxSelect: 1},
		&core.AutodateField{Name: "created", OnCreate: true},
	)
	collection.AddIndex("idx_blocks_blocker_blocked", true, "`blocker`, `blocked`", "")
	collection.AddIndex("idx_blocks_blocked_blocker", false, "`blocked`, `blocker`", "")
	own := "@request.auth.id != \"\" && blocker.user = @request.auth.id"
	collection.ListRule = types.Pointer(own)
	collection.ViewRule = types.Pointer(own)
	collection.DeleteRule = types.Pointer(own)
	collection.CreateRule = types.Pointer("@request.auth.id != \"\" && @request.body.blocker.user = @request.auth.id")
	return app.Save(collection)
}

// All five rules stay nil: the cache is readable by superusers only, so no
// client filter, expand or direct read can reveal who blocks whom.
func createUserBlockedActors1792000000(app core.App) error {
	if _, err := app.FindCollectionByNameOrId("user_blocked_actors"); err == nil {
		return nil
	}
	users, err := app.FindCollectionByNameOrId("users")
	if err != nil {
		return err
	}
	collection := core.NewBaseCollection("user_blocked_actors")
	collection.Fields.Add(
		&core.RelationField{Name: "user", CollectionId: users.Id, Required: true, CascadeDelete: true, MaxSelect: 1},
		// 2000 ids of 15 characters plus separators.
		&core.TextField{Name: "actors", Max: 40000},
	)
	collection.AddIndex("idx_user_blocked_actors_user", true, "`user`", "")
	return app.Save(collection)
}

func downUserBlocking1792000000(app core.App) error {
	for _, wrap := range ruleWraps1792000000() {
		collection, err := app.FindCollectionByNameOrId(wrap.collection)
		if err != nil {
			continue
		}
		collection.ListRule = unwrapRule1792000000(collection.ListRule, wrap.list)
		if err := app.Save(collection); err != nil {
			return err
		}
	}
	for _, name := range []string{"user_blocked_actors", "blocks"} {
		collection, err := app.FindCollectionByNameOrId(name)
		if err != nil {
			continue
		}
		if err := app.Delete(collection); err != nil {
			return err
		}
	}
	return nil
}
