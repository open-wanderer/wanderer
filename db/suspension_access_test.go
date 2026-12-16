package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
)

const credentialPassword = "password-12345"

// credUser is a user with a password, an actor, a session token and an API key.
type credUser struct {
	user  *core.Record
	actor *core.Record
	token string
	key   string
}

type credWorld struct {
	t   *testing.T
	f   *recordHooksFixture
	api *blockAPI
	n   int
}

// newCredWorld serves the routes of main.go and PocketBase's own over the real
// schema, with the event hooks bound as they are in production, plus one route
// that hands out a session the way the OAuth2 flow ends.
func newCredWorld(t *testing.T) *credWorld {
	t.Helper()
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", "fde406459dc1f6ca6f348e1f44a9a2af")
	f := newRecordHooksFixture(t)
	f.bindHooks()
	router, err := apis.NewRouter(f.app)
	if err != nil {
		t.Fatal(err)
	}
	se := &core.ServeEvent{App: f.app, Router: router}
	registerRoutes(se, nil)
	router.POST("/test/oauth2/{id}", func(e *core.RequestEvent) error {
		user, err := e.App.FindRecordById("users", e.Request.PathValue("id"))
		if err != nil {
			return err
		}
		return apis.RecordAuthResponse(e, user, "oauth2", nil)
	})
	mux, err := router.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	return &credWorld{t: t, f: f, api: &blockAPI{t: t, f: f, mux: mux}}
}

func (w *credWorld) newUser(name string) *credUser {
	w.t.Helper()
	w.n++
	users, err := w.f.app.FindCollectionByNameOrId("users")
	if err != nil {
		w.t.Fatal(err)
	}
	user := core.NewRecord(users)
	user.SetEmail(name + "@example.com")
	user.SetPassword(credentialPassword)
	user.Set("username", name)
	user.SetVerified(true)
	if err := w.f.app.SaveNoValidate(user); err != nil {
		w.t.Fatal(err)
	}
	// Saving a user creates its actor.
	actor, err := w.f.app.FindFirstRecordByData("activitypub_actors", "user", user.Id)
	if err != nil {
		w.t.Fatal(err)
	}
	token, err := user.NewAuthToken()
	if err != nil {
		w.t.Fatal(err)
	}
	// The create hook mints the key and keeps its plain text on the record.
	key := w.f.save("api_tokens", map[string]any{"name": "key", "user": user.Id}).GetString("rawToken")
	if key == "" {
		w.t.Fatal("the create hook returned no key")
	}
	return &credUser{user: user, actor: actor, token: token, key: key}
}

func (w *credWorld) suspend(u *credUser) { setSuspension(w.t, w.f.app, u.actor, true, false) }
func (w *credWorld) lift(u *credUser)    { setSuspension(w.t, w.f.app, u.actor, false, false) }

func (w *credWorld) lastUsed(u *credUser) string {
	w.t.Helper()
	var value string
	if err := w.f.app.DB().NewQuery("SELECT last_used FROM api_tokens WHERE user = {:user}").
		Bind(dbx.Params{"user": u.user.Id}).Row(&value); err != nil {
		w.t.Fatal(err)
	}
	return value
}

func (w *credWorld) secrets(u *credUser) string {
	w.t.Helper()
	var tokenKey, password string
	if err := w.f.app.DB().NewQuery("SELECT tokenKey, password FROM users WHERE id = {:id}").
		Bind(dbx.Params{"id": u.user.Id}).Row(&tokenKey, &password); err != nil {
		w.t.Fatal(err)
	}
	return tokenKey + "|" + password
}

type refusalBody struct {
	Status  int    `json:"status"`
	Message string `json:"message"`
	Data    struct {
		Account struct {
			Code    string `json:"code"`
			Message string `json:"message"`
		} `json:"account"`
	} `json:"data"`
}

