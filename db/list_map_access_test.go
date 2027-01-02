package main

import (
	"encoding/json"
	"net/http/httptest"
	"net/url"
	"slices"
	"testing"

	"github.com/pocketbase/pocketbase/apis"
)

// The web map reads ordered list relations and geometry in separate requests.
// A visible relation alone must never grant access to the trail.
func TestListMapRecordProjections(t *testing.T) {
	f := newRecordHooksFixture(t)
	owner, reader := f.localActor("owner"), f.localActor("reader")
	public := f.save("trails", map[string]any{"name": "Public trail", "author": owner.Id, "public": true, "lat": 47, "lon": 8, "polyline": "encoded"})
	private := f.save("trails", map[string]any{"name": "Private trail", "author": owner.Id, "lat": 48, "lon": 9, "polyline": "private"})
	marker := f.save("trails", map[string]any{"name": "Marker", "author": owner.Id, "public": true, "lat": 46, "lon": 7})
	ids := []string{private.Id, marker.Id, public.Id}
	list := f.save("lists", map[string]any{"name": "Public list", "public": true, "author": owner.Id, "trails": ids})
	hidden := f.save("lists", map[string]any{"name": "Private list", "author": owner.Id, "trails": ids})
	ls := f.save("list_share", map[string]any{"list": hidden.Id, "actor": reader.Id, "permission": "view"})
	ts := f.save("trail_share", map[string]any{"trail": private.Id, "actor": reader.Id, "permission": "view"})
	f.bindHooks()
	user, err := f.app.FindRecordById("users", reader.GetString("user"))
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
	type row struct {
		ID       string
		Trails   []string
		Polyline string
		Lat, Lon float64
	}
	read := func(auth, collection, fields string) map[string]row {
		t.Helper()
		req := httptest.NewRequest("GET", "/api/collections/"+collection+"/records?fields="+fields, nil)
		req.Header.Set("Authorization", auth)
		res := httptest.NewRecorder()
		handler.ServeHTTP(res, req)
		var page struct{ Items []row }
		if res.Code != 200 || json.Unmarshal(res.Body.Bytes(), &page) != nil {
			t.Fatal(res.Body.String())
		}
		rows := map[string]row{}
		for _, r := range page.Items {
			rows[r.ID] = r
		}
		return rows
	}
	check := func(auth string, wantList, wantTrail bool) {
		t.Helper()
		lists := read(auth, "lists", "id,trails")
		points := read(auth, "trails", "id,lat,lon")
		filter := `(id = "` + public.Id + `" || id = "` + marker.Id + `" || id = "` + private.Id + `") && polyline != ""`
		candidates := read(auth, "trails", "id&filter="+url.QueryEscape(filter))
		if candidates[public.Id].ID == "" || candidates[marker.Id].ID != "" || (candidates[private.Id].ID != "") != wantTrail {
			t.Fatalf("unexpected line candidates: %+v", candidates)
		}
		lines := read(auth, "trails", "id,polyline")
		if !slices.Equal(lists[list.Id].Trails, ids) || (lists[hidden.Id].ID != "") != wantList {
			t.Fatalf("unexpected lists: %+v", lists)
		}
		if points[public.Id].Lat != 47 || points[public.Id].Lon != 8 || lines[public.Id].Polyline != "encoded" ||
			(points[private.Id].ID != "") != wantTrail || (lines[private.Id].ID != "") != wantTrail {
			t.Fatalf("unexpected geometry: %+v %+v", points, lines)
		}
	}
	check("", false, false)
	check(token, true, true)
	if err := f.app.Delete(ts); err != nil {
		t.Fatal(err)
	}
	check(token, true, false)
	if err := f.app.Delete(ls); err != nil {
		t.Fatal(err)
	}
	check(token, false, false)
}
