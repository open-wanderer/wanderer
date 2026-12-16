package routes

import (
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/pocketbase/pocketbase/core"
	pbtests "github.com/pocketbase/pocketbase/tests"
	"github.com/pocketbase/pocketbase/tools/router"
	"github.com/pocketbase/pocketbase/tools/security"
)

// The web hook turns a 401 from /auth/token into a 401 for the API client and
// anything else into a 500, so every rejected token must answer 401 here.

func setupAuthTokenTest(t *testing.T) *pbtests.TestApp {
	t.Helper()

	app, err := pbtests.NewTestApp(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(app.Cleanup)
	drainTestAppStartupLogs(t, app)

	users, err := app.FindCollectionByNameOrId("users")
	if err != nil {
		t.Fatal(err)
	}
	user := core.NewRecord(users)
	user.SetEmail("alice@example.com")
	user.SetPassword("password123")
	if err := app.Save(user); err != nil {
		t.Fatal(err)
	}

	actors := core.NewBaseCollection("activitypub_actors")
	actors.Fields.Add(
		&core.RelationField{Name: "user", CollectionId: users.Id, MaxSelect: 1},
		&core.DateField{Name: "suspended_at", Hidden: true},
		&core.BoolField{Name: "origin_suspended", Hidden: true},
	)
	if err := app.Save(actors); err != nil {
		t.Fatal(err)
	}
	actor := core.NewRecord(actors)
	actor.Set("user", user.Id)
	if err := app.Save(actor); err != nil {
		t.Fatal(err)
	}

	tokens := core.NewBaseCollection("api_tokens")
	tokens.Fields.Add(
		&core.TextField{Name: "token"},
		&core.DateField{Name: "expiration"},
		&core.DateField{Name: "last_used"},
		&core.RelationField{Name: "user", CollectionId: users.Id, MaxSelect: 1},
	)
	if err := app.Save(tokens); err != nil {
		t.Fatal(err)
	}

	for _, token := range []struct {
		value      string
		expiration time.Time
	}{
		{"wanderer_key_valid", time.Time{}},
		{"wanderer_key_future", time.Now().Add(time.Hour)},
		{"wanderer_key_expired", time.Now().Add(-time.Hour)},
	} {
		record := core.NewRecord(tokens)
		record.Set("token", security.SHA256(token.value))
		record.Set("user", user.Id)
		if !token.expiration.IsZero() {
			record.Set("expiration", token.expiration)
		}
		if err := app.Save(record); err != nil {
			t.Fatal(err)
		}
	}

	return app
}

func postAuthToken(t *testing.T, app core.App, body string) int {
	t.Helper()

	e := &core.RequestEvent{App: app}
	e.Request = httptest.NewRequest(http.MethodPost, "/auth/token", strings.NewReader(body))
	e.Request.Header.Set("Content-Type", "application/json")
	response := httptest.NewRecorder()
	e.Response = response
	if err := AuthToken(e); err != nil {
		var apiErr *router.ApiError
		if !errors.As(err, &apiErr) {
			t.Fatal(err)
		}
		return apiErr.Status
	}
	return response.Code
}

func TestAuthTokenStatus(t *testing.T) {
	app := setupAuthTokenTest(t)

	for _, tt := range []struct {
		name, body string
		want       int
	}{
		{"valid token", `{"api_token":"wanderer_key_valid"}`, http.StatusOK},
		{"token expiring later", `{"api_token":"wanderer_key_future"}`, http.StatusOK},
		{"unknown or revoked token", `{"api_token":"wanderer_key_bogus"}`, http.StatusUnauthorized},
		{"expired token", `{"api_token":"wanderer_key_expired"}`, http.StatusUnauthorized},
		{"unreadable body", `{`, http.StatusBadRequest},
	} {
		t.Run(tt.name, func(t *testing.T) {
			if got := postAuthToken(t, app, tt.body); got != tt.want {
				t.Fatalf("status = %d, want %d", got, tt.want)
			}
		})
	}
}

func TestAuthTokenLookupFailureIsServerError(t *testing.T) {
	app := setupAuthTokenTest(t)
	if _, err := app.DB().NewQuery("DROP TABLE api_tokens").Execute(); err != nil {
		t.Fatal(err)
	}

	if got := postAuthToken(t, app, `{"api_token":"wanderer_key_valid"}`); got != http.StatusInternalServerError {
		t.Fatalf("status = %d, want 500", got)
	}
}

func TestAuthTokenSuspendedUser(t *testing.T) {
	app := setupAuthTokenTest(t)
	lastUsed := func() string {
		t.Helper()
		var value string
		if err := app.DB().NewQuery("SELECT last_used FROM api_tokens WHERE token = {:hash}").
			Bind(map[string]any{"hash": security.SHA256("wanderer_key_valid")}).Row(&value); err != nil {
			t.Fatal(err)
		}
		return value
	}
	setSuspended := func(at string) {
		t.Helper()
		if _, err := app.DB().NewQuery("UPDATE activitypub_actors SET suspended_at = {:at}").
			Bind(map[string]any{"at": at}).Execute(); err != nil {
			t.Fatal(err)
		}
	}

	setSuspended("2026-01-01 00:00:00.000Z")
	if got := postAuthToken(t, app, `{"api_token":"wanderer_key_valid"}`); got != http.StatusForbidden {
		t.Fatalf("status = %d for a suspended user, want 403", got)
	}
	if got := lastUsed(); got != "" {
		t.Errorf("last_used = %q, the key counted as used", got)
	}
	// An expired or unknown key says nothing about the account.
	for _, key := range []string{"wanderer_key_expired", "wanderer_key_bogus"} {
		if got := postAuthToken(t, app, `{"api_token":"`+key+`"}`); got != http.StatusUnauthorized {
			t.Errorf("%s answers %d, want 401", key, got)
		}
	}

	setSuspended("")
	if got := postAuthToken(t, app, `{"api_token":"wanderer_key_valid"}`); got != http.StatusOK {
		t.Fatalf("status = %d after the lift, want 200", got)
	}
	if lastUsed() == "" {
		t.Error("last_used stayed empty after a successful exchange")
	}
}