// requireRefusal fails unless the answer is the coded 403.
func requireRefusal(t *testing.T, what string, status int, body []byte) {
	t.Helper()
	var refusal refusalBody
	if err := json.Unmarshal(body, &refusal); err != nil {
		t.Errorf("%s: %d %s", what, status, body)
		return
	}
	if status != http.StatusForbidden || refusal.Message != "This account is suspended." ||
		refusal.Data.Account.Code != "account_suspended" || refusal.Data.Account.Message != "This account is suspended." {
		t.Errorf("%s = %d %s, want 403 with the code account_suspended", what, status, body)
	}
}

func requireNoRefusal(t *testing.T, what string, status int, body []byte) {
	t.Helper()
	if status == http.StatusForbidden && strings.Contains(string(body), "account_suspended") {
		t.Errorf("%s = %d %s, want an answer as for any active user", what, status, body)
	}
}

// credPaths lists every way to sign in or to act. Each takes the credentials
// of one user and returns the answer.
func credPaths(w *credWorld) []struct {
	name string
	call func(u *credUser) (int, []byte)
} {
	return []struct {
		name string
		call func(u *credUser) (int, []byte)
	}{
		{"password sign-in", func(u *credUser) (int, []byte) {
			return w.api.do(http.MethodPost, "/api/collections/users/auth-with-password", "",
				map[string]string{"identity": u.user.Email(), "password": credentialPassword})
		}},
		{"OAuth2 sign-in", func(u *credUser) (int, []byte) {
			return w.api.do(http.MethodPost, "/test/oauth2/"+u.user.Id, "", nil)
		}},
		{"auth-refresh", func(u *credUser) (int, []byte) {
			return w.api.do(http.MethodPost, "/api/collections/users/auth-refresh", u.token, nil)
		}},
		{"existing token on GET trails", func(u *credUser) (int, []byte) {
			return w.api.do(http.MethodGet, "/api/collections/trails/records", u.token, nil)
		}},
		{"PATCH own user", func(u *credUser) (int, []byte) {
			return w.api.do(http.MethodPatch, "/api/collections/users/records/"+u.user.Id, u.token, map[string]string{"name": "Changed"})
		}},
		{"POST files token", func(u *credUser) (int, []byte) {
			return w.api.do(http.MethodPost, "/api/files/token", u.token, nil)
		}},
		{"POST realtime", func(u *credUser) (int, []byte) {
			return w.api.do(http.MethodPost, "/api/realtime", u.token, map[string]any{"clientId": "none", "subscriptions": []string{"trails"}})
		}},
		{"POST user email", func(u *credUser) (int, []byte) {
			return w.api.do(http.MethodPost, "/user/email", u.token, map[string]string{"email": "new-" + u.user.Email(), "password": "wrong-password"})
		}},
		{"GET search token", func(u *credUser) (int, []byte) {
			return w.api.do(http.MethodGet, "/search/token", u.token, nil)
		}},
		{"POST auth token with an API key", func(u *credUser) (int, []byte) {
			return w.api.do(http.MethodPost, "/auth/token", "", map[string]string{"api_token": u.key})
		}},
		// Last, because it removes the user.
		{"DELETE own user", func(u *credUser) (int, []byte) {
			return w.api.do(http.MethodDelete, "/api/collections/users/records/"+u.user.Id, u.token, nil)
		}},
	}
}

