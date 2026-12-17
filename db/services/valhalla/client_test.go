package valhalla

import (
	"bytes"
	"context"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

// lower sets a package variable for one test.
func lower[T any](t *testing.T, target *T, value T) {
	t.Helper()
	old := *target
	*target = value
	t.Cleanup(func() { *target = old })
}

// unset removes a variable for the test and restores it afterwards.
func unset(t *testing.T, key string) {
	t.Helper()
	t.Setenv(key, "")
	// t.Setenv registered the restore; now remove the variable itself.
	if err := os.Unsetenv(key); err != nil {
		t.Fatal(err)
	}
}

func ptr(s string) *string { return &s }

func TestBaseURL(t *testing.T) {
	cases := []struct {
		name        string
		valhalla    *string
		publicValue *string
		want        string
	}{
		{"both unset", nil, nil, ""},
		{"empty", ptr(""), nil, ""},
		{"PUBLIC_VALHALLA_URL is ignored", nil, ptr("https://public.example"), ""},
		{"PUBLIC_VALHALLA_URL is ignored next to an empty value", ptr(""), ptr("https://public.example"), ""},
		{"adds https", ptr("valhalla.example:8002"), nil, "https://valhalla.example:8002"},
		{"keeps http", ptr("http://127.0.0.1:8002"), nil, "http://127.0.0.1:8002"},
		{"keeps scheme case", ptr("HTTP://127.0.0.1:8002"), nil, "HTTP://127.0.0.1:8002"},
		{"strips one trailing slash", ptr("http://127.0.0.1:8002/"), nil, "http://127.0.0.1:8002"},
		{"trims spaces", ptr("  http://127.0.0.1:8002  "), nil, "http://127.0.0.1:8002"},
		{"blank is empty", ptr("   "), nil, ""},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			unset(t, "VALHALLA_URL")
			unset(t, "PUBLIC_VALHALLA_URL")
			if c.valhalla != nil {
				t.Setenv("VALHALLA_URL", *c.valhalla)
			}
			if c.publicValue != nil {
				t.Setenv("PUBLIC_VALHALLA_URL", *c.publicValue)
			}
			if got := BaseURL(); got != c.want {
				t.Errorf("BaseURL() = %q, want %q", got, c.want)
			}
		})
	}
}

func TestResolve(t *testing.T) {
	cases := []struct {
		name    string
		value   *string
		want    string
		wantErr error
	}{
		{"unset", nil, "", ErrNotConfigured},
		{"empty", ptr(""), "", ErrNotConfigured},
		{"no host", ptr("http://"), "", ErrUnusableURL},
		{"unparsable", ptr("http://[::1"), "", ErrUnusableURL},
		{"usable", ptr("http://127.0.0.1:8002/"), "http://127.0.0.1:8002", nil},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			unset(t, "VALHALLA_URL")
			unset(t, "PUBLIC_VALHALLA_URL")
			if c.value != nil {
				t.Setenv("VALHALLA_URL", *c.value)
			}
			got, err := Resolve()
			if got != c.want || !errors.Is(err, c.wantErr) {
				t.Errorf("Resolve() = %q, %v, want %q, %v", got, err, c.want, c.wantErr)
			}
			if configured := Configured(); configured != (c.wantErr == nil) {
				t.Errorf("Configured() = %v, want %v", configured, c.wantErr == nil)
			}
		})
	}
}

