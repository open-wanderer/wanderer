// Package demtest is a fake Valhalla /height service for tests. It listens on
// 127.0.0.1, which the SSRF-filtering clients of pocketbase/util refuse, so a
// test that reaches it also proves the dem client is not one of those.
package demtest

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"sync"
	"testing"

	"github.com/twpayne/go-polyline"
)

// HeightFunc returns the height of the point at index (counted across the
// whole request), or nil for "no data", which is sent as JSON null.
type HeightFunc func(index int, lat, lon float64) *float64

// mode is how a Fake misbehaves. The zero value answers correctly.
type mode int

const (
	modeOK mode = iota
	modeStatus
	modeRedirect
	modeHang
	modeWrongCount
	modeOversize
)

// Fake is a running fake Valhalla.
type Fake struct {
	server *httptest.Server

	mu       sync.Mutex
	requests int
	points   []int

	mode      mode
	after     int // requests answered correctly before the mode applies
	status    int
	body      string
	location  string
	oversized int64
}

// NewFake starts a fake that answers POST /height with heights(index, lat, lon)
// for every decoded point. The server is closed when the test ends.
func NewFake(t testing.TB, heights HeightFunc) *Fake {
	t.Helper()
	f := &Fake{}
	codec := polyline.Codec{Dim: 2, Scale: 1e6}
	f.server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost || r.URL.Path != "/height" {
			http.NotFound(w, r)
			return
		}
		var req struct {
			EncodedPolyline string `json:"encoded_polyline"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			http.Error(w, "bad request", http.StatusBadRequest)
			return
		}
		coords, _, err := codec.DecodeCoords([]byte(req.EncodedPolyline))
		if err != nil {
			http.Error(w, "bad polyline", http.StatusBadRequest)
			return
		}
		f.mu.Lock()
		f.requests++
		f.points = append(f.points, len(coords))
		active := f.mode
		if f.requests <= f.after {
			active = modeOK
		}
		status, body, location, oversized := f.status, f.body, f.location, f.oversized
		f.mu.Unlock()

		switch active {
		case modeStatus:
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(status)
			_, _ = w.Write([]byte(body))
			return
		case modeRedirect:
			http.Redirect(w, r, location+"/height", http.StatusFound)
			return
		case modeHang:
			<-r.Context().Done()
			return
		}

		count := len(coords)
		if active == modeWrongCount {
			count++
		}
		out := make([]*float64, count)
		for i := range out {
			if i < len(coords) {
				out[i] = heights(i, coords[i][0], coords[i][1])
			} else {
				zero := 0.0
				out[i] = &zero
			}
		}
		encoded, err := json.Marshal(map[string]any{"height": out})
		if err != nil {
			http.Error(w, "encode", http.StatusInternalServerError)
			return
		}
		if active == modeOversize && int64(len(encoded)) < oversized {
			// Valid JSON, padded with whitespace: only a size cap can reject it.
			encoded = append(encoded, bytes.Repeat([]byte(" "), int(oversized)-len(encoded))...)
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write(encoded)
	}))
	t.Cleanup(f.server.Close)
	return f
}

// URL is the base URL to put into VALHALLA_URL.
func (f *Fake) URL() string { return f.server.URL }

// Requests is the number of /height requests that decoded successfully.
func (f *Fake) Requests() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.requests
}

// PointsPerRequest is the number of points of each request, in arrival order.
func (f *Fake) PointsPerRequest() []int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]int(nil), f.points...)
}

// Status makes the fake answer every request (after any After) with the given
// status and body instead of heights.
func (f *Fake) Status(code int, body string) *Fake {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.mode, f.status, f.body = modeStatus, code, body
	return f
}

// RedirectTo makes the fake answer with a 302 to <url>/height.
func (f *Fake) RedirectTo(url string) *Fake {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.mode, f.location = modeRedirect, url
	return f
}

// Hang makes the fake hold the request open until the client gives up.
func (f *Fake) Hang() *Fake {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.mode = modeHang
	return f
}

// WrongCount makes the fake answer with one height too many.
func (f *Fake) WrongCount() *Fake {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.mode = modeWrongCount
	return f
}

// OversizeBody makes the fake answer correctly, padded with whitespace to n
// bytes, so only a response size cap can reject it.
func (f *Fake) OversizeBody(n int64) *Fake {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.mode, f.oversized = modeOversize, n
	return f
}

// After lets the first n requests succeed before a failure mode applies.
func (f *Fake) After(n int) *Fake {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.after = n
	return f
}
