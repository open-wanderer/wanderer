package main

import (
	"encoding/json"
	"net/http"
	"net/url"
	"regexp"
	"slices"
	"sort"
	"strings"
	"testing"
	"time"

	"pocketbase/util"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/security"
)

// setBlockBlob writes a user's cached list of blocked actors with raw SQL, as
// the rebuild does.
func setBlockBlob(t *testing.T, app core.App, actor *core.Record, blob string) {
	t.Helper()
	_, err := app.DB().NewQuery(`
		INSERT INTO user_blocked_actors (id, user, actors) VALUES ({:id}, {:u}, {:v})
		ON CONFLICT(user) DO UPDATE SET actors = excluded.actors
	`).Bind(dbx.Params{
		"id": security.RandomStringWithAlphabet(core.DefaultIdLength, core.DefaultIdAlphabet),
		"u":  actor.GetString("user"), "v": blob,
	}).Execute()
	if err != nil {
		t.Fatal(err)
	}
}

func TestBlockBlobHidden(t *testing.T) {
	w := newBlockWorld(t, false)
	a, b, c := w.actors["a"], w.actors["b"], w.actors["c"]
	if status := w.api.block(w.tokens["a"], a, b); status != http.StatusOK {
		t.Fatalf("a blocks b = %d", status)
	}
	sw := &sideWorld{t: t, f: w.f}
	var rowID string
	if err := w.f.app.DB().NewQuery("SELECT id FROM user_blocked_actors WHERE user = {:u}").
		Bind(dbx.Params{"u": a.GetString("user")}).Row(&rowID); err != nil {
		t.Fatal(err)
	}
	stored := sw.blob(a)

	const records = "/api/collections/user_blocked_actors/records"
	for name, token := range map[string]string{"a": w.tokens["a"], "b": w.tokens["b"], "anonymous": ""} {
		for _, request := range []struct{ method, path string }{
			{http.MethodGet, records},
			{http.MethodGet, records + "/" + rowID},
			{http.MethodPost, records},
			{http.MethodPatch, records + "/" + rowID},
			{http.MethodDelete, records + "/" + rowID},
		} {
			body := map[string]string{"user": b.GetString("user"), "actors": c.Id}
			if status := w.api.status(request.method, request.path, token, body); status != http.StatusForbidden {
				t.Errorf("%s %s as %s = %d, want 403", request.method, request.path, name, status)
			}
		}
	}
	if got := sw.blob(a); got != stored {
		t.Errorf("stored blob changed from %q to %q", stored, got)
	}

	status, raw := w.api.do(http.MethodGet, "/api/collections/users/records/"+a.GetString("user")+"?expand=user_blocked_actors_via_user", w.tokens["a"], nil)
	if status != http.StatusOK {
		t.Fatalf("a reads own user = %d: %s", status, raw)
	}
	var user map[string]any
	if err := json.Unmarshal(raw, &user); err != nil {
		t.Fatal(err)
	}
	if expand, ok := user["expand"].(map[string]any); ok && len(expand) > 0 {
		t.Errorf("the user record expands %v", expand)
	}
	for key := range user {
		if strings.Contains(key, "block") {
			t.Errorf("the user record has the key %q", key)
		}
	}

	for _, filter := range []string{
		"author.user.user_blocked_actors_via_user.actors~'" + b.Id + "'",
		"@collection.user_blocked_actors.user='" + a.GetString("user") + "'",
	} {
		path := "/api/collections/trails/records?filter=" + url.QueryEscape(filter)
		for name, token := range w.tokens {
			status := w.api.status(http.MethodGet, path, token, nil)
			if status != http.StatusBadRequest && status != http.StatusForbidden {
				t.Errorf("filter %q as %s = %d, want 400 or 403", filter, name, status)
			}
		}
	}
}

func TestBlockBlobLiveToken(t *testing.T) {
	w := newBlockWorld(t, false)
	b, c := w.actors["b"], w.actors["c"]
	token := w.tokens["a"]
	const path = "/api/collections/trails/records?perPage=100"

	// The token is minted once; only the cached list changes between requests.
	base, _ := w.api.list(path, token)
	without := func(actors ...*core.Record) []string {
		var ids []string
		for _, id := range base {
			hidden := false
			for _, actor := range actors {
				hidden = hidden || w.author["trails"][id] == actor.Id
			}
			if !hidden {
				ids = append(ids, id)
			}
		}
		return ids
	}
	for _, step := range []struct {
		blob string
		want []string
	}{
		{b.Id, without(b)},
		{"", base},
		{c.Id, without(c)},
		{b.Id + "," + c.Id, without(b, c)},
	} {
		setBlockBlob(t, w.f.app, w.actors["a"], step.blob)
		got, total := w.api.list(path, token)
		if !sameIDs(got, step.want...) || total != len(step.want) {
			t.Errorf("blob %q: a lists %d trails (total %d), want %d", step.blob, len(got), total, len(step.want))
		}
	}
	if len(without(b)) == len(base) || len(without(c)) == len(base) {
		t.Error("the blob hid nothing from a")
	}
}

