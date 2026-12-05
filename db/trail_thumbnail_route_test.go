package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"pocketbase/routes"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
)

func thumbnailRouter(t *testing.T, app core.App, entered func(*core.RequestEvent)) http.Handler {
	t.Helper()
	router, err := apis.NewRouter(app)
	if err != nil {
		t.Fatal(err)
	}
	router.PATCH("/trail/{id}/thumbnail", func(e *core.RequestEvent) error {
		if entered != nil {
			entered(e)
		}
		return routes.SetTrailThumbnail(e)
	})
	handler, err := router.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	return handler
}

func thumbnailAuth(t *testing.T, app core.App, actor *core.Record) string {
	t.Helper()
	user, err := app.FindRecordById("users", actor.GetString("user"))
	if err != nil {
		t.Fatal(err)
	}
	token, err := user.NewAuthToken()
	if err != nil {
		t.Fatal(err)
	}
	return token
}

func thumbnailRequest(handler http.Handler, token, trail, body string) *httptest.ResponseRecorder {
	request := httptest.NewRequest(http.MethodPatch, "/trail/"+trail+"/thumbnail", strings.NewReader(body))
	request.Header.Set("Authorization", token)
	request.Header.Set("Content-Type", "application/json")
	response := httptest.NewRecorder()
	handler.ServeHTTP(response, request)
	return response
}

func requireThumbnailStatus(t *testing.T, response *httptest.ResponseRecorder, status int) {
	t.Helper()
	if response.Code != status {
		t.Fatalf("status=%d, want %d: %s", response.Code, status, response.Body)
	}
	if status == http.StatusOK {
		var ack map[string]bool
		if err := json.Unmarshal(response.Body.Bytes(), &ack); err != nil || !ack["acknowledged"] || len(ack) != 1 {
			t.Fatalf("invalid acknowledgement: %s (%v)", response.Body, err)
		}
	}
}

func thumbnailSelection(app core.App, trailID string) (string, error) {
	links, err := app.FindRecordsByFilter("trail_assets", "trail={:trail} && is_thumbnail=true", "", -1, 0, dbx.Params{"trail": trailID})
	if err != nil || len(links) == 0 {
		return "", err
	}
	if len(links) != 1 {
		return "", fmt.Errorf("found %d selected links", len(links))
	}
	return links[0].GetString("asset"), nil
}

func requireThumbnailSelection(t *testing.T, app core.App, trailID, want string) {
	t.Helper()
	if got, err := thumbnailSelection(app, trailID); got != want || err != nil {
		t.Fatalf("selected thumbnail=%q, want %q: %v", got, want, err)
	}
}

