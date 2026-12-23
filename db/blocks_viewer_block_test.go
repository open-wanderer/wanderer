package main

import (
	"encoding/json"
	"net/http"
	"reflect"
	"testing"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// getObject answers one GET as a decoded JSON object.
func (a *blockAPI) getObject(path, token string) map[string]any {
	a.t.Helper()
	status, raw := a.do(http.MethodGet, path, token, nil)
	if status != http.StatusOK {
		a.t.Fatalf("GET %s = %d: %s", path, status, raw)
	}
	var body map[string]any
	if err := json.Unmarshal(raw, &body); err != nil {
		a.t.Fatal(err)
	}
	return body
}

// blockRow reads the block row of a blocker and a blocked actor.
func blockRow(t *testing.T, f *recordHooksFixture, blocker, blocked *core.Record) map[string]any {
	t.Helper()
	row, err := f.app.FindFirstRecordByFilter("blocks", "blocker = {:a} && blocked = {:b}",
		dbx.Params{"a": blocker.Id, "b": blocked.Id})
	if err != nil {
		t.Fatal(err)
	}
	return map[string]any{"id": row.Id, "created": row.GetDateTime("created").String()}
}

func wantViewerBlock(t *testing.T, what string, body map[string]any, want map[string]any) {
	t.Helper()
	got, present := body["viewer_block"]
	if want == nil {
		if present {
			t.Errorf("%s carries viewer_block %v, want none", what, got)
		}
		return
	}
	if !present || !reflect.DeepEqual(got, want) {
		t.Errorf("%s viewer_block = %v, want %v", what, got, want)
	}
}

func TestViewerBlockTracer(t *testing.T) {
	f := newRecordHooksFixture(t)
	a, b, c := f.localActor("a"), f.localActor("b"), f.localActor("c")
	ta := f.save("trails", map[string]any{"name": "ta", "author": a.Id, "public": true})
	tb := f.save("trails", map[string]any{"name": "tb", "author": b.Id, "public": true})
	api := remoteBlockAPI(t, f)
	tokenA, tokenB, tokenC := api.token(a), api.token(b), api.token(c)

	if status := api.insertBlock(tokenA, a, b); status != http.StatusOK {
		t.Fatalf("a blocks b = %d", status)
	}
	block := blockRow(t, f, a, b)

	recordsPath := "/api/collections/trails/records/"
	remotePath := "/remote/trail/"
	for name, path := range map[string]string{"records API": recordsPath, "remote route": remotePath} {
		wantViewerBlock(t, "a reads tb through the "+name, api.getObject(path+tb.Id, tokenA), block)
		wantViewerBlock(t, "a reads ta through the "+name, api.getObject(path+ta.Id, tokenA), nil)
		for viewer, token := range map[string]string{"b": tokenB, "c": tokenC, "anonymous": ""} {
			wantViewerBlock(t, viewer+" reads tb through the "+name, api.getObject(path+tb.Id, token), nil)
		}
	}

	if status := api.unblock(tokenA, a, b); status != http.StatusNoContent {
		t.Fatalf("a unblocks b = %d", status)
	}
	wantViewerBlock(t, "a reads tb after the unblock", api.getObject(recordsPath+tb.Id, tokenA), nil)
}
