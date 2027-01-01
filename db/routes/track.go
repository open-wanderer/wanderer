package routes

import (
	"errors"
	"net/http"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"
	"github.com/pocketbase/pocketbase/tools/router"

	"pocketbase/services/trackfile"
)

// TrackGet serves the stored track (gzipped GeoJSON) of one record of the given
// collection, found from the record id alone.
//
// The collection's own view rule decides who may read it: the rule is
// evaluated with the request's auth and its ?share= query through
// CanAccessRecord, so link shares and trail shares work without the rule being
// copied here. Every refusal, a missing record, a record without a track and a
// track missing from storage answer 404, never 403, so the route does not
// confirm that a private record exists. A track missing from storage is reset
// once, so the next start rebuilds it; any other storage error resets nothing.
//
// The body is opaque gzip: no Content-Encoding and no Content-Disposition
// header, because the client decompresses it itself and Safari has known bugs
// with both. Every write of the track gets a new stored name, so the name is the
// ETag and a client revalidates with If-None-Match.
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
			if !errors.Is(err, filesystem.ErrNotFound) {
				e.App.Logger().Warn("track file not readable", "collection", collectionName, "id", record.Id, "error", err)
				return e.NotFoundError("", nil)
			}
			reset, resetErr := trackfile.ResetMissing(e.App, record, name)
			switch {
			case resetErr != nil:
				e.App.Logger().Warn("track file missing from storage", "collection", collectionName, "id", record.Id, "track", name, "error", resetErr)
			case reset:
				e.App.Logger().Warn("track file missing from storage; the next start rebuilds it", "collection", collectionName, "id", record.Id, "track", name)
			}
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
// including ?share= link tokens.
func RegisterTrackRoutes(r *router.Router[*core.RequestEvent]) {
	r.GET("/trail/{id}/track", TrackGet("trails"))
	r.GET("/summit-log/{id}/track", TrackGet("summit_logs"))
}