func TestBlockOracleProbes(t *testing.T) {
	w := newBlockWorld(t, false)
	a, b := w.actors["a"], w.actors["b"]
	if status := w.api.block(w.tokens["a"], a, b); status != http.StatusOK {
		t.Fatalf("a blocks b = %d", status)
	}
	var blockID string
	if err := w.f.app.DB().NewQuery("SELECT id FROM blocks WHERE blocker = {:a}").
		Bind(dbx.Params{"a": a.Id}).Row(&blockID); err != nil {
		t.Fatal(err)
	}

	filter := url.QueryEscape(`author.blocks_via_blocked.blocker.user = "` + a.GetString("user") + `"`)
	for _, viewer := range []string{"b", "c"} {
		token := w.tokens[viewer]
		items, _ := w.api.itemsOrNone("/api/collections/trails/records?perPage=100&filter="+filter, token)
		for _, item := range items {
			if w.author["trails"][item["id"].(string)] == b.Id {
				t.Errorf("%s learns that a blocks b: the filter returned b's trail %v", viewer, item["id"])
			}
		}

		status, raw := w.api.do(http.MethodGet, "/api/collections/activitypub_actors/records/"+b.Id+"?expand=blocks_via_blocked", token, nil)
		if status == http.StatusOK {
			var actor struct {
				Expand map[string]json.RawMessage `json:"expand"`
			}
			if err := json.Unmarshal(raw, &actor); err != nil {
				t.Fatal(err)
			}
			if blocks, ok := actor.Expand["blocks_via_blocked"]; ok {
				t.Errorf("%s expands the blocks of b: %s", viewer, blocks)
			}
		}

		if items, total := w.api.itemsOrNone("/api/collections/blocks/records", token); len(items) != 0 || total != 0 {
			t.Errorf("%s lists %d blocks (total %d), want none", viewer, len(items), total)
		}
		if status := w.api.status(http.MethodGet, "/api/collections/blocks/records/"+blockID, token, nil); status != http.StatusNotFound {
			t.Errorf("%s reads the block = %d, want 404", viewer, status)
		}
	}
}

func TestBlockCanAccessListRule(t *testing.T) {
	w := newBlockWorld(t, false)
	a, b := w.actors["a"], w.actors["b"]
	setBlockBlob(t, w.f.app, a, b.Id)

	user, err := w.f.app.FindRecordById("users", a.GetString("user"))
	if err != nil {
		t.Fatal(err)
	}
	trails, err := w.f.app.FindCollectionByNameOrId("trails")
	if err != nil {
		t.Fatal(err)
	}
	info := func(context string) *core.RequestInfo {
		return &core.RequestInfo{Method: http.MethodGet, Context: context, Auth: user,
			Query: map[string]string{}, Headers: map[string]string{}, Body: map[string]any{}}
	}

	for _, test := range []struct {
		name  string
		trail *core.Record
		rule  *string
		want  bool
	}{
		{"b's trail on the list rule", w.trail["b"], trails.ListRule, false},
		{"a's trail on the list rule", w.trail["a"], trails.ListRule, true},
		{"c's trail on the list rule", w.trail["c"], trails.ListRule, true},
		{"b's public trail on the view rule", w.trail["b"], trails.ViewRule, true},
	} {
		got, err := w.f.app.CanAccessRecord(test.trail, info(core.RequestInfoContextDefault), test.rule)
		if err != nil {
			t.Fatalf("%s: %v", test.name, err)
		}
		if got != test.want {
			t.Errorf("%s = %v, want %v", test.name, got, test.want)
		}
	}
	if got, err := w.f.app.CanAccessRecord(w.trail["b"], info("expand"), trails.ViewRule); err != nil || got {
		t.Errorf("b's trail on the view rule in an expand = %v, %v, want false", got, err)
	}
}

