package main

import (
	"encoding/json"
	"fmt"
	"net/http"
	"slices"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"pocketbase/federation"
	"pocketbase/routes"
	"pocketbase/suspension"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
)

// answerAPI serves the routes other servers and the website call, together
// with the records API and the two middlewares of the real server.
func answerAPI(t *testing.T, f *recordHooksFixture) *blockAPI {
	t.Helper()
	f.bindHooks()
	router, err := apis.NewRouter(f.app)
	if err != nil {
		t.Fatal(err)
	}
	router.Bind(suspension.Middleware())
	router.Bind(suspension.RefuseHiddenRecords())
	router.GET("/activitypub/actor", routes.ActivitypubActor)
	router.GET("/activitypub/actor/{id}/{follow}", routes.ActivitypubActorFollow)
	router.GET("/activitypub/trail/{id}", routes.ActivitypubTrail)
	router.GET("/activitypub/comment/{id}", routes.ActivitypubComment)
	router.GET("/remote/trail/{id}", routes.RemoteTrailGet)
	router.GET("/remote/list/{id}", routes.RemoteListGet)
	router.GET("/remote/profile/{handle}/follows", routes.RemoteProfileFollowsList)
	mux, err := router.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	return &blockAPI{t: t, f: f, mux: mux}
}

// answerAccount makes a local account with the profile details a suspension
// must keep from visitors: a real name, a bio and a picture.
func answerAccount(t *testing.T, f *recordHooksFixture, name string, private bool) *core.Record {
	t.Helper()
	actor := f.localActor(name)
	settings := map[string]any{"user": actor.GetString("user"), "bio": "Bio of " + name}
	if private {
		settings["privacy"] = `{"account":"private"}`
	}
	f.save("settings", settings)
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", "0123456789abcdef0123456789abcdef")
	if _, err := f.app.DB().NewQuery("UPDATE activitypub_actors SET username = {:username}, summary = {:summary}, icon = {:icon}, inbox = {:inbox}, public_key = 'key' WHERE id = {:id}").
		Bind(dbx.Params{"username": "Name of " + name, "summary": "Bio of " + name,
			"icon": "https://example.com/icons/" + name + ".png", "inbox": actor.GetString("iri") + "/inbox", "id": actor.Id}).Execute(); err != nil {
		t.Fatal(err)
	}
	return mustActor(t, f.app, actor.Id)
}

type answerCase struct {
	name string
	path string
	// public items answer 200 while nobody is suspended.
	public bool
	// hidden items are public and out of sight only while a suspension lasts.
	hidden bool
}

type answerWorld struct {
	t      *testing.T
	f      *recordHooksFixture
	api    *blockAPI
	actors map[string]*core.Record
	tokens map[string]string
	cases  []answerCase
}

func contentCode(raw []byte) string {
	var body struct {
		Data struct {
			Content struct {
				Code string `json:"code"`
			} `json:"content"`
		} `json:"data"`
	}
	json.Unmarshal(raw, &body)
	return body.Data.Content.Code
}

