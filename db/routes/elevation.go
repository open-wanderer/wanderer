package routes

import (
	"bytes"
	"errors"
	"io"
	"net/http"
	"regexp"

	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/router"

	"pocketbase/gpx"
	"pocketbase/services/dem"
	"pocketbase/services/elevation"
	"pocketbase/services/gpxfile"
	"pocketbase/services/gpxmeasure"
	"pocketbase/services/trackfile"
)

// elevationCorrectBody is the JSON body of POST /elevation/correct. Direction
// is "dem" (apply terrain heights) or "file" (restore the stored file's own
// heights).
type elevationCorrectBody struct {
	Collection string `json:"collection"`
	ID         string `json:"id"`
	Direction  string `json:"direction"`
}

// recordIDPattern is the shape of a PocketBase record id.
var recordIDPattern = regexp.MustCompile("^[a-z0-9]{15}$")

// ElevationCorrect handles POST /elevation/correct. Direction "dem" re-measures
// the stored GPX with terrain heights from Valhalla; "file" re-measures it with
// the file's own heights (422 no_file_heights when it has none). Either way the
// gain, loss, track and elevation state are stored and the gpx file itself is
// never rewritten.
//
// Access follows the collection's update rule; a refusal and a missing record
// both answer 404 so the answer never confirms that a record exists. Remote
// records answer 422 remote_record because their origin instance owns the
// metrics. No transaction is opened around the Valhalla wait.
func ElevationCorrect(e *core.RequestEvent) error {
	var body elevationCorrectBody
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

	release, err := elevation.Acquire(body.Collection + "/" + record.Id)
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

	fileHasElevation, err := elevation.Remeasure(e.Request.Context(), res, body.Direction)
	if err != nil {
		logRemeasureFailure(e, "elevation correction failed", body.Collection, body.ID, body.Direction, err)
		return elevation.APIError(err)
	}
	m := gpxmeasure.FromResult(res, collection)

	// The record may have changed during the Valhalla wait.
	fresh, err := e.App.FindRecordById(collection, record.Id)
	if err != nil {
		return e.NotFoundError("", nil)
	}
	if fresh.GetString("gpx") != record.GetString("gpx") {
		return elevation.Coded(http.StatusConflict, "gpx_changed")
	}
	if collection.Fields.GetByName("elevation_gain") != nil {
		fresh.Set("elevation_gain", m.ElevationGain)
	}
	if collection.Fields.GetByName("elevation_loss") != nil {
		fresh.Set("elevation_loss", m.ElevationLoss)
	}
	if trackfile.Replace(fresh, res, fileHasElevation) == trackfile.Failed {
		return e.InternalServerError("", nil)
	}
	if err := e.App.Save(fresh); err != nil {
		return e.InternalServerError("", err)
	}

	return e.JSON(http.StatusOK, map[string]any{
		"id":             fresh.Id,
		"elevation_gain": m.ElevationGain,
		"elevation_loss": m.ElevationLoss,
		"terrain":        res.DEMElevation,
		"file_heights":   fileHasElevation,
	})
}

// logRemeasureFailure logs without coordinates. A file without heights is a
// refusal, not a failure.
func logRemeasureFailure(e *core.RequestEvent, message, collection, id, direction string, err error) {
	if errors.Is(err, elevation.ErrNoFileHeights) {
		return
	}
	e.App.Logger().Warn(message,
		"collection", collection, "id", id, "direction", direction, "error", err)
}

// ElevationPreview handles POST /elevation/preview: the gain and loss that POST
// /elevation/correct would store for the same record and direction, without
// writing anything. Access and errors match the correction. It takes a shared
// slot but not the per-record guard, since it changes nothing.
func ElevationPreview(e *core.RequestEvent) error {
	var body elevationCorrectBody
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

// ElevationPreviewGpx handles POST /elevation/preview/gpx?collection=trails|
// summit_logs with a raw GPX body: the terrain gain and loss of those bytes,
// even when the file has heights of its own, and whether it has them. Nothing
// is written. Only the terrain direction exists here, because the file's own
// numbers of unsaved bytes come from POST /gpx/measure.
func ElevationPreviewGpx(e *core.RequestEvent) error {
	query := e.Request.URL.Query()
	name := query.Get("collection")
	if name == "" {
		name = "trails"
	}
	if name != "trails" && name != "summit_logs" {
		return elevation.Coded(http.StatusBadRequest, "invalid_request")
	}
	if !dem.Configured() {
		return elevation.Coded(http.StatusServiceUnavailable, "terrain_unavailable")
	}

	collection, err := e.App.FindCachedCollectionByNameOrId(name)
	if err != nil {
		return err
	}
	limit, err := gpxfile.MaxSize(collection)
	if err != nil {
		return err
	}

	// limit+1 so a body over the cap is rejected even when the document closes
	// early. Read before taking a slot, so a slow upload cannot hold one.
	content, err := io.ReadAll(io.LimitReader(e.Request.Body, limit+1))
	if err != nil {
		return err
	}
	if int64(len(content)) > limit {
		return gpxmeasure.FieldError(gpx.ErrTooLarge)
	}

	release, err := elevation.Acquire("")
	if err != nil {
		return elevation.APIError(err)
	}
	defer release()

	res, err := gpx.Parse(bytes.NewReader(content), limit, "")
	if apiErr := gpxmeasure.FieldError(err); apiErr != nil {
		return apiErr
	}
	if errors.Is(err, gpx.ErrNoTrack) {
		return elevation.Coded(http.StatusUnprocessableEntity, "gpx_unusable")
	}
	if err != nil {
		return err
	}

	fileHeights, err := elevation.Remeasure(e.Request.Context(), res, elevation.DirectionDEM)
	if err != nil {
		e.App.Logger().Warn("elevation preview failed",
			"collection", name, "points", res.PointCount, "error", err)
		return elevation.APIError(err)
	}
	m := gpxmeasure.FromResult(res, collection)

	return e.JSON(http.StatusOK, map[string]any{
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
//
// apis.BodyLimit(0) replaces the router-wide 32 MiB limit (they share a
// middleware id), so the handler's own cap, the gpx field size, applies; the
// field may be configured above 32 MiB.
func RegisterElevation(r *router.Router[*core.RequestEvent]) {
	r.POST("/elevation/correct", ElevationCorrect).Bind(apis.RequireAuth())
	r.POST("/elevation/preview", ElevationPreview).Bind(apis.RequireAuth())
	r.POST("/elevation/preview/gpx", ElevationPreviewGpx).Bind(apis.BodyLimit(0), apis.RequireAuth())
	r.POST("/elevation/state", ElevationState).Bind(apis.RequireAuth())
}
