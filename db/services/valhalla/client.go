// Package valhalla is the one HTTP client for the operator's Valhalla.
//
// It is a plain net/http client rather than one of the SSRF-filtering clients of
// pocketbase/util, because those refuse the loopback and private targets a
// docker-internal Valhalla needs. Instead no redirect is followed, paths are
// fixed by the callers and answers are size-capped.
//
// Post blocks on the network, so it must never be called while a database
// transaction is open.
package valhalla

import (
	"bytes"
	"context"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/url"
	"os"
	"strings"
	"sync/atomic"
	"time"
)

// Limits. They are variables so tests can lower them.
var (
	// RequestTimeout bounds one request to Valhalla.
	RequestTimeout = 15 * time.Second
	// MaxResponseBytes is the most a response may carry.
	MaxResponseBytes int64 = 32 << 20
)

var (
	ErrNotConfigured    = errors.New("valhalla: VALHALLA_URL is not set")
	ErrUnusableURL      = errors.New("valhalla: VALHALLA_URL is not a usable URL")
	ErrResponseTooLarge = errors.New("valhalla: response is too large")
)

// httpClient never follows a redirect. It has no Timeout of its own; every
// request carries a context deadline of RequestTimeout.
var httpClient = &http.Client{
	CheckRedirect: func(*http.Request, []*http.Request) error {
		return http.ErrUseLastResponse
	},
}

// BaseURL returns the configured Valhalla base URL from VALHALLA_URL, or "" when
// it is unset or empty. The environment is read on every call.
func BaseURL() string {
	return normalize(os.Getenv("VALHALLA_URL"))
}

func normalize(raw string) string {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return ""
	}
	lower := strings.ToLower(raw)
	if !strings.HasPrefix(lower, "http://") && !strings.HasPrefix(lower, "https://") {
		raw = "https://" + raw
	}
	return strings.TrimSuffix(raw, "/")
}

// Resolve returns the base URL to post to, ErrNotConfigured when none is set and
// ErrUnusableURL when the value does not parse to a host.
func Resolve() (string, error) {
	base := BaseURL()
	warnLegacy(base)
	if base == "" {
		return "", ErrNotConfigured
	}
	if u, err := url.Parse(base); err != nil || u.Host == "" {
		return "", ErrUnusableURL
	}
	return base, nil
}

var (
	logger       = slog.Default
	legacyWarned atomic.Bool
)

// warnLegacy logs once per process when PUBLIC_VALHALLA_URL, which is not read,
// names a different Valhalla than the one in use.
func warnLegacy(base string) {
	legacy := normalize(os.Getenv("PUBLIC_VALHALLA_URL"))
	if legacy == "" || legacy == base || legacyWarned.Swap(true) {
		return
	}
	logger().Warn("PUBLIC_VALHALLA_URL is not read; set VALHALLA_URL on db to choose the Valhalla instance",
		"PUBLIC_VALHALLA_URL", legacy, "VALHALLA_URL", base)
}

// Configured reports whether a usable Valhalla URL is set.
func Configured() bool {
	_, err := Resolve()
	return err == nil
}

// Post sends body as JSON to base+path and returns the status and the response
// body, which is never longer than MaxResponseBytes. Every status is returned as
// is; callers decide what it means.
func Post(ctx context.Context, base, path string, body []byte) (int, []byte, error) {
	ctx, cancel := context.WithTimeout(ctx, RequestTimeout)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, base+path, bytes.NewReader(body))
	if err != nil {
		return 0, nil, err
	}
	req.Header.Set("Content-Type", "application/json")
	resp, err := httpClient.Do(req)
	if err != nil {
		return 0, nil, err
	}
	defer resp.Body.Close()

	raw, err := io.ReadAll(io.LimitReader(resp.Body, MaxResponseBytes+1))
	if err != nil {
		return 0, nil, err
	}
	if int64(len(raw)) > MaxResponseBytes {
		return 0, nil, ErrResponseTooLarge
	}
	return resp.StatusCode, raw, nil
}
