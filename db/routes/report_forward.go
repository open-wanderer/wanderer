package routes

import (
	"net/http"

	"pocketbase/hooks"

	"github.com/pocketbase/pocketbase/core"
)

// ReportForwardHost handles GET /report/forward-host. It answers the host a
// report on the object named by the query parameters kind and id would be
// forwarded to, judged with the rights of the signed-in user, or an empty host.
// Every failure, an object the user can't view included, gives the empty host,
// so the answer tells nothing beyond what the user may see.
func ReportForwardHost(e *core.RequestEvent) error {
	info, err := e.RequestInfo()
	if err != nil {
		return e.JSON(http.StatusOK, map[string]string{"host": ""})
	}
	query := e.Request.URL.Query()
	host := hooks.ReportForwardHost(e.App, info, query.Get("kind"), query.Get("id"))
	return e.JSON(http.StatusOK, map[string]string{"host": host})
}
