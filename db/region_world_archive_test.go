package main

import (
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"sync"
	"testing"
	"time"

	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"

	"pocketbase/services/regions"
)

const worldArchiveStandInBytes = "world-archive-bytes"

type worldArchiveFixture struct {
	app     core.App
	handler http.Handler
	token   string
	release func()
}

// newWorldArchiveFixture serves the real route table over a bootstrapped app. A
// pmtiles stand-in comes first on PATH and writes fixed bytes to its output
// path. The Protomaps lookup answers only after release is called.
func newWorldArchiveFixture(t *testing.T) *worldArchiveFixture {
	t.Helper()

	app := core.NewBaseApp(core.BaseAppConfig{DataDir: t.TempDir()})
	if err := app.Bootstrap(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { app.ResetBootstrapState() })

	users := core.NewAuthCollection("world_archive_users")
	if err := app.Save(users); err != nil {
		t.Fatal(err)
	}
	user := core.NewRecord(users)
	user.SetEmail("reader@example.com")
	user.SetPassword("test-world-archive-password")
	if err := app.Save(user); err != nil {
		t.Fatal(err)
	}
	token, err := user.NewAuthToken()
	if err != nil {
		t.Fatal(err)
	}

	router, err := apis.NewRouter(app)
	if err != nil {
		t.Fatal(err)
	}
	registerRoutes(&core.ServeEvent{App: app, Router: router}, nil)
	handler, err := router.BuildMux()
	if err != nil {
		t.Fatal(err)
	}

	binDir := t.TempDir()
	script := "#!/bin/sh\nprintf '" + worldArchiveStandInBytes + "' > \"$3\"\n"
	if err := os.WriteFile(filepath.Join(binDir, "pmtiles"), []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", binDir+string(os.PathListSeparator)+os.Getenv("PATH"))
	t.Setenv("REGION_ARCHIVE_WORLD", "true")

	gate := make(chan struct{})
	var once sync.Once
	release := func() { once.Do(func() { close(gate) }) }
	builds := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		<-gate
		w.WriteHeader(http.StatusOK)
	}))
	t.Cleanup(builds.Close)
	// Runs before builds.Close, which waits for held requests.
	t.Cleanup(release)
	t.Cleanup(regions.SetProtomapsBuildsForTesting(builds.URL, builds.Client()))

	return &worldArchiveFixture{app: app, handler: handler, token: token, release: release}
}

func (f *worldArchiveFixture) request(method, path string, signedIn bool, headers map[string]string) *httptest.ResponseRecorder {
	request := httptest.NewRequest(method, path, nil)
	if signedIn {
		request.Header.Set("Authorization", f.token)
	}
	for key, value := range headers {
		request.Header.Set(key, value)
	}
	response := httptest.NewRecorder()
	f.handler.ServeHTTP(response, request)
	return response
}

func (f *worldArchiveFixture) world(signedIn bool, headers map[string]string) *httptest.ResponseRecorder {
	return f.request(http.MethodGet, "/regions/world-archive", signedIn, headers)
}

func TestWorldArchiveIsBuiltAtStartAndServedToSignedInUsers(t *testing.T) {
	f := newWorldArchiveFixture(t)

	if got := f.world(false, nil).Code; got != http.StatusUnauthorized {
		t.Fatalf("anonymous without a file = %d, want 401", got)
	}
	if got := f.world(true, nil).Code; got != http.StatusNotFound {
		t.Fatalf("signed in without a file = %d, want 404", got)
	}

	returned := make(chan struct{})
	go func() {
		regions.BuildWorldArchiveInBackground(f.app)
		close(returned)
	}()
	select {
	case <-returned:
	case <-time.After(5 * time.Second):
		t.Fatal("BuildWorldArchiveInBackground did not return while the daily build lookup was held")
	}
	if got := f.world(true, nil).Code; got != http.StatusNotFound {
		t.Fatalf("signed in while building = %d, want 404", got)
	}

	f.release()
	var response *httptest.ResponseRecorder
	deadline := time.Now().Add(10 * time.Second)
	for {
		response = f.world(true, nil)
		if response.Code == http.StatusOK || time.Now().After(deadline) {
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	if response.Code != http.StatusOK {
		t.Fatalf("signed in after the build = %d, want 200: %s", response.Code, response.Body.String())
	}
	if response.Body.String() != worldArchiveStandInBytes {
		t.Fatalf("body = %q, want %q", response.Body.String(), worldArchiveStandInBytes)
	}
	etag := response.Header().Get("ETag")
	if etag == "" {
		t.Fatal("response has no ETag")
	}

	ranged := f.world(true, map[string]string{"Range": "bytes=6-", "If-Range": etag})
	if ranged.Code != http.StatusPartialContent {
		t.Fatalf("range request = %d, want 206", ranged.Code)
	}
	if got, want := ranged.Body.String(), worldArchiveStandInBytes[6:]; got != want {
		t.Errorf("range body = %q, want %q", got, want)
	}

	head := f.request(http.MethodHead, "/regions/world-archive", true, nil)
	if head.Code != http.StatusOK {
		t.Fatalf("HEAD = %d, want 200", head.Code)
	}
	if got, want := head.Header().Get("Content-Length"), strconv.Itoa(len(worldArchiveStandInBytes)); got != want {
		t.Errorf("HEAD Content-Length = %q, want %q", got, want)
	}
	if body, _ := io.ReadAll(head.Body); len(body) != 0 {
		t.Errorf("HEAD body = %q, want empty", body)
	}

	if got := f.world(false, nil).Code; got != http.StatusUnauthorized {
		t.Errorf("anonymous with the file = %d, want 401", got)
	}
	if _, err := os.Stat(regions.WorldArchivePath(f.app) + ".building"); !os.IsNotExist(err) {
		t.Errorf("temporary build file left behind: %v", err)
	}
}

func writeWorldArchiveFile(t *testing.T, path string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(worldArchiveStandInBytes), 0o644); err != nil {
		t.Fatal(err)
	}
}

func TestWorldArchiveIsNotServedWhileUnfinished(t *testing.T) {
	f := newWorldArchiveFixture(t)
	writeWorldArchiveFile(t, regions.WorldArchivePath(f.app)+".building")

	for _, signedIn := range []bool{true, false} {
		want := http.StatusNotFound
		if !signedIn {
			want = http.StatusUnauthorized
		}
		if got := f.world(signedIn, nil).Code; got != want {
			t.Errorf("signed in = %v: status %d, want %d", signedIn, got, want)
		}
	}
}

func TestWorldArchiveIsServedWithTheBuildSwitchedOff(t *testing.T) {
	f := newWorldArchiveFixture(t)
	t.Setenv("REGION_ARCHIVE_WORLD", "false")
	writeWorldArchiveFile(t, regions.WorldArchivePath(f.app))

	response := f.world(true, nil)

	if response.Code != http.StatusOK || response.Body.String() != worldArchiveStandInBytes {
		t.Errorf("status %d, body %q, want 200 and the archive", response.Code, response.Body.String())
	}
	if _, err := os.Stat(regions.WorldArchivePath(f.app)); err != nil {
		t.Errorf("the archive was removed: %v", err)
	}
}

func TestWorldArchiveIsNotARegion(t *testing.T) {
	f := newWorldArchiveFixture(t)
	writeWorldArchiveFile(t, regions.WorldArchivePath(f.app))

	for _, path := range []string{"/regions/_world/download", "/regions/_world/download-dem"} {
		if got := f.request(http.MethodGet, path, true, nil).Code; got != http.StatusBadRequest {
			t.Errorf("%s: status %d, want 400", path, got)
		}
	}
}
