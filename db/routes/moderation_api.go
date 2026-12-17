package routes

import (
	"errors"
	"net/http"
	"strconv"

	"pocketbase/moderation"

	"github.com/pocketbase/pocketbase/core"
)

// moderationRoute is one route of the review page. Every route of the table
// below is registered behind superuser authentication, so a route cannot be
// added without it.
type moderationRoute struct {
	method, path string
	handler      func(*core.RequestEvent) error
}

func moderationAPIRoutes() []moderationRoute {
	routes := []moderationRoute{
		{http.MethodGet, "/moderation/api/state", moderationState},
		{http.MethodGet, "/moderation/api/queue", moderationQueue},
		{http.MethodGet, "/moderation/api/case", moderationCase},
		{http.MethodPost, "/moderation/api/resolve", moderationResolve},
		{http.MethodPost, "/moderation/api/report/{id}/reopen", moderationReopen},
		{http.MethodPost, "/moderation/api/reopen", moderationReopenCase},
	}
	routes = append(routes, moderationDeleteRoutes()...)
	return append(routes, moderationSuspendRoutes()...)
}

func moderationState(e *core.RequestEvent) error {
	open, err := moderation.OpenCases(e.App)
	if err != nil {
		return e.InternalServerError("", err)
	}
	return e.JSON(http.StatusOK, map[string]any{"smtp_enabled": e.App.Settings().SMTP.Enabled, "open_count": open})
}

func moderationQueue(e *core.RequestEvent) error {
	offset := 0
	if raw := e.Request.URL.Query().Get("offset"); raw != "" {
		var err error
		if offset, err = strconv.Atoi(raw); err != nil || offset < 0 {
			return e.BadRequestError("offset is not a number", nil)
		}
	}
	page, err := moderation.Queue(e.App, e.Request.URL.Query().Get("view"), offset)
	if errors.Is(err, moderation.ErrUnknownView) {
		return e.BadRequestError("unknown view", nil)
	}
	if err != nil {
		return e.InternalServerError("", err)
	}
	return e.JSON(http.StatusOK, page)
}

func moderationCase(e *core.RequestEvent) error {
	kind, iri := e.Request.URL.Query().Get("kind"), e.Request.URL.Query().Get("iri")
	if !moderation.ValidKind(kind) || iri == "" {
		return e.BadRequestError("kind or iri is missing or unknown", nil)
	}
	found, err := moderation.LoadCase(e.App, kind, iri)
	if errors.Is(err, moderation.ErrNoCase) {
		return e.NotFoundError("", nil)
	}
	if err != nil {
		return e.InternalServerError("", err)
	}
	return e.JSON(http.StatusOK, found)
}

func moderationResolve(e *core.RequestEvent) error {
	var body struct {
		Kind      string `json:"kind"`
		IRI       string `json:"iri"`
		SeenUntil string `json:"seen_until"`
	}
	if err := e.BindBody(&body); err != nil {
		return e.BadRequestError("unreadable request", nil)
	}
	if !moderation.ValidKind(body.Kind) || body.IRI == "" {
		return e.BadRequestError("kind or iri is missing or unknown", nil)
	}
	exists, err := moderation.HasReports(e.App, body.Kind, body.IRI)
	if err != nil {
		return e.InternalServerError("", err)
	}
	if !exists {
		return e.NotFoundError("", nil)
	}
	resolved, stillOpen, err := moderation.Dismiss(e.App, body.Kind, body.IRI, body.SeenUntil)
	if errors.Is(err, moderation.ErrBadSeenUntil) {
		return e.BadRequestError("seen_until is not a time of the case", nil)
	}
	if err != nil {
		return e.InternalServerError("", err)
	}
	return e.JSON(http.StatusOK, map[string]int64{"resolved": resolved, "still_open": stillOpen})
}

func moderationReopen(e *core.RequestEvent) error {
	result, err := moderation.Reopen(e.App, e.Request.PathValue("id"))
	if errors.Is(err, moderation.ErrNoReport) {
		return e.NotFoundError("", nil)
	}
	if err != nil {
		return e.InternalServerError("", err)
	}
	if result.Conflict != "" {
		return e.JSON(http.StatusConflict, map[string]string{
			"code": "reopen_conflict", "report": result.Conflict, "kind": result.Kind, "iri": result.IRI,
		})
	}
	return e.JSON(http.StatusOK, map[string]bool{"reopened": result.Reopened, "already_open": result.AlreadyOpen})
}

func moderationReopenCase(e *core.RequestEvent) error {
	var body struct {
		Kind string `json:"kind"`
		IRI  string `json:"iri"`
	}
	if err := e.BindBody(&body); err != nil {
		return e.BadRequestError("unreadable request", nil)
	}
	if !moderation.ValidKind(body.Kind) || body.IRI == "" {
		return e.BadRequestError("kind or iri is missing or unknown", nil)
	}
	exists, err := moderation.HasReports(e.App, body.Kind, body.IRI)
	if err != nil {
		return e.InternalServerError("", err)
	}
	if !exists {
		return e.NotFoundError("", nil)
	}
	result, err := moderation.ReopenCase(e.App, body.Kind, body.IRI)
	if err != nil {
		return e.InternalServerError("", err)
	}
	return e.JSON(http.StatusOK, map[string]any{"reopened": result.Reopened, "already_open": result.AlreadyOpen})
}