// newAnswerWorld builds content of an author s that gets suspended and of an
// active author a, with comments and logs of both on both, and one case per
// address another server or the website reads it from.
func newAnswerWorld(t *testing.T) *answerWorld {
	t.Helper()
	f := newRecordHooksFixture(t)
	w := &answerWorld{t: t, f: f, actors: map[string]*core.Record{}, tokens: map[string]string{}}
	for _, name := range []string{"s", "a", "v"} {
		w.actors[name] = answerAccount(t, f, name, false)
	}
	id := func(name string) string { return w.actors[name].Id }

	ts := f.save("trails", map[string]any{"name": "ts", "author": id("s"), "public": true})
	tsPriv := f.save("trails", map[string]any{"name": "ts private", "author": id("s")})
	ta := f.save("trails", map[string]any{"name": "ta", "author": id("a"), "public": true})
	taPriv := f.save("trails", map[string]any{"name": "ta private", "author": id("a")})
	ls := f.save("lists", map[string]any{"name": "ls", "author": id("s"), "public": true, "trails": []string{ta.Id}})
	lsPriv := f.save("lists", map[string]any{"name": "ls private", "author": id("s"), "trails": []string{ta.Id}})
	la := f.save("lists", map[string]any{"name": "la", "author": id("a"), "public": true, "trails": []string{ta.Id}})
	laPriv := f.save("lists", map[string]any{"name": "la private", "author": id("a"), "trails": []string{ta.Id}})

	type child struct {
		key, collection, trail, author string
		hidden, public                 bool
	}
	var children []child
	for _, c := range []child{
		{"by v on ts", "", ts.Id, "v", true, true},
		{"by s on ta", "", ta.Id, "s", true, true},
		{"by s on private ta", "", taPriv.Id, "s", false, false},
		{"by a on ta", "", ta.Id, "a", false, true},
		{"by a on private ts", "", tsPriv.Id, "a", false, false},
	} {
		for _, collection := range []string{"comments", "summit_logs"} {
			c.collection = collection
			children = append(children, c)
		}
	}
	add := func(name, path string, public, hidden bool) {
		w.cases = append(w.cases, answerCase{name: name, path: path, public: public, hidden: hidden})
	}
	for _, c := range children {
		record := f.save(c.collection, map[string]any{"trail": c.trail, "author": id(c.author), "text": "text"})
		add(c.collection+" "+c.key+" by id", "/api/collections/"+c.collection+"/records/"+record.Id, c.public, c.hidden)
		if c.collection == "comments" {
			add("comment "+c.key+" in the activity document", "/activitypub/comment/"+record.Id, c.public, c.hidden)
		}
	}
	for _, route := range []string{"/activitypub/trail/", "/remote/trail/"} {
		add(route+" trail of s", route+ts.Id, true, true)
		add(route+" private trail of s", route+tsPriv.Id, false, false)
		add(route+" trail of a", route+ta.Id, true, false)
		add(route+" private trail of a", route+taPriv.Id, false, false)
	}
	add("list of s", "/remote/list/"+ls.Id, true, true)
	add("private list of s", "/remote/list/"+lsPriv.Id, false, false)
	add("list of a", "/remote/list/"+la.Id, true, false)
	add("private list of a", "/remote/list/"+laPriv.Id, false, false)
	for _, path := range []string{"/activitypub/trail/", "/activitypub/comment/", "/remote/trail/", "/remote/list/",
		"/api/collections/comments/records/", "/api/collections/summit_logs/records/"} {
		add(path+" unknown id", path+"nosuchid1234567", false, false)
	}

	w.api = answerAPI(t, f)
	w.tokens["v"] = w.api.token(w.actors["v"])
	admin := f.save("_superusers", map[string]any{"email": "root@example.com", "password": "test-password"})
	var err error
	if w.tokens["admin"], err = admin.NewAuthToken(); err != nil {
		t.Fatal(err)
	}
	return w
}

