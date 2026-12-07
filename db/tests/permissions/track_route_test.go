package permissions_test

import (
	"bytes"
	"compress/gzip"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"

	"pocketbase/gpx"
	"pocketbase/routes"
	"pocketbase/services/trackfile"
)

const twoPointGpx = `<?xml version="1.0"?><gpx version="1.1" creator="t" xmlns="http://www.topografix.com/GPX/1/1">` +
	`<trk><trkseg><trkpt lat="47.0" lon="11.0"><ele>100</ele></trkpt>` +
	`<trkpt lat="47.001" lon="11.001"><ele>130</ele></trkpt></trkseg></trk></gpx>`

// trackRouteMux serves PocketBase's own routes (including /api/files) plus the
// track routes, as the running server does.
func trackRouteMux(t *testing.T, app core.App) http.Handler {
	t.Helper()
	router, err := apis.NewRouter(app)
	if err != nil {
		t.Fatal(err)
	}
	routes.RegisterTrackRoutes(router)
	mux, err := router.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	return mux
}

// trackRouteRequest sends a GET, authenticated when auth is set.
func trackRouteRequest(t *testing.T, mux http.Handler, auth *core.Record, path string, headers map[string]string) *httptest.ResponseRecorder {
	t.Helper()
	request := httptest.NewRequest(http.MethodGet, path, nil)
	if auth != nil {
		token, err := auth.NewAuthToken()
		if err != nil {
			t.Fatal(err)
		}
		request.Header.Set("Authorization", "Bearer "+token)
	}
	for name, value := range headers {
		request.Header.Set(name, value)
	}
	response := httptest.NewRecorder()
	mux.ServeHTTP(response, request)
	return response
}

// saveWithTrack gives record a stored track built from a two-point GPX and
// returns the stored object's bytes. No wanderer hooks are bound on this app,
// so the file is set directly, as trackfile does in a save.
func saveWithTrack(t *testing.T, app core.App, record *core.Record) []byte {
	t.Helper()
	res, err := gpx.Parse(bytes.NewReader([]byte(twoPointGpx)), 1<<20, "track")
	if err != nil {
		t.Fatal(err)
	}
	file, err := trackfile.NewFile(res)
	if err != nil {
		t.Fatal(err)
	}
	record.Set("track", file)
	record.Set("track_version", gpx.GeoJSONVersion)
	if err := app.Save(record); err != nil {
		t.Fatalf("save %s with track: %v", record.Collection().Name, err)
	}

	fresh, err := app.FindRecordById(record.Collection().Name, record.Id)
	if err != nil {
		t.Fatal(err)
	}
	name := fresh.GetString("track")
	if name == "" {
		t.Fatalf("%s %s has no track after save", record.Collection().Name, record.Id)
	}
	fsys, err := app.NewFilesystem()
	if err != nil {
		t.Fatal(err)
	}
	defer fsys.Close()
	reader, err := fsys.GetReader(fresh.BaseFilesPath() + "/" + name)
	if err != nil {
		t.Fatal(err)
	}
	defer reader.Close()
	stored, err := io.ReadAll(reader)
	if err != nil {
		t.Fatal(err)
	}
	return stored
}

func TestTrackRoutePublicTrailAnonymous(t *testing.T) {
	app := newRulesTestApp(t)
	owner := saveRulesTestRecord(t, app, "users", map[string]any{
		"username": "owner", "password": "test-password", "email": "owner@example.com",
	})
	actor := saveRulesTestRecord(t, app, "activitypub_actors", map[string]any{
		"username": "owner", "preferred_username": "owner", "domain": "example.com", "user": owner.Id, "public_key": "test-key", "is_local": true,
		"iri": "https://example.com/owner", "inbox": "https://example.com/owner/inbox",
	})
	trail := saveRulesTestRecord(t, app, "trails", map[string]any{
		"name": "public", "author": actor.Id, "public": true,
	})
	stored := saveWithTrack(t, app, trail)

	response := trackRouteRequest(t, trackRouteMux(t, app), nil, "/trail/"+trail.Id+"/track", nil)

	if response.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200; body %s", response.Code, response.Body.String())
	}
	if got := response.Header().Get("Content-Type"); got != "application/gzip" {
		t.Fatalf("Content-Type = %q, want application/gzip", got)
	}
	if !bytes.Equal(response.Body.Bytes(), stored) {
		t.Fatalf("body is %d bytes, stored object is %d bytes and differs", response.Body.Len(), len(stored))
	}

	gz, err := gzip.NewReader(bytes.NewReader(response.Body.Bytes()))
	if err != nil {
		t.Fatalf("body is not gzip: %v", err)
	}
	defer gz.Close()
	var doc map[string]any
	if err := json.NewDecoder(gz).Decode(&doc); err != nil {
		t.Fatalf("gunzipped body is not JSON: %v", err)
	}
	meta, _ := doc["wanderer"].(map[string]any)
	if meta["v"] != float64(1) {
		t.Fatalf("wanderer.v = %v, want 1; document %v", meta["v"], doc)
	}
}

