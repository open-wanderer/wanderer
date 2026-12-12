package routes

import (
	"bytes"
	"errors"
	"io"
	"net/http"
	"time"

	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/router"
	"pocketbase/gpx"
	"pocketbase/services/gpxfile"
	"pocketbase/services/gpxmeasure"
	"pocketbase/services/slot"
)

// maxMeasureFilename bounds the filename query parameter, which only seeds the
// fallback name.
const maxMeasureFilename = 1024

var (
	// measureSlots bounds the previews that parse at once: at most
	// cap(measureSlots) run together. A request waits up to measureSlotWait for
	// a free slot and answers 503 server_busy when none frees in time or when
	// its request ends while it waits. The wait comes before the body is read, so
	// a waiting request holds no file in memory.
	measureSlots = make(chan struct{}, 4)
	// measureSlotWait is the longest a preview waits for a free slot.
	measureSlotWait = 5 * time.Second
)

// GpxMeasure handles POST /gpx/measure?collection=trails|summit_logs&filename=.
// The body is a raw GPX file. The answer is what a save of the same bytes would
// store, except the gain and loss of a file without elevation, which only the
// save corrects with DEM. Nothing is written.
//
// The only size cap is the collection's gpx field size, because
// RegisterGpxMeasure removes the router-wide body limit.
func GpxMeasure(e *core.RequestEvent) error {
	release, err := slot.Acquire(e.Request.Context(), measureSlots, measureSlotWait)
	if err != nil {
		// Built directly: e.Error would sentenize the code into "Server_busy.",
		// and clients match the exact string.
		return &router.ApiError{Status: http.StatusServiceUnavailable, Message: "server_busy", Data: map[string]any{}}
	}
	defer release()

	query := e.Request.URL.Query()
	collection := query.Get("collection")
	if collection == "" {
		collection = "trails"
	}
	if collection != "trails" && collection != "summit_logs" {
		return e.BadRequestError("Unsupported collection.", nil)
	}
	filename := query.Get("filename")
	if len(filename) > maxMeasureFilename {
		return e.BadRequestError("The file name is too long.", nil)
	}

	c, err := e.App.FindCachedCollectionByNameOrId(collection)
	if err != nil {
		return err
	}
	limit, err := gpxfile.MaxSize(c)
	if err != nil {
		return err
	}

	// At most limit+1 bytes are read, so a body over the cap is rejected as too
	// large even when the document closes early, like a save of the same file.
	content, err := io.ReadAll(io.LimitReader(e.Request.Body, limit+1))
	if err != nil {
		return err
	}
	if int64(len(content)) > limit {
		return gpxmeasure.FieldError(gpx.ErrTooLarge)
	}
	res, err := gpx.Parse(bytes.NewReader(content), limit, gpxmeasure.FallbackName(filename))
	if apiErr := gpxmeasure.FieldError(err); apiErr != nil {
		return apiErr
	}
	var noTrack *gpx.NoTrackError
	if errors.As(err, &noTrack) {
		return e.JSON(http.StatusOK, gpxmeasure.FromNoTrack(noTrack, c))
	}
	if err != nil {
		return err
	}
	return e.JSON(http.StatusOK, gpxmeasure.Measure(e.Request.Context(), e.App.Logger(), res, c, false))
}

// RegisterGpxMeasure registers POST /gpx/measure for logged-in users only.
// Never register it without auth: it parses an arbitrary body.
//
// apis.BodyLimit shares its middleware Id with the router-wide 32 MiB limit, so
// BodyLimit(0) replaces it and the handler's own cap is the only one. The gpx
// field may be configured above 32 MiB, and the preview must accept what a save
// accepts.
func RegisterGpxMeasure(r *router.Router[*core.RequestEvent]) {
	r.POST("/gpx/measure", GpxMeasure).Bind(apis.BodyLimit(0), apis.RequireAuth())
}