func TestTrailThumbnailRoutePermissions(t *testing.T) {
	f := newRecordHooksFixture(t)
	owner := f.localActor("owner")
	editor := f.localActor("editor")
	reader := f.localActor("reader")
	foreign := f.localActor("foreign")
	trail := f.save("trails", map[string]any{"author": owner.Id, "name": "Test trail"})
	private := f.save("trails", map[string]any{"author": foreign.Id, "name": "Private"})
	first, second, foreignPhoto := f.photo(owner), f.photo(editor), f.photo(foreign)
	firstLink := f.save("trail_assets", map[string]any{"trail": trail.Id, "asset": first.Id, "is_thumbnail": true})
	secondLink := f.save("trail_assets", map[string]any{"trail": trail.Id, "asset": second.Id})
	f.save("trail_assets", map[string]any{"trail": private.Id, "asset": foreignPhoto.Id, "is_thumbnail": true})
	share := f.save("trail_share", map[string]any{"trail": trail.Id, "actor": editor.Id, "permission": "edit"})
	f.save("trail_share", map[string]any{"trail": trail.Id, "actor": reader.Id, "permission": "view"})
	handler := thumbnailRouter(t, f.app, nil)
	ownerToken, editorToken := thumbnailAuth(t, f.app, owner), thumbnailAuth(t, f.app, editor)
	selectSecond := fmt.Sprintf(`{"asset":%q}`, second.Id)
	unknown := `{"asset":"unknown00000001"}`
	for _, tc := range []struct {
		name, token, trail, body string
		status                   int
	}{
		{"anonymous", "", trail.Id, selectSecond, 401},
		{"view share despite another active edit share", thumbnailAuth(t, f.app, reader), trail.Id, selectSecond, 403},
		{"private trail", thumbnailAuth(t, f.app, foreign), trail.Id, selectSecond, 404},
		{"missing trail", ownerToken, "missing00000001", selectSecond, 404},
		{"invalid trail", ownerToken, "invalid", selectSecond, 400},
		{"invalid asset", ownerToken, trail.Id, `{"asset":""}`, 400},
		{"non-object", ownerToken, trail.Id, `null`, 400},
		{"trailing body", ownerToken, trail.Id, `{} {}`, 400},
	} {
		t.Run(tc.name, func(t *testing.T) {
			requireThumbnailStatus(t, thumbnailRequest(handler, tc.token, tc.trail, tc.body), tc.status)
			requireThumbnailSelection(t, f.app, trail.Id, first.Id)
		})
	}
	requireUnlinked := func(body, unlinked string) {
		t.Helper()
		response := thumbnailRequest(handler, ownerToken, trail.Id, body)
		requireThumbnailStatus(t, response, http.StatusBadRequest)
		if response.Body.String() != unlinked {
			t.Fatalf("response exposed another link: %s", response.Body)
		}
		requireThumbnailSelection(t, f.app, trail.Id, first.Id)
	}
	unlinked := thumbnailRequest(handler, ownerToken, trail.Id, unknown)
	requireThumbnailStatus(t, unlinked, http.StatusBadRequest)
	requireUnlinked(fmt.Sprintf(`{"asset":%q}`, foreignPhoto.Id), unlinked.Body.String())
	collection := secondLink.Collection()
	readRule := collection.ListRule
	hiddenSecond := fmt.Sprintf("(%s) && id != %q", *readRule, secondLink.Id)
	collection.ListRule = &hiddenSecond
	if err := f.app.Save(collection); err != nil {
		t.Fatal(err)
	}
	requireUnlinked(selectSecond, unlinked.Body.String())
	collection.ListRule = readRule
	if err := f.app.Save(collection); err != nil {
		t.Fatal(err)
	}

	var writes atomic.Int32
	f.app.OnRecordAfterUpdateSuccess("trail_assets").BindFunc(func(e *core.RecordEvent) error {
		writes.Add(1)
		return e.Next()
	})
	// Exercise actual HTTP request framing as well as the in-process cases.
	server := httptest.NewServer(handler)
	t.Cleanup(server.Close)
	req, err := http.NewRequestWithContext(t.Context(), http.MethodPatch, server.URL+"/trail/"+trail.Id+"/thumbnail", strings.NewReader(selectSecond))
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("Authorization", "Bearer "+editorToken)
	req.Header.Set("Content-Type", "application/json")
	response, err := server.Client().Do(req)
	if err != nil {
		t.Fatal(err)
	}
	var ack map[string]bool
	err = json.NewDecoder(response.Body).Decode(&ack)
	response.Body.Close()
	if err != nil || response.StatusCode != http.StatusOK || !ack["acknowledged"] || len(ack) != 1 {
		t.Fatalf("HTTP selection did not succeed: status %d, body %v, error %v", response.StatusCode, ack, err)
	}
	requireThumbnailSelection(t, f.app, trail.Id, second.Id)
	requireThumbnailStatus(t, thumbnailRequest(handler, ownerToken, trail.Id, selectSecond), http.StatusOK)
	if writes.Load() != 2 {
		t.Fatalf("repeat selection performed writes: %d", writes.Load())
	}
	if err := f.app.Delete(share); err != nil {
		t.Fatal(err)
	}
	requireThumbnailStatus(t, thumbnailRequest(handler, editorToken, trail.Id, `{}`), http.StatusNotFound)
	requireThumbnailSelection(t, f.app, trail.Id, second.Id)
	requireThumbnailStatus(t, thumbnailRequest(handler, ownerToken, trail.Id, `{"asset":null}`), http.StatusOK)
	requireThumbnailStatus(t, thumbnailRequest(handler, ownerToken, trail.Id, `{}`), http.StatusOK)
	requireThumbnailSelection(t, f.app, trail.Id, "")
	requireThumbnailSelection(t, f.app, private.Id, foreignPhoto.Id)
	if writes.Load() != 3 || !f.exists(firstLink) || !f.exists(secondLink) {
		t.Fatal("clear/retry altered unrelated links or wrote twice")
	}
}

