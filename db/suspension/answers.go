package suspension

import (
	"database/sql"
	"errors"

	"pocketbase/util"

	validation "github.com/go-ozzo/ozzo-validation/v4"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/hook"
	"github.com/pocketbase/pocketbase/tools/router"
)

// contentMessage and contentCode are the text and the code under
// data.content.code of the answer for content that only a suspension hides.
const (
	contentMessage = "This content is not available."
	contentCode    = "suspended"
)

// recordViewPattern is the route of the records API that views one record.
const recordViewPattern = "GET /api/collections/{collection}/records/{id}"

// recordsMiddlewarePriority runs after the token was loaded and after the
// refusal of suspended users.
const recordsMiddlewarePriority = -1005

// ContentRefusal is the answer for public content that a suspension hides:
// 403 with a code. Other servers take 404 and 410 for content that is gone and
// delete their copies, and 403 for content that is not public, which they keep.
func ContentRefusal() error {
	return router.NewForbiddenError(contentMessage, validation.Errors{
		"content": validation.NewError(contentCode, contentMessage),
	})
}

// HiddenContentRefusal returns the refusal and true when a public trail, list,
// comment or summit log is out of sight only because its author, or the author
// of the trail it hangs on, is hidden. Anything else, private content
// included, returns false and keeps the answer it had. A lookup that fails
// returns a 500 and true.
func HiddenContentRefusal(app core.App, kind string, record *core.Record) (error, bool) {
	if record == nil {
		return nil, false
	}
	var authors []string
	var public bool
	switch kind {
	case "trails", "lists":
		authors = []string{record.GetString("author")}
		public = record.GetBool("public")
	case "comments", "summit_logs":
		trail, err := app.FindRecordById("trails", record.GetString("trail"))
		if errors.Is(err, sql.ErrNoRows) {
			return nil, false
		}
		if err != nil {
			return router.NewInternalServerError("Failed to check the content", err), true
		}
		authors = []string{record.GetString("author"), trail.GetString("author")}
		public = trail.GetBool("public")
	default:
		return nil, false
	}
	if !public {
		return nil, false
	}
	hidden, err := util.HiddenActorIDs(app, authors)
	if err != nil {
		return router.NewInternalServerError("Failed to check the content", err), true
	}
	if len(hidden) == 0 {
		return nil, false
	}
	return ContentRefusal(), true
}

// RefuseHiddenRecords answers GET of a single comment or summit log through
// the records API with the refusal when only a suspension hides it. Without it
// the view rule answers 404, which another server takes for deleted content.
// Everything else, and superusers, reach PocketBase unchanged.
func RefuseHiddenRecords() *hook.Handler[*core.RequestEvent] {
	return &hook.Handler[*core.RequestEvent]{
		Id:       "wandererRefuseHiddenRecords",
		Priority: recordsMiddlewarePriority,
		Func: func(e *core.RequestEvent) error {
			if e.Request.Pattern != recordViewPattern || e.HasSuperuserAuth() {
				return e.Next()
			}
			collection, err := e.App.FindCachedCollectionByNameOrId(e.Request.PathValue("collection"))
			if err != nil || (collection.Name != "comments" && collection.Name != "summit_logs") {
				return e.Next()
			}
			record, err := e.App.FindRecordById(collection, e.Request.PathValue("id"))
			if err != nil {
				return e.Next()
			}
			if refusal, hidden := HiddenContentRefusal(e.App, collection.Name, record); hidden {
				return refusal
			}
			return e.Next()
		},
	}
}

// DropHiddenChildren takes the summit logs out of the expand of a trail when
// the suspension hides at least one of them. Another server deletes the stored
// logs that a complete list lacks, and a list without the key counts as
// unknown, so nothing is deleted. Callers use it for requests that are neither
// signed in nor ask for a partial list.
func DropHiddenChildren(app core.App, trail *core.Record) error {
	expanded := trail.Expand()
	if _, ok := expanded["summit_logs_via_trail"]; !ok || trail.Id == "" {
		return nil
	}
	var one int
	err := app.DB().NewQuery("SELECT 1 FROM summit_logs WHERE trail = {:trail} AND author IN (" + util.HiddenActorsSQL + ") LIMIT 1").
		Bind(dbx.Params{"trail": trail.Id}).Row(&one)
	switch {
	case errors.Is(err, sql.ErrNoRows):
		return nil
	case err != nil:
		return err
	}
	delete(expanded, "summit_logs_via_trail")
	trail.SetExpand(expanded)
	return nil
}
