package routes

import (
	"errors"
	"net/http"
	"regexp"

	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/router"

	"pocketbase/services/dem"
	"pocketbase/services/elevation"
	"pocketbase/services/gpxfile"
	"pocketbase/services/gpxmeasure"
)

// elevationPreviewBody is the JSON body of POST /elevation/preview. Direction
// is "dem" (terrain heights) or "file" (the stored file's own heights).
type elevationPreviewBody struct {
	Collection string `json:"collection"`
	ID         string `json:"id"`
	Direction  string `json:"direction"`
}

// recordIDPattern is the shape of a PocketBase record id.
var recordIDPattern = regexp.MustCompile("^[a-z0-9]{15}$")

// logRemeasureFailure logs without coordinates. A file without heights is a
// refusal, not a failure.
func logRemeasureFailure(e *core.RequestEvent, message, collection, id, direction string, err error) {
	if errors.Is(err, elevation.ErrNoFileHeights) {
		return
	}
	e.App.Logger().Warn(message,
		"collection", collection, "id", id, "direction", direction, "error", err)
}

// ElevationPreview handles POST /elevation/preview: the gain and loss that a
// save with elevation_source would store for the same record and direction,
// without writing anything.
//
// Access follows the collection's update rule; a refusal and a missing record
// both answer 404 so the answer never confirms that a record exists. Remote
// records answer 422 remote_record because their origin instance owns the
// metrics. It takes a shared slot but not the per-record guard, since it
// changes nothing.
func ElevationPreview(e *core.RequestEvent) error {
	var body elevationPreviewBody
	if err := e.BindBody(&body); err != nil ||
		(body.Collection != "trails" && body.Collection != "summit_logs") ||
		!recordIDPattern.MatchString(body.ID) ||
		(body.Direction != elevation.DirectionDEM && body.Direction != elevation.DirectionFile) {
		return elevation.Coded(http.StatusBadRequest, "invalid_request")
	}

	collection, err := e.App.FindCachedCollectionByNameOrId(body.Collection)
	if err != nil {
		return e.NotFoundError("", nil)
	}
	record, err := e.App.FindRecordById(collection, body.ID)
	if err != nil {
		return e.NotFoundError("", nil)
	}

	info, err := e.RequestInfo()
	if err != nil {
		return e.InternalServerError("", err)
	}
	ok, err := e.App.CanAccessRecord(record, info, collection.UpdateRule)
	if err != nil || !ok {
		return e.NotFoundError("", nil)
	}

	if !elevation.LocalAuthor(e.App, record) {
		return elevation.Coded(http.StatusUnprocessableEntity, "remote_record")
	}
	if record.GetString("gpx") == "" {
		return elevation.Coded(http.StatusUnprocessableEntity, "no_gpx")
	}
	if body.Direction == elevation.DirectionDEM && !dem.Configured() {
		return elevation.Coded(http.StatusServiceUnavailable, "terrain_unavailable")
	}

	release, err := elevation.Acquire("")
	if err != nil {
		return elevation.APIError(err)
	}
	defer release()

	parsed, err := gpxfile.Load(e.App, record, "")
	if parsed == nil {
		return e.InternalServerError("", err)
	}
	if err != nil || parsed.Result == nil {
		return elevation.Coded(http.StatusUnprocessableEntity, "gpx_unusable")
	}
	res := parsed.Result

	fileHeights, err := elevation.Remeasure(e.Request.Context(), res, body.Direction)
	if err != nil {
		logRemeasureFailure(e, "elevation preview failed", body.Collection, body.ID, body.Direction, err)
		return elevation.APIError(err)
	}
	m := gpxmeasure.FromResult(res, collection)

	return e.JSON(http.StatusOK, map[string]any{
		"id":             record.Id,
		"elevation_gain": m.ElevationGain,
		"elevation_loss": m.ElevationLoss,
		"terrain":        res.DEMElevation,
		"file_heights":   fileHeights,
	})
}

// elevationStateBody is the JSON body of POST /elevation/state.
type elevationStateBody struct {
	Collection string   `json:"collection"`
	IDs        []string `json:"ids"`
}

// maxStateIDs is the most ids per request; clients send larger selections in
// chunks.
const maxStateIDs = 100

type elevationRecordState struct {
	Correctable bool `json:"correctable"`
	Terrain     bool `json:"terrain"`
	FileHeights bool `json:"file_heights"`
}

// ElevationState handles POST /elevation/state. It exposes the hidden fields
// elevation_dem and file_has_elevation and whether this server has Valhalla.
// Records the caller may not view are left out like unknown ids, so the answer
// never confirms that a record exists.
func ElevationState(e *core.RequestEvent) error {
	var body elevationStateBody
	if err := e.BindBody(&body); err != nil ||
		(body.Collection != "trails" && body.Collection != "summit_logs") ||
		len(body.IDs) == 0 || len(body.IDs) > maxStateIDs {
		return elevation.Coded(http.StatusBadRequest, "invalid_request")
	}
	for _, id := range body.IDs {
		if !recordIDPattern.MatchString(id) {
			return elevation.Coded(http.StatusBadRequest, "invalid_request")
		}
	}

	collection, err := e.App.FindCachedCollectionByNameOrId(body.Collection)
	if err != nil {
		return e.NotFoundError("", nil)
	}
	info, err := e.RequestInfo()
	if err != nil {
		return e.InternalServerError("", err)
	}

	records := make(map[string]elevationRecordState, len(body.IDs))
	for _, id := range body.IDs {
		if _, seen := records[id]; seen {
			continue
		}
		record, err := e.App.FindRecordById(collection, id)
		if err != nil {
			continue
		}
		if ok, err := e.App.CanAccessRecord(record, info, collection.ViewRule); err != nil || !ok {
			continue
		}
		state := elevationRecordState{
			Terrain:     record.GetBool("elevation_dem"),
			FileHeights: record.GetBool("file_has_elevation"),
		}
		if record.GetString("gpx") != "" {
			if ok, err := e.App.CanAccessRecord(record, info, collection.UpdateRule); err == nil && ok {
				state.Correctable = elevation.LocalAuthor(e.App, record)
			}
		}
		records[id] = state
	}

	return e.JSON(http.StatusOK, map[string]any{
		"terrain_available": dem.Configured(),
		"records":           records,
	})
}

// RegisterElevation registers the elevation routes for logged-in users only:
// they call Valhalla or read hidden fields.
func RegisterElevation(r *router.Router[*core.RequestEvent]) {
	r.POST("/elevation/preview", ElevationPreview).Bind(apis.RequireAuth())
	r.POST("/elevation/state", ElevationState).Bind(apis.RequireAuth())
}