func TestTrailThumbnailRouteRollsBackClearAndSetFailures(t *testing.T) {
	f := newRecordHooksFixture(t)
	owner := f.localActor("owner")
	trail := f.save("trails", map[string]any{"author": owner.Id, "name": "Test trail"})
	first, second := f.photo(owner), f.photo(owner)
	f.save("trail_assets", map[string]any{"trail": trail.Id, "asset": first.Id, "is_thumbnail": true})
	f.save("trail_assets", map[string]any{"trail": trail.Id, "asset": second.Id})
	handler, token := thumbnailRouter(t, f.app, nil), thumbnailAuth(t, f.app, owner)
	var observed []string
	f.app.OnRecordAfterUpdateSuccess("trail_assets").BindFunc(func(e *core.RecordEvent) error {
		if e.App.TxInfo() != nil {
			t.Error("a success observer was given an open transaction")
		}
		got, err := thumbnailSelection(e.App, trail.Id)
		if err != nil {
			return err
		}
		observed = append(observed, got)
		return e.Next()
	})
	body := fmt.Sprintf(`{"asset":%q}`, second.Id)
	for _, setting := range []bool{false, true} {
		writes := 0
		h := f.app.OnRecordUpdate("trail_assets")
		id := h.BindFunc(func(e *core.RecordEvent) error {
			if err := e.Next(); err != nil {
				return err
			}
			writes++
			if e.Record.GetBool("is_thumbnail") == setting {
				return errors.New("injected thumbnail write failure")
			}
			return nil
		})
		requireThumbnailStatus(t, thumbnailRequest(handler, token, trail.Id, body), http.StatusInternalServerError)
		h.Unbind(id)
		if (!setting && writes != 1) || (setting && writes != 2) {
			t.Fatalf("injected failure did not follow the SQL %s: %d writes", map[bool]string{true: "set", false: "clear"}[setting], writes)
		}
		requireThumbnailSelection(t, f.app, trail.Id, first.Id)
		if len(observed) != 0 {
			t.Fatalf("rolled-back changes reached success observers: %v", observed)
		}
	}
	requireThumbnailStatus(t, thumbnailRequest(handler, token, trail.Id, body), http.StatusOK)
	if len(observed) != 2 || observed[0] != second.Id || observed[1] != second.Id {
		t.Fatalf("success observers saw a partial selection: %v", observed)
	}
}

func waitForThumbnailTest[T any](t *testing.T, values <-chan T) T {
	t.Helper()
	select {
	case value := <-values:
		return value
	case <-time.After(5 * time.Second):
		t.Fatal("timeout waiting for thumbnail request")
		var zero T
		return zero
	}
}

