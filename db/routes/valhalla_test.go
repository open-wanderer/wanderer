package routes

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"reflect"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	pbtests "github.com/pocketbase/pocketbase/tests"
	"github.com/twpayne/go-polyline"

	"pocketbase/services/valhalla"
)

type valhallaFixture struct {
	handler http.Handler
	token   string
	logs    *bytes.Buffer
}

// valhallaLoggedApp sends the app's log lines to a buffer the test can read.
type valhallaLoggedApp struct {
	core.App
	logger *slog.Logger
}

func (a valhallaLoggedApp) Logger() *slog.Logger { return a.logger }

// newValhallaFixture serves the Valhalla routes with one registered user.
func newValhallaFixture(t *testing.T) *valhallaFixture {
	t.Helper()
	app, err := pbtests.NewTestApp(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(app.Cleanup)
	drainTestAppStartupLogs(t, app)
	app.Settings().Logs.MaxDays = 0

	users := core.NewAuthCollection("valhalla_users")
	if err := app.Save(users); err != nil {
		t.Fatal(err)
	}
	user := core.NewRecord(users)
	user.SetEmail("router@example.com")
	user.SetPassword("test-valhalla-password")
	if err := app.Save(user); err != nil {
		t.Fatal(err)
	}
	token, err := user.NewAuthToken()
	if err != nil {
		t.Fatal(err)
	}

	logs := &bytes.Buffer{}
	r, err := apis.NewRouter(valhallaLoggedApp{App: app, logger: slog.New(slog.NewJSONHandler(logs, nil))})
	if err != nil {
		t.Fatal(err)
	}
	RegisterValhalla(r)
	mux, err := r.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	return &valhallaFixture{handler: mux, token: token, logs: logs}
}

// post sends body as JSON; a string or []byte body is sent as is. An empty
// token sends the request anonymously.
func (f *valhallaFixture) post(t *testing.T, path string, body any, token string) *httptest.ResponseRecorder {
	t.Helper()
	var raw []byte
	switch b := body.(type) {
	case string:
		raw = []byte(b)
	case []byte:
		raw = b
	default:
		var err error
		if raw, err = json.Marshal(body); err != nil {
			t.Fatal(err)
		}
	}
	req := httptest.NewRequestWithContext(t.Context(), http.MethodPost, path, bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	if token != "" {
		req.Header.Set("Authorization", token)
	}
	rec := httptest.NewRecorder()
	f.handler.ServeHTTP(rec, req)
	return rec
}

// valhallaFake is a stand-in Valhalla that records what it was asked.
type valhallaFake struct {
	server *httptest.Server

	mu       sync.Mutex
	requests int
	path     string
	body     []byte
}

// newValhallaFake starts a fake answering with handler and points VALHALLA_URL
// at it.
func newValhallaFake(t *testing.T, handler http.HandlerFunc) *valhallaFake {
	t.Helper()
	fake := &valhallaFake{}
	fake.server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		fake.mu.Lock()
		fake.requests++
		fake.path = r.URL.Path
		fake.body = body
		fake.mu.Unlock()
		r.Body = io.NopCloser(bytes.NewReader(body))
		handler(w, r)
	}))
	t.Cleanup(fake.server.Close)
	t.Setenv("VALHALLA_URL", fake.server.URL)
	return fake
}

// Requests is the number of requests the fake has answered or is answering.
func (f *valhallaFake) Requests() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.requests
}

// Last returns the path and body of the most recent request.
func (f *valhallaFake) Last() (string, []byte) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.path, f.body
}

func respondWith(status int, body string) http.HandlerFunc {
	return func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(status)
		_, _ = io.WriteString(w, body)
	}
}

