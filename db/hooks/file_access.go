package hooks

import (
	"github.com/pocketbase/pocketbase/core"
)

// AuthorizeFileDownloadHandler serves a file only to callers who can view the
// record it belongs to. The collections' file fields are not `protected`,
// because that would require a file token in every URL.
func AuthorizeFileDownloadHandler() func(e *core.FileDownloadRequestEvent) error {
	return func(e *core.FileDownloadRequestEvent) error {
		header := e.Response.Header()
		header.Set("Cache-Control", "no-store")
		header.Add("Vary", "Authorization")

		requestInfo, err := e.RequestInfo()
		if err != nil {
			return e.InternalServerError("Failed to load request info", err)
		}
		allowed, err := e.App.CanAccessRecord(e.Record, requestInfo, e.Record.Collection().ViewRule)
		if err != nil || !allowed {
			return e.NotFoundError("", err)
		}

		// Access can be revoked, so shared caches must not keep a copy.
		header.Set("Cache-Control", "private, max-age=3600")
		if err := e.Next(); err != nil {
			header.Set("Cache-Control", "no-store")
			return err
		}
		return nil
	}
}
