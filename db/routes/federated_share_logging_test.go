package routes

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	pbtests "github.com/pocketbase/pocketbase/tests"
	"github.com/pocketbase/pocketbase/tools/logger"
)

func TestFederatedShareRequestLogsKeepCredentialsOutOfPersistedRequests(t *testing.T) {
	for _, status := range []int{http.StatusOK, http.StatusNotFound, http.StatusInternalServerError, http.StatusBadRequest} {
		t.Run(fmt.Sprint(status), func(t *testing.T) {
			app, err := pbtests.NewTestApp(t.TempDir())
			if err != nil {
				t.Fatal(err)
			}
			t.Cleanup(app.Cleanup)
			app.Settings().Logs.MaxDays = 1
			app.Settings().Logs.MinLevel = 0
			handler, ok := app.Logger().Handler().(*logger.BatchHandler)
			if !ok {
				t.Fatalf("unexpected app log handler %T", app.Logger().Handler())
			}
			// The app logger can persist background warnings before the request log.
			app.Logger().Warn("Notify dir watcher failure.", "error", "synthetic watcher warning")
			if err := handler.WriteAll(t.Context()); err != nil {
				t.Fatalf("flush fixture warning: %v", err)
			}
			router, err := apis.NewRouter(app)
			if err != nil {
				t.Fatal(err)
			}
			router.Bind(RedactFederatedShareRequestLogs())
			token := "abcdefghijklmnopqrstuvwxyz012345"
			const requestLogMarker = "federated-share-photo"
			handled := false
			router.GET("/request-log/photo", func(e *core.RequestEvent) error {
				handled = true
				e.Set(apis.RequestEventKeyLogMeta, requestLogMarker)
				if e.Request.URL.Query().Get("share") != token {
					t.Fatal("handler lost its share credential")
				}
				switch status {
				case http.StatusNotFound:
					return e.NotFoundError("Photo not found", nil)
				case http.StatusInternalServerError:
					failure := e.InternalServerError("Photo fetch failed", fmt.Errorf("file fetch failed for %s", e.Request.URL.String()))
					failure.Data = map[string]any{"operation": "photo-read"}
					return failure
				case http.StatusBadRequest:
					return fmt.Errorf("file fetch failed for %s", e.Request.URL.String())
				default:
					return e.JSON(http.StatusOK, map[string]bool{"ok": true})
				}
			})
			mux, err := router.BuildMux()
			if err != nil {
				t.Fatal(err)
			}
			request := httptest.NewRequest(http.MethodGet, "/request-log/photo?expand=asset&share="+token, nil)
			request.Header.Set("Referer", "https://a.example/trail?share="+token+"&tab=photos")
			response := httptest.NewRecorder()
			mux.ServeHTTP(response, request)
			if request.URL.Query().Get("share") != token {
				t.Fatal("logging changed a request URL already handed to route work")
			}
			if !handled || response.Code != status {
				t.Fatalf("handled=%t status=%d want=%d", handled, response.Code, status)
			}
			if strings.Contains(response.Body.String(), token) {
				t.Fatal("response contains share credential")
			}
			if status == http.StatusInternalServerError {
				var body struct {
					Status  int            `json:"status"`
					Message string         `json:"message"`
					Data    map[string]any `json:"data"`
				}
				if err := json.Unmarshal(response.Body.Bytes(), &body); err != nil {
					t.Fatal(err)
				}
				if body.Status != status || body.Message != "Photo fetch failed." || body.Data["operation"] != "photo-read" {
					t.Fatal("request logging changed the public error response")
				}
			}
			// PocketBase queues request logs asynchronously, then persists its
			// actual batch handler to the auxiliary database.
			readLogs := func() (logs, matches []*core.Log) {
				t.Helper()
				if err := handler.WriteAll(t.Context()); err != nil {
					t.Fatalf("flush request logs: %v", err)
				}
				if err := app.LogQuery().All(&logs); err != nil {
					t.Fatalf("query persisted logs: %v", err)
				}
				// Match only on the route-supplied marker so missing or
				// unredacted URL fields cannot hide a request log.
				for _, log := range logs {
					if log.Data["meta"] == requestLogMarker {
						matches = append(matches, log)
					}
				}
				return logs, matches
			}
			deadline := time.Now().Add(2 * time.Second)
			for time.Now().Before(deadline) {
				if _, matches := readLogs(); len(matches) > 0 {
					break
				}
				time.Sleep(5 * time.Millisecond)
			}
			// Flush again and check the full persisted snapshot, including
			// unmarked rows that the request-log count ignores.
			logs, matches := readLogs()
			for _, log := range logs {
				data, err := json.Marshal(log)
				if err != nil {
					t.Fatalf("could not encode persisted log (id=%q level=%d)", log.Id, log.Level)
				}
				if strings.Contains(string(data), token) {
					t.Fatalf("persisted log contains share credential (id=%q level=%d)", log.Id, log.Level)
				}
			}
			if len(matches) != 1 {
				t.Fatalf("persisted request logs for %q=%d want=1 (%d total logs)", requestLogMarker, len(matches), len(logs))
			}
			requestLog := matches[0]
			if requestLog.Data["type"] != "request" || requestLog.Data["method"] != http.MethodGet {
				t.Fatalf("unexpected request log identity (id=%q level=%d)", requestLog.Id, requestLog.Level)
			}
			if requestLog.Data["url"] != "/request-log/photo?expand=asset" || requestLog.Data["referer"] != "https://a.example/trail?tab=photos" {
				t.Fatalf("request log lost ordinary URL context (id=%q level=%d)", requestLog.Id, requestLog.Level)
			}
		})
	}
}
