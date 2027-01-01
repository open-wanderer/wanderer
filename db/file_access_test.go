package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"
)

func TestFileDownloadsFollowTheRecordViewRule(t *testing.T) {
	f := newRecordHooksFixture(t)
	owner, reader, stranger := f.localActor("owner"), f.localActor("reader"), f.localActor("stranger")

	newFile := func(name string) *filesystem.File {
		t.Helper()
		file, err := filesystem.NewFileFromBytes([]byte("content of "+name), name)
		if err != nil {
			t.Fatal(err)
		}
		return file
	}
	type trailFiles struct {
		trail   *core.Record
		records map[string]string // download path by description
	}
	path := func(record *core.Record, field string) string {
		return "/api/files/" + record.Collection().Name + "/" + record.Id + "/" + record.GetStringSlice(field)[0]
	}
	newTrail := func(public bool) trailFiles {
		t.Helper()
		trail := f.save("trails", map[string]any{"name": "trail", "author": owner.Id, "public": public,
			"gpx": newFile("track.gpx"), "photos": []*filesystem.File{newFile("trail.jpg")}})
		waypoint := f.save("waypoints", map[string]any{"name": "waypoint", "author": owner.Id, "trail": trail.Id,
			"photos": []*filesystem.File{newFile("waypoint.jpg")}})
		log := f.save("summit_logs", map[string]any{"author": owner.Id, "trail": trail.Id,
			"gpx": newFile("log.gpx"), "photos": []*filesystem.File{newFile("log.jpg")}})
		return trailFiles{trail, map[string]string{
			"trail gpx": path(trail, "gpx"), "trail photo": path(trail, "photos"), "waypoint photo": path(waypoint, "photos"),
			"log gpx": path(log, "gpx"), "log photo": path(log, "photos"),
		}}
	}
	private, public, linked := newTrail(false), newTrail(true), newTrail(false)
	trailShare := f.save("trail_share", map[string]any{"trail": private.trail.Id, "actor": reader.Id, "permission": "view"})
	token := strings.Repeat("a", 32)
	link := f.save("trail_link_share", map[string]any{"trail": linked.trail.Id, "permission": "view", "token": token})

	privateList := f.save("lists", map[string]any{"name": "list", "author": owner.Id, "public": false, "avatar": newFile("private.jpg")})
	publicList := f.save("lists", map[string]any{"name": "list", "author": owner.Id, "public": true, "avatar": newFile("public.jpg")})
	f.save("list_share", map[string]any{"list": privateList.Id, "actor": reader.Id, "permission": "view"})

	user, err := f.app.FindRecordById("users", owner.GetString("user"))
	if err != nil {
		t.Fatal(err)
	}
	user.Set("avatar", newFile("avatar.jpg"))
	if err := f.app.SaveNoValidate(user); err != nil {
		t.Fatal(err)
	}

	f.bindHooks()
	router, err := apis.NewRouter(f.app)
	if err != nil {
		t.Fatal(err)
	}
	mux, err := router.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	authToken := func(actor *core.Record) string {
		t.Helper()
		if actor == nil {
			return ""
		}
		user, err := f.app.FindRecordById("users", actor.GetString("user"))
		if err != nil {
			t.Fatal(err)
		}
		token, err := user.NewAuthToken()
		if err != nil {
			t.Fatal(err)
		}
		return token
	}
	check := func(t *testing.T, path string, actor *core.Record, want int) http.Header {
		t.Helper()
		request := httptest.NewRequest(http.MethodGet, path, nil)
		if token := authToken(actor); token != "" {
			request.Header.Set("Authorization", "Bearer "+token)
		}
		response := httptest.NewRecorder()
		mux.ServeHTTP(response, request)
		if response.Code != want {
			t.Errorf("GET %s = %d; want %d", path, response.Code, want)
		}
		if leaked := strings.Contains(response.Body.String(), "content of"); leaked != (want == http.StatusOK) {
			t.Errorf("GET %s returned file content = %v", path, leaked)
		}
		return response.Header()
	}
	checkAll := func(t *testing.T, files trailFiles, query string, actor *core.Record, want int) {
		t.Helper()
		for name, path := range files.records {
			t.Run(name, func(t *testing.T) {
				header := check(t, path+query, actor, want)
				if want == http.StatusOK {
					if cache := header.Get("Cache-Control"); cache != "private, max-age=3600" {
						t.Errorf("Cache-Control = %q; want private, max-age=3600", cache)
					}
					return
				}
				// A refused file answers like a file the record does not have.
				missing := check(t, path+"-missing"+query, actor, http.StatusNotFound)
				for _, name := range []string{"Cache-Control", "Vary", "X-Frame-Options", "Content-Type"} {
					if got, want := header.Values(name), missing.Values(name); strings.Join(got, ",") != strings.Join(want, ",") {
						t.Errorf("%s = %q; a missing file has %q", name, got, want)
					}
				}
			})
		}
	}

	for _, test := range []struct {
		name  string
		files trailFiles
		query string
		actor *core.Record
		want  int
	}{
		{"anonymous reads a public trail", public, "", nil, http.StatusOK},
		{"anonymous cannot read a private trail", private, "", nil, http.StatusNotFound},
		{"anonymous cannot read private thumbnails", private, "?thumb=600x0", nil, http.StatusNotFound},
		{"owner reads a private trail", private, "", owner, http.StatusOK},
		{"share recipient reads a private trail", private, "", reader, http.StatusOK},
		{"another user cannot read a private trail", private, "", stranger, http.StatusNotFound},
		{"link token opens its trail", linked, "?share=" + token, nil, http.StatusOK},
		{"link token does not open another trail", private, "?share=" + token, nil, http.StatusNotFound},
		{"a wrong link token opens nothing", linked, "?share=" + strings.Repeat("b", 32), nil, http.StatusNotFound},
		{"an empty link token opens nothing", private, "?share=", nil, http.StatusNotFound},
	} {
		t.Run(test.name, func(t *testing.T) { checkAll(t, test.files, test.query, test.actor, test.want) })
	}

	t.Run("lists", func(t *testing.T) {
		check(t, path(publicList, "avatar"), nil, http.StatusOK)
		check(t, path(privateList, "avatar"), nil, http.StatusNotFound)
		check(t, path(privateList, "avatar"), stranger, http.StatusNotFound)
		check(t, path(privateList, "avatar"), reader, http.StatusOK)
		check(t, path(privateList, "avatar"), owner, http.StatusOK)
	})

	t.Run("user avatars stay public", func(t *testing.T) {
		check(t, path(user, "avatar"), nil, http.StatusOK)
	})

	t.Run("collection id in the path", func(t *testing.T) {
		byID := strings.Replace(private.records["trail gpx"], "/trails/", "/"+private.trail.Collection().Id+"/", 1)
		check(t, byID, nil, http.StatusNotFound)
		check(t, byID, owner, http.StatusOK)
	})

	t.Run("revoked access", func(t *testing.T) {
		for _, share := range []*core.Record{trailShare, link} {
			if err := f.app.Delete(share); err != nil {
				t.Fatal(err)
			}
		}
		checkAll(t, private, "", reader, http.StatusNotFound)
		checkAll(t, linked, "?share="+token, nil, http.StatusNotFound)
	})

	t.Run("trail made private", func(t *testing.T) {
		if _, err := f.app.DB().Update("trails", map[string]any{"public": false}, nil).Execute(); err != nil {
			t.Fatal(err)
		}
		checkAll(t, public, "", nil, http.StatusNotFound)
	})
}