func TestSuspensionAnswers(t *testing.T) {
	w := newAnswerWorld(t)
	viewers := []string{"anon", "v"}
	type answer struct {
		status int
		code   string
	}
	baseline := map[string]answer{}
	read := func(c answerCase, viewer string) answer {
		token := w.tokens[viewer]
		status, raw := w.api.do(http.MethodGet, c.path, token, nil)
		return answer{status, contentCode(raw)}
	}

	states := []struct {
		name      string
		suspended bool
		origin    bool
		hides     bool
	}{
		{"active", false, false, false},
		{"suspended", true, false, true},
		{"origin_suspended", false, true, true},
		{"both", true, true, true},
		{"lifted", false, false, false},
	}
	for _, state := range states {
		setSuspension(t, w.f.app, w.actors["s"], state.suspended, state.origin)
		for _, c := range w.cases {
			t.Run(state.name+"/"+c.name, func(t *testing.T) {
				for _, viewer := range viewers {
					key := viewer + " " + c.name
					got := read(c, viewer)
					if state.name == "active" {
						baseline[key] = got
						switch {
						case c.public && got.status != http.StatusOK:
							t.Fatalf("%s reads %s = %d, want 200 while nobody is suspended", viewer, c.path, got.status)
						case !c.public && got.status == http.StatusOK:
							t.Fatalf("%s reads %s = 200, want an answer for something that is not public", viewer, c.path)
						}
						if strings.Contains(c.name, "unknown id") && got.status != http.StatusNotFound {
							t.Fatalf("%s reads %s = %d, want 404", viewer, c.path, got.status)
						}
						continue
					}
					if c.hidden && state.hides {
						if got.status == http.StatusNotFound || got.status == http.StatusGone {
							t.Fatalf("%s reads %s = %d: another server takes it for deleted", viewer, c.path, got.status)
						}
						if got.status != http.StatusForbidden || got.code != "suspended" {
							t.Fatalf("%s reads %s = %d code %q, want 403 with the code suspended", viewer, c.path, got.status, got.code)
						}
						continue
					}
					if want := baseline[key]; got != want {
						t.Fatalf("%s reads %s = %+v, want %+v as before", viewer, c.path, got, want)
					}
				}
			})
		}
	}

	t.Run("superuser reads the hidden records", func(t *testing.T) {
		setSuspension(t, w.f.app, w.actors["s"], true, true)
		for _, c := range w.cases {
			if !c.hidden || !strings.HasPrefix(c.path, "/api/collections/") {
				continue
			}
			if status := w.api.status(http.MethodGet, c.path, w.tokens["admin"], nil); status != http.StatusOK {
				t.Errorf("superuser reads %s = %d, want 200", c.path, status)
			}
		}
	})
}

type actorAnswer struct {
	Actor map[string]any `json:"actor"`
	Error any            `json:"error"`
}

func TestSuspensionAnswersActor(t *testing.T) {
	f := newRecordHooksFixture(t)
	public := answerAccount(t, f, "pub", false)
	private := answerAccount(t, f, "priv", true)
	active := answerAccount(t, f, "act", false)
	viewer := answerAccount(t, f, "viewer", false)
	api := answerAPI(t, f)
	tokens := map[string]string{"anonymous": "", "signed in": api.token(viewer)}

	addresses := func(actor *core.Record) map[string]string {
		return map[string]string{
			"handle": "/activitypub/actor?resource=" + actor.GetString("preferred_username") + "@example.com",
			"iri":    "/activitypub/actor?iri=" + actor.GetString("iri"),
		}
	}
	read := func(path, token string) (int, actorAnswer) {
		status, raw := api.do(http.MethodGet, path, token, nil)
		var answer actorAnswer
		json.Unmarshal(raw, &answer)
		return status, answer
	}

	t.Run("active accounts", func(t *testing.T) {
		for name, path := range addresses(active) {
			for who, token := range tokens {
				status, answer := read(path, token)
				if status != http.StatusOK || answer.Actor["username"] != "Name of act" || answer.Actor["summary"] != "Bio of act" {
					t.Fatalf("%s %s: %d %v, want the profile", who, name, status, answer.Actor)
				}
				if _, has := answer.Actor["suspended"]; has {
					t.Errorf("%s %s: an active account carries the key suspended", who, name)
				}
			}
		}
		if status, _ := read(addresses(private)["handle"], ""); status != http.StatusNotFound {
			t.Fatalf("a private profile answers %d to anonymous before the suspension, want 404", status)
		}
	})

	for _, suspend := range []struct {
		name              string
		suspended, origin bool
	}{{"suspended", true, false}, {"origin_suspended", false, true}} {
		for _, actor := range []*core.Record{public, private} {
			setSuspension(t, f.app, actor, suspend.suspended, suspend.origin)
		}
		for _, actor := range []*core.Record{public, private} {
			for name, path := range addresses(actor) {
				for who, token := range tokens {
					t.Run(suspend.name+"/"+actor.GetString("preferred_username")+"/"+name+"/"+who, func(t *testing.T) {
						status, answer := read(path, token)
						handle := actor.GetString("preferred_username")
						if status != http.StatusOK || answer.Error != nil {
							t.Fatalf("answers %d (error %v), want 200 without an error", status, answer.Error)
						}
						if answer.Actor["suspended"] != true || answer.Actor["username"] != handle ||
							answer.Actor["summary"] != "" || answer.Actor["icon"] != "" {
							t.Fatalf("actor %v shows details", answer.Actor)
						}
						if answer.Actor["preferred_username"] != handle {
							t.Errorf("the handle is %v, want it kept", answer.Actor["preferred_username"])
						}
					})
				}
			}
		}
		for _, actor := range []*core.Record{public, private} {
			stored := mustActor(t, f.app, actor.Id)
			handle := actor.GetString("preferred_username")
			if stored.GetString("username") != "Name of "+handle || stored.GetString("summary") != "Bio of "+handle ||
				stored.GetString("icon") != "https://example.com/icons/"+handle+".png" {
				t.Errorf("%s: the stored row lost its details: %q %q %q", suspend.name, stored.GetString("username"),
					stored.GetString("summary"), stored.GetString("icon"))
			}
		}
		for _, actor := range []*core.Record{public, private} {
			setSuspension(t, f.app, actor, false, false)
		}
	}

	t.Run("lifted", func(t *testing.T) {
		for name, path := range addresses(public) {
			status, answer := read(path, "")
			if status != http.StatusOK || answer.Actor["username"] != "Name of pub" {
				t.Fatalf("%s: %d %v, want the profile back", name, status, answer.Actor)
			}
			if _, has := answer.Actor["suspended"]; has {
				t.Errorf("%s: a lifted account carries the key suspended", name)
			}
		}
		if status, _ := read(addresses(private)["handle"], ""); status != http.StatusNotFound {
			t.Errorf("a lifted private profile answers %d to anonymous, want 404", status)
		}
	})
}

