package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"slices"
	"testing"

	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
)

type blockAPI struct {
	t   *testing.T
	f   *recordHooksFixture
	mux http.Handler
}

// newBlockAPI binds the event hooks and serves the real records API. Content
// created before it is saved without hooks, so no feed or index side effects
// get in the way of the rule under test.
func newBlockAPI(t *testing.T, f *recordHooksFixture) *blockAPI {
	t.Helper()
	f.bindHooks()
	router, err := apis.NewRouter(f.app)
	if err != nil {
		t.Fatal(err)
	}
	mux, err := router.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	return &blockAPI{t: t, f: f, mux: mux}
}

// token returns an auth token for the user behind an actor; the empty token of
// a nil actor is the anonymous viewer.
func (a *blockAPI) token(actor *core.Record) string {
	a.t.Helper()
	if actor == nil {
		return ""
	}
	user, err := a.f.app.FindRecordById("users", actor.GetString("user"))
	if err != nil {
		a.t.Fatal(err)
	}
	token, err := user.NewAuthToken()
	if err != nil {
		a.t.Fatal(err)
	}
	return token
}

func (a *blockAPI) do(method, path, token string, body any) (int, []byte) {
	a.t.Helper()
	var reader *bytes.Reader
	if body != nil {
		raw, err := json.Marshal(body)
		if err != nil {
			a.t.Fatal(err)
		}
		reader = bytes.NewReader(raw)
	} else {
		reader = bytes.NewReader(nil)
	}
	request := httptest.NewRequest(method, path, reader)
	if body != nil {
		request.Header.Set("Content-Type", "application/json")
	}
	if token != "" {
		request.Header.Set("Authorization", token)
	}
	response := httptest.NewRecorder()
	a.mux.ServeHTTP(response, request)
	return response.Code, response.Body.Bytes()
}

// list returns the ids of a records list in response order, and its totalItems.
func (a *blockAPI) list(path, token string) ([]string, int) {
	a.t.Helper()
	status, raw := a.do(http.MethodGet, path, token, nil)
	if status != http.StatusOK {
		a.t.Fatalf("GET %s = %d: %s", path, status, raw)
	}
	var body struct {
		TotalItems int `json:"totalItems"`
		Items      []struct {
			ID string `json:"id"`
		} `json:"items"`
	}
	if err := json.Unmarshal(raw, &body); err != nil {
		a.t.Fatal(err)
	}
	ids := make([]string, 0, len(body.Items))
	for _, item := range body.Items {
		ids = append(ids, item.ID)
	}
	return ids, body.TotalItems
}

func (a *blockAPI) status(method, path, token string, body any) int {
	a.t.Helper()
	status, _ := a.do(method, path, token, body)
	return status
}

func (a *blockAPI) countBlocks() int {
	a.t.Helper()
	count, err := a.f.app.CountRecords("blocks")
	if err != nil {
		a.t.Fatal(err)
	}
	return int(count)
}

func sorted(ids ...string) []string {
	slices.Sort(ids)
	return ids
}

func sameIDs(got []string, want ...string) bool {
	return slices.Equal(sorted(slices.Clone(got)...), sorted(slices.Clone(want)...))
}

func TestBlockTracer(t *testing.T) {
	f := newRecordHooksFixture(t)
	a, b := f.localActor("a"), f.localActor("b")
	ta := f.save("trails", map[string]any{"name": "ta", "author": a.Id, "public": true})
	tb := f.save("trails", map[string]any{"name": "tb", "author": b.Id, "public": true})
	api := newBlockAPI(t, f)
	tokenA, tokenB := api.token(a), api.token(b)

	block := func(token, blocker, blocked string) int {
		return api.status(http.MethodPost, "/api/collections/blocks/records", token,
			map[string]string{"blocker": blocker, "blocked": blocked})
	}
	if status := block(tokenA, a.Id, b.Id); status != http.StatusOK {
		t.Fatalf("a blocks b = %d", status)
	}

	const trails = "/api/collections/trails/records?perPage=50"
	if ids, total := api.list(trails, tokenA); !sameIDs(ids, ta.Id) || total != 1 {
		t.Fatalf("a lists %v total %d, want only ta", ids, total)
	}
	for name, token := range map[string]string{"b": tokenB, "anonymous": ""} {
		if ids, total := api.list(trails, token); !sameIDs(ids, ta.Id, tb.Id) || total != 2 {
			t.Fatalf("%s lists %v total %d, want both trails", name, ids, total)
		}
	}
	if status := api.status(http.MethodGet, "/api/collections/trails/records/"+tb.Id, tokenA, nil); status != http.StatusOK {
		t.Fatalf("a opens tb directly = %d, want 200", status)
	}

	if status := block(tokenB, a.Id, b.Id); status != http.StatusBadRequest {
		t.Fatalf("b creates a block as a = %d, want 400", status)
	}
	if status := block("", a.Id, b.Id); status != http.StatusBadRequest {
		t.Fatalf("anonymous creates a block = %d, want 400", status)
	}
	if api.countBlocks() != 1 {
		t.Fatalf("blocks = %d, want 1", api.countBlocks())
	}

	row, err := f.app.FindFirstRecordByFilter("blocks", "blocker = {:a}", map[string]any{"a": a.Id})
	if err != nil {
		t.Fatal(err)
	}
	if status := api.status(http.MethodDelete, "/api/collections/blocks/records/"+row.Id, tokenB, nil); status == http.StatusNoContent {
		t.Fatal("b deleted a's block")
	}
	if status := api.status(http.MethodDelete, "/api/collections/blocks/records/"+row.Id, tokenA, nil); status != http.StatusNoContent {
		t.Fatalf("a deletes the block = %d, want 204", status)
	}
	if ids, total := api.list(trails, tokenA); !sameIDs(ids, ta.Id, tb.Id) || total != 2 {
		t.Fatalf("a lists %v total %d after unblocking, want both trails", ids, total)
	}
}
