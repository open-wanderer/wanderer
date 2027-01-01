package routes

import (
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/pocketbase/pocketbase/core"
	pbtests "github.com/pocketbase/pocketbase/tests"
	"github.com/pocketbase/pocketbase/tools/router"
	"github.com/pocketbase/pocketbase/tools/types"
)

type commentAccessFixture struct {
	app          *pbtests.TestApp
	owner        *core.Record
	publicTrail  *core.Record
	privateTrail *core.Record
	aliceFirst   *core.Record
	bobSecond    *core.Record
}

func newCommentAccessFixture(t *testing.T) *commentAccessFixture {
	t.Helper()
	app, err := pbtests.NewTestApp(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(app.Cleanup)
	drainTestAppStartupLogs(t, app)

	save := func(model core.Model) {
		t.Helper()
		if err := app.Save(model); err != nil {
			t.Fatal(err)
		}
	}

	users := core.NewAuthCollection("xt_comment_access_users")
	save(users)

	actors := core.NewBaseCollection("activitypub_actors")
	actors.Fields.Add(
		&core.RelationField{Name: "user", CollectionId: users.Id, MaxSelect: 1},
		&core.BoolField{Name: "is_local"},
	)
	actors.ListRule = types.Pointer("")
	actors.ViewRule = actors.ListRule
	save(actors)

	trails := core.NewBaseCollection("trails")
	trails.Fields.Add(
		&core.RelationField{Name: "author", CollectionId: actors.Id, MaxSelect: 1},
		&core.BoolField{Name: "public"},
		&core.TextField{Name: "iri"},
	)
	trails.ViewRule = types.Pointer("public = true || (@request.auth.id != '' && author.user = @request.auth.id)")
	trails.ListRule = trails.ViewRule
	save(trails)

	comments := core.NewBaseCollection("comments")
	comments.Fields.Add(
		&core.RelationField{Name: "author", CollectionId: actors.Id, MaxSelect: 1},
		&core.RelationField{Name: "trail", CollectionId: trails.Id, MaxSelect: 1},
		&core.AutodateField{Name: "created", OnCreate: true},
	)
	comments.ListRule = types.Pointer("trail.public = true || (@request.auth.id != '' && trail.author.user = @request.auth.id)")
	comments.ViewRule = comments.ListRule
	save(comments)

	user := func(email string) (*core.Record, *core.Record) {
		u := core.NewRecord(users)
		u.SetEmail(email)
		u.SetPassword("secret-password")
		save(u)
		a := core.NewRecord(actors)
		a.Set("user", u.Id)
		a.Set("is_local", true)
		save(a)
		return u, a
	}
	owner, ownerActor := user("owner@example.com")
	_, alice := user("alice@example.com")
	_, bob := user("bob@example.com")

	trail := func(public bool) *core.Record {
		r := core.NewRecord(trails)
		r.Set("author", ownerActor.Id)
		r.Set("public", public)
		save(r)
		return r
	}
	f := &commentAccessFixture{app: app, owner: owner, publicTrail: trail(true), privateTrail: trail(false)}

	comment := func(author, on *core.Record) *core.Record {
		r := core.NewRecord(comments)
		r.Set("author", author.Id)
		r.Set("trail", on.Id)
		save(r)
		time.Sleep(5 * time.Millisecond)
		return r
	}
	// Created in the opposite order of their authors' emails.
	f.bobSecond = comment(bob, f.publicTrail)
	f.aliceFirst = comment(alice, f.publicTrail)
	comment(alice, f.privateTrail)
	comment(bob, f.privateTrail)
	comment(ownerActor, f.privateTrail)
	return f
}

type commentPage struct {
	TotalItems int `json:"totalItems"`
	Items      []struct {
		ID string `json:"id"`
	} `json:"items"`
}

func (f *commentAccessFixture) list(t *testing.T, trailID, query string, auth *core.Record) (int, commentPage) {
	t.Helper()
	request := httptest.NewRequest(http.MethodGet, "/remote/trail/"+trailID+"/comments"+query, nil)
	request.SetPathValue("id", trailID)
	response := httptest.NewRecorder()
	e := &core.RequestEvent{}
	e.App = f.app
	e.Auth = auth
	e.Request = request
	e.Response = response

	if err := RemoteTrailCommentsList(e); err != nil {
		var apiErr *router.ApiError
		if !errors.As(err, &apiErr) {
			t.Fatal(err)
		}
		return apiErr.Status, commentPage{}
	}
	var page commentPage
	if err := json.Unmarshal(response.Body.Bytes(), &page); err != nil {
		t.Fatal(err)
	}
	return response.Code, page
}

func TestRemoteTrailCommentsHidePrivateTrails(t *testing.T) {
	f := newCommentAccessFixture(t)

	if status, page := f.list(t, f.privateTrail.Id, "", nil); status != http.StatusNotFound || page.TotalItems != 0 {
		t.Fatalf("anonymous request for a private trail: status %d, totalItems %d; want 404", status, page.TotalItems)
	}
	if status, _ := f.list(t, "missing", "", nil); status != http.StatusNotFound {
		t.Fatalf("missing trail: status %d, want 404", status)
	}
	if status, page := f.list(t, f.privateTrail.Id, "", f.owner); status != http.StatusOK || page.TotalItems != 3 || len(page.Items) != 3 {
		t.Fatalf("owner: status %d, totalItems %d, items %d; want 200 with 3", status, page.TotalItems, len(page.Items))
	}
}

func TestRemoteTrailCommentsIgnoreSortByRelatedFields(t *testing.T) {
	f := newCommentAccessFixture(t)

	for _, sort := range []string{"author.user.email", "-author.user.email", "author.user.tokenKey", "bogus"} {
		status, page := f.list(t, f.publicTrail.Id, "?sort="+sort, nil)
		if status != http.StatusOK || len(page.Items) != 2 {
			t.Fatalf("sort %q: status %d, items %d", sort, status, len(page.Items))
		}
		if page.Items[0].ID != f.aliceFirst.Id || page.Items[1].ID != f.bobSecond.Id {
			t.Fatalf("sort %q changed the order away from newest first", sort)
		}
	}

	_, page := f.list(t, f.publicTrail.Id, "?sort=created", nil)
	if page.Items[0].ID != f.bobSecond.Id {
		t.Fatal("sort=created is not oldest first")
	}
}
