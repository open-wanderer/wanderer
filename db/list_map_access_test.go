package main

import (
	"encoding/json"
	"net/http/httptest"
	"net/url"
	"slices"
	"strings"
	"testing"

	"pocketbase/routes"

	"github.com/pocketbase/pocketbase/apis"
)

// Check the overview against the regular records API, including revocation.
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
	router.POST("/lists/map", routes.ListMap)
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
		for _, body := range []string{`{}`, `{"bounds":[9,48,10,49]}`, `{"ids":["` + list.Id + `","` + hidden.Id + `"]}`} {
			req := httptest.NewRequest("POST", "/lists/map", strings.NewReader(body))
			req.Header.Set("Content-Type", "application/json")
			req.Header.Set("Authorization", auth)
			res := httptest.NewRecorder()
			handler.ServeHTTP(res, req)
			var data struct {
				IDs    []string
				Bounds []float64
				Lists  map[string][]string
				Points map[string]struct{ HasLine bool }
			}
			if res.Code != 200 || json.Unmarshal(res.Body.Bytes(), &data) != nil {
				t.Fatal(res.Body.String())
			}
			want := ids[1:]
			if wantTrail {
				want = ids
			}
			if body == "{}" {
				bounds := []float64{7, 46, 8, 47}
				if wantTrail {
					bounds = []float64{7, 46, 9, 48}
				}
				if !slices.Equal(data.Bounds, bounds) {
					t.Fatal(res.Body.String())
				}
			}
			if !strings.Contains(body, `"ids"`) {
				match := body == "{}" || wantTrail
				if slices.Contains(data.IDs, list.Id) != match || slices.Contains(data.IDs, hidden.Id) != (match && wantList) {
					t.Fatal(res.Body.String())
				}
				continue
			}
			if !slices.Equal(data.Lists[list.Id], want) || (data.Lists[hidden.Id] != nil) != wantList || len(data.Points) != len(want) || !data.Points[public.Id].HasLine {
				t.Fatal(res.Body.String())
			}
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

func TestListMapBounds(t *testing.T) {
	f := newRecordHooksFixture(t)
	owner := f.localActor("owner")
	add := func(lon, lat, west, south, east, north float64) string {
		trail := f.save("trails", map[string]any{"name": "Trail", "public": true, "author": owner.Id,
			"lon": lon, "lat": lat, "min_lon": west, "min_lat": south, "max_lon": east, "max_lat": north})
		return f.save("lists", map[string]any{"name": "List", "author": owner.Id, "public": true, "trails": []string{trail.Id}}).Id
	}
	missing := add(0, 0, 0, 0, 0, 0)
	west := add(-170, 1, 0, 0, 0, 0)
	east := add(170, 1, 0, 0, 0, 0)
	crossing := add(8, 40, 8, 40, 12, 50)
	fallback := add(175, 1, 12, 30, 8, 35)
	f.bindHooks()
	router, err := apis.NewRouter(f.app)
	if err != nil {
		t.Fatal(err)
	}
	router.POST("/lists/map", routes.ListMap)
	handler, err := router.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	for body, want := range map[string][]string{
		`{}`:                           {missing, west, east, crossing, fallback},
		`{"bounds":[170,-10,-170,10]}`: {west, east, fallback},
		`{"bounds":[9,41,10,42]}`:      {crossing},
		`{"bounds":[12,50,12,50]}`:     {crossing},
		`{"bounds":[-1,-1,1,1]}`:       {},
		`{"bounds":[170,20,-170,30]}`:  {},
	} {
		req := httptest.NewRequest("POST", "/lists/map", strings.NewReader(body))
		req.Header.Set("Content-Type", "application/json")
		res := httptest.NewRecorder()
		handler.ServeHTTP(res, req)
		var data struct {
			IDs    []string
			Bounds []float64
		}
		if res.Code != 200 || json.Unmarshal(res.Body.Bytes(), &data) != nil || data.IDs == nil {
			t.Fatal(res.Body.String())
		}
		slices.Sort(data.IDs)
		slices.Sort(want)
		if !slices.Equal(data.IDs, want) || (body == "{}" && !slices.Equal(data.Bounds, []float64{-170, 1, 175, 50})) {
			t.Errorf("%s: got %s, want lists %v", body, res.Body.String(), want)
		}
	}
}
