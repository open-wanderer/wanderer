package routes

import (
	"net/http"
	"net/http/httptest"
	"net/url"
	"testing"
	"time"

	"github.com/pocketbase/pocketbase/core"
)

// remoteBlockGet requests a remote record the way the web does and returns the
// response status.
func remoteBlockGet(t *testing.T, f *remoteSyncFixture, kind string, query url.Values) int {
	t.Helper()
	request := httptest.NewRequest(http.MethodGet, "/remote/"+kind+"/"+kind+"?"+query.Encode(), nil)
	request.SetPathValue("id", kind)
	response := httptest.NewRecorder()
	e := &core.RequestEvent{App: f.app}
	e.Request, e.Response = request, response
	handler := RemoteTrailGet
	if kind == "list" {
		handler = RemoteListGet
	}
	if err := handler(e); err != nil {
		t.Fatal(err)
	}
	return response.Code
}

// The reveal parameter is evaluated on this instance only. An origin that saw
// it would learn that the viewer blocks someone.
func TestRemoteSyncDropsShowBlocked(t *testing.T) {
	t.Setenv("ORIGIN", "https://local.example")

	t.Run("trail", func(t *testing.T) {
		f := newRemoteSyncQueryFixture(t)
		contributor := f.save(f.actors, map[string]any{"iri": "https://remote.example/api/v1/actor/casey", "last_fetched": time.Now()})
		requested := mockRemoteSyncQueryDocument(t, "https://remote.example/api/v1/trail/trail", func(query url.Values) map[string]any {
			return remoteTrailSyncQueryPayload(query, f.remoteActor.GetString("iri"), contributor.GetString("iri"))
		})
		status := remoteBlockGet(t, f, "trail", url.Values{
			"handle": {"@riley@remote.example"}, "show_blocked": {"1"},
			"expand": {"summit_logs_via_trail"}, "share": {remoteSyncTestShare},
		})
		if status != http.StatusOK {
			t.Fatalf("status = %d", status)
		}
		query := requested()
		if query.Has("show_blocked") {
			t.Fatalf("show_blocked reached the origin: %v", query)
		}
		assertRemoteSyncDocumentQuery(t, query, remoteTrailSyncTestExpand, remoteSyncTestShare)
	})

	t.Run("list", func(t *testing.T) {
		f := newRemoteSyncQueryFixture(t)
		trailAuthor := f.save(f.actors, map[string]any{"iri": "https://remote.example/api/v1/actor/casey", "last_fetched": time.Now()})
		requested := mockRemoteSyncQueryDocument(t, "https://remote.example/api/v1/list/list", func(query url.Values) map[string]any {
			return remoteListSyncQueryPayload(query, f.remoteActor.GetString("iri"), trailAuthor.GetString("iri"))
		})
		status := remoteBlockGet(t, f, "list", url.Values{
			"handle": {"@riley@remote.example"}, "show_blocked": {"1"},
			"expand": {"trails"}, "share": {remoteSyncTestShare},
		})
		if status != http.StatusOK {
			t.Fatalf("status = %d", status)
		}
		query := requested()
		if query.Has("show_blocked") {
			t.Fatalf("show_blocked reached the origin: %v", query)
		}
		assertRemoteSyncDocumentQuery(t, query, remoteListSyncTestExpand, remoteSyncTestShare)
	})
}
