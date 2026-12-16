package routes

import (
	"database/sql"
	"errors"
	"net/http"
	"strconv"

	"pocketbase/moderation"
	"pocketbase/suspension"

	"github.com/pocketbase/pocketbase/core"
)

const maxSuspendBody = 4 << 10

// moderationSuspendRoutes are the routes that suspend, lift, find and list
// accounts. They are appended to the table of moderationAPIRoutes, so they
// are registered behind superuser authentication like every other route of
// the page.
func moderationSuspendRoutes() []moderationRoute {
	return []moderationRoute{
		{http.MethodGet, "/moderation/api/suspended", moderationSuspended},
		{http.MethodGet, "/moderation/api/lookup", moderationLookup},
		{http.MethodPost, "/moderation/api/suspend", moderationSuspend},
		{http.MethodPost, "/moderation/api/unsuspend", moderationUnsuspend},
	}
}

func moderationSuspended(e *core.RequestEvent) error {
	offset := 0
	if raw := e.Request.URL.Query().Get("offset"); raw != "" {
		var err error
		if offset, err = strconv.Atoi(raw); err != nil || offset < 0 {
			return e.BadRequestError("offset is not a number", nil)
		}
	}
	items, total, err := suspension.ListHidden(e.App, offset, moderation.PageSize)
	if err != nil {
		return e.InternalServerError("", err)
	}
	return e.JSON(http.StatusOK, map[string]any{
		"items": items, "total": total, "offset": offset, "page_size": moderation.PageSize,
	})
}

func moderationLookup(e *core.RequestEvent) error {
	actor, err := suspension.FindKnownActor(e.App, e.Request.URL.Query().Get("handle"))
	switch {
	case errors.Is(err, suspension.ErrBadHandle):
		return e.JSON(http.StatusBadRequest, map[string]string{"code": "handle_invalid"})
	case errors.Is(err, suspension.ErrInstanceActor):
		return e.JSON(http.StatusBadRequest, map[string]string{"code": "instance_account"})
	case errors.Is(err, sql.ErrNoRows):
		return e.JSON(http.StatusNotFound, map[string]string{"code": "unknown_user"})
	case err != nil:
		return e.InternalServerError("", err)
	}
	open, err := moderation.CountOpenForActor(e.App, actor.Id)
	if err != nil {
		return e.InternalServerError("", err)
	}
	return e.JSON(http.StatusOK, struct {
		suspension.Entry
		OpenReports int64 `json:"open_reports"`
	}{suspension.EntryOf(actor), open})
}

func moderationSuspend(e *core.RequestEvent) error {
	e.Request.Body = http.MaxBytesReader(e.Response, e.Request.Body, maxSuspendBody)
	var body struct {
		Actor           string `json:"actor"`
		ExpectedReports *int64 `json:"expected_reports"`
	}
	if err := e.BindBody(&body); err != nil {
		return e.BadRequestError("unreadable request", nil)
	}
	if body.Actor == "" || body.ExpectedReports == nil || *body.ExpectedReports < 0 {
		return e.BadRequestError("actor or expected_reports is missing", nil)
	}

	result, err := suspension.Suspend(e.App, body.Actor, *body.ExpectedReports)
	switch {
	case errors.Is(err, suspension.ErrInstanceActor):
		return e.JSON(http.StatusBadRequest, map[string]string{"code": "instance_account"})
	case errors.Is(err, suspension.ErrReportsChanged):
		return e.JSON(http.StatusConflict, map[string]any{"code": "case_changed", "open_reports": result.OpenReports})
	case errors.Is(err, sql.ErrNoRows):
		return e.NotFoundError("", nil)
	case err != nil:
		return e.InternalServerError("", err)
	}
	return e.JSON(http.StatusOK, map[string]any{"outcome": result.Outcome, "resolved": result.Resolved})
}

func moderationUnsuspend(e *core.RequestEvent) error {
	e.Request.Body = http.MaxBytesReader(e.Response, e.Request.Body, maxSuspendBody)
	var body struct {
		Actor string `json:"actor"`
	}
	if err := e.BindBody(&body); err != nil {
		return e.BadRequestError("unreadable request", nil)
	}
	if body.Actor == "" {
		return e.BadRequestError("actor is missing", nil)
	}

	result, err := suspension.Unsuspend(e.App, body.Actor)
	switch {
	case errors.Is(err, sql.ErrNoRows):
		return e.NotFoundError("", nil)
	case err != nil:
		return e.InternalServerError("", err)
	}
	// The origin's own suspension is not touched; the page says so when it holds.
	actor, err := e.App.FindRecordById("activitypub_actors", body.Actor)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return e.InternalServerError("", err)
	}
	return e.JSON(http.StatusOK, map[string]any{
		"outcome": result.Outcome, "origin_suspended": actor != nil && actor.GetBool("origin_suspended"),
	})
}
