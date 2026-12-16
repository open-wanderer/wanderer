package routes

import (
	"errors"
	"net/http"

	"pocketbase/moderation"

	"github.com/pocketbase/pocketbase/core"
)

// moderationDeleteRoutes are the routes that remove content. They are
// appended to the table of moderationAPIRoutes, so they are registered behind
// superuser authentication like every other route of the page.
func moderationDeleteRoutes() []moderationRoute {
	return []moderationRoute{
		{http.MethodGet, "/moderation/api/impact", moderationImpact},
		{http.MethodPost, "/moderation/api/delete", moderationDelete},
		{http.MethodPost, "/moderation/api/allow-again", moderationAllowAgain},
	}
}

// contentTarget checks the kind and address of a request that acts on content.
func contentTarget(e *core.RequestEvent, kind, iri string) error {
	if !moderation.ValidKind(kind) || kind == "actor" || iri == "" {
		return e.BadRequestError("kind or iri is missing or is not content", nil)
	}
	return nil
}

func moderationImpact(e *core.RequestEvent) error {
	kind, iri := e.Request.URL.Query().Get("kind"), e.Request.URL.Query().Get("iri")
	if err := contentTarget(e, kind, iri); err != nil {
		return err
	}
	impact, err := moderation.LoadImpact(e.App, kind, iri)
	if err != nil {
		return e.InternalServerError("", err)
	}
	return e.JSON(http.StatusOK, impact)
}

func moderationDelete(e *core.RequestEvent) error {
	var body struct {
		Kind     string             `json:"kind"`
		IRI      string             `json:"iri"`
		Expected *moderation.Impact `json:"expected"`
	}
	if err := e.BindBody(&body); err != nil {
		return e.BadRequestError("unreadable request", nil)
	}
	if err := contentTarget(e, body.Kind, body.IRI); err != nil {
		return err
	}
	exists, err := moderation.HasReports(e.App, body.Kind, body.IRI)
	if err != nil {
		return e.InternalServerError("", err)
	}
	if !exists {
		return e.NotFoundError("", nil)
	}

	result, err := moderation.DeleteTarget(e.App, body.Kind, body.IRI, body.Expected)
	switch {
	case errors.Is(err, moderation.ErrNumbersMissing), errors.Is(err, moderation.ErrLocalAddress):
		return e.BadRequestError("a remote copy is deleted with the numbers that were shown", nil)
	case errors.Is(err, moderation.ErrCaseChanged):
		return e.JSON(http.StatusConflict, map[string]any{"code": "case_changed", "impact": result.Impact})
	case err != nil:
		return e.InternalServerError("", err)
	}
	return e.JSON(http.StatusOK, map[string]any{"outcome": result.Outcome, "resolved": result.Resolved})
}

func moderationAllowAgain(e *core.RequestEvent) error {
	var body struct {
		Kind string `json:"kind"`
		IRI  string `json:"iri"`
	}
	if err := e.BindBody(&body); err != nil {
		return e.BadRequestError("unreadable request", nil)
	}
	if err := contentTarget(e, body.Kind, body.IRI); err != nil {
		return err
	}
	exists, err := moderation.HasReports(e.App, body.Kind, body.IRI)
	if err != nil {
		return e.InternalServerError("", err)
	}
	if !exists {
		return e.NotFoundError("", nil)
	}

	lifted, err := moderation.AllowAgain(e.App, body.Kind, body.IRI)
	switch {
	case errors.Is(err, moderation.ErrCaseOpen):
		return e.JSON(http.StatusConflict, map[string]string{"code": "case_open"})
	case err != nil:
		return e.InternalServerError("", err)
	}
	return e.JSON(http.StatusOK, map[string]bool{"lifted": lifted})
}
