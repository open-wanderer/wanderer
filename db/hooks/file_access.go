package hooks

import (
	"github.com/pocketbase/pocketbase/core"
)

// AuthorizeFileDownloadHandler serves a file only to callers who can view the
// record it belongs to. The collections' file fields are not `protected`,
// because that would require a file token in every URL.
func AuthorizeFileDownloadHandler() func(e *core.FileDownloadRequestEvent) error {
	return func(e *core.FileDownloadRequestEvent) error {
		requestInfo, err := e.RequestInfo()
		if err != nil {
			return e.InternalServerError("Failed to load request info", err)
		}
		allowed, err := e.App.CanAccessRecord(e.Record, requestInfo, e.Record.Collection().ViewRule)
		if err != nil || !allowed {
			// Answer as for a missing file, so a refusal does not tell that the
			// file exists. PocketBase drops this header just before the hook.
			e.Response.Header().Set("X-Frame-Options", "SAMEORIGIN")
			return e.NotFoundError("", err)
		}

		// Access can be revoked, so shared caches must not keep a copy.
		header := e.Response.Header()
		header.Set("Cache-Control", "private, max-age=3600")
		header.Add("Vary", "Authorization")
		if err := e.Next(); err != nil {
			header.Del("Cache-Control")
			header.Del("Vary")
			return err
		}
		return nil
	}
}
