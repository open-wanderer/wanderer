package routes

import (
	"database/sql"
	"encoding/json"
	"errors"
	"io"
	"math"
	"net/http"
	"strconv"
	"strings"
	"unicode/utf8"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/router"
)

const tableViews = "trail_table_views"

func RegisterTrailTableViews(r *router.Router[*core.RequestEvent]) {
	g := r.Group("/trail-table-views")
	g.Bind(apis.RequireAuth("users"), apis.BodyLimit(16384))
	g.POST("", writeTableView)
	g.PUT("/{id}", writeTableView)
	g.DELETE("/{id}", writeTableView)
}

// Keep in sync with web/src/lib/models/trail_table.ts. Older layouts may
// omit columns introduced later; the client appends their defaults on read.
var tableWidths = map[string]struct{ min, max float64 }{
	"name": {128, 640}, "distance": {96, 400}, "duration": {96, 400},
	"difficulty": {96, 400}, "elevation_gain": {80, 400}, "like_count": {72, 400},
	"created": {112, 400}, "date": {112, 400}, "elevation_loss": {80, 400},
	"category": {100, 400}, "subcategory": {100, 400}, "location": {110, 560},
	"author": {110, 480}, "tags": {108, 480}, "completed": {88, 400}, "visibility": {80, 400},
}

func validTableLayout(value any) bool {
	layout, _ := value.(map[string]any)
	columns, _ := layout["columns"].([]any)
	if len(layout) != 2 || layout["version"] != float64(1) || len(columns) == 0 || len(columns) > len(tableWidths) {
		return false
	}
	seen := map[string]bool{}
	for i, raw := range columns {
		column, _ := raw.(map[string]any)
		id, _ := column["id"].(string)
		visible, ok := column["visible"].(bool)
		bounds, known := tableWidths[id]
		if !known || !ok || seen[id] || (i == 0 && (id != "name" || !visible)) {
			return false
		}
		seen[id] = true
		if w, present := column["width"]; present {
			width, ok := w.(float64)
			if len(column) != 3 || !ok || math.Trunc(width) != width || width < bounds.min || width > bounds.max {
				return false
			}
		} else if len(column) != 2 {
			return false
		}
	}
	return true
}

type tableViewInput struct {
	name      string
	layout    any
	isDefault bool
	revision  int
}

func parseTableView(r *http.Request) (tableViewInput, error) {
	var input tableViewInput
	invalid := apis.NewBadRequestError("Invalid table view", nil)
	if r.Method == http.MethodDelete {
		revision, err := strconv.Atoi(r.URL.Query().Get("revision"))
		if err != nil || revision < 1 {
			return input, invalid
		}
		input.revision = revision
		return input, nil
	}
	var body map[string]any
	// PocketBase rewinds at EOF. Read the size-limited body once so a
	// trailing-data check cannot accidentally decode the same object twice.
	raw, err := io.ReadAll(r.Body)
	if err != nil || json.Unmarshal(raw, &body) != nil {
		return input, invalid
	}
	if r.Method == http.MethodPut {
		revision, ok := body["revision"].(float64)
		if !ok || revision < 1 || float64(int(revision)) != revision {
			return input, invalid
		}
		input.revision = int(revision)
		delete(body, "revision")
	}
	name, _ := body["name"].(string)
	input.name = strings.TrimSpace(name)
	input.layout = body["layout"]
	isDefault, ok := body["is_default"].(bool)
	if len(body) != 3 || !ok || input.name == "" || utf8.RuneCountInString(input.name) > 100 || !validTableLayout(input.layout) {
		return input, invalid
	}
	input.isDefault = isDefault
	return input, nil
}

func writeTableView(e *core.RequestEvent) error {
	input, err := parseTableView(e.Request)
	if err != nil {
		return err
	}
	user := e.Auth.Id
	id := e.Request.PathValue("id")
	var view *core.Record
	err = e.App.RunInTransaction(func(tx core.App) error {
		if e.Request.Method == http.MethodPost {
			c, err := tx.FindCollectionByNameOrId(tableViews)
			if err != nil {
				return err
			}
			view = core.NewRecord(c)
			view.Set("user", user)
		} else {
			current, err := tx.FindRecordById(tableViews, id)
			if errors.Is(err, sql.ErrNoRows) || (err == nil && current.GetString("user") != user) {
				return apis.NewNotFoundError("Table view not found", nil)
			}
			if err != nil {
				return err
			}
			if current.GetInt("revision") != input.revision {
				return apis.NewApiError(http.StatusConflict, "Table view has changed", nil)
			}
			if e.Request.Method == http.MethodDelete {
				return tx.Delete(current)
			}
			view = current
		}
		if input.isDefault {
			prev, err := tx.FindFirstRecordByFilter(tableViews, "user = {:user} && is_default = true", dbx.Params{"user": user})
			if err != nil && !errors.Is(err, sql.ErrNoRows) {
				return err
			}
			if prev != nil && prev.Id != view.Id {
				prev.Set("is_default", false)
				prev.Set("revision", prev.GetInt("revision")+1)
				if err := tx.Save(prev); err != nil {
					return err
				}
			}
		}
		view.Set("name", input.name)
		view.Set("layout", input.layout)
		view.Set("is_default", input.isDefault)
		view.Set("revision", input.revision+1)
		if err := tx.Save(view); err != nil {
			return apis.NewBadRequestError("Cannot save table view", err)
		}
		return nil
	})
	if err != nil {
		return err
	}
	if e.Request.Method == http.MethodDelete {
		return e.NoContent(http.StatusNoContent)
	}
	return e.JSON(http.StatusOK, view)
}