func TestTrailThumbnailRouteDenialsDoNotWaitForWriter(t *testing.T) {
	f := newRecordHooksFixture(t)
	owner, reader := f.localActor("owner"), f.localActor("reader")
	shared := f.save("trails", map[string]any{"author": owner.Id, "name": "Shared"})
	private := f.save("trails", map[string]any{"author": owner.Id, "name": "Private"})
	f.save("trail_share", map[string]any{"trail": shared.Id, "actor": reader.Id, "permission": "view"})
	photo := f.photo(owner)
	f.save("trail_assets", map[string]any{"trail": shared.Id, "asset": photo.Id, "is_thumbnail": true})
	handler, token := thumbnailRouter(t, f.app, nil), thumbnailAuth(t, f.app, reader)
	var pending <-chan *httptest.ResponseRecorder
	err := f.app.RunInTransaction(func(tx core.App) error {
		// Hold the actual SQLite writer with an independent mutation.
		if _, err := tx.DB().Update("trails", dbx.Params{"name": "Writer held"}, dbx.HashExp{"id": private.Id}).Execute(); err != nil {
			return err
		}
		for _, tc := range []struct {
			trail   string
			status  int
			message string
		}{
			{shared.Id, http.StatusForbidden, "Insufficient permissions for trail."},
			{private.Id, http.StatusNotFound, "The requested resource wasn't found."},
			{"missing00000001", http.StatusNotFound, "The requested resource wasn't found."},
		} {
			result := make(chan *httptest.ResponseRecorder, 1)
			go func() { result <- thumbnailRequest(handler, token, tc.trail, `{}`) }()
			select {
			case response := <-result:
				var denial struct {
					Message string         `json:"message"`
					Data    map[string]any `json:"data"`
				}
				if err := json.Unmarshal(response.Body.Bytes(), &denial); err != nil || response.Code != tc.status || denial.Message != tc.message || len(denial.Data) != 0 {
					return fmt.Errorf("wanted %d %q while the writer was held, got %d %s", tc.status, tc.message, response.Code, response.Body)
				}
			case <-time.After(5 * time.Second):
				pending = result
				return fmt.Errorf("denial %d waited for the SQLite writer", tc.status)
			}
		}
		return nil
	})
	if pending != nil {
		waitForThumbnailTest(t, pending) // Drain a regressed request after releasing the writer.
	}
	if err != nil {
		t.Fatal(err)
	}
	requireThumbnailSelection(t, f.app, shared.Id, photo.Id)
}

func TestTrailThumbnailRouteSerializesCompetingSelections(t *testing.T) {
	f := newRecordHooksFixture(t)
	owner, editor := f.localActor("owner"), f.localActor("editor")
	trail := f.save("trails", map[string]any{"author": owner.Id, "name": "Test trail"})
	f.save("trail_share", map[string]any{"trail": trail.Id, "actor": editor.Id, "permission": "edit"})
	first, second, third := f.photo(owner), f.photo(owner), f.photo(editor)
	f.save("trail_assets", map[string]any{"trail": trail.Id, "asset": first.Id, "is_thumbnail": true})
	f.save("trail_assets", map[string]any{"trail": trail.Id, "asset": second.Id})
	f.save("trail_assets", map[string]any{"trail": trail.Id, "asset": third.Id})
	ownerToken, editorToken := thumbnailAuth(t, f.app, owner), thumbnailAuth(t, f.app, editor)
	cleared, entered, resume := make(chan error, 1), make(chan bool, 1), make(chan struct{})
	var once sync.Once
	release := func() { once.Do(func() { close(resume) }) }
	defer release()
	f.app.OnRecordUpdate("trail_assets").BindFunc(func(e *core.RecordEvent) error {
		if e.Record.GetString("asset") == second.Id && e.Record.GetBool("is_thumbnail") {
			marked, err := thumbnailSelection(e.App, trail.Id)
			if e.App.TxInfo() == nil || marked != "" {
				err = fmt.Errorf("clear did not precede set inside the transaction: %q", marked)
			}
			cleared <- err
			<-resume
		}
		return e.Next()
	})
	handler := thumbnailRouter(t, f.app, func(e *core.RequestEvent) {
		if e.Request.Header.Get("Authorization") == editorToken {
			entered <- e.Auth != nil
		}
	})
	selectAsync := func(token, asset string) <-chan *httptest.ResponseRecorder {
		result := make(chan *httptest.ResponseRecorder, 1)
		go func() { result <- thumbnailRequest(handler, token, trail.Id, fmt.Sprintf(`{"asset":%q}`, asset)) }()
		return result
	}
	firstRequest := selectAsync(ownerToken, second.Id)
	if err := waitForThumbnailTest(t, cleared); err != nil {
		t.Fatal(err)
	}
	secondRequest := selectAsync(editorToken, third.Id)
	if !waitForThumbnailTest(t, entered) {
		t.Fatal("competing editor was not authenticated")
	}
	requireThumbnailSelection(t, f.app, trail.Id, first.Id)
	release()
	requireThumbnailStatus(t, waitForThumbnailTest(t, firstRequest), http.StatusOK)
	requireThumbnailStatus(t, waitForThumbnailTest(t, secondRequest), http.StatusOK)
	requireThumbnailSelection(t, f.app, trail.Id, third.Id)
}

