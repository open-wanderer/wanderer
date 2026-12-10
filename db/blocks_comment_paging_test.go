package main

import (
	"encoding/json"
	"fmt"
	"net/http"
	"testing"
)

// A blocked user who comments a lot must not push the blocker's genuine
// comments off the pages: every page holds perPage visible comments and the
// counts only include what the viewer can see.
func TestBlockCommentThreadPagesOnlyVisibleComments(t *testing.T) {
	f := newRecordHooksFixture(t)
	a, b, c := f.localActor("a"), f.localActor("b"), f.localActor("c")
	trail := f.save("trails", map[string]any{"name": "t", "author": c.Id, "public": true})
	const perPage = 10

	// c's comments are older than b's, so a newest-first first page is all b's.
	visible := map[string]bool{}
	for i := range 14 {
		comment := f.save("comments", map[string]any{"trail": trail.Id, "author": c.Id, "text": fmt.Sprintf("c %d", i)})
		visible[comment.Id] = true
	}
	for i := range 25 {
		f.save("comments", map[string]any{"trail": trail.Id, "author": b.Id, "text": fmt.Sprintf("b %d", i)})
	}

	api := remoteBlockAPI(t, f)
	tokenA, tokenC := api.token(a), api.token(c)
	if status := api.insertBlock(tokenA, a, b); status != http.StatusOK {
		t.Fatalf("a blocks b = %d", status)
	}
	path := func(page int) string {
		return fmt.Sprintf("/remote/trail/%s/comments?perPage=%d&page=%d", trail.Id, perPage, page)
	}
	page := func(token string, number int) (ids []string, totalItems, totalPages int) {
		t.Helper()
		status, raw := api.do(http.MethodGet, path(number), token, nil)
		if status != http.StatusOK {
			t.Fatalf("GET %s = %d: %s", path(number), status, raw)
		}
		var body struct {
			TotalItems int `json:"totalItems"`
			TotalPages int `json:"totalPages"`
			Items      []struct {
				ID string `json:"id"`
			} `json:"items"`
		}
		if err := json.Unmarshal(raw, &body); err != nil {
			t.Fatal(err)
		}
		for _, item := range body.Items {
			ids = append(ids, item.ID)
		}
		return ids, body.TotalItems, body.TotalPages
	}

	t.Run("blocker", func(t *testing.T) {
		seen := map[string]bool{}
		first, total, pages := page(tokenA, 1)
		if len(first) != perPage || total != 14 || pages != 2 {
			t.Fatalf("page 1 = %d comments, total %d, pages %d; want %d comments, total 14, pages 2", len(first), total, pages, perPage)
		}
		second, total, pages := page(tokenA, 2)
		if len(second) != 4 || total != 14 || pages != 2 {
			t.Fatalf("page 2 = %d comments, total %d, pages %d; want 4 comments, total 14, pages 2", len(second), total, pages)
		}
		for _, id := range append(first, second...) {
			if !visible[id] {
				t.Errorf("comment %s of the blocked user was returned", id)
			}
			seen[id] = true
		}
		if len(seen) != len(visible) {
			t.Errorf("pages hold %d distinct comments, want %d", len(seen), len(visible))
		}
		if third, _, _ := page(tokenA, 3); len(third) != 0 {
			t.Errorf("page 3 = %v, want none", third)
		}
	})

	t.Run("viewers without a block", func(t *testing.T) {
		for name, token := range map[string]string{"other user": tokenC, "anonymous": ""} {
			first, total, pages := page(token, 1)
			if len(first) != perPage || total != 39 || pages != 4 {
				t.Errorf("%s page 1 = %d comments, total %d, pages %d; want %d comments, total 39, pages 4", name, len(first), total, pages, perPage)
			}
			// Newest first: the first page is the blocked user's.
			for _, id := range first {
				if visible[id] {
					t.Errorf("%s: newest-first page 1 holds an older comment of c", name)
				}
			}
		}
	})

	t.Run("sort keeps working", func(t *testing.T) {
		status, raw := api.do(http.MethodGet, path(1)+"&sort=created", tokenA, nil)
		if status != http.StatusOK {
			t.Fatalf("sort=created = %d: %s", status, raw)
		}
		var body struct {
			Items []struct {
				Text string `json:"text"`
			} `json:"items"`
		}
		if err := json.Unmarshal(raw, &body); err != nil {
			t.Fatal(err)
		}
		if len(body.Items) != perPage || body.Items[0].Text != "c 0" {
			t.Errorf("oldest first page = %d items starting with %v, want %d starting with c 0", len(body.Items), body.Items, perPage)
		}
		if status := api.status(http.MethodGet, path(1)+"&sort=nosuchfield", tokenA, nil); status != http.StatusBadRequest {
			t.Errorf("unknown sort field = %d, want 400", status)
		}
	})
}
