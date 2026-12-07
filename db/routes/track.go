package routes

import (
	"net/http"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/router"
)

// TrackGet serves the stored track (gzipped GeoJSON) of one record of the given
// collection, found from the record id alone (D-06).
//
// The collection's own view rule decides who may read it (D-07): the rule is
// evaluated with the request's auth and its ?share= query through
// CanAccessRecord, so link shares and trail shares work without the rule being
// copied here. Every refusal, a missing record, a record without a track and a
// track missing from storage answer 404, never 403, so the route does not
// confirm that a private record exists.
//
// The body is opaque gzip (D-16): no Content-Encoding and no Content-Disposition
// header, because the client decompresses it itself and Safari has known bugs
// with both. Every write of the track gets a new stored name, so the name is the
// ETag and a client revalidates with If-None-Match (D-08).
func TrackGet(collectionName string) func(e *core.RequestEvent) error {
	return func(e *core.RequestEvent) error {
		collection, err := e.App.FindCachedCollectionByNameOrId(collectionName)
		if err != nil {
			return e.NotFoundError("", nil)
		}
		record, err := e.App.FindRecordById(collection, e.Request.PathValue("id"))
		if err != nil {
			return e.NotFoundError("", nil)
		}

		info, err := e.RequestInfo()
		if err != nil {
			return e.InternalServerError("", err)
		}
		ok, err := e.App.CanAccessRecord(record, info, collection.ViewRule)
		if err != nil || !ok {
			return e.NotFoundError("", nil)
		}

		name := record.GetString("track")
		if name == "" {
			return e.NotFoundError("", nil)
		}

		fsys, err := e.App.NewFilesystem()
		if err != nil {
			return e.InternalServerError("", err)
		}
		defer fsys.Close()

		reader, err := fsys.GetReader(record.BaseFilesPath() + "/" + name)
		if err != nil {
			e.App.Logger().Warn(
				"track file missing from storage; set track_version to 0 to rebuild it at the next start",
				"collection", collectionName, "id", record.Id, "track", name,
			)
			return e.NotFoundError("", nil)
		}
		defer reader.Close()

		header := e.Response.Header()
		header.Set("Cache-Control", "private, no-cache")
		header.Set("ETag", `"`+name+`"`)
		header.Set("Content-Type", "application/gzip")
		http.ServeContent(e.Response, e.Request, name, reader.ModTime(), reader)
		return nil
	}
}

// RegisterTrackRoutes registers GET /trail/{id}/track and
// GET /summit-log/{id}/track.
//
// The routes are deliberately registered without an auth middleware: public
// trails are readable anonymously, and the collection's view rule decides,
// including ?share= link tokens (D-07).
func RegisterTrackRoutes(r *router.Router[*core.RequestEvent]) {
	r.GET("/trail/{id}/track", TrackGet("trails"))
	r.GET("/summit-log/{id}/track", TrackGet("summit_logs"))
}
