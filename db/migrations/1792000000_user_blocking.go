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

// The viewer's blocked actors do not contain the actor in FIELD. The leading
// terms let anonymous viewers and viewers without blocks skip the comparison;
// without the anonymous term an empty auth id would match an empty value.
func notBlocked1792000000(field string) string {
	return `@request.auth.id = "" || ` + blockedActors1792000000 + ` = "" || ` + blockedActors1792000000 + ` !~ ` + field
}

// revealed lets a request opt one author out of the filter: show_blocked
// carries the actor id of a blocked author and reveals that author's records
// for the request. A missing or empty parameter equals no author, and the
// viewer's other blocks stay in force.
func revealed1792000000(field string) string {
	return `@request.query.show_blocked = ` + field
}

// listClause also lets a request reveal one blocked author, see revealed.
func listClause1792000000(field string) string {
	return `(` + revealed1792000000(field) + ` || ` + notBlocked1792000000(field) + `)`
}

// viewClause only filters records reached through an expand, because a direct
// link to blocked content stays open. It honours show_blocked like listClause.
func viewClause1792000000(field string) string {
	return `(@request.context != "expand" || ` + revealed1792000000(field) + ` || ` + notBlocked1792000000(field) + `)`
}

// plainClause has no bypass: share rows are never revealed.
func plainClause1792000000(field string) string {
	return `(` + notBlocked1792000000(field) + `)`
}

// shareExpr is the rule term that grants access to the recipient of a share.
func shareExpr1792000000(share string) string {
	return share + ".actor.user ?= @request.auth.id"
}

// guardedShareExpr makes a share from a blocked author grant nothing: the
// recipient must also not block the author of the shared object. It carries no
// show_blocked bypass.
func guardedShareExpr1792000000(share, author string) string {
	return "(" + shareExpr1792000000(share) + " && (" + blockedActors1792000000 + ` = "" || ` + blockedActors1792000000 + " !~ " + author + "))"
}

// ruleEdit describes the change to one rule: the share term to guard (empty
// for none), the field holding the shared object's author, and the clause to
// append (empty for none).
type ruleEdit1792000000 struct {
	share, author string
	clause        string
}

type collectionEdit1792000000 struct {
	collection string
	list, view *ruleEdit1792000000
}

func collectionEdits1792000000() []collectionEdit1792000000 {
	// guarded edits the share term and filters on clauseField.
	guarded := func(share, shareAuthor, clauseField string, clause func(string) string) *ruleEdit1792000000 {
		return &ruleEdit1792000000{share: share, author: shareAuthor, clause: clause(clauseField)}
	}
	return []collectionEdit1792000000{
		{
			collection: "trails",
			list:       guarded("trail_share_via_trail", "author", "author", listClause1792000000),
			view:       guarded("trail_share_via_trail", "author", "author", viewClause1792000000),
		},
		{
			collection: "lists",
			list:       guarded("list_share_via_list", "author", "author", listClause1792000000),
			view:       guarded("list_share_via_list", "author", "author", viewClause1792000000),
		},
		{
			collection: "summit_logs",
			list:       guarded("trail.trail_share_via_trail", "trail.author", "author", listClause1792000000),
			view:       guarded("trail.trail_share_via_trail", "trail.author", "author", viewClause1792000000),
		},
		{
			collection: "comments",
			list:       guarded("trail.trail_share_via_trail", "trail.author", "author", listClause1792000000),
			view:       guarded("trail.trail_share_via_trail", "trail.author", "author", viewClause1792000000),
		},
		// A like is only viewable by the liker, so the view rule needs no change.
		{
			collection: "trail_like",
			list:       guarded("trail.trail_share_via_trail", "trail.author", "actor", listClause1792000000),
		},
		// Waypoints have no author actor; only the share path needs the guard.
		{
			collection: "waypoints",
			list:       &ruleEdit1792000000{share: "trail.trail_share_via_trail", author: "trail.author"},
			view:       &ruleEdit1792000000{share: "trail.trail_share_via_trail", author: "trail.author"},
		},
		// The feed view has no view rule and its actor column is the item author.
		{
			collection: "profile_feed",
			list:       &ruleEdit1792000000{clause: listClause1792000000("actor")},
		},
		{
			collection: "trail_share",
			list:       &ruleEdit1792000000{clause: plainClause1792000000("trail.author")},
			view:       &ruleEdit1792000000{clause: plainClause1792000000("trail.author")},
		},
		{
			collection: "list_share",
			list:       &ruleEdit1792000000{clause: plainClause1792000000("list.author")},
			view:       &ruleEdit1792000000{clause: plainClause1792000000("list.author")},
		},
	}
}

// applyRule composes the edit onto whatever the live rule says, so the
// migration does not depend on the exact text earlier migrations left behind.
// A nil rule stays superuser-only and an already edited rule is left alone.
func applyRule1792000000(app core.App, collection string, rule *string, edit *ruleEdit1792000000) *string {
	if rule == nil || edit == nil || strings.Contains(*rule, "user_blocked_actors") {
		return rule
	}
	text := *rule
	if edit.share != "" {
		plain := shareExpr1792000000(edit.share)
		if strings.Contains(text, plain) {
			text = strings.ReplaceAll(text, plain, guardedShareExpr1792000000(edit.share, edit.author))
		} else {
			app.Logger().Warn("block migration: share term not found in rule", "collection", collection)
		}
	}
	switch {
	case edit.clause == "":
	case text == "":
		text = edit.clause
	default:
		text = "(" + text + ") && " + edit.clause
	}
	return types.Pointer(text)
}

// revertRule undoes applyRule. A rule that no longer has the shape applyRule
// produces is left as it is.
func revertRule1792000000(rule *string, edit *ruleEdit1792000000) *string {
	if rule == nil || edit == nil {
		return rule
	}
	text := *rule
	if edit.clause != "" {
		suffix := ") && " + edit.clause
		switch {
		case text == edit.clause:
			text = ""
		case strings.HasPrefix(text, "(") && strings.HasSuffix(text, suffix):
			text = strings.TrimPrefix(strings.TrimSuffix(text, suffix), "(")
		default:
			return rule
		}
	}
	if edit.share != "" {
		text = strings.ReplaceAll(text, guardedShareExpr1792000000(edit.share, edit.author), shareExpr1792000000(edit.share))
	}
	return types.Pointer(text)
}

func upUserBlocking1792000000(app core.App) error {
	if err := createBlocks1792000000(app); err != nil {
		return err
	}
	if err := createUserBlockedActors1792000000(app); err != nil {
		return err
	}
	for _, edit := range collectionEdits1792000000() {
		collection, err := app.FindCollectionByNameOrId(edit.collection)
		if err != nil {
			return err
		}
		collection.ListRule = applyRule1792000000(app, edit.collection, collection.ListRule, edit.list)
		collection.ViewRule = applyRule1792000000(app, edit.collection, collection.ViewRule, edit.view)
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
	for _, edit := range collectionEdits1792000000() {
		collection, err := app.FindCollectionByNameOrId(edit.collection)
		if err != nil {
			continue
		}
		collection.ListRule = revertRule1792000000(collection.ListRule, edit.list)
		collection.ViewRule = revertRule1792000000(collection.ViewRule, edit.view)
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