func TestSuspensionRedactsExpands(t *testing.T) {
	f := newRecordHooksFixture(t)
	s := answerAccount(t, f, "s", false)
	a := answerAccount(t, f, "a", false)
	trail := f.save("trails", map[string]any{"name": "shared", "author": a.Id})
	f.save("trail_share", map[string]any{"trail": trail.Id, "actor": s.Id, "permission": "view"})
	f.save("notifications", map[string]any{"recipient": a.Id, "author": s.Id, "metadata": map[string]any{}})
	api := answerAPI(t, f)
	tokenA := api.token(a)
	if status := api.insertBlock(tokenA, a, s); status != http.StatusOK {
		t.Fatalf("a blocks s = %d", status)
	}
	admin := f.save("_superusers", map[string]any{"email": "root@example.com", "password": "test-password"})
	adminToken, err := admin.NewAuthToken()
	if err != nil {
		t.Fatal(err)
	}
	if _, err := f.app.DB().NewQuery("UPDATE users SET avatar = 'face.png' WHERE id = {:id}").
		Bind(dbx.Params{"id": s.GetString("user")}).Execute(); err != nil {
		t.Fatal(err)
	}

	expandedActor := func(path, field, token string) map[string]any {
		status, raw := api.do(http.MethodGet, path, token, nil)
		if status != http.StatusOK {
			t.Fatalf("GET %s = %d: %s", path, status, raw)
		}
		var body struct {
			Items []struct {
				Expand map[string]map[string]any `json:"expand"`
			} `json:"items"`
		}
		if err := json.Unmarshal(raw, &body); err != nil {
			t.Fatal(err)
		}
		if len(body.Items) != 1 || body.Items[0].Expand[field] == nil {
			t.Fatalf("GET %s has no expanded %s: %s", path, field, raw)
		}
		return body.Items[0].Expand[field]
	}
	surfaces := map[string][2]string{
		"author of a notification": {"/api/collections/notifications/records?expand=author", "author"},
		"blocked actor of a block": {"/api/collections/blocks/records?expand=blocked", "blocked"},
		"recipient of a share":     {"/api/collections/trail_share/records?expand=actor", "actor"},
	}
	direct := func(token string) map[string]any {
		status, raw := api.do(http.MethodGet, "/api/collections/activitypub_actors/records/"+s.Id, token, nil)
		if status != http.StatusOK {
			t.Fatalf("GET the actor = %d: %s", status, raw)
		}
		var actor map[string]any
		json.Unmarshal(raw, &actor)
		return actor
	}
	anonymousUser := func(token string) map[string]any {
		status, raw := api.do(http.MethodGet, "/api/collections/users_anonymous/records/"+s.GetString("user"), token, nil)
		if status != http.StatusOK {
			t.Fatalf("GET users_anonymous = %d: %s", status, raw)
		}
		var user map[string]any
		json.Unmarshal(raw, &user)
		return user
	}
	redacted := func(label string, actor map[string]any) {
		t.Helper()
		if actor["suspended"] != true || actor["username"] != "s" || actor["summary"] != "" || actor["icon"] != "" {
			t.Errorf("%s shows details: %v", label, actor)
		}
	}
	stored := func(label string, actor map[string]any) {
		t.Helper()
		if _, has := actor["suspended"]; has || actor["username"] != "Name of s" || actor["summary"] != "Bio of s" ||
			actor["icon"] != "https://example.com/icons/s.png" {
			t.Errorf("%s does not show the stored values: %v", label, actor)
		}
	}

	for _, state := range []struct {
		name              string
		suspended, origin bool
	}{{"suspended", true, false}, {"origin_suspended", false, true}} {
		setSuspension(t, f.app, s, state.suspended, state.origin)
		for label, surface := range surfaces {
			redacted(state.name+" "+label, expandedActor(surface[0], surface[1], tokenA))
		}
		redacted(state.name+" the actors collection", direct(""))
		redacted(state.name+" the actors collection, signed in", direct(tokenA))
		stored(state.name+" the actors collection, as superuser", direct(adminToken))
		user := anonymousUser("")
		if user["avatar"] != "" || user["bio"] != "" || user["username"] != "Name of s" && user["username"] != "s" {
			t.Errorf("%s: users_anonymous shows %v", state.name, user)
		}
		if user := anonymousUser(adminToken); user["avatar"] != "face.png" || user["bio"] != "Bio of s" {
			t.Errorf("%s: the superuser sees %v in users_anonymous, want the stored values", state.name, user)
		}
	}

	setSuspension(t, f.app, s, false, false)
	for label, surface := range surfaces {
		stored("lifted "+label, expandedActor(surface[0], surface[1], tokenA))
	}
	stored("lifted actors collection", direct(""))
	if user := anonymousUser(""); user["avatar"] != "face.png" || user["bio"] != "Bio of s" {
		t.Errorf("lifted: users_anonymous shows %v", user)
	}
}

