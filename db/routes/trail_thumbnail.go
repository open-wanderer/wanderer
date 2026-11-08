package routes

import (
	"database/sql"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"strings"

	"pocketbase/util"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/router"
)

func SetTrailThumbnail(e *core.RequestEvent) error {
	if e.Auth == nil || e.Auth.Collection().Name != "users" {
		return e.UnauthorizedError("Unauthorized", nil)
	}
	trailID := e.Request.PathValue("id")
	if !trailRecordID.MatchString(trailID) {
		return e.BadRequestError("Invalid trail id", nil)
	}
	var data *struct {
		Asset *string `json:"asset"`
	}
	// PocketBase rewinds its request body reader on EOF, even when a
	// read returns both bytes and EOF. Buffer the small payload only once.
	const bodyLimit = 4096
	body, err := io.ReadAll(io.LimitReader(e.Request.Body, bodyLimit+1))
	if err != nil || len(body) > bodyLimit {
		return e.BadRequestError("Invalid thumbnail request", err)
	}
	if err := json.Unmarshal(body, &data); err != nil || data == nil {
		return e.BadRequestError("Invalid thumbnail request", err)
	}
	assetID := ""
	if data.Asset != nil {
		assetID = *data.Asset
		if !trailRecordID.MatchString(assetID) {
			return e.BadRequestError("Invalid asset id", nil)
		}
	}

	// Reject definitive denials from the authenticated request without
	// reserving the writer. Retry inconclusive lookup errors inside the
	// transaction, and never reuse this phase's allow result.
	if _, err := checkThumbnailTrailAccess(e, e.App, e.Auth, trailID); err != nil {
		var denial *router.ApiError
		if errors.As(err, &denial) {
			return denial
		}
	}

	token := e.Request.Header.Get("Authorization")
	if scheme, value, ok := strings.Cut(token, " "); ok && strings.EqualFold(scheme, "Bearer") {
		token = value
	}
	err = e.App.RunInTransaction(func(tx core.App) error {
		// Recheck the token, actor and share after acquiring the writer
		// transaction. Permission or trail membership can change while waiting.
		user, err := tx.FindAuthRecordByToken(token, core.TokenTypeAuth)
		if err != nil {
			return e.UnauthorizedError("Unauthorized", err)
		}
		info, err := checkThumbnailTrailAccess(e, tx, user, trailID)
		if err != nil {
			return err
		}

		return util.SelectTrailThumbnail(tx, trailID, assetID, func(tx core.App, selected, current *core.Record) error {
			return checkThumbnailLinkAccess(e, tx, info, selected, current)
		})
	})
	if errors.Is(err, util.ErrThumbnailAssetNotLinked) {
		return e.BadRequestError("Asset is not linked to trail", nil)
	}
	if err != nil {
		var apiErr *router.ApiError
		if errors.As(err, &apiErr) {
			return apiErr
		}
		return e.InternalServerError("Failed to update trail thumbnail", err)
	}
	return e.JSON(http.StatusOK, map[string]bool{"acknowledged": true})
}

func checkThumbnailTrailAccess(e *core.RequestEvent, app core.App, user *core.Record, trailID string) (*core.RequestInfo, error) {
	actor, err := app.FindFirstRecordByFilter("activitypub_actors", "user={:user} && is_local=true", dbx.Params{"user": user.Id})
	if errors.Is(err, sql.ErrNoRows) {
		return nil, e.UnauthorizedError("Unauthorized", nil)
	}
	if err != nil {
		return nil, err
	}
	trail, err := app.FindRecordById("trails", trailID)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, e.NotFoundError("", nil)
	}
	if err != nil {
		return nil, err
	}
	// Match the Web endpoint's normal record reads: no share token or
	// client-supplied query/body privileges are forwarded to these rules.
	info := &core.RequestInfo{Auth: user, Method: http.MethodGet, Context: core.RequestInfoContextDefault}
	visible, err := app.CanAccessRecord(trail, info, trail.Collection().ViewRule)
	if err != nil {
		return nil, err
	}
	if !visible {
		return nil, e.NotFoundError("", nil)
	}
	if trail.GetString("author") != actor.Id {
		_, err := app.FindFirstRecordByFilter("trail_share", "trail={:trail} && actor={:actor} && permission='edit'", dbx.Params{"trail": trailID, "actor": actor.Id})
		if errors.Is(err, sql.ErrNoRows) {
			return nil, e.ForbiddenError("Insufficient permissions for trail", nil)
		}
		if err != nil {
			return nil, err
		}
	}
	return info, nil
}

func checkThumbnailLinkAccess(e *core.RequestEvent, app core.App, info *core.RequestInfo, selected, current *core.Record) error {
	if selected != nil {
		visible, err := app.CanAccessRecord(selected, info, selected.Collection().ListRule)
		if err != nil {
			return err
		}
		if !visible {
			return util.ErrThumbnailAssetNotLinked
		}
		if current != nil && selected.Id == current.Id {
			return nil
		}
	}
	canWrite := func(link *core.Record, marked bool) error {
		rule := link.Collection().UpdateRule
		if rule == nil {
			return e.ForbiddenError("Insufficient permissions for trail", nil)
		}
		patch := info.Clone()
		patch.Method = http.MethodPatch
		patch.Body = map[string]any{"is_thumbnail": marked}
		allowed, err := app.CanAccessRecord(link, patch, rule)
		if err != nil {
			return err
		}
		if !allowed {
			return e.NotFoundError("", nil)
		}
		return nil
	}
	if current != nil {
		visible, err := app.CanAccessRecord(current, info, current.Collection().ListRule)
		if err != nil {
			return err
		}
		if !visible {
			return e.NotFoundError("", nil)
		}
		if err := canWrite(current, false); err != nil {
			return err
		}
	}
	if selected != nil {
		return canWrite(selected, true)
	}
	return nil
}
