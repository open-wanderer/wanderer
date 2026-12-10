package routes

import (
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"pocketbase/federation"
	"slices"
	"strings"
	"testing"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/router"
)

// setCollectionPage makes every collection fetch answer with the given page.
func setCollectionPage(t *testing.T, page string) {
	t.Helper()
	t.Cleanup(federation.SetCollectionFetchClientForTesting(func() *http.Client {
		return &http.Client{Transport: roundTripFunc(func(r *http.Request) (*http.Response, error) {
			return &http.Response{StatusCode: http.StatusOK, Header: make(http.Header), Request: r, Body: io.NopCloser(strings.NewReader(page))}, nil
		})}
	}))
}

// followListFixture lists three local actors on the owner's followers page,
// in a fixed order, and returns their iris.
type followListFixture struct {
	*handleLookupFixture
	listed []*core.Record
}

func setupFollowListBlockTest(t *testing.T) *followListFixture {
	t.Helper()
	f := setupHandleLookupTest(t, "https://wanderer.example", http.StatusNotFound)
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", "0123456789abcdef0123456789abcdef")
	f.actors.Fields.Add(&core.TextField{Name: "followers"})
	if err := f.app.Save(f.actors); err != nil {
		t.Fatal(err)
	}
	blocks := core.NewBaseCollection("blocks")
	blocks.Fields.Add(
		&core.RelationField{Name: "blocker", CollectionId: f.actors.Id, MaxSelect: 1},
		&core.RelationField{Name: "blocked", CollectionId: f.actors.Id, MaxSelect: 1},
		&core.AutodateField{Name: "created", OnCreate: true},
	)
	if err := f.app.Save(blocks); err != nil {
		t.Fatal(err)
	}

	owner := f.localActor(t, "owner", "https://wanderer.example", "wanderer.example")
	owner.Set("followers", owner.GetString("iri")+"/followers")
	if err := f.app.Save(owner); err != nil {
		t.Fatal(err)
	}

	listed := []*core.Record{
		f.localActor(t, "f1", "https://wanderer.example", "wanderer.example"),
		f.localActor(t, "f2", "https://wanderer.example", "wanderer.example"),
		f.localActor(t, "f3", "https://wanderer.example", "wanderer.example"),
	}
	iris := make([]string, len(listed))
	for i, actor := range listed {
		iris[i] = actor.GetString("iri")
	}
	page, err := json.Marshal(map[string]any{"type": "OrderedCollectionPage", "totalItems": 40, "orderedItems": iris})
	if err != nil {
		t.Fatal(err)
	}
	setCollectionPage(t, string(page))
	return &followListFixture{handleLookupFixture: f, listed: listed}
}

// get requests the owner's followers as the given user; nil is anonymous. It
// returns the listed actor names in response order and the reported total.
func (f *followListFixture) get(t *testing.T, viewer *core.Record) ([]string, int) {
	t.Helper()
	request := httptest.NewRequest(http.MethodGet, "/remote/profile/@owner/follows?type=followers", nil)
	request.SetPathValue("handle", "@owner")
	recorder := httptest.NewRecorder()
	e := &core.RequestEvent{}
	e.App, e.Request, e.Response = f.app, request, recorder
	e.Auth = viewer
	if err := RemoteProfileFollowsList(e); err != nil {
		t.Fatal(err)
	}
	var result struct {
		TotalItems int              `json:"totalItems"`
		Items      []map[string]any `json:"items"`
	}
	if err := json.Unmarshal(recorder.Body.Bytes(), &result); err != nil {
		t.Fatal(err)
	}
	names := []string{}
	for _, item := range result.Items {
		names = append(names, item["preferred_username"].(string))
	}
	return names, result.TotalItems
}

func (f *followListFixture) user(t *testing.T, name string) *core.Record {
	t.Helper()
	actor, err := f.app.FindFirstRecordByData("activitypub_actors", "preferred_username", name)
	if err != nil {
		t.Fatal(err)
	}
	user, err := f.app.FindRecordById("users", actor.GetString("user"))
	if err != nil {
		t.Fatal(err)
	}
	return user
}

func TestRemoteProfileFollowsListHidesBlockedActors(t *testing.T) {
	f := setupFollowListBlockTest(t)
	viewer := f.localActor(t, "viewer", "https://wanderer.example", "wanderer.example")
	f.localActor(t, "other", "https://wanderer.example", "wanderer.example")
	f.record(t, "blocks", map[string]any{"blocker": viewer.Id, "blocked": f.listed[1].Id})

	for _, tc := range []struct {
		name   string
		viewer *core.Record
		want   []string
	}{
		{"blocker", f.user(t, "viewer"), []string{"f1", "f3"}},
		{"other signed-in user", f.user(t, "other"), []string{"f1", "f2", "f3"}},
		{"anonymous", nil, []string{"f1", "f2", "f3"}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			// A few rounds, because the page is resolved concurrently.
			for range 5 {
				got, total := f.get(t, tc.viewer)
				if !slices.Equal(got, tc.want) {
					t.Fatalf("listed %v, want %v", got, tc.want)
				}
				if total != 40 {
					t.Fatalf("totalItems = %d, want the remote count 40", total)
				}
			}
		})
	}
}

// A viewer whose actor cannot be read must not get the unfiltered list.
func TestRemoteProfileFollowsListRefusesWhenViewerLookupFails(t *testing.T) {
	f := setupFollowListBlockTest(t)
	f.localActor(t, "viewer", "https://wanderer.example", "wanderer.example")
	viewer := f.user(t, "viewer")
	if _, err := f.app.DB().NewQuery("ALTER TABLE activitypub_actors RENAME COLUMN user TO renamed_user").Execute(); err != nil {
		t.Fatal(err)
	}

	request := httptest.NewRequest(http.MethodGet, "/remote/profile/@owner/follows?type=followers", nil)
	request.SetPathValue("handle", "@owner")
	recorder := httptest.NewRecorder()
	e := &core.RequestEvent{}
	e.App, e.Request, e.Response = f.app, request, recorder
	e.Auth = viewer

	err := RemoteProfileFollowsList(e)
	var apiErr *router.ApiError
	if !errors.As(err, &apiErr) || apiErr.Status != http.StatusInternalServerError {
		t.Fatalf("handler returned %v, want a 500", err)
	}
	if recorder.Body.Len() != 0 {
		t.Fatalf("a list was written: %s", recorder.Body.String())
	}
}

func TestRemoteProfileFollowsListNoBlocks(t *testing.T) {
	f := setupFollowListBlockTest(t)
	f.localActor(t, "viewer", "https://wanderer.example", "wanderer.example")
	got, total := f.get(t, f.user(t, "viewer"))
	if want := []string{"f1", "f2", "f3"}; !slices.Equal(got, want) {
		t.Fatalf("listed %v, want %v", got, want)
	}
	if total != 40 {
		t.Fatalf("totalItems = %d, want 40", total)
	}
}