func TestSuspensionAnswersFollows(t *testing.T) {
	f := newRecordHooksFixture(t)
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", "0123456789abcdef0123456789abcdef")
	owner := answerAccount(t, f, "owner", false)
	f1 := answerAccount(t, f, "f1", false)
	f2 := answerAccount(t, f, "f2", false)
	f3 := answerAccount(t, f, "f3", false)
	viewer := answerAccount(t, f, "viewer", false)
	if _, err := f.app.DB().NewQuery("UPDATE activitypub_actors SET followers = {:url} WHERE id = {:id}").
		Bind(dbx.Params{"url": owner.GetString("iri") + "/followers", "id": owner.Id}).Execute(); err != nil {
		t.Fatal(err)
	}
	page, err := json.Marshal(map[string]any{"type": "OrderedCollectionPage", "totalItems": 40,
		"orderedItems": []string{f1.GetString("iri"), f2.GetString("iri"), f3.GetString("iri")}})
	if err != nil {
		t.Fatal(err)
	}
	var fetched atomic.Int32
	t.Cleanup(federation.SetCollectionFetchClientForTesting(func() *http.Client {
		return &http.Client{Transport: roundTripFunc(func(r *http.Request) (*http.Response, error) {
			fetched.Add(1)
			return &http.Response{StatusCode: http.StatusOK, Header: make(http.Header), Request: r,
				Body: readCloser(string(page))}, nil
		})}
	}))
	api := answerAPI(t, f)
	tokens := map[string]string{"anonymous": "", "signed in": api.token(viewer)}

	type followsPage struct {
		TotalItems int              `json:"totalItems"`
		Items      []map[string]any `json:"items"`
	}
	read := func(token string) (int, followsPage) {
		status, raw := api.do(http.MethodGet, "/remote/profile/owner/follows?type=followers", token, nil)
		var body followsPage
		json.Unmarshal(raw, &body)
		return status, body
	}
	names := func(page followsPage) []string {
		out := []string{}
		for _, item := range page.Items {
			out = append(out, fmt.Sprint(item["preferred_username"]))
		}
		slices.Sort(out)
		return out
	}

	t.Run("an account in the page that is hidden is left out", func(t *testing.T) {
		for who, token := range tokens {
			status, page := read(token)
			if status != http.StatusOK || !slices.Equal(names(page), []string{"f1", "f2", "f3"}) {
				t.Fatalf("%s: %d %v before the suspension, want all three", who, status, names(page))
			}
		}
		for _, hidden := range []struct{ suspended, origin bool }{{true, false}, {false, true}} {
			setSuspension(t, f.app, f2, hidden.suspended, hidden.origin)
			for who, token := range tokens {
				status, page := read(token)
				if status != http.StatusOK || !slices.Equal(names(page), []string{"f1", "f3"}) {
					t.Errorf("%s: %d %v with f2 hidden %+v, want f1 and f3", who, status, names(page), hidden)
				}
			}
		}
		setSuspension(t, f.app, f2, false, false)
		if _, page := read(""); !slices.Equal(names(page), []string{"f1", "f2", "f3"}) {
			t.Errorf("after lifting the page lists %v, want all three", names(page))
		}
	})

	t.Run("a hidden target has no followers to list and its server is not asked", func(t *testing.T) {
		for _, hidden := range []struct{ suspended, origin bool }{{true, false}, {false, true}} {
			setSuspension(t, f.app, owner, hidden.suspended, hidden.origin)
			before := fetched.Load()
			for who, token := range tokens {
				status, page := read(token)
				if status != http.StatusOK || page.TotalItems != 0 || len(page.Items) != 0 {
					t.Errorf("%s: %d total %d items %d for a hidden target %+v, want an empty page", who, status, page.TotalItems, len(page.Items), hidden)
				}
			}
			if got := fetched.Load(); got != before {
				t.Errorf("%d collection fetches for a hidden target %+v, want none", got-before, hidden)
			}
		}
		setSuspension(t, f.app, owner, false, false)
		if status, page := read(""); status != http.StatusOK || page.TotalItems != 40 || len(page.Items) != 3 {
			t.Errorf("after lifting: %d total %d items %d, want the page back", status, page.TotalItems, len(page.Items))
		}
	})

	t.Run("followers and following of a hidden account are refused", func(t *testing.T) {
		for _, follow := range []string{"followers", "following"} {
			path := "/activitypub/actor/" + owner.Id + "/" + follow
			for _, state := range []struct {
				name              string
				suspended, origin bool
				hidden            bool
			}{{"suspended", true, false, true}, {"origin_suspended", false, true, true}, {"lifted", false, false, false}} {
				setSuspension(t, f.app, owner, state.suspended, state.origin)
				for who, token := range tokens {
					status, raw := api.do(http.MethodGet, path, token, nil)
					if state.hidden {
						if status != http.StatusForbidden || contentCode(raw) != "suspended" {
							t.Errorf("%s %s %s = %d %s, want 403 with the code suspended", state.name, follow, who, status, raw)
						}
					} else if status == http.StatusForbidden || status == http.StatusNotFound || status == http.StatusGone {
						t.Errorf("%s %s %s = %d, want the answer of an active account", state.name, follow, who, status)
					}
				}
			}
		}
	})
}