func TestSuspensionCredentials(t *testing.T) {
	w := newCredWorld(t)
	for _, path := range credPaths(w) {
		t.Run(path.name, func(t *testing.T) {
			active, target := w.newUser("active"+fmt.Sprint(w.n)), w.newUser("target"+fmt.Sprint(w.n))

			activeStatus, activeBody := path.call(active)
			requireNoRefusal(t, "an active user", activeStatus, activeBody)
			if activeStatus >= 500 && path.name != "GET search token" {
				t.Fatalf("an active user gets %d %s", activeStatus, activeBody)
			}
			secrets := w.secrets(target)
			lastUsed := w.lastUsed(target)

			w.suspend(target)
			status, body := path.call(target)
			requireRefusal(t, path.name+" as a suspended user", status, body)
			if w.secrets(target) != secrets {
				t.Error("the password or the token key changed while suspended")
			}
			if path.name == "POST auth token with an API key" && w.lastUsed(target) != lastUsed {
				t.Errorf("last_used moved from %q to %q while suspended", lastUsed, w.lastUsed(target))
			}
			if path.name == "DELETE own user" {
				if _, err := w.f.app.FindRecordById("users", target.user.Id); err != nil {
					t.Errorf("a suspended user deleted the account: %v", err)
				}
			}

			w.lift(target)
			status, body = path.call(target)
			requireNoRefusal(t, path.name+" after the lift", status, body)
			if status != activeStatus {
				t.Errorf("%s after the lift = %d %s, want the status %d an active user gets", path.name, status, body, activeStatus)
			}
			if path.name != "DELETE own user" && w.secrets(target) != secrets {
				t.Error("the password or the token key changed over the suspension")
			}
		})
	}

	t.Run("the same session works again after the lift", func(t *testing.T) {
		u := w.newUser("session")
		w.suspend(u)
		if status, body := w.api.do(http.MethodGet, "/api/collections/trails/records", u.token, nil); status != http.StatusForbidden {
			t.Fatalf("suspended = %d %s", status, body)
		}
		w.lift(u)
		if status, body := w.api.do(http.MethodGet, "/api/collections/trails/records", u.token, nil); status != http.StatusOK {
			t.Errorf("the old token answers %d %s after the lift", status, body)
		}
		if status, body := w.api.do(http.MethodPost, "/auth/token", "", map[string]string{"api_token": u.key}); status != http.StatusOK {
			t.Errorf("the old API key answers %d %s after the lift", status, body)
		}
	})

	t.Run("an origin suspension refuses as well", func(t *testing.T) {
		u := w.newUser("origin")
		setSuspension(t, w.f.app, u.actor, false, true)
		status, body := w.api.do(http.MethodGet, "/api/collections/trails/records", u.token, nil)
		requireRefusal(t, "origin side", status, body)
		status, body = w.api.do(http.MethodPost, "/api/collections/users/auth-with-password", "",
			map[string]string{"identity": u.user.Email(), "password": credentialPassword})
		requireRefusal(t, "origin side password sign-in", status, body)
	})

	t.Run("wrong credentials reveal nothing", func(t *testing.T) {
		suspended, active := w.newUser("wrongsuspended"), w.newUser("wrongactive")
		w.suspend(suspended)
		answer := func(identity string) (int, string) {
			status, body := w.api.do(http.MethodPost, "/api/collections/users/auth-with-password", "",
				map[string]string{"identity": identity, "password": "not-the-password"})
			return status, string(body)
		}
		wantStatus, wantBody := answer(active.user.Email())
		if wantStatus != http.StatusBadRequest {
			t.Fatalf("a wrong password answers %d %s", wantStatus, wantBody)
		}
		for name, identity := range map[string]string{"suspended": suspended.user.Email(), "unknown": "nobody@example.com"} {
			if status, body := answer(identity); status != wantStatus || body != wantBody {
				t.Errorf("a wrong password for a %s account answers %d %s, want %d %s", name, status, body, wantStatus, wantBody)
			}
		}

		keyAnswer := func(key string) (int, string) {
			status, body := w.api.do(http.MethodPost, "/auth/token", "", map[string]string{"api_token": key})
			return status, string(body)
		}
		wantStatus, wantBody = keyAnswer("wanderer_key_unknown")
		if wantStatus != http.StatusUnauthorized {
			t.Fatalf("an unknown key answers %d %s", wantStatus, wantBody)
		}
		// An expired key of a suspended user is told apart from nothing but
		// the same expired key of an active user.
		for name, u := range map[string]*credUser{"suspended": suspended, "active": active} {
			if _, err := w.f.app.DB().NewQuery("UPDATE api_tokens SET expiration = {:at} WHERE user = {:user}").
				Bind(dbx.Params{"at": time.Now().Add(-time.Hour).UTC().Format("2006-01-02 15:04:05.000Z"), "user": u.user.Id}).Execute(); err != nil {
				t.Fatal(err)
			}
			status, body := keyAnswer(u.key)
			if status != http.StatusUnauthorized || !strings.Contains(body, "Key has expired") || strings.Contains(body, "suspended") {
				t.Errorf("an expired key of a %s user answers %d %s", name, status, body)
			}
		}
	})

	t.Run("requests that are not a suspended user pass", func(t *testing.T) {
		other := w.newUser("bystander")
		admin := w.f.save("_superusers", map[string]any{"email": "root@example.com", "password": "test-password"})
		adminToken, err := admin.NewAuthToken()
		if err != nil {
			t.Fatal(err)
		}
		suspended := w.newUser("sidelined")
		w.suspend(suspended)
		for name, token := range map[string]string{"anonymous": "", "superuser": adminToken, "another user": other.token} {
			if status, body := w.api.do(http.MethodGet, "/api/collections/trails/records", token, nil); status != http.StatusOK {
				t.Errorf("%s = %d %s", name, status, body)
			}
			if status, body := w.api.do(http.MethodGet, "/health", token, nil); status != http.StatusOK {
				t.Errorf("%s on /health = %d %s", name, status, body)
			}
		}
		w.lift(suspended)
	})

	t.Run("a user without an actor is not suspended", func(t *testing.T) {
		u := w.newUser("bare")
		if _, err := w.f.app.DB().NewQuery("DELETE FROM activitypub_actors WHERE user = {:id}").Bind(dbx.Params{"id": u.user.Id}).Execute(); err != nil {
			t.Fatal(err)
		}
		if status, body := w.api.do(http.MethodGet, "/health", u.token, nil); status != http.StatusOK {
			t.Errorf("a user without an actor = %d %s", status, body)
		}
	})

	t.Run("a state that cannot be read refuses the request", func(t *testing.T) {
		u := w.newUser("unreadable")
		if status, body := w.api.do(http.MethodGet, "/health", u.token, nil); status != http.StatusOK {
			t.Fatalf("before = %d %s", status, body)
		}
		if _, err := w.f.app.DB().NewQuery("ALTER TABLE activitypub_actors RENAME COLUMN suspended_at TO suspended_at_gone").Execute(); err != nil {
			t.Fatal(err)
		}
		status, body := w.api.do(http.MethodGet, "/health", u.token, nil)
		if _, err := w.f.app.DB().NewQuery("ALTER TABLE activitypub_actors RENAME COLUMN suspended_at_gone TO suspended_at").Execute(); err != nil {
			t.Fatal(err)
		}
		if status != http.StatusInternalServerError {
			t.Errorf("with an unreadable state the request answers %d %s, want 500", status, body)
		}
		if status, body := w.api.do(http.MethodGet, "/health", u.token, nil); status != http.StatusOK {
			t.Errorf("after the repair = %d %s", status, body)
		}
	})
}

// The refusal of the sign-in hook comes before any token is issued.
func TestSuspensionSignInIssuesNoToken(t *testing.T) {
	w := newCredWorld(t)
	u := w.newUser("notoken")
	w.suspend(u)
	for _, path := range []struct{ method, url string }{
		{http.MethodPost, "/api/collections/users/auth-with-password"},
		{http.MethodPost, "/test/oauth2/" + u.user.Id},
	} {
		status, body := w.api.do(path.method, path.url, "", map[string]string{"identity": u.user.Email(), "password": credentialPassword})
		if status == http.StatusOK || bytes.Contains(body, []byte(`"token"`)) {
			t.Errorf("%s answers %d %s and hands out a token", path.url, status, body)
		}
	}
}