func TestResolveWarnsAboutTheLegacyVariable(t *testing.T) {
	cases := []struct {
		name      string
		valhalla  *string
		legacy    *string
		want      string
		wantErr   error
		wantWarns int
	}{
		{"legacy only", nil, ptr("http://valhalla:8002"), "", ErrNotConfigured, 1},
		{"legacy differs", ptr("https://valhalla1.openstreetmap.de"), ptr("http://valhalla:8002"), "https://valhalla1.openstreetmap.de", nil, 1},
		{"legacy matches", ptr("http://valhalla:8002"), ptr("http://valhalla:8002/"), "http://valhalla:8002", nil, 0},
		{"legacy empty", ptr("http://valhalla:8002"), ptr(""), "http://valhalla:8002", nil, 0},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			unset(t, "VALHALLA_URL")
			unset(t, "PUBLIC_VALHALLA_URL")
			if c.valhalla != nil {
				t.Setenv("VALHALLA_URL", *c.valhalla)
			}
			if c.legacy != nil {
				t.Setenv("PUBLIC_VALHALLA_URL", *c.legacy)
			}
			var buf bytes.Buffer
			lower(t, &logger, func() *slog.Logger { return slog.New(slog.NewTextHandler(&buf, nil)) })
			legacyWarned.Store(false)
			t.Cleanup(func() { legacyWarned.Store(false) })

			for range 2 {
				got, err := Resolve()
				if got != c.want || !errors.Is(err, c.wantErr) {
					t.Fatalf("Resolve() = %q, %v, want %q, %v", got, err, c.want, c.wantErr)
				}
			}
			if warns := strings.Count(buf.String(), "PUBLIC_VALHALLA_URL is not read"); warns != c.wantWarns {
				t.Errorf("warnings = %d, want %d: %s", warns, c.wantWarns, buf.String())
			}
			for _, url := range []*string{c.valhalla, c.legacy} {
				if url != nil && *url != "" && strings.Contains(buf.String(), strings.TrimSuffix(*url, "/")) {
					t.Errorf("the warning names the URL %q: %s", *url, buf.String())
				}
			}
		})
	}
}

func TestPostSendsJSONToTheFixedPath(t *testing.T) {
	for _, status := range []int{http.StatusOK, http.StatusInternalServerError} {
		var method, path, contentType string
		var received []byte
		server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			method, path, contentType = r.Method, r.URL.Path, r.Header.Get("Content-Type")
			received, _ = io.ReadAll(r.Body)
			w.WriteHeader(status)
			_, _ = io.WriteString(w, `{"answer":true}`)
		}))
		t.Cleanup(server.Close)

		gotStatus, body, err := Post(context.Background(), server.URL, "/height", []byte(`{"shape":[]}`))

		if err != nil {
			t.Fatalf("status %d: Post = %v", status, err)
		}
		if gotStatus != status || string(body) != `{"answer":true}` {
			t.Errorf("Post = %d %q, want %d and the answer", gotStatus, body, status)
		}
		if method != http.MethodPost || path != "/height" || contentType != "application/json" || string(received) != `{"shape":[]}` {
			t.Errorf("server saw %s %s %q %q", method, path, contentType, received)
		}
	}
}

func TestPostDoesNotFollowRedirects(t *testing.T) {
	var targetRequests atomic.Int32
	target := httptest.NewServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) {
		targetRequests.Add(1)
	}))
	t.Cleanup(target.Close)
	redirecting := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, target.URL+"/elsewhere", http.StatusFound)
	}))
	t.Cleanup(redirecting.Close)

	status, _, err := Post(context.Background(), redirecting.URL, "/route", []byte(`{}`))

	if err != nil {
		t.Fatalf("Post = %v", err)
	}
	if status != http.StatusFound {
		t.Errorf("status = %d, want 302", status)
	}
	if got := targetRequests.Load(); got != 0 {
		t.Errorf("redirect target received %d requests, want 0", got)
	}
}

func TestPostRejectsOversizeAnswers(t *testing.T) {
	lower(t, &MaxResponseBytes, 1<<10)
	size := 0
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		_, _ = io.WriteString(w, strings.Repeat("x", size))
	}))
	t.Cleanup(server.Close)

	size = 4 << 10
	if _, _, err := Post(context.Background(), server.URL, "/route", nil); !errors.Is(err, ErrResponseTooLarge) {
		t.Errorf("4 KiB answer: err = %v, want ErrResponseTooLarge", err)
	}

	size = 1 << 10
	_, body, err := Post(context.Background(), server.URL, "/route", nil)
	if err != nil || len(body) != size {
		t.Errorf("1 KiB answer: %d bytes, err %v, want it accepted", len(body), err)
	}
}

func TestPostStopsAtRequestTimeout(t *testing.T) {
	lower(t, &RequestTimeout, 100*time.Millisecond)
	server := httptest.NewServer(http.HandlerFunc(func(_ http.ResponseWriter, r *http.Request) {
		<-r.Context().Done()
	}))
	t.Cleanup(server.Close)

	start := time.Now()
	_, _, err := Post(context.Background(), server.URL, "/route", nil)

	if err == nil {
		t.Fatal("Post = nil error, want a timeout")
	}
	if elapsed := time.Since(start); elapsed > time.Second {
		t.Errorf("Post took %v, want it bounded below one second", elapsed)
	}
}
