package main

import (
	"encoding/json"
	"fmt"
	"net/http"
	"slices"
	"testing"
	"time"

	"github.com/pocketbase/pocketbase/core"
)

// collectionPage is one answer of a records list.
type collectionPage struct {
	ids        []string
	items      []map[string]any
	totalItems int
	totalPages int
}

func (a *blockAPI) page(path, token string) collectionPage {
	a.t.Helper()
	status, raw := a.do(http.MethodGet, path, token, nil)
	if status != http.StatusOK {
		a.t.Fatalf("GET %s = %d: %s", path, status, raw)
	}
	var body struct {
		TotalItems int              `json:"totalItems"`
		TotalPages int              `json:"totalPages"`
		Items      []map[string]any `json:"items"`
	}
	if err := json.Unmarshal(raw, &body); err != nil {
		a.t.Fatal(err)
	}
	page := collectionPage{items: body.Items, totalItems: body.TotalItems, totalPages: body.TotalPages}
	for _, item := range body.Items {
		page.ids = append(page.ids, fmt.Sprint(item["id"]))
	}
	return page
}

// Rows of a collection that the blocker reveals carry the block of their
// author and no other row does.
func TestViewerBlockCollections(t *testing.T) {
	w := newViewerBlockWorld(t)
	if status := w.api.insertBlock("", w.a, w.b); status != http.StatusOK {
		t.Fatalf("a blocks b = %d", status)
	}
	block := blockRow(t, w.f, w.a, w.b)
	token := w.api.token(w.a)
	reveal := "&show_blocked=" + w.b.Id
	onTrail := "&filter=trail='" + w.trailC.Id + "'"

	for _, test := range []struct {
		name, path string
		author     func(item map[string]any) string
		// authors that must show up among the rows
		want []string
	}{
		{"trails", "/api/collections/trails/records?perPage=100", fieldAuthor("author"), []string{w.b.Id, w.c.Id}},
		{"summit_logs", "/api/collections/summit_logs/records?perPage=100" + onTrail, fieldAuthor("author"), []string{w.a.Id, w.b.Id, w.c.Id}},
		{"comments", "/api/collections/comments/records?perPage=100" + onTrail, fieldAuthor("author"), []string{w.a.Id, w.b.Id, w.c.Id}},
		{"lists", "/api/collections/lists/records?perPage=100", fieldAuthor("author"), []string{w.b.Id, w.c.Id}},
		{"profile_feed of b", "/api/collections/profile_feed/records?perPage=100&filter=actor='" + w.b.Id + "'", feedItemAuthor, []string{w.b.Id}},
		{"profile_feed of c", "/api/collections/profile_feed/records?perPage=100&filter=actor='" + w.c.Id + "'", feedItemAuthor, []string{w.c.Id}},
	} {
		t.Run(test.name, func(t *testing.T) {
			page := w.api.page(test.path+reveal, token)
			authors := map[string]bool{}
			for _, item := range page.items {
				author := test.author(item)
				authors[author] = true
				want := map[string]any(nil)
				if author == w.b.Id {
					want = block
				}
				wantViewerBlock(t, fmt.Sprintf("%s row %v by %s", test.name, item["id"], author), carrier(item), want)
			}
			for _, author := range test.want {
				if !authors[author] {
					t.Errorf("%s revealed no row by %s", test.name, author)
				}
			}
		})
	}
}

func fieldAuthor(field string) func(map[string]any) string {
	return func(item map[string]any) string { return fmt.Sprint(item[field]) }
}

// feedItemAuthor reads the author of the expanded trail or list of a feed row.
func feedItemAuthor(row map[string]any) string {
	expand, _ := row["expand"].(map[string]any)
	item, _ := expand["item"].(map[string]any)
	return fmt.Sprint(item["author"])
}

// carrier is the record that holds viewer_block: the row itself, or the
// expanded item for a feed row.
func carrier(row map[string]any) map[string]any {
	if expand, ok := row["expand"].(map[string]any); ok {
		if item, ok := expand["item"].(map[string]any); ok {
			return item
		}
	}
	return row
}