type thumbnailWriterProbe struct {
	core.App
	waiting chan<- struct{}
}

func (p thumbnailWriterProbe) RunInTransaction(fn func(core.App) error) error {
	p.waiting <- struct{}{}
	return p.App.RunInTransaction(fn)
}

func TestTrailThumbnailRouteRechecksQueuedRequests(t *testing.T) {
	for _, change := range []string{"share", "membership", "token"} {
		t.Run(change, func(t *testing.T) {
			f := newRecordHooksFixture(t)
			owner, editor := f.localActor("owner"), f.localActor("editor")
			trail := f.save("trails", map[string]any{"author": owner.Id, "name": "Public trail", "public": true})
			share := f.save("trail_share", map[string]any{"trail": trail.Id, "actor": editor.Id, "permission": "edit"})
			first, second := f.photo(owner), f.photo(editor)
			f.save("trail_assets", map[string]any{"trail": trail.Id, "asset": first.Id, "is_thumbnail": true})
			link := f.save("trail_assets", map[string]any{"trail": trail.Id, "asset": second.Id})
			token := thumbnailAuth(t, f.app, editor)
			waiting := make(chan struct{}, 1)
			handler := thumbnailRouter(t, f.app, func(e *core.RequestEvent) {
				e.App = thumbnailWriterProbe{App: e.App, waiting: waiting}
			})
			result := make(chan *httptest.ResponseRecorder, 1)
			status := map[string]int{"share": http.StatusForbidden, "membership": http.StatusBadRequest, "token": http.StatusUnauthorized}[change]
			if err := f.app.RunInTransaction(func(tx core.App) error {
				switch change {
				case "share":
					if err := tx.Delete(share); err != nil {
						return err
					}
				case "membership":
					if err := tx.Delete(link); err != nil {
						return err
					}
				case "token":
					user, err := tx.FindRecordById("users", editor.GetString("user"))
					if err != nil {
						return err
					}
					user.RefreshTokenKey()
					if err := tx.SaveNoValidate(user); err != nil {
						return err
					}
				}
				go func() { result <- thumbnailRequest(handler, token, trail.Id, fmt.Sprintf(`{"asset":%q}`, second.Id)) }()
				// Do not commit until the request has passed any preflight
				// checks against the old state and reached the writer.
				select {
				case <-waiting:
					return nil
				case response := <-result:
					return fmt.Errorf("request returned before reaching the writer: %d %s", response.Code, response.Body)
				case <-time.After(5 * time.Second):
					return errors.New("request did not reach the writer")
				}
			}); err != nil {
				t.Fatal(err)
			}
			requireThumbnailStatus(t, waitForThumbnailTest(t, result), status)
			requireThumbnailSelection(t, f.app, trail.Id, first.Id)
		})
	}
}