// trackFixture holds a real migrated database with trails and summit logs that
// each carry a stored track, owned, shared and linked in every way the view
// rules distinguish.
type trackFixture struct {
	app  *core.BaseApp
	mux  http.Handler
	user struct{ owner, recipient, stranger, logger *core.Record }

	privateTrail, publicTrail, federatedTrail *core.Record
	privateLog, publicLog                     *core.Record
	token                                     string
	stored                                    map[string][]byte
}

func newTrackFixture(t *testing.T) *trackFixture {
	t.Helper()
	f := &trackFixture{app: newRulesTestApp(t), stored: map[string][]byte{}}
	app := f.app

	newUser := func(name string) *core.Record {
		t.Helper()
		return saveRulesTestRecord(t, app, "users", map[string]any{
			"username": name, "password": "test-password", "email": name + "@example.com",
		})
	}
	newActor := func(name, user string) *core.Record {
		t.Helper()
		return saveRulesTestRecord(t, app, "activitypub_actors", map[string]any{
			"username": name, "preferred_username": name, "domain": "example.com", "user": user, "public_key": "test-key", "is_local": user != "",
			"iri": "https://example.com/" + name, "inbox": "https://example.com/" + name + "/inbox",
		})
	}
	f.user.owner, f.user.recipient = newUser("owner"), newUser("recipient")
	f.user.stranger, f.user.logger = newUser("stranger"), newUser("logger")
	ownerActor := newActor("owner", f.user.owner.Id)
	recipientActor := newActor("recipient", f.user.recipient.Id)
	newActor("stranger", f.user.stranger.Id)
	loggerActor := newActor("logger", f.user.logger.Id)
	remoteActor := newActor("remote", "")

	newTrail := func(name string, actor *core.Record, public bool) *core.Record {
		t.Helper()
		trail := saveRulesTestRecord(t, app, "trails", map[string]any{
			"name": name, "author": actor.Id, "public": public,
		})
		f.stored[trail.Id] = saveWithTrack(t, app, trail)
		return trail
	}
	newLog := func(trail *core.Record) *core.Record {
		t.Helper()
		log := saveRulesTestRecord(t, app, "summit_logs", map[string]any{
			"author": loggerActor.Id, "trail": trail.Id,
		})
		f.stored[log.Id] = saveWithTrack(t, app, log)
		return log
	}
	f.privateTrail = newTrail("private", ownerActor, false)
	f.publicTrail = newTrail("public", ownerActor, true)
	f.federatedTrail = newTrail("federated", remoteActor, true)
	f.privateLog = newLog(f.privateTrail)
	f.publicLog = newLog(f.publicTrail)

	saveRulesTestRecord(t, app, "trail_share", map[string]any{
		"trail": f.privateTrail.Id, "actor": recipientActor.Id, "permission": "view",
	})
	link := saveRulesTestRecord(t, app, "trail_link_share", map[string]any{
		"trail": f.privateTrail.Id, "permission": "view",
	})
	saved, err := app.FindRecordById("trail_link_share", link.Id)
	if err != nil {
		t.Fatal(err)
	}
	f.token = saved.GetString("token")
	if f.token == "" {
		t.Fatal("the link share was saved without a token")
	}

	f.mux = trackRouteMux(t, app)
	return f
}