func median(durations []time.Duration) time.Duration {
	sorted := slices.Clone(durations)
	sort.Slice(sorted, func(i, j int) bool { return sorted[i] < sorted[j] })
	return sorted[len(sorted)/2]
}

func TestBlockRuleScale(t *testing.T) {
	if testing.Short() {
		t.Skip("builds thousands of records")
	}
	f := newRecordHooksFixture(t)
	x, c, viewer := f.localActor("x"), f.localActor("c"), f.localActor("v")
	for i := 0; i < 2000; i++ {
		f.save("trails", map[string]any{"name": "trail", "author": x.Id, "public": true})
	}
	others := make([]*core.Record, 0, 300)
	for i := 0; i < 300; i++ {
		others = append(others, f.localActor("o"+security.RandomStringWithAlphabet(8, "abcdefghijklmnopqrstuvwxyz")))
	}
	api := newBlockAPI(t, f)
	token := api.token(c)
	const path = "/api/collections/trails/records?perPage=30&sort=-created"

	measure := func(token string) time.Duration {
		t.Helper()
		runs := make([]time.Duration, 0, 5)
		for i := 0; i < 5; i++ {
			start := time.Now()
			if ids, _ := api.list(path, token); len(ids) != 30 {
				t.Fatalf("page holds %d trails, want 30", len(ids))
			}
			runs = append(runs, time.Since(start))
		}
		return median(runs)
	}
	before := measure(token)

	insert := func(blocker, blocked string) {
		t.Helper()
		_, err := f.app.DB().NewQuery("INSERT INTO blocks (id, blocker, blocked) VALUES ({:id}, {:a}, {:b})").
			Bind(dbx.Params{"id": security.RandomStringWithAlphabet(core.DefaultIdLength, core.DefaultIdAlphabet),
				"a": blocker, "b": blocked}).Execute()
		if err != nil {
			t.Fatal(err)
		}
	}
	for _, blocker := range others {
		insert(blocker.Id, x.Id)
		if err := util.RebuildBlockedActors(f.app, blocker.Id); err != nil {
			t.Fatal(err)
		}
	}
	after := measure(token)
	if after > 3*before+50*time.Millisecond {
		t.Errorf("list with 300 blocks of x takes %v, more than 3 x %v + 50ms", after, before)
	}

	insert(viewer.Id, x.Id)
	for _, other := range others[:149] {
		insert(viewer.Id, other.Id)
	}
	if err := util.RebuildBlockedActors(f.app, viewer.Id); err != nil {
		t.Fatal(err)
	}
	start := time.Now()
	status, _ := api.do(http.MethodGet, path, api.token(viewer), nil)
	if took := time.Since(start); status != http.StatusOK || took > 2*time.Second {
		t.Errorf("viewer with 150 blocks: status %d in %v, want 200 under 2s", status, took)
	}
}

func TestBlockActorIDShape(t *testing.T) {
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", "fde406459dc1f6ca6f348e1f44a9a2af")
	if core.DefaultIdAlphabet != "abcdefghijklmnopqrstuvwxyz0123456789" || core.DefaultIdLength != 15 {
		t.Fatalf("record ids are %d characters of %q; the cached list relies on 15 characters of [a-z0-9]",
			core.DefaultIdLength, core.DefaultIdAlphabet)
	}
	f := newRecordHooksFixture(t)
	// Without the hooks bound, localActor creates the actor itself.
	local := f.localActor("l")
	f.bindHooks()
	registered := f.registeredActor("r")
	remote := f.save("activitypub_actors", map[string]any{"preferred_username": "x",
		"iri": "https://remote.example/users/x", "inbox": "https://remote.example/inbox"})

	shape := regexp.MustCompile(`^[a-z0-9]{15}$`)
	for name, actor := range map[string]*core.Record{"local": local, "registered": registered, "remote": remote} {
		if !shape.MatchString(actor.Id) {
			t.Errorf("%s actor id %q does not match %s", name, actor.Id, shape)
		}
	}

	f.save("blocks", map[string]any{"blocker": local.Id, "blocked": registered.Id})
	f.save("blocks", map[string]any{"blocker": local.Id, "blocked": remote.Id})
	sw := &sideWorld{t: t, f: f}
	blob := sw.blob(local)
	if strings.ContainsAny(blob, "% _") {
		t.Errorf("blob %q contains a LIKE wildcard or a space", blob)
	}
	if want := registered.Id + "," + remote.Id; blob != want {
		t.Errorf("blob = %q, want %q", blob, want)
	}
}