// The stamp changes neither the order nor the totals of a page, and hiding a
// blocked author removes exactly that author's rows from the earlier page.
func TestViewerBlockCollectionOrder(t *testing.T) {
	f := newRecordHooksFixture(t)
	a, b, c := f.localActor("a"), f.localActor("b"), f.localActor("c")
	owners := []*core.Record{a, b, c, b, a, c, b, c, a, b}
	authors := map[string]string{}
	for i, owner := range owners {
		trail := f.save("trails", map[string]any{"name": fmt.Sprintf("t%d", i), "author": owner.Id, "public": true})
		authors[trail.Id] = owner.Id
		time.Sleep(3 * time.Millisecond)
	}
	api := newBlockAPI(t, f)
	token := api.token(a)
	const base = "/api/collections/trails/records?sort=-created"
	revealed := base + "&show_blocked=" + b.Id
	full, small := "&perPage=100", "&perPage=3"

	before := api.page(revealed+full, token)
	beforeSmall := api.page(revealed+small, token)
	if len(before.ids) != len(owners) || before.totalItems != len(owners) {
		t.Fatalf("a lists %d trails (total %d), want %d", len(before.ids), before.totalItems, len(owners))
	}

	if status := api.insertBlock(token, a, b); status != http.StatusOK {
		t.Fatalf("a blocks b = %d", status)
	}
	block := blockRow(t, f, a, b)

	after := api.page(revealed+full, token)
	afterSmall := api.page(revealed+small, token)
	if !slices.Equal(after.ids, before.ids) || after.totalItems != before.totalItems || after.totalPages != before.totalPages {
		t.Errorf("revealed page changed: %v (total %d, pages %d), want %v (total %d, pages %d)",
			after.ids, after.totalItems, after.totalPages, before.ids, before.totalItems, before.totalPages)
	}
	if !slices.Equal(afterSmall.ids, beforeSmall.ids) || afterSmall.totalItems != beforeSmall.totalItems || afterSmall.totalPages != beforeSmall.totalPages {
		t.Errorf("revealed small page changed: %v (total %d, pages %d), want %v (total %d, pages %d)",
			afterSmall.ids, afterSmall.totalItems, afterSmall.totalPages, beforeSmall.ids, beforeSmall.totalItems, beforeSmall.totalPages)
	}
	stamps := 0
	for _, item := range after.items {
		want := map[string]any(nil)
		if authors[fmt.Sprint(item["id"])] == b.Id {
			want, stamps = block, stamps+1
		}
		wantViewerBlock(t, fmt.Sprintf("trail %v", item["id"]), item, want)
	}
	if stamps == 0 {
		t.Error("the revealed page held no trail of b")
	}

	hiddenIDs := slices.DeleteFunc(slices.Clone(before.ids), func(id string) bool { return authors[id] == b.Id })
	hidden := api.page(base+full, token)
	if !slices.Equal(hidden.ids, hiddenIDs) || hidden.totalItems != len(hiddenIDs) {
		t.Errorf("hidden page is %v (total %d), want %v (total %d)", hidden.ids, hidden.totalItems, hiddenIDs, len(hiddenIDs))
	}
	hiddenSmall := api.page(base+small, token)
	if wantPages := (len(hiddenIDs) + 2) / 3; hiddenSmall.totalPages != wantPages {
		t.Errorf("hidden small page has %d pages, want %d", hiddenSmall.totalPages, wantPages)
	}
	for _, item := range hidden.items {
		wantViewerBlock(t, fmt.Sprintf("hidden trail %v", item["id"]), item, nil)
	}
}

// Clients read follows for one follower and followee only; the answer for the
// blocker's own pair is not changed by the block and carries no block of its own.
func TestViewerBlockFollowsPairOnly(t *testing.T) {
	w := newViewerBlockWorld(t)
	w.f.save("follows", map[string]any{"follower": w.a.Id, "followee": w.b.Id, "status": "accepted"})
	w.f.save("follows", map[string]any{"follower": w.b.Id, "followee": w.a.Id, "status": "accepted"})
	pair := func(follower, followee *core.Record) string {
		return "/api/collections/follows/records?filter=follower='" + follower.Id + "'%26%26followee='" + followee.Id + "'"
	}
	token := w.api.token(w.a)

	for _, path := range []string{pair(w.a, w.b), pair(w.b, w.a)} {
		if page := w.api.page(path, token); len(page.ids) != 1 {
			t.Fatalf("a reads %s before the block and gets %v, want one follow", path, page.ids)
		}
	}
	if status := w.api.insertBlock("", w.a, w.b); status != http.StatusOK {
		t.Fatalf("a blocks b = %d", status)
	}
	for _, path := range []string{pair(w.a, w.b), pair(w.b, w.a)} {
		page := w.api.page(path, token)
		if len(page.ids) != 1 {
			t.Errorf("a reads %s after the block and gets %v, want the follow", path, page.ids)
			continue
		}
		wantViewerBlock(t, "follow row", page.items[0], nil)
	}

	follows, err := w.f.app.FindCollectionByNameOrId("follows")
	if err != nil {
		t.Fatal(err)
	}
	if got := ptrString(follows.ListRule); got != followsPairRule {
		t.Errorf("follows ListRule = %q, want it unchanged", got)
	}
}