func TestTrackRouteAccessMatrix(t *testing.T) {
	f := newTrackFixture(t)

	for _, test := range []struct {
		name string
		path string
		auth *core.Record
		want int
	}{
		{"private trail anonymous", "/trail/" + f.privateTrail.Id + "/track", nil, 404},
		{"private trail owner", "/trail/" + f.privateTrail.Id + "/track", f.user.owner, 200},
		{"private trail shared user", "/trail/" + f.privateTrail.Id + "/track", f.user.recipient, 200},
		{"private trail stranger", "/trail/" + f.privateTrail.Id + "/track", f.user.stranger, 404},
		{"private trail correct link token", "/trail/" + f.privateTrail.Id + "/track?share=" + f.token, nil, 200},
		{"private trail wrong link token", "/trail/" + f.privateTrail.Id + "/track?share=wrong", nil, 404},
		{"private trail empty link token", "/trail/" + f.privateTrail.Id + "/track?share=", nil, 404},
		{"private trail stranger with wrong token", "/trail/" + f.privateTrail.Id + "/track?share=wrong", f.user.stranger, 404},
		{"public trail anonymous", "/trail/" + f.publicTrail.Id + "/track", nil, 200},
		{"public trail stranger", "/trail/" + f.publicTrail.Id + "/track", f.user.stranger, 200},
		{"federated public trail anonymous", "/trail/" + f.federatedTrail.Id + "/track", nil, 200},
		{"private summit log anonymous", "/summit-log/" + f.privateLog.Id + "/track", nil, 404},
		{"private summit log author", "/summit-log/" + f.privateLog.Id + "/track", f.user.logger, 200},
		{"private summit log trail owner", "/summit-log/" + f.privateLog.Id + "/track", f.user.owner, 200},
		{"private summit log shared user", "/summit-log/" + f.privateLog.Id + "/track", f.user.recipient, 200},
		{"private summit log link token", "/summit-log/" + f.privateLog.Id + "/track?share=" + f.token, nil, 200},
		{"private summit log wrong link token", "/summit-log/" + f.privateLog.Id + "/track?share=wrong", nil, 404},
		{"private summit log stranger", "/summit-log/" + f.privateLog.Id + "/track", f.user.stranger, 404},
		{"public summit log anonymous", "/summit-log/" + f.publicLog.Id + "/track", nil, 200},
	} {
		t.Run(test.name, func(t *testing.T) {
			response := trackRouteRequest(t, f.mux, test.auth, test.path, nil)
			if response.Code == http.StatusForbidden {
				t.Fatalf("status = 403; a refusal must be 404 so the route confirms nothing")
			}
			if response.Code != test.want {
				t.Fatalf("status = %d, want %d (body of %d bytes)", response.Code, test.want, response.Body.Len())
			}
			if test.want == 200 && response.Body.Len() == 0 {
				t.Fatal("200 with an empty body")
			}
		})
	}
}

func TestTrackRouteNotFoundCases(t *testing.T) {
	f := newTrackFixture(t)
	app := f.app

	noTrailTrack := saveRulesTestRecord(t, app, "trails", map[string]any{
		"name": "no track", "author": f.publicTrail.GetString("author"), "public": true,
	})
	noLogTrack := saveRulesTestRecord(t, app, "summit_logs", map[string]any{
		"author": f.privateLog.GetString("author"), "trail": f.publicTrail.Id,
	})

	missing, err := app.FindRecordById("trails", f.publicTrail.Id)
	if err != nil {
		t.Fatal(err)
	}
	missingName := "track_missing.gz"
	missing.SetRaw("track", missingName)
	if err := app.UnsafeWithoutHooks().Save(missing); err != nil {
		t.Fatal(err)
	}
	if got := missing.GetString("track"); got != missingName {
		t.Fatalf("track column = %q, want %q", got, missingName)
	}

	for _, test := range []struct{ name, path string }{
		{"trail without a track", "/trail/" + noTrailTrack.Id + "/track"},
		{"summit log without a track", "/summit-log/" + noLogTrack.Id + "/track"},
		{"track object missing from storage", "/trail/" + missing.Id + "/track"},
		{"unknown trail id", "/trail/doesnotexist000/track"},
		{"unknown summit log id", "/summit-log/doesnotexist000/track"},
		{"trail id on the summit log route", "/summit-log/" + f.publicTrail.Id + "/track"},
		{"summit log id on the trail route", "/trail/" + f.publicLog.Id + "/track"},
	} {
		t.Run(test.name, func(t *testing.T) {
			response := trackRouteRequest(t, f.mux, f.user.owner, test.path, nil)
			if response.Code != http.StatusNotFound {
				t.Fatalf("status = %d, want 404; body %s", response.Code, response.Body.String())
			}
		})
	}
}

