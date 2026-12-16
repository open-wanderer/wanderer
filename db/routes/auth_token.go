package routes

import (
	"database/sql"
	"errors"
	"net/http"
	"pocketbase/util"
	"time"

	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/security"
)

func AuthToken(e *core.RequestEvent) error {
	var data struct {
		APIToken string `json:"api_token"`
	}
	if err := e.BindBody(&data); err != nil {
		return apis.NewBadRequestError("Failed to read request data", err)
	}

	hashedAPIToken := security.SHA256(data.APIToken)

	tokenRecord, err := e.App.FindFirstRecordByFilter(
		"api_tokens",
		"token = {:hash}",
		map[string]any{"hash": hashedAPIToken},
	)

	if errors.Is(err, sql.ErrNoRows) {
		return apis.NewUnauthorizedError("Invalid or revoked API token", nil)
	}
	if err != nil {
		// A failed lookup says nothing about the token; a 401 would make
		// clients discard a token that is still valid.
		return apis.NewInternalServerError("Failed to look up API token", err)
	}
	if !tokenRecord.GetDateTime("expiration").IsZero() &&
		tokenRecord.GetDateTime("expiration").Time().Before(time.Now()) {
		return apis.NewUnauthorizedError("Key has expired", nil)
	}

	userRecord, err := e.App.FindRecordById("users", tokenRecord.GetString("user"))
	if errors.Is(err, sql.ErrNoRows) {
		return apis.NewUnauthorizedError("Invalid or revoked API token", nil)
	}
	if err != nil {
		return apis.NewInternalServerError("Failed to look up API token", err)
	}

	// A suspended user is told so before the key counts as used.
	suspended, err := util.UserSuspended(e.App, userRecord.Id)
	if err != nil {
		return apis.NewInternalServerError("Failed to check the account state", err)
	}
	if suspended {
		return util.SuspendedRefusal()
	}

	tokenRecord.Set("last_used", time.Now())
	if err := e.App.Save(tokenRecord); err != nil {
		return err
	}

	token, err := userRecord.NewAuthToken()
	if err != nil {
		return err
	}
	return e.JSON(http.StatusOK, map[string]any{
		"token":  token,
		"record": userRecord,
	})
}