type readCloserString struct{ *strings.Reader }

func (readCloserString) Close() error { return nil }

func readCloser(s string) readCloserString { return readCloserString{strings.NewReader(s)} }

type roundTripFunc func(*http.Request) (*http.Response, error)

func (fn roundTripFunc) RoundTrip(r *http.Request) (*http.Response, error) { return fn(r) }

func TestSuspensionAnswersWithoutSync(t *testing.T) {
	f := newRecordHooksFixture(t)
	counter := &countingTransport{}
	client := func() *http.Client { return &http.Client{Transport: counter} }
	t.Cleanup(federation.SetActorFetchClientForTesting(client))
	t.Cleanup(federation.SetCollectionFetchClientForTesting(client))
	t.Cleanup(routes.SetRemoteSyncClientForTesting(client))

	remote := f.save("activitypub_actors", map[string]any{"preferred_username": "r", "username": "r", "domain": "remote.example",
		"iri": "https://remote.example/api/v1/activitypub/user/r", "is_local": false, "public_key": "key", "last_fetched": time.Now()})
	trail := f.save("trails", map[string]any{"name": "remote trail", "author": remote.Id, "public": true,
		"iri": "https://remote.example/api/v1/trail/remotetrail", "full_sync_completed": true})
	list := f.save("lists", map[string]any{"name": "remote list", "author": remote.Id, "public": true,
		"iri": "https://remote.example/api/v1/list/remotelist", "full_sync_completed": true})
	stale := time.Now().Add(-48 * time.Hour).UTC().Format("2006-01-02 15:04:05.000Z")
	for _, table := range []string{"trails", "lists"} {
		if _, err := f.app.DB().NewQuery("UPDATE " + table + " SET updated = {:updated}").Bind(dbx.Params{"updated": stale}).Execute(); err != nil {
			t.Fatal(err)
		}
	}
	api := answerAPI(t, f)
	paths := map[string]string{
		"trail": "/remote/trail/" + trail.Id + "?handle=r@remote.example",
		"list":  "/remote/list/" + list.Id + "?handle=r@remote.example",
	}

	// The copies are old enough for a background sync. Without a hidden author
	// a visit starts one, which the counter sees.
	for name, path := range paths {
		t.Run("control "+name, func(t *testing.T) {
			if status := api.status(http.MethodGet, path, "", nil); status != http.StatusOK {
				t.Fatalf("the visit of a stored copy answers %d, want 200", status)
			}
			deadline := time.Now().Add(5 * time.Second)
			for counter.requests.Load() == 0 && time.Now().Before(deadline) {
				time.Sleep(20 * time.Millisecond)
			}
			if counter.requests.Load() == 0 {
				t.Fatal("a visit of a stale copy started no sync, the test can't see one")
			}
		})
	}

	for _, hidden := range []struct {
		name              string
		suspended, origin bool
	}{{"suspended", true, false}, {"origin_suspended", false, true}} {
		setSuspension(t, f.app, remote, hidden.suspended, hidden.origin)
		for name, path := range paths {
			t.Run(hidden.name+" "+name, func(t *testing.T) {
				time.Sleep(200 * time.Millisecond)
				before := counter.requests.Load()
				status, raw := api.do(http.MethodGet, path, "", nil)
				time.Sleep(300 * time.Millisecond)
				if status != http.StatusForbidden || contentCode(raw) != "suspended" {
					t.Fatalf("answers %d %s, want 403 with the code suspended", status, raw)
				}
				if got := counter.requests.Load(); got != before {
					t.Fatalf("%d requests to the origin, want none", got-before)
				}
			})
		}
	}
}