func TestTrackRouteHeaders(t *testing.T) {
	f := newTrackFixture(t)
	for _, test := range []struct {
		name, path string
		record     *core.Record
	}{
		{"trail", "/trail/" + f.publicTrail.Id + "/track", f.publicTrail},
		{"summit log", "/summit-log/" + f.publicLog.Id + "/track", f.publicLog},
	} {
		t.Run(test.name, func(t *testing.T) {
			response := trackRouteRequest(t, f.mux, nil, test.path, nil)
			if response.Code != http.StatusOK {
				t.Fatalf("status = %d, want 200", response.Code)
			}
			fresh, err := f.app.FindRecordById(test.record.Collection().Name, test.record.Id)
			if err != nil {
				t.Fatal(err)
			}
			name := fresh.GetString("track")
			header := response.Header()

			if got := header.Get("Cache-Control"); got != "private, no-cache" {
				t.Errorf("Cache-Control = %q, want %q", got, "private, no-cache")
			}
			if got := header.Get("ETag"); got != `"`+name+`"` {
				t.Errorf("ETag = %q, want %q", got, `"`+name+`"`)
			}
			if got := header.Get("Last-Modified"); got == "" {
				t.Error("Last-Modified is missing")
			}
			if got := header.Get("Content-Type"); got != "application/gzip" {
				t.Errorf("Content-Type = %q, want application/gzip", got)
			}
			if got := header.Get("Content-Encoding"); got != "" {
				t.Errorf("Content-Encoding = %q, want none (the body is opaque gzip)", got)
			}
			if got := header.Get("Content-Disposition"); got != "" {
				t.Errorf("Content-Disposition = %q, want none", got)
			}
		})
	}
}

func TestTrackRouteConditionalGet(t *testing.T) {
	f := newTrackFixture(t)
	path := "/trail/" + f.publicTrail.Id + "/track"

	first := trackRouteRequest(t, f.mux, nil, path, nil)
	etag := first.Header().Get("ETag")
	if first.Code != http.StatusOK || etag == "" {
		t.Fatalf("first request: status %d, ETag %q", first.Code, etag)
	}

	t.Run("current ETag answers 304", func(t *testing.T) {
		response := trackRouteRequest(t, f.mux, nil, path, map[string]string{"If-None-Match": etag})
		if response.Code != http.StatusNotModified {
			t.Fatalf("status = %d, want 304", response.Code)
		}
		if got := response.Header().Get("ETag"); got != etag {
			t.Errorf("ETag = %q, want %q", got, etag)
		}
		if got := response.Header().Get("Cache-Control"); got != "private, no-cache" {
			t.Errorf("Cache-Control = %q, want private, no-cache", got)
		}
		if response.Body.Len() != 0 {
			t.Errorf("304 carries a %d byte body", response.Body.Len())
		}
	})

	t.Run("stale ETag answers 200 with the body", func(t *testing.T) {
		response := trackRouteRequest(t, f.mux, nil, path, map[string]string{"If-None-Match": `"track_stale.geojson.gz"`})
		if response.Code != http.StatusOK {
			t.Fatalf("status = %d, want 200", response.Code)
		}
		if !bytes.Equal(response.Body.Bytes(), f.stored[f.publicTrail.Id]) {
			t.Error("body differs from the stored object")
		}
	})

	t.Run("a conditional request is still checked against the rule", func(t *testing.T) {
		response := trackRouteRequest(t, f.mux, nil, "/trail/"+f.privateTrail.Id+"/track", map[string]string{"If-None-Match": etag})
		if response.Code != http.StatusNotFound {
			t.Fatalf("status = %d, want 404", response.Code)
		}
	})
}

func TestTrackProtectedAgainstFileAPI(t *testing.T) {
	f := newTrackFixture(t)
	fresh, err := f.app.FindRecordById("trails", f.privateTrail.Id)
	if err != nil {
		t.Fatal(err)
	}
	path := "/api/files/trails/" + fresh.Id + "/" + fresh.GetString("track")

	t.Run("anonymous", func(t *testing.T) {
		response := trackRouteRequest(t, f.mux, nil, path, nil)
		if response.Code != http.StatusNotFound {
			t.Fatalf("status = %d, want 404", response.Code)
		}
		if response.Body.Len() > 0 && bytes.Equal(response.Body.Bytes(), f.stored[fresh.Id]) {
			t.Fatal("the protected track was served by the file API")
		}
	})

	t.Run("the url itself is valid", func(t *testing.T) {
		token, err := f.user.owner.NewFileToken()
		if err != nil {
			t.Fatal(err)
		}
		response := trackRouteRequest(t, f.mux, nil, path+"?token="+token, nil)
		if response.Code != http.StatusOK {
			t.Fatalf("owner file token: status = %d, want 200 (the 404 above must come from the protected flag)", response.Code)
		}
	})
}
