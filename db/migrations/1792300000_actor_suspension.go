package migrations

import (
	"strings"

	"github.com/pocketbase/pocketbase/core"
	m "github.com/pocketbase/pocketbase/migrations"
	"github.com/pocketbase/pocketbase/tools/types"
)

// An actor can be suspended by this server's moderators (suspended_at) and by
// the server it lives on (origin_suspended). The two sides are stored apart so
// that neither can lift the other. Both fields are hidden: rules read them,
// clients can neither see nor filter them, while the actor row itself stays
// public because profile lookups and other servers need it.
//
// Everything an actor wrote, and everything others wrote on its trails and
// lists, drops out of the list and view rules of the content collections. The
// clause is written in its null-tolerant form (= null, != true), so a row
// without the related author or trail stays visible and the planner keeps the
// joins the rules already have.
func init() {
	m.Register(upActorSuspension1792300000, downActorSuspension1792300000)
}

const hiddenActorsIndex1792300000 = "idx_activitypub_actors_hidden"

// The partial index serves raw statements that select the ids of all hidden
// actors; it holds only those rows, however many remote accounts there are.
const hiddenActorsCondition1792300000 = "suspended_at != '' OR origin_suspended = 1"

func visibleActor1792300000(path string) string {
	return path + ".suspended_at = null && " + path + ".origin_suspended != true"
}

type suspensionEdit1792300000 struct {
	collection string
	// Paths of the relations that lead to an actor which must not be hidden.
	paths      []string
	list, view bool
}

func (e suspensionEdit1792300000) clause() string {
	clauses := make([]string, len(e.paths))
	for i, path := range e.paths {
		clauses[i] = visibleActor1792300000(path)
	}
	return strings.Join(clauses, " && ")
}

func suspensionEdits1792300000() []suspensionEdit1792300000 {
	return []suspensionEdit1792300000{
		{collection: "trails", paths: []string{"author"}, list: true, view: true},
		{collection: "lists", paths: []string{"author"}, list: true, view: true},
		{collection: "summit_logs", paths: []string{"author", "trail.author"}, list: true, view: true},
		{collection: "comments", paths: []string{"author", "trail.author"}, list: true, view: true},
		{collection: "waypoints", paths: []string{"trail.author"}, list: true, view: true},
		{collection: "trail_like", paths: []string{"actor", "trail.author"}, list: true},
		{collection: "trail_share", paths: []string{"trail.author"}, list: true, view: true},
		{collection: "list_share", paths: []string{"list.author"}, list: true, view: true},
		{collection: "profile_feed", paths: []string{"actor"}, list: true},
		{collection: "follows", paths: []string{"follower", "followee"}, list: true, view: true},
	}
}

// applySuspension1792300000 composes the clause onto whatever the live rule
// says. The live rule is always wrapped, because it may contain an || at its
// top level and && binds tighter; a rule that is one parenthesised group gets
// a second pair, which is what lets the down migration remove exactly the
// text added here. A nil rule stays superuser-only, an empty rule becomes the
// clause alone, and a rule that already has the clause is left alone.
func applySuspension1792300000(rule *string, clause string) *string {
	if rule == nil || strings.Contains(*rule, clause) {
		return rule
	}
	if *rule == "" {
		return types.Pointer(clause)
	}
	return types.Pointer("(" + *rule + ") && " + clause)
}

// revertSuspension1792300000 undoes applySuspension1792300000. A rule that
// does not have the shape the up migration produces is left as it is.
func revertSuspension1792300000(rule *string, clause string) *string {
	if rule == nil {
		return rule
	}
	suffix := ") && " + clause
	switch {
	case *rule == clause:
		return types.Pointer("")
	case strings.HasPrefix(*rule, "(") && strings.HasSuffix(*rule, suffix):
		return types.Pointer(strings.TrimSuffix(strings.TrimPrefix(*rule, "("), suffix))
	}
	return rule
}

func upActorSuspension1792300000(app core.App) error {
	actors, err := app.FindCollectionByNameOrId("activitypub_actors")
	if err != nil {
		return err
	}
	if actors.Fields.GetByName("suspended_at") == nil {
		actors.Fields.Add(&core.DateField{Name: "suspended_at", Hidden: true})
	}
	if actors.Fields.GetByName("origin_suspended") == nil {
		actors.Fields.Add(&core.BoolField{Name: "origin_suspended", Hidden: true})
	}
	if actors.GetIndex(hiddenActorsIndex1792300000) == "" {
		actors.AddIndex(hiddenActorsIndex1792300000, false, "`id`", hiddenActorsCondition1792300000)
	}
	if err := app.Save(actors); err != nil {
		return err
	}

	for _, edit := range suspensionEdits1792300000() {
		collection, err := app.FindCollectionByNameOrId(edit.collection)
		if err != nil {
			return err
		}
		if edit.list {
			collection.ListRule = applySuspension1792300000(collection.ListRule, edit.clause())
		}
		if edit.view {
			collection.ViewRule = applySuspension1792300000(collection.ViewRule, edit.clause())
		}
		if err := app.Save(collection); err != nil {
			return err
		}
	}
	return nil
}

func downActorSuspension1792300000(app core.App) error {
	for _, edit := range suspensionEdits1792300000() {
		collection, err := app.FindCollectionByNameOrId(edit.collection)
		if err != nil {
			continue
		}
		if edit.list {
			collection.ListRule = revertSuspension1792300000(collection.ListRule, edit.clause())
		}
		if edit.view {
			collection.ViewRule = revertSuspension1792300000(collection.ViewRule, edit.clause())
		}
		if err := app.Save(collection); err != nil {
			return err
		}
	}

	actors, err := app.FindCollectionByNameOrId("activitypub_actors")
	if err != nil {
		return nil
	}
	actors.RemoveIndex(hiddenActorsIndex1792300000)
	actors.Fields.RemoveByName("suspended_at")
	actors.Fields.RemoveByName("origin_suspended")
	return app.Save(actors)
}