// decodeAPIError reads a PocketBase error response.
func decodeAPIError(t *testing.T, rec *httptest.ResponseRecorder) (string, map[string]any) {
	t.Helper()
	var out struct {
		Message string         `json:"message"`
		Data    map[string]any `json:"data"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
		t.Fatalf("response %q is not an error body: %v", rec.Body.String(), err)
	}
	return out.Message, out.Data
}

// setForTest sets a package variable for one test.
func setForTest[T any](t *testing.T, target *T, value T) {
	t.Helper()
	old := *target
	*target = value
	t.Cleanup(func() { *target = old })
}

const valhallaTripBody = `{"trip":{"legs":[{"shape":"abc","summary":{"time":12.5}}]}}`

func TestValhallaRouteTracer(t *testing.T) {
	f := newValhallaFixture(t)

	t.Run("answers Valhalla's body unchanged", func(t *testing.T) {
		fake := newValhallaFake(t, respondWith(http.StatusOK, valhallaTripBody))
		posted := validRouteBody()

		rec := f.post(t, "/valhalla/route", posted, f.token)

		if rec.Code != http.StatusOK {
			t.Fatalf("status = %d, want 200: %s", rec.Code, rec.Body.String())
		}
		if got := rec.Body.String(); got != valhallaTripBody {
			t.Errorf("body = %q, want %q", got, valhallaTripBody)
		}
		if got := fake.Requests(); got != 1 {
			t.Fatalf("valhalla requests = %d, want 1", got)
		}
		path, body := fake.Last()
		if path != "/route" {
			t.Errorf("valhalla path = %q, want /route", path)
		}
		var sent any
		if err := json.Unmarshal(body, &sent); err != nil {
			t.Fatalf("valhalla received %q: %v", body, err)
		}
		if !jsonEqual(t, sent, posted) {
			t.Errorf("valhalla received %s, want the posted body", body)
		}
	})

	t.Run("says so when VALHALLA_URL is empty", func(t *testing.T) {
		fake := newValhallaFake(t, respondWith(http.StatusOK, valhallaTripBody))
		t.Setenv("VALHALLA_URL", "")

		rec := f.post(t, "/valhalla/route", validRouteBody(), f.token)

		if rec.Code != http.StatusBadRequest {
			t.Fatalf("status = %d, want 400", rec.Code)
		}
		if message, _ := decodeAPIError(t, rec); message != "VALHALLA_URL not set" {
			t.Errorf("message = %q, want %q", message, "VALHALLA_URL not set")
		}
		if got := fake.Requests(); got != 0 {
			t.Errorf("valhalla requests = %d, want 0", got)
		}
	})
}

// jsonEqual compares two values by their JSON encoding.
func jsonEqual(t *testing.T, a, b any) bool {
	t.Helper()
	var left, right any
	for _, pair := range []struct {
		in  any
		out *any
	}{{a, &left}, {b, &right}} {
		raw, err := json.Marshal(pair.in)
		if err != nil {
			t.Fatal(err)
		}
		if err := json.Unmarshal(raw, pair.out); err != nil {
			t.Fatal(err)
		}
	}
	return reflect.DeepEqual(left, right)
}

// validRouteBody is the body the web editor sends.
func validRouteBody() map[string]any {
	return map[string]any{
		"directions_type": "none",
		"locations": []any{
			map[string]any{"lat": 47.0, "lon": 11.0},
			map[string]any{"lat": 47.01, "lon": 11.01},
		},
		"costing": "pedestrian",
		"costing_options": map[string]any{
			"pedestrian": map[string]any{"max_hiking_difficulty": 6},
		},
	}
}

// routeBody is validRouteBody with changes applied; a nil value sends JSON null
// and the sentinel dropField removes the key.
type dropField struct{}

func routeBody(changes map[string]any) map[string]any {
	body := validRouteBody()
	for key, value := range changes {
		if _, drop := value.(dropField); drop {
			delete(body, key)
			continue
		}
		body[key] = value
	}
	return body
}

func shapePoints(n int) []any {
	points := make([]any, n)
	for i := range points {
		points[i] = map[string]any{"lat": 47 + float64(i%1000)/10000, "lon": 11 + float64(i%1000)/10000}
	}
	return points
}

func pointMap(lat, lon any) map[string]any { return map[string]any{"lat": lat, "lon": lon} }

func TestValhallaRouteRules(t *testing.T) {
	f := newValhallaFixture(t)
	const answer = `{"trip":{"legs":[]}}`

	accepted := []struct {
		name string
		body map[string]any
	}{
		{"web body", validRouteBody()},
		{"app truck", routeBody(map[string]any{
			"costing":         "truck",
			"costing_options": map[string]any{"truck": map[string]any{"weight": 7.5}},
		})},
		{"app motor_scooter", routeBody(map[string]any{
			"costing":         "motor_scooter",
			"costing_options": map[string]any{"motor_scooter": map[string]any{"top_speed": 45}},
		})},
		{"empty costing_options", routeBody(map[string]any{"costing_options": map[string]any{}})},
		{"null costing_options", routeBody(map[string]any{"costing_options": nil})},
		{"no costing_options", routeBody(map[string]any{"costing_options": dropField{}})},
		{"no directions_type", routeBody(map[string]any{"directions_type": dropField{}})},
		{"maneuvers", routeBody(map[string]any{"directions_type": "maneuvers"})},
		{"instructions", routeBody(map[string]any{"directions_type": "instructions"})},
		{"twenty locations", routeBody(map[string]any{"locations": shapePoints(20)})},
	}
	for _, c := range accepted {
		t.Run("accepts "+c.name, func(t *testing.T) {
			fake := newValhallaFake(t, respondWith(http.StatusOK, answer))
			rec := f.post(t, "/valhalla/route", c.body, f.token)
			if rec.Code != http.StatusOK || rec.Body.String() != answer {
				t.Fatalf("status %d body %q, want 200 %q", rec.Code, rec.Body.String(), answer)
			}
			if got := fake.Requests(); got != 1 {
				t.Errorf("valhalla requests = %d, want 1", got)
			}
		})
	}

	t.Run("forwards an empty costing_options without it", func(t *testing.T) {
		fake := newValhallaFake(t, respondWith(http.StatusOK, answer))
		f.post(t, "/valhalla/route", routeBody(map[string]any{"costing_options": map[string]any{}}), f.token)
		_, body := fake.Last()
		var sent map[string]any
		if err := json.Unmarshal(body, &sent); err != nil {
			t.Fatal(err)
		}
		if _, ok := sent["costing_options"]; ok {
			t.Errorf("valhalla received costing_options: %s", body)
		}
	})

	nineKiB := `{"pedestrian":{"x":"` + strings.Repeat("a", 9<<10) + `"}}`
	refused := []struct {
		name   string
		body   any
		detail string
	}{
		{"unknown top-level field", routeBody(map[string]any{"alternates": 2}), "invalid_body"},
		{"unknown field in a location", routeBody(map[string]any{"locations": []any{
			map[string]any{"lat": 47, "lon": 11, "type": "break"}, pointMap(47.01, 11.01)}}), "invalid_body"},
		{"one location", routeBody(map[string]any{"locations": []any{pointMap(47, 11)}}), "locations"},
		{"no locations", routeBody(map[string]any{"locations": dropField{}}), "locations"},
		{"21 locations", routeBody(map[string]any{"locations": shapePoints(21)}), "locations"},
		{"null lat", routeBody(map[string]any{"locations": []any{pointMap(nil, 11), pointMap(47.01, 11.01)}}), "locations"},
		{"missing lon", routeBody(map[string]any{"locations": []any{
			map[string]any{"lat": 47}, pointMap(47.01, 11.01)}}), "locations"},
		{"lat above 90", routeBody(map[string]any{"locations": []any{pointMap(90.5, 11), pointMap(47.01, 11.01)}}), "locations"},
		{"lon below -180", routeBody(map[string]any{"locations": []any{pointMap(47, -180.5), pointMap(47.01, 11.01)}}), "locations"},
		{"missing costing", routeBody(map[string]any{"costing": dropField{}, "costing_options": dropField{}}), "costing"},
		{"capitalized costing", routeBody(map[string]any{"costing": "Pedestrian"}), "costing"},
		{"costing with a path", routeBody(map[string]any{"costing": "../x"}), "costing"},
		{"33 character costing", routeBody(map[string]any{"costing": strings.Repeat("a", 33), "costing_options": dropField{}}), "costing"},
		{"costing_options for another costing", routeBody(map[string]any{
			"costing_options": map[string]any{"bicycle": map[string]any{}}}), "costing_options"},
		{"two costing_options keys", routeBody(map[string]any{
			"costing_options": map[string]any{"pedestrian": map[string]any{}, "bicycle": map[string]any{}}}), "costing_options"},
		{"costing_options value is a string", routeBody(map[string]any{
			"costing_options": map[string]any{"pedestrian": "x"}}), "costing_options"},
		{"costing_options value is an array", routeBody(map[string]any{
			"costing_options": map[string]any{"pedestrian": []any{}}}), "costing_options"},
		{"costing_options is a string", routeBody(map[string]any{"costing_options": "x"}), "costing_options"},
		{"9 KiB costing_options value", `{"locations":[{"lat":47,"lon":11},{"lat":47.01,"lon":11.01}],` +
			`"costing":"pedestrian","costing_options":` + nineKiB + `}`, "costing_options"},
		{"unknown directions_type", routeBody(map[string]any{"directions_type": "foo"}), "directions_type"},
		{"invalid JSON", `{"locations":`, "invalid_body"},
		{"two objects", `{"costing":"auto"}{"costing":"auto"}`, "invalid_body"},
		{"trailing garbage", `{"costing":"auto"} x`, "invalid_body"},
		{"array", `[]`, "invalid_body"},
		{"empty body", ``, "invalid_body"},
	}
	for _, c := range refused {
		t.Run("refuses "+c.name, func(t *testing.T) {
			fake := newValhallaFake(t, respondWith(http.StatusOK, answer))
			rec := f.post(t, "/valhalla/route", c.body, f.token)
			if rec.Code != http.StatusBadRequest {
				t.Fatalf("status = %d, want 400: %s", rec.Code, rec.Body.String())
			}
			message, data := decodeAPIError(t, rec)
			if message != "invalid_params" || data["detail"] != c.detail {
				t.Errorf("message %q detail %v, want invalid_params %q", message, data["detail"], c.detail)
			}
			if got := fake.Requests(); got != 0 {
				t.Errorf("valhalla requests = %d, want 0", got)
			}
		})
	}
}

func TestValhallaHeightRules(t *testing.T) {
	f := newValhallaFixture(t)
	const answer = `{"height":[1,2]}`
	const polylineValue = "_p~iF~ps|U_ulLnnqC"

	accepted := []struct {
		name  string
		body  map[string]any
		count int
	}{
		{"encoded_polyline", map[string]any{"encoded_polyline": polylineValue}, 0},
		{"shape of 500 points", map[string]any{"shape": shapePoints(500)}, 500},
		{"shape of 1 point", map[string]any{"shape": shapePoints(1)}, 1},
		{"shape of 20000 points", map[string]any{"shape": shapePoints(20000)}, 20000},
	}
	for _, c := range accepted {
		t.Run("accepts "+c.name, func(t *testing.T) {
			fake := newValhallaFake(t, respondWith(http.StatusOK, answer))
			rec := f.post(t, "/valhalla/height", c.body, f.token)
			if rec.Code != http.StatusOK || rec.Body.String() != answer {
				t.Fatalf("status %d body %.200q, want 200 %q", rec.Code, rec.Body.String(), answer)
			}
			path, body := fake.Last()
			if path != "/height" {
				t.Errorf("valhalla path = %q, want /height", path)
			}
			var sent map[string]json.RawMessage
			if err := json.Unmarshal(body, &sent); err != nil {
				t.Fatal(err)
			}
			if c.count == 0 {
				want := fmt.Sprintf(`{"encoded_polyline":%q}`, polylineValue)
				if string(body) != want {
					t.Errorf("valhalla received %s, want %s", body, want)
				}
				return
			}
			var shape []map[string]float64
			if err := json.Unmarshal(sent["shape"], &shape); err != nil || len(sent) != 1 || len(shape) != c.count {
				t.Errorf("valhalla received %d keys and %d shape points (%v), want only shape with %d", len(sent), len(shape), err, c.count)
			}
		})
	}

	refused := []struct {
		name   string
		body   any
		detail string
	}{
		{"both fields", map[string]any{"encoded_polyline": polylineValue, "shape": shapePoints(2)}, "invalid_body"},
		{"neither field", map[string]any{}, "invalid_body"},
		{"unknown field", map[string]any{"encoded_polyline": polylineValue, "range": true}, "invalid_body"},
		{"empty encoded_polyline", map[string]any{"encoded_polyline": ""}, "encoded_polyline"},
		{"encoded_polyline with a space", map[string]any{"encoded_polyline": "_p~iF ~ps|U"}, "encoded_polyline"},
		{"encoded_polyline with a newline", map[string]any{"encoded_polyline": "_p~iF\n~ps|U"}, "encoded_polyline"},
		{"empty shape", map[string]any{"shape": []any{}}, "shape"},
		{"20001 shape points", map[string]any{"shape": shapePoints(20001)}, "shape"},
		{"shape point with null lat", map[string]any{"shape": []any{pointMap(nil, 11)}}, "shape"},
		{"shape point out of range", map[string]any{"shape": []any{pointMap(47, 181)}}, "shape"},
		{"shape point with an extra field", map[string]any{"shape": []any{
			map[string]any{"lat": 47, "lon": 11, "type": "break"}}}, "invalid_body"},
		{"invalid JSON", `{"shape":`, "invalid_body"},
	}
	for _, c := range refused {
		t.Run("refuses "+c.name, func(t *testing.T) {
			fake := newValhallaFake(t, respondWith(http.StatusOK, answer))
			rec := f.post(t, "/valhalla/height", c.body, f.token)
			if rec.Code != http.StatusBadRequest {
				t.Fatalf("status = %d, want 400: %.200s", rec.Code, rec.Body.String())
			}
			message, data := decodeAPIError(t, rec)
			if message != "invalid_params" || data["detail"] != c.detail {
				t.Errorf("message %q detail %v, want invalid_params %q", message, data["detail"], c.detail)
			}
			if got := fake.Requests(); got != 0 {
				t.Errorf("valhalla requests = %d, want 0", got)
			}
		})
	}
}

// valhallaCalls are the routes every cross-cutting rule is checked on, each with
// a body that passes validation.
var valhallaCalls = []struct {
	path string
	body map[string]any
}{
	{"/valhalla/route", validRouteBody()},
	{"/valhalla/height", map[string]any{"encoded_polyline": "_p~iF~ps|U_ulLnnqC"}},
}

func TestValhallaNotConfigured(t *testing.T) {
	f := newValhallaFixture(t)
	for _, call := range valhallaCalls {
		for _, c := range []struct{ value, message string }{
			{"", "VALHALLA_URL not set"},
			{"http://", "VALHALLA_URL invalid"},
			{"http://[::1", "VALHALLA_URL invalid"},
		} {
			t.Run(fmt.Sprintf("%s with VALHALLA_URL %q", call.path, c.value), func(t *testing.T) {
				fake := newValhallaFake(t, respondWith(http.StatusOK, `{}`))
				t.Setenv("VALHALLA_URL", c.value)

				rec := f.post(t, call.path, call.body, f.token)

				if rec.Code != http.StatusBadRequest {
					t.Fatalf("status = %d, want 400: %s", rec.Code, rec.Body.String())
				}
				message, data := decodeAPIError(t, rec)
				if message != c.message || len(data) != 0 {
					t.Errorf("message %q data %v, want %q and no data", message, data, c.message)
				}
				if got := fake.Requests(); got != 0 {
					t.Errorf("valhalla requests = %d, want 0", got)
				}
			})
		}
	}
}

func TestValhallaAnonymous(t *testing.T) {
	f := newValhallaFixture(t)
	for _, call := range valhallaCalls {
		t.Run(call.path, func(t *testing.T) {
			fake := newValhallaFake(t, respondWith(http.StatusOK, `{}`))

			rec := f.post(t, call.path, call.body, "")

			if rec.Code != http.StatusUnauthorized {
				t.Errorf("status = %d, want 401", rec.Code)
			}
			if got := fake.Requests(); got != 0 {
				t.Errorf("valhalla requests = %d, want 0", got)
			}
		})
	}
}

func TestValhallaUpstreamErrors(t *testing.T) {
	f := newValhallaFixture(t)
	noPath := `{"error_code":442,"error":"No path could be found for input"}`

	answers := []struct {
		name       string
		status     int
		body       string
		wantStatus int
		wantDetail string
	}{
		{"400 keeps its status", 400, noPath, 400, "No path could be found"},
		{"429 keeps its status", 429, `{"error":"slow down"}`, 429, "slow down"},
		{"500 keeps its status", 500, "boom", 500, "boom"},
		{"401 becomes 502", 401, `{"error":"no key"}`, 502, "no key"},
		{"403 becomes 502", 403, `{"error":"forbidden"}`, 502, "forbidden"},
		{"404 keeps its status", 404, `{"error":"no such path"}`, 404, "no such path"},
		{"200 that is not JSON", 200, "not json", 502, "unexpected response shape"},
		{"200 with an empty body", 200, "", 502, "unexpected response shape"},
	}
	for _, call := range valhallaCalls {
		for _, a := range answers {
			t.Run(call.path+" "+a.name, func(t *testing.T) {
				newValhallaFake(t, respondWith(a.status, a.body))

				rec := f.post(t, call.path, call.body, f.token)

				if rec.Code != a.wantStatus {
					t.Fatalf("status = %d, want %d: %s", rec.Code, a.wantStatus, rec.Body.String())
				}
				message, data := decodeAPIError(t, rec)
				detail, _ := data["detail"].(string)
				if message != "valhalla_error" || !strings.Contains(detail, a.wantDetail) {
					t.Errorf("message %q detail %q, want valhalla_error containing %q", message, detail, a.wantDetail)
				}
				if a.status >= 300 && data["upstream_status"] != float64(a.status) {
					t.Errorf("upstream_status = %v, want %d", data["upstream_status"], a.status)
				}
			})
		}

		t.Run(call.path+" a redirect is not followed", func(t *testing.T) {
			target := newValhallaFake(t, respondWith(http.StatusOK, `{}`))
			newValhallaFake(t, func(w http.ResponseWriter, r *http.Request) {
				http.Redirect(w, r, target.server.URL+"/elsewhere", http.StatusFound)
			})

			rec := f.post(t, call.path, call.body, f.token)

			if rec.Code != http.StatusBadGateway {
				t.Errorf("status = %d, want 502", rec.Code)
			}
			if got := target.Requests(); got != 0 {
				t.Errorf("redirect target received %d requests, want 0", got)
			}
		})

		t.Run(call.path+" long error text is cut", func(t *testing.T) {
			newValhallaFake(t, respondWith(http.StatusBadRequest, strings.Repeat("x", 10<<10)))

			rec := f.post(t, call.path, call.body, f.token)

			_, data := decodeAPIError(t, rec)
			if detail, _ := data["detail"].(string); len(detail) == 0 || len(detail) > 4096 {
				t.Errorf("detail length = %d, want 1..4096", len(detail))
			}
		})

		t.Run(call.path+" an oversized answer", func(t *testing.T) {
			setForTest(t, &valhalla.MaxResponseBytes, 1<<10)
			newValhallaFake(t, respondWith(http.StatusOK, strings.Repeat("x", 4<<10)))

			rec := f.post(t, call.path, call.body, f.token)

			if rec.Code != http.StatusBadGateway {
				t.Fatalf("status = %d, want 502", rec.Code)
			}
			if message, _ := decodeAPIError(t, rec); message != "Valhalla request failed" {
				t.Errorf("message = %q, want %q", message, "Valhalla request failed")
			}
		})

		t.Run(call.path+" a hanging Valhalla", func(t *testing.T) {
			setForTest(t, &valhalla.RequestTimeout, 100*time.Millisecond)
			newValhallaFake(t, func(_ http.ResponseWriter, r *http.Request) { <-r.Context().Done() })

			start := time.Now()
			rec := f.post(t, call.path, call.body, f.token)

			if elapsed := time.Since(start); elapsed > time.Second {
				t.Errorf("answered after %v, want under a second", elapsed)
			}
			if rec.Code != http.StatusBadGateway {
				t.Fatalf("status = %d, want 502", rec.Code)
			}
			if message, _ := decodeAPIError(t, rec); message != "Valhalla request failed" {
				t.Errorf("message = %q, want %q", message, "Valhalla request failed")
			}
		})

		t.Run(call.path+" logs why the request failed", func(t *testing.T) {
			setForTest(t, &valhalla.MaxResponseBytes, 1<<10)
			newValhallaFake(t, respondWith(http.StatusOK, strings.Repeat("x", 4<<10)))
			f.logs.Reset()

			f.post(t, call.path, call.body, f.token)

			assertFailureLogged(t, f.logs, valhalla.ErrResponseTooLarge.Error())
		})
	}
}

// assertFailureLogged checks that the log holds the warning with the given cause
// and no coordinates of the request.
func assertFailureLogged(t *testing.T, logs *bytes.Buffer, cause string) {
	t.Helper()
	out := logs.String()
	if !strings.Contains(out, "valhalla request failed") || !strings.Contains(out, cause) {
		t.Errorf("log = %q, want a valhalla request failed warning with %q", out, cause)
	}
	if strings.Contains(out, "locations") || strings.Contains(out, "shape") || strings.Contains(out, "lat") {
		t.Errorf("log = %q, want no request body", out)
	}
}

func TestValhallaBodyLimit(t *testing.T) {
	f := newValhallaFixture(t)
	cases := []struct {
		path string
		size int
	}{
		{"/valhalla/route", 300 << 10},
		{"/valhalla/height", 3 << 20},
	}
	for _, c := range cases {
		t.Run(c.path, func(t *testing.T) {
			fake := newValhallaFake(t, respondWith(http.StatusOK, `{}`))
			body := `{"costing":"` + strings.Repeat("a", c.size) + `"}`

			rec := f.post(t, c.path, body, f.token)

			if rec.Code != http.StatusRequestEntityTooLarge {
				t.Errorf("status = %d, want 413", rec.Code)
			}
			if got := fake.Requests(); got != 0 {
				t.Errorf("valhalla requests = %d, want 0", got)
			}
		})
	}
}

// traceLine builds count points the way the matched pieces of a trail run: a
// slow climb in latitude and longitude, starting start steps from the origin.
func traceLine(count, start int) [][]float64 {
	line := make([][]float64, count)
	for i := range line {
		line[i] = []float64{47 + float64(start+i)*0.001, 11 + float64(start+i)*0.0005}
	}
	return line
}

type traceManeuver struct {
	Type  int
	Begin int
}

// traceTrip is a trip of one leg holding line and the maneuvers.
func traceTrip(line [][]float64, maneuvers ...traceManeuver) map[string]any {
	list := make([]any, len(maneuvers))
	for i, m := range maneuvers {
		list[i] = map[string]any{
			"type":              m.Type,
			"instruction":       fmt.Sprintf("m%d", m.Type),
			"length":            1,
			"begin_shape_index": m.Begin,
		}
	}
	shape := string(polyline.Codec{Dim: 2, Scale: 1e6}.EncodeCoords(nil, line))
	return map[string]any{"legs": []any{map[string]any{"shape": shape, "maneuvers": list}}}
}

func jsonString(t *testing.T, v any) string {
	t.Helper()
	raw, err := json.Marshal(v)
	if err != nil {
		t.Fatal(err)
	}
	return string(raw)
}

// traceBody is the body the app and web send.
func traceBody() map[string]any {
	return map[string]any{
		"shape":   []any{pointMap(47.0, 11.0), pointMap(47.01, 11.01)},
		"costing": "pedestrian",
	}
}

func TestValhallaNavigateTracer(t *testing.T) {
	f := newValhallaFixture(t)
	first := traceLine(3, 0)
	second := traceLine(2, 10)
	fake := newValhallaFake(t, respondWith(http.StatusOK, jsonString(t, map[string]any{
		"trip": traceTrip(first, traceManeuver{1, 0}, traceManeuver{4, 2}),
		"alternates": []any{map[string]any{
			"trip": traceTrip(second, traceManeuver{2, 0}, traceManeuver{4, 1}),
		}},
	})))

	rec := f.post(t, "/valhalla/navigate", traceBody(), f.token)

	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200: %s", rec.Code, rec.Body.String())
	}
	var got struct {
		Maneuvers []struct {
			Type            int `json:"type"`
			BeginShapeIndex int `json:"begin_shape_index"`
		} `json:"maneuvers"`
		Shape [][]float64 `json:"shape"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &got); err != nil {
		t.Fatalf("body %q: %v", rec.Body.String(), err)
	}
	want := append(append([][]float64{}, first...), second...)
	if len(got.Shape) != len(want) {
		t.Fatalf("shape has %d points, want %d", len(got.Shape), len(want))
	}
	for i, p := range want {
		for j := range p {
			if d := got.Shape[i][j] - p[j]; d > 1e-9 || d < -1e-9 {
				t.Errorf("shape[%d][%d] = %v, want %v", i, j, got.Shape[i][j], p[j])
			}
		}
	}
	var types, begins []int
	for _, m := range got.Maneuvers {
		types = append(types, m.Type)
		begins = append(begins, m.BeginShapeIndex)
	}
	if !reflect.DeepEqual(types, []int{1, 2, 4}) || !reflect.DeepEqual(begins, []int{0, 3, 4}) {
		t.Errorf("maneuver types %v begin indexes %v, want [1 2 4] and [0 3 4]", types, begins)
	}

	if got := fake.Requests(); got != 1 {
		t.Fatalf("valhalla requests = %d, want 1", got)
	}
	path, body := fake.Last()
	if path != "/trace_route" {
		t.Errorf("valhalla path = %q, want /trace_route", path)
	}
	var sent any
	if err := json.Unmarshal(body, &sent); err != nil {
		t.Fatalf("valhalla received %q: %v", body, err)
	}
	wantSent := map[string]any{
		"shape":           traceBody()["shape"],
		"costing":         "pedestrian",
		"directions_type": "instructions",
		"shape_match":     "map_snap",
		"costing_options": map[string]any{"pedestrian": map[string]any{"max_hiking_difficulty": 6}},
	}
	if !jsonEqual(t, sent, wantSent) {
		t.Errorf("valhalla received %s, want %s", body, jsonString(t, wantSent))
	}
}

// traceCalls are the map-matching routes and whether they ask Valhalla for
// directions.
var traceCalls = []struct {
	path         string
	instructions bool
}{
	{"/valhalla/navigate", true},
	{"/valhalla/trace-route", false},
}

// tracePiece is an answer holding one matched piece.
func tracePiece(t *testing.T) string {
	t.Helper()
	return jsonString(t, map[string]any{
		"trip": traceTrip(traceLine(2, 0), traceManeuver{1, 0}, traceManeuver{4, 1}),
	})
}

// sentToValhalla decodes what the fake received.
func sentToValhalla(t *testing.T, fake *valhallaFake) map[string]any {
	t.Helper()
	path, body := fake.Last()
	if path != "/trace_route" {
		t.Errorf("valhalla path = %q, want /trace_route", path)
	}
	var sent map[string]any
	if err := json.Unmarshal(body, &sent); err != nil {
		t.Fatalf("valhalla received %q: %v", body, err)
	}
	return sent
}

func TestValhallaTraceEndpoints(t *testing.T) {
	f := newValhallaFixture(t)
	hiking := map[string]any{"pedestrian": map[string]any{"max_hiking_difficulty": 6}}
	onlyAlternates := jsonString(t, map[string]any{"alternates": []any{map[string]any{
		"trip": traceTrip(traceLine(2, 0), traceManeuver{1, 0}, traceManeuver{4, 1}),
	}}})
	twoPieces := jsonString(t, map[string]any{
		"trip":       traceTrip(traceLine(3, 0), traceManeuver{1, 0}, traceManeuver{4, 2}),
		"alternates": []any{map[string]any{"trip": traceTrip(traceLine(2, 10), traceManeuver{2, 0}, traceManeuver{4, 1})}},
	})

	expectUnexpectedShape := func(t *testing.T, rec *httptest.ResponseRecorder) {
		t.Helper()
		if rec.Code != http.StatusBadGateway {
			t.Fatalf("status = %d, want 502: %s", rec.Code, rec.Body.String())
		}
		message, data := decodeAPIError(t, rec)
		if message != "valhalla_error" || data["detail"] != "unexpected response shape" {
			t.Errorf("message %q data %v, want valhalla_error and unexpected response shape", message, data)
		}
	}

	t.Run("navigate answers 502 when Valhalla returned only alternates", func(t *testing.T) {
		newValhallaFake(t, respondWith(http.StatusOK, onlyAlternates))
		expectUnexpectedShape(t, f.post(t, "/valhalla/navigate", traceBody(), f.token))
	})

	t.Run("trace-route returns the snapped shape when the whole trace matched in one piece", func(t *testing.T) {
		newValhallaFake(t, respondWith(http.StatusOK, tracePiece(t)))

		rec := f.post(t, "/valhalla/trace-route", traceBody(), f.token)

		if rec.Code != http.StatusOK {
			t.Fatalf("status = %d, want 200: %s", rec.Code, rec.Body.String())
		}
		var got struct {
			Shape []struct{ Lat, Lon float64 }
		}
		if err := json.Unmarshal(rec.Body.Bytes(), &got); err != nil {
			t.Fatal(err)
		}
		want := traceLine(2, 0)
		if len(got.Shape) != len(want) {
			t.Fatalf("shape = %v, want %d points", got.Shape, len(want))
		}
		for i, p := range want {
			if d := got.Shape[i].Lat - p[0]; d > 1e-9 || d < -1e-9 {
				t.Errorf("shape[%d].lat = %v, want %v", i, got.Shape[i].Lat, p[0])
			}
			if d := got.Shape[i].Lon - p[1]; d > 1e-9 || d < -1e-9 {
				t.Errorf("shape[%d].lon = %v, want %v", i, got.Shape[i].Lon, p[1])
			}
		}
		var keys map[string]any
		_ = json.Unmarshal(rec.Body.Bytes(), &keys)
		if len(keys) != 1 {
			t.Errorf("answer %s has keys beyond shape", rec.Body.String())
		}
	})

	t.Run("trace-route answers 502 partial_match when the match broke into pieces", func(t *testing.T) {
		newValhallaFake(t, respondWith(http.StatusOK, twoPieces))

		rec := f.post(t, "/valhalla/trace-route", traceBody(), f.token)

		if rec.Code != http.StatusBadGateway {
			t.Fatalf("status = %d, want 502: %s", rec.Code, rec.Body.String())
		}
		message, data := decodeAPIError(t, rec)
		if message != "valhalla_error" || data["detail"] != "partial_match" {
			t.Errorf("message %q data %v, want valhalla_error and partial_match", message, data)
		}
	})

	t.Run("trace-route answers 502 when Valhalla returned only alternates", func(t *testing.T) {
		newValhallaFake(t, respondWith(http.StatusOK, onlyAlternates))
		expectUnexpectedShape(t, f.post(t, "/valhalla/trace-route", traceBody(), f.token))
	})

	t.Run("navigate sends max_hiking_difficulty 6 for pedestrian", func(t *testing.T) {
		fake := newValhallaFake(t, respondWith(http.StatusOK, tracePiece(t)))
		f.post(t, "/valhalla/navigate", traceBody(), f.token)
		want := map[string]any{
			"shape":           traceBody()["shape"],
			"costing":         "pedestrian",
			"directions_type": "instructions",
			"shape_match":     "map_snap",
			"costing_options": hiking,
		}
		if sent := sentToValhalla(t, fake); !jsonEqual(t, sent, want) {
			t.Errorf("valhalla received %v, want %v", sent, want)
		}
	})

	t.Run("navigate sends no costing_options for bicycle", func(t *testing.T) {
		fake := newValhallaFake(t, respondWith(http.StatusOK, tracePiece(t)))
		body := traceBody()
		body["costing"] = "bicycle"
		f.post(t, "/valhalla/navigate", body, f.token)
		want := map[string]any{
			"shape":           traceBody()["shape"],
			"costing":         "bicycle",
			"directions_type": "instructions",
			"shape_match":     "map_snap",
		}
		if sent := sentToValhalla(t, fake); !jsonEqual(t, sent, want) {
			t.Errorf("valhalla received %v, want %v", sent, want)
		}
	})

	t.Run("navigate defaults to pedestrian costing options when costing is absent", func(t *testing.T) {
		fake := newValhallaFake(t, respondWith(http.StatusOK, tracePiece(t)))
		f.post(t, "/valhalla/navigate", map[string]any{"shape": traceBody()["shape"]}, f.token)
		sent := sentToValhalla(t, fake)
		if sent["costing"] != "pedestrian" || !jsonEqual(t, sent["costing_options"], hiking) {
			t.Errorf("valhalla received %v, want pedestrian with the hiking options", sent)
		}
	})

	t.Run("trace-route sends max_hiking_difficulty 6 for pedestrian", func(t *testing.T) {
		fake := newValhallaFake(t, respondWith(http.StatusOK, tracePiece(t)))
		f.post(t, "/valhalla/trace-route", traceBody(), f.token)
		want := map[string]any{
			"shape":           traceBody()["shape"],
			"costing":         "pedestrian",
			"shape_match":     "map_snap",
			"costing_options": hiking,
		}
		if sent := sentToValhalla(t, fake); !jsonEqual(t, sent, want) {
			t.Errorf("valhalla received %v, want %v", sent, want)
		}
	})

	t.Run("trace-route sends no costing_options for bicycle", func(t *testing.T) {
		fake := newValhallaFake(t, respondWith(http.StatusOK, tracePiece(t)))
		body := traceBody()
		body["costing"] = "bicycle"
		f.post(t, "/valhalla/trace-route", body, f.token)
		want := map[string]any{
			"shape":       traceBody()["shape"],
			"costing":     "bicycle",
			"shape_match": "map_snap",
		}
		if sent := sentToValhalla(t, fake); !jsonEqual(t, sent, want) {
			t.Errorf("valhalla received %v, want %v", sent, want)
		}
	})

	t.Run("navigate answers empty lists, not null, when the trip has no shape points", func(t *testing.T) {
		newValhallaFake(t, respondWith(http.StatusOK, `{"trip":{"legs":[]}}`))

		rec := f.post(t, "/valhalla/navigate", traceBody(), f.token)

		if rec.Code != http.StatusOK || strings.TrimSpace(rec.Body.String()) != `{"maneuvers":[],"shape":[]}` {
			t.Errorf("status %d body %q, want 200 with empty lists", rec.Code, rec.Body.String())
		}
	})

	t.Run("navigate answers 502 for a leg whose shape is not a string", func(t *testing.T) {
		newValhallaFake(t, respondWith(http.StatusOK, `{"trip":{"legs":[{"shape":12}]}}`))
		expectUnexpectedShape(t, f.post(t, "/valhalla/navigate", traceBody(), f.token))
	})

	t.Run("trace-route answers 502 for a leg whose shape is not decodable", func(t *testing.T) {
		newValhallaFake(t, respondWith(http.StatusOK, `{"trip":{"legs":[{"shape":"_p~iF"}]}}`))
		expectUnexpectedShape(t, f.post(t, "/valhalla/trace-route", traceBody(), f.token))
	})

	t.Run("navigate skips malformed alternates without failing", func(t *testing.T) {
		newValhallaFake(t, respondWith(http.StatusOK, `{"trip":`+
			jsonString(t, traceTrip(traceLine(2, 0), traceManeuver{1, 0}, traceManeuver{4, 1}))+
			`,"alternates":[null,{},{"trip":{"legs":"x"}}]}`))

		rec := f.post(t, "/valhalla/navigate", traceBody(), f.token)

		if rec.Code != http.StatusOK {
			t.Fatalf("status = %d, want 200: %s", rec.Code, rec.Body.String())
		}
	})
}

func TestValhallaTraceRules(t *testing.T) {
	f := newValhallaFixture(t)
	hiking := map[string]any{"pedestrian": map[string]any{"max_hiking_difficulty": 6}}

	for _, call := range traceCalls {
		t.Run(call.path, func(t *testing.T) {
			t.Run("says so when VALHALLA_URL is empty", func(t *testing.T) {
				fake := newValhallaFake(t, respondWith(http.StatusOK, tracePiece(t)))
				t.Setenv("VALHALLA_URL", "")

				rec := f.post(t, call.path, traceBody(), f.token)

				if rec.Code != http.StatusBadRequest {
					t.Fatalf("status = %d, want 400", rec.Code)
				}
				message, data := decodeAPIError(t, rec)
				if message != "VALHALLA_URL not set" || len(data) != 0 {
					t.Errorf("message %q data %v, want %q and no data", message, data, "VALHALLA_URL not set")
				}
				if got := fake.Requests(); got != 0 {
					t.Errorf("valhalla requests = %d, want 0", got)
				}
			})

			t.Run("says so when VALHALLA_URL is not usable", func(t *testing.T) {
				fake := newValhallaFake(t, respondWith(http.StatusOK, tracePiece(t)))
				t.Setenv("VALHALLA_URL", "http://")

				rec := f.post(t, call.path, traceBody(), f.token)

				if rec.Code != http.StatusBadRequest {
					t.Fatalf("status = %d, want 400", rec.Code)
				}
				message, data := decodeAPIError(t, rec)
				if message != "VALHALLA_URL invalid" || len(data) != 0 {
					t.Errorf("message %q data %v, want %q and no data", message, data, "VALHALLA_URL invalid")
				}
				if got := fake.Requests(); got != 0 {
					t.Errorf("valhalla requests = %d, want 0", got)
				}
			})

			t.Run("refuses anonymous callers", func(t *testing.T) {
				fake := newValhallaFake(t, respondWith(http.StatusOK, tracePiece(t)))

				rec := f.post(t, call.path, traceBody(), "")

				if rec.Code != http.StatusUnauthorized {
					t.Errorf("status = %d, want 401", rec.Code)
				}
				if got := fake.Requests(); got != 0 {
					t.Errorf("valhalla requests = %d, want 0", got)
				}
			})

			refused := []struct {
				name   string
				body   any
				detail string
			}{
				{"one point", map[string]any{"shape": []any{pointMap(47, 11)}, "costing": "pedestrian"}, "at_least_two_shape_points"},
				{"no shape", map[string]any{"costing": "pedestrian"}, "at_least_two_shape_points"},
				{"null shape", map[string]any{"shape": nil}, "at_least_two_shape_points"},
				{"501 points", map[string]any{"shape": shapePoints(501)}, "shape"},
				{"null lat", map[string]any{"shape": []any{pointMap(nil, 11), pointMap(47.01, 11.01)}}, "shape"},
				{"missing lon", map[string]any{"shape": []any{map[string]any{"lat": 47}, pointMap(47.01, 11.01)}}, "shape"},
				{"lat 91", map[string]any{"shape": []any{pointMap(91, 11), pointMap(47.01, 11.01)}}, "shape"},
				{"lon 181", map[string]any{"shape": []any{pointMap(47, 181), pointMap(47.01, 11.01)}}, "shape"},
				{"costing auto", map[string]any{"shape": shapePoints(2), "costing": "auto"}, "costing"},
				{"empty costing", map[string]any{"shape": shapePoints(2), "costing": ""}, "costing"},
				{"costing is a number", map[string]any{"shape": shapePoints(2), "costing": 5}, "invalid_body"},
				{"invalid JSON", `{"shape":`, "invalid_body"},
				{"empty body", ``, "invalid_body"},
				{"array", `[]`, "invalid_body"},
			}
			for _, c := range refused {
				t.Run("refuses "+c.name, func(t *testing.T) {
					fake := newValhallaFake(t, respondWith(http.StatusOK, tracePiece(t)))

					rec := f.post(t, call.path, c.body, f.token)

					if rec.Code != http.StatusBadRequest {
						t.Fatalf("status = %d, want 400: %.200s", rec.Code, rec.Body.String())
					}
					message, data := decodeAPIError(t, rec)
					if message != "invalid_params" || data["detail"] != c.detail {
						t.Errorf("message %q detail %v, want invalid_params %q", message, data["detail"], c.detail)
					}
					if got := fake.Requests(); got != 0 {
						t.Errorf("valhalla requests = %d, want 0", got)
					}
				})
			}

			t.Run("accepts 500 points", func(t *testing.T) {
				fake := newValhallaFake(t, respondWith(http.StatusOK, tracePiece(t)))
				rec := f.post(t, call.path, map[string]any{"shape": shapePoints(500)}, f.token)
				if rec.Code != http.StatusOK || fake.Requests() != 1 {
					t.Errorf("status %d with %d valhalla requests, want 200 and 1", rec.Code, fake.Requests())
				}
			})

			t.Run("ignores unknown fields and forwards only lat and lon", func(t *testing.T) {
				fake := newValhallaFake(t, respondWith(http.StatusOK, tracePiece(t)))
				body := map[string]any{
					"shape": []any{
						map[string]any{"lat": 47, "lon": 11, "type": "break", "time": 3},
						pointMap(47.01, 11.01),
					},
					"costing":      "bicycle",
					"shape_match":  "edge_walk",
					"trace_option": map[string]any{"x": 1},
				}

				rec := f.post(t, call.path, body, f.token)

				if rec.Code != http.StatusOK {
					t.Fatalf("status = %d, want 200: %s", rec.Code, rec.Body.String())
				}
				sent := sentToValhalla(t, fake)
				want := map[string]any{
					"shape":       []any{pointMap(47.0, 11.0), pointMap(47.01, 11.01)},
					"costing":     "bicycle",
					"shape_match": "map_snap",
				}
				if call.instructions {
					want["directions_type"] = "instructions"
				}
				if !jsonEqual(t, sent, want) {
					t.Errorf("valhalla received %v, want %v", sent, want)
				}
			})

			t.Run("treats a null costing as pedestrian", func(t *testing.T) {
				fake := newValhallaFake(t, respondWith(http.StatusOK, tracePiece(t)))
				body := traceBody()
				body["costing"] = nil

				rec := f.post(t, call.path, body, f.token)

				if rec.Code != http.StatusOK {
					t.Fatalf("status = %d, want 200: %s", rec.Code, rec.Body.String())
				}
				sent := sentToValhalla(t, fake)
				if sent["costing"] != "pedestrian" || !jsonEqual(t, sent["costing_options"], hiking) {
					t.Errorf("valhalla received %v, want pedestrian with the hiking options", sent)
				}
			})

			t.Run("logs why the request failed", func(t *testing.T) {
				setForTest(t, &valhalla.MaxResponseBytes, 1<<10)
				newValhallaFake(t, respondWith(http.StatusOK, strings.Repeat("x", 4<<10)))
				f.logs.Reset()

				f.post(t, call.path, traceBody(), f.token)

				assertFailureLogged(t, f.logs, valhalla.ErrResponseTooLarge.Error())
			})

			for _, status := range []int{400, 401, 403, 404, 429, 500} {
				t.Run(fmt.Sprintf("answers 502 for an upstream %d", status), func(t *testing.T) {
					newValhallaFake(t, respondWith(status, "boom"))

					rec := f.post(t, call.path, traceBody(), f.token)

					if rec.Code != http.StatusBadGateway {
						t.Fatalf("status = %d, want 502: %s", rec.Code, rec.Body.String())
					}
					message, data := decodeAPIError(t, rec)
					if message != "valhalla_error" || data["detail"] != "boom" || data["upstream_status"] != float64(status) {
						t.Errorf("message %q data %v, want valhalla_error, boom and upstream_status %d", message, data, status)
					}
				})
			}

			t.Run("cuts a long upstream error", func(t *testing.T) {
				newValhallaFake(t, respondWith(http.StatusBadRequest, strings.Repeat("x", 10<<10)))

				rec := f.post(t, call.path, traceBody(), f.token)

				_, data := decodeAPIError(t, rec)
				if detail, _ := data["detail"].(string); len(detail) == 0 || len(detail) > 4096 {
					t.Errorf("detail length = %d, want 1..4096", len(detail))
				}
			})

			t.Run("answers 502 when a 200 body is not JSON", func(t *testing.T) {
				newValhallaFake(t, respondWith(http.StatusOK, "not json"))

				rec := f.post(t, call.path, traceBody(), f.token)

				if rec.Code != http.StatusBadGateway {
					t.Fatalf("status = %d, want 502", rec.Code)
				}
				message, data := decodeAPIError(t, rec)
				if message != "valhalla_error" || data["detail"] != "unexpected response shape" {
					t.Errorf("message %q data %v, want valhalla_error and unexpected response shape", message, data)
				}
			})

			t.Run("does not follow a redirect", func(t *testing.T) {
				target := newValhallaFake(t, respondWith(http.StatusOK, tracePiece(t)))
				newValhallaFake(t, func(w http.ResponseWriter, r *http.Request) {
					http.Redirect(w, r, target.server.URL+"/elsewhere", http.StatusFound)
				})

				rec := f.post(t, call.path, traceBody(), f.token)

				if rec.Code != http.StatusBadGateway {
					t.Errorf("status = %d, want 502", rec.Code)
				}
				if got := target.Requests(); got != 0 {
					t.Errorf("redirect target received %d requests, want 0", got)
				}
			})

			t.Run("stops waiting for a hanging Valhalla", func(t *testing.T) {
				setForTest(t, &valhalla.RequestTimeout, 100*time.Millisecond)
				newValhallaFake(t, func(_ http.ResponseWriter, r *http.Request) { <-r.Context().Done() })

				start := time.Now()
				rec := f.post(t, call.path, traceBody(), f.token)

				if elapsed := time.Since(start); elapsed > time.Second {
					t.Errorf("answered after %v, want under a second", elapsed)
				}
				if rec.Code != http.StatusBadGateway {
					t.Fatalf("status = %d, want 502", rec.Code)
				}
				if message, _ := decodeAPIError(t, rec); message != "Valhalla request failed" {
					t.Errorf("message = %q, want %q", message, "Valhalla request failed")
				}
			})

			t.Run("refuses an oversized answer", func(t *testing.T) {
				setForTest(t, &valhalla.MaxResponseBytes, 1<<10)
				newValhallaFake(t, respondWith(http.StatusOK, strings.Repeat("x", 4<<10)))

				rec := f.post(t, call.path, traceBody(), f.token)

				if rec.Code != http.StatusBadGateway {
					t.Fatalf("status = %d, want 502", rec.Code)
				}
				if message, _ := decodeAPIError(t, rec); message != "Valhalla request failed" {
					t.Errorf("message = %q, want %q", message, "Valhalla request failed")
				}
			})

			t.Run("refuses a body over the limit", func(t *testing.T) {
				fake := newValhallaFake(t, respondWith(http.StatusOK, tracePiece(t)))
				body := `{"costing":"` + strings.Repeat("a", 3<<20) + `"}`

				rec := f.post(t, call.path, body, f.token)

				if rec.Code != http.StatusRequestEntityTooLarge {
					t.Errorf("status = %d, want 413", rec.Code)
				}
				if got := fake.Requests(); got != 0 {
					t.Errorf("valhalla requests = %d, want 0", got)
				}
			})
		})
	}
}

// outAndBack is a track that goes north for 1 km in 50 m steps and returns the
// same way.
func outAndBack() [][]float64 {
	const steps = 20
	line := make([][]float64, 0, 2*steps+1)
	for i := 0; i <= 2*steps; i++ {
		line = append(line, []float64{47 + 0.00045*float64(min(i, 2*steps-i)), 11})
	}
	return line
}

func lineBody(line [][]float64) map[string]any {
	shape := make([]any, len(line))
	for i, p := range line {
		shape[i] = pointMap(p[0], p[1])
	}
	return map[string]any{"shape": shape, "costing": "pedestrian"}
}

func TestValhallaTraceRouteTurnaround(t *testing.T) {
	f := newValhallaFixture(t)
	track := outAndBack()

	// breakThen answers the whole track in two pieces and every section with
	// what answer returns for it.
	breakThen := func(t *testing.T, answer func(section [][]float64) (int, string)) *valhallaFake {
		return newValhallaFake(t, func(w http.ResponseWriter, r *http.Request) {
			var body struct {
				Shape []struct{ Lat, Lon float64 }
			}
			_ = json.NewDecoder(r.Body).Decode(&body)
			if len(body.Shape) == len(track) {
				respondWith(http.StatusOK, jsonString(t, map[string]any{
					"trip":       traceTrip(track[:19]),
					"alternates": []any{map[string]any{"trip": traceTrip(track[25:])}},
				}))(w, r)
				return
			}
			section := make([][]float64, len(body.Shape))
			for i, p := range body.Shape {
				section[i] = []float64{p.Lat, p.Lon}
			}
			status, raw := answer(section)
			respondWith(status, raw)(w, r)
		})
	}
	onePiece := func(section [][]float64) (int, string) {
		return http.StatusOK, jsonString(t, map[string]any{"trip": traceTrip(section)})
	}

	t.Run("matches both directions and joins them", func(t *testing.T) {
		fake := breakThen(t, onePiece)
		rec := f.post(t, "/valhalla/trace-route", lineBody(track), f.token)
		if rec.Code != http.StatusOK {
			t.Fatalf("status = %d, want 200: %s", rec.Code, rec.Body.String())
		}
		var got struct {
			Shape []struct{ Lat, Lon float64 }
		}
		if err := json.Unmarshal(rec.Body.Bytes(), &got); err != nil {
			t.Fatal(err)
		}
		if len(got.Shape) != len(track) {
			t.Fatalf("shape has %d points, want %d", len(got.Shape), len(track))
		}
		for i, p := range track {
			if d := got.Shape[i].Lat - p[0]; d > 1e-6 || d < -1e-6 {
				t.Errorf("shape[%d].lat = %v, want %v", i, got.Shape[i].Lat, p[0])
			}
		}
		if n := fake.Requests(); n != 3 {
			t.Errorf("valhalla requests = %d, want 3", n)
		}
	})

	refused := map[string]struct {
		answer func(section [][]float64) (int, string)
		detail string
	}{
		"a section breaks too": {func(section [][]float64) (int, string) {
			return http.StatusOK, jsonString(t, map[string]any{
				"trip":       traceTrip(section[:5]),
				"alternates": []any{map[string]any{"trip": traceTrip(section[10:])}},
			})
		}, "partial_match"},
		"the sections do not meet": {func(section [][]float64) (int, string) {
			return onePiece(section[3 : len(section)-3])
		}, "partial_match"},
		"the way back is cut short": {func(section [][]float64) (int, string) {
			if section[0][0] > section[len(section)-1][0] {
				section = section[:len(section)/2]
			}
			return onePiece(section)
		}, "partial_match"},
	}
	for name, c := range refused {
		t.Run("answers 502 when "+name, func(t *testing.T) {
			breakThen(t, c.answer)
			rec := f.post(t, "/valhalla/trace-route", lineBody(track), f.token)
			if rec.Code != http.StatusBadGateway {
				t.Fatalf("status = %d, want 502: %s", rec.Code, rec.Body.String())
			}
			if message, data := decodeAPIError(t, rec); message != "valhalla_error" || data["detail"] != c.detail {
				t.Errorf("message %q data %v, want valhalla_error and %s", message, data, c.detail)
			}
		})
	}

	t.Run("answers 502 when Valhalla refuses a section", func(t *testing.T) {
		breakThen(t, func([][]float64) (int, string) { return http.StatusBadRequest, `{"error":"no match"}` })
		rec := f.post(t, "/valhalla/trace-route", lineBody(track), f.token)
		if rec.Code != http.StatusBadGateway {
			t.Fatalf("status = %d, want 502: %s", rec.Code, rec.Body.String())
		}
	})

	t.Run("navigate still stitches the pieces of one match", func(t *testing.T) {
		fake := breakThen(t, onePiece)
		rec := f.post(t, "/valhalla/navigate", lineBody(track), f.token)
		if rec.Code != http.StatusOK || fake.Requests() != 1 {
			t.Errorf("status = %d after %d requests, want 200 after 1", rec.Code, fake.Requests())
		}
	})
}

func TestValhallaNavigateLanguage(t *testing.T) {
	f := newValhallaFixture(t)

	// trip is one matched piece that says its instructions are in language; an
	// empty language leaves the field out.
	trip := func(language string) map[string]any {
		out := traceTrip(traceLine(2, 0), traceManeuver{1, 0}, traceManeuver{4, 1})
		if language != "" {
			out["language"] = language
		}
		return out
	}
	// navigate posts body and returns the answer's fields.
	navigate := func(t *testing.T, body map[string]any) map[string]any {
		t.Helper()
		rec := f.post(t, "/valhalla/navigate", body, f.token)
		if rec.Code != http.StatusOK {
			t.Fatalf("status = %d, want 200: %s", rec.Code, rec.Body.String())
		}
		var got map[string]any
		if err := json.Unmarshal(rec.Body.Bytes(), &got); err != nil {
			t.Fatal(err)
		}
		return got
	}
	withLanguage := func(language any) map[string]any {
		body := traceBody()
		body["language"] = language
		return body
	}

	for _, language := range []string{"de-DE", "nb-NO", "de", "en-US-x-pirate"} {
		t.Run("passes on "+language, func(t *testing.T) {
			fake := newValhallaFake(t, respondWith(http.StatusOK, jsonString(t, map[string]any{"trip": trip(language)})))
			got := navigate(t, withLanguage(language))
			if sent := sentToValhalla(t, fake); sent["language"] != language {
				t.Errorf("valhalla received language %v, want %s", sent["language"], language)
			}
			if got["language"] != language {
				t.Errorf("language = %v, want %s", got["language"], language)
			}
		})
	}

	t.Run("answers the language Valhalla fell back to", func(t *testing.T) {
		fake := newValhallaFake(t, respondWith(http.StatusOK, jsonString(t, map[string]any{"trip": trip("en-US")})))
		got := navigate(t, withLanguage("xx-XX"))
		if sent := sentToValhalla(t, fake); sent["language"] != "xx-XX" {
			t.Errorf("valhalla received language %v, want xx-XX", sent["language"])
		}
		if got["language"] != "en-US" {
			t.Errorf("language = %v, want en-US", got["language"])
		}
	})

	t.Run("leaves the language out when Valhalla names none", func(t *testing.T) {
		newValhallaFake(t, respondWith(http.StatusOK, jsonString(t, map[string]any{"trip": trip("")})))
		if got, ok := navigate(t, withLanguage("de-DE"))["language"]; ok {
			t.Errorf("language = %v, want no language", got)
		}
	})

	unusable := map[string]any{
		"null":            nil,
		"a number":        5,
		"an object":       map[string]any{"tag": "de-DE"},
		"an empty string": "",
		"an underscore":   "de_DE",
		"a newline":       "de-DE\n",
		"a quote":         `de"DE`,
		"non-ASCII":       "dé-DE",
		"an overlong tag": "de" + strings.Repeat("-abcdefgh", 4),
	}
	for name, language := range unusable {
		t.Run("navigates without a language for "+name, func(t *testing.T) {
			fake := newValhallaFake(t, respondWith(http.StatusOK, jsonString(t, map[string]any{"trip": trip("en-US")})))
			got := navigate(t, withLanguage(language))
			if sent, ok := sentToValhalla(t, fake)["language"]; ok {
				t.Errorf("valhalla received language %v, want none", sent)
			}
			if got["language"] != "en-US" {
				t.Errorf("language = %v, want en-US", got["language"])
			}
		})
	}

	pieces := []struct{ name, first, second, want string }{
		{"the language all pieces share", "de-DE", "de-DE", "de-DE"},
		{"no language when the pieces differ", "de-DE", "en-US", ""},
		{"no language when a piece names none", "de-DE", "", ""},
	}
	for _, c := range pieces {
		t.Run("answers "+c.name, func(t *testing.T) {
			newValhallaFake(t, respondWith(http.StatusOK, jsonString(t, map[string]any{
				"trip":       trip(c.first),
				"alternates": []any{map[string]any{"trip": trip(c.second)}},
			})))
			got, _ := navigate(t, withLanguage("de-DE"))["language"].(string)
			if got != c.want {
				t.Errorf("language = %q, want %q", got, c.want)
			}
		})
	}

	t.Run("trace-route neither sends nor answers a language", func(t *testing.T) {
		for _, language := range []any{"de-DE", 5} {
			fake := newValhallaFake(t, respondWith(http.StatusOK, jsonString(t, map[string]any{"trip": trip("en-US")})))
			rec := f.post(t, "/valhalla/trace-route", withLanguage(language), f.token)
			if rec.Code != http.StatusOK || strings.Contains(rec.Body.String(), "language") {
				t.Errorf("status %d body %s, want 200 without a language", rec.Code, rec.Body.String())
			}
			if sent, ok := sentToValhalla(t, fake)["language"]; ok {
				t.Errorf("valhalla received language %v, want none", sent)
			}
		}
	})
}
