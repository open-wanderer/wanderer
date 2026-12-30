package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/apis"

	"pocketbase/util"
)

// A client may choose the id of a record it creates, so a summit log can carry
// the id of someone else's trail. Deleting it must not touch the trail's entries.
func TestDeletingSummitLogKeepsFeedEntriesOfTrailWithSameID(t *testing.T) {
	f := newRecordHooksFixture(t)
	owner, contributor := f.localActor("owner"), f.localActor("contributor")
	trail := f.save("trails", map[string]any{"name": "Public trail", "author": owner.Id, "public": true})
	f.save("feed", map[string]any{"actor": owner.Id, "author": owner.Id, "type": string(util.TrailFeed), "item": trail.Id})
	f.bindHooks()

	user, err := f.app.FindRecordById("users", contributor.GetString("user"))
	if err != nil {
		t.Fatal(err)
	}
	token, err := user.NewAuthToken()
	if err != nil {
		t.Fatal(err)
	}
	router, err := apis.NewRouter(f.app)
	if err != nil {
		t.Fatal(err)
	}
	handler, err := router.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	request := func(method, suffix string, fields map[string]any, want int) {
		t.Helper()
		body, err := json.Marshal(fields)
		if err != nil {
			t.Fatal(err)
		}
		req := httptest.NewRequest(method, "/api/collections/summit_logs/records"+suffix, strings.NewReader(string(body)))
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Authorization", token)
		response := httptest.NewRecorder()
		handler.ServeHTTP(response, req)
		if response.Code != want {
			t.Fatalf("%s summit log: %d %s", method, response.Code, response.Body.String())
		}
	}
	count := func(feedType util.FeedType, want int64) {
		t.Helper()
		n, err := f.app.CountRecords("feed", dbx.HashExp{"item": trail.Id, "type": string(feedType)})
		if err != nil {
			t.Fatal(err)
		}
		if n != want {
			t.Fatalf("%s feed entries = %d, want %d", feedType, n, want)
		}
	}

	request(http.MethodPost, "", map[string]any{
		"id": trail.Id, "date": "2026-01-01 00:00:00.000Z", "trail": trail.Id, "author": contributor.Id,
	}, http.StatusOK)
	count(util.SummitLogFeed, 1)

	request(http.MethodDelete, "/"+trail.Id, nil, http.StatusNoContent)
	count(util.SummitLogFeed, 0)
	count(util.TrailFeed, 1)
}
