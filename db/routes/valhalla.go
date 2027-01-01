package routes

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"regexp"
	"strings"
	"time"

	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/router"

	"pocketbase/services/valhalla"
)

const (
	valhallaRouteBodyLimit = 256 << 10
	valhallaShapeBodyLimit = 2 << 20

	maxRouteLocations      = 20
	maxHeightShapePoints   = 20000
	maxCostingLength       = 32
	maxLanguageLength      = 35
	maxCostingOptionsBytes = 8 << 10
	maxUpstreamDetailBytes = 4 << 10
)

// costingPattern is the shape of a Valhalla costing model name. Operators may
// configure any model, so the names are not enumerated.
var costingPattern = regexp.MustCompile("^[a-z][a-z_]*$")

// languagePattern is the shape of a language tag such as de-DE. Which tags exist
// depends on the Valhalla release, so they are not enumerated.
var languagePattern = regexp.MustCompile("^[A-Za-z]{2,3}(-[A-Za-z0-9]{1,8})*$")

// valhallaError builds the error as a literal: PocketBase's own constructors
// sentence-case the message and replace the data, and clients match the exact
// message strings.
func valhallaError(status int, message string, data map[string]any) error {
	if data == nil {
		data = map[string]any{}
	}
	return &router.ApiError{Status: status, Message: message, Data: data}
}

// resolveValhalla returns the configured Valhalla base URL. An unset URL and a
// URL that cannot be used answer different messages so the operator knows which
// one to fix.
func resolveValhalla() (string, error) {
	base, err := valhalla.Resolve()
	switch {
	case err == nil:
		return base, nil
	case errors.Is(err, valhalla.ErrUnusableURL):
		return "", valhallaError(http.StatusBadRequest, "VALHALLA_URL invalid", nil)
	default:
		return "", valhallaError(http.StatusBadRequest, "VALHALLA_URL not set", nil)
	}
}

// upstreamFailed logs why a request to Valhalla failed, without its body, and
// answers 502.
func upstreamFailed(e *core.RequestEvent, path string, err error) error {
	e.App.Logger().Warn("valhalla request failed", "path", path, "error", err)
	return valhallaError(http.StatusBadGateway, "Valhalla request failed", nil)
}

func invalidParams(detail string) error {
	return valhallaError(http.StatusBadRequest, "invalid_params", map[string]any{"detail": detail})
}

// valhallaPoint holds pointers so a null or missing coordinate is refused
// instead of being read as 0.
type valhallaPoint struct {
	Lat *float64 `json:"lat"`
	Lon *float64 `json:"lon"`
}

// upstreamPoint is a validated point in the form Valhalla reads.
type upstreamPoint struct {
	Lat float64 `json:"lat"`
	Lon float64 `json:"lon"`
}

// upstreamPoints validates the points and returns them as plain coordinates. It
// reports false when the count is outside lo..hi or a point is incomplete or
// out of range.
func upstreamPoints(points []valhallaPoint, lo, hi int) ([]upstreamPoint, bool) {
	if len(points) < lo || len(points) > hi {
		return nil, false
	}
	out := make([]upstreamPoint, len(points))
	for i, p := range points {
		if p.Lat == nil || p.Lon == nil || *p.Lat < -90 || *p.Lat > 90 || *p.Lon < -180 || *p.Lon > 180 {
			return nil, false
		}
		out[i] = upstreamPoint{Lat: *p.Lat, Lon: *p.Lon}
	}
	return out, true
}

// decodeStrict reads the request body into dst. PocketBase's body binder
// ignores unknown fields; this refuses fields dst does not declare, at every
// level, and anything after the object.
func decodeStrict(e *core.RequestEvent, dst any) error {
	raw, err := io.ReadAll(e.Request.Body)
	if err != nil {
		return valhallaError(http.StatusRequestEntityTooLarge, "request_body_too_large", nil)
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	if err := dec.Decode(dst); err != nil {
		return invalidParams("invalid_body")
	}
	if _, err := dec.Token(); !errors.Is(err, io.EOF) {
		return invalidParams("invalid_body")
	}
	return nil
}

type valhallaRouteBody struct {
	Locations      []valhallaPoint `json:"locations"`
	Costing        string          `json:"costing"`
	CostingOptions json.RawMessage `json:"costing_options"`
	DirectionsType string          `json:"directions_type"`
}

type valhallaRouteRequest struct {
	Locations      []upstreamPoint            `json:"locations"`
	Costing        string                     `json:"costing"`
	CostingOptions map[string]json.RawMessage `json:"costing_options,omitempty"`
	DirectionsType string                     `json:"directions_type,omitempty"`
}

// routeCostingOptions checks the costing_options of a route request: absent,
// empty, or one object under the key of the costing in use. The object itself is
// Valhalla's to interpret and is forwarded as is.
func routeCostingOptions(raw json.RawMessage, costing string) (map[string]json.RawMessage, bool) {
	raw = bytes.TrimSpace(raw)
	if len(raw) == 0 || string(raw) == "null" {
		return nil, true
	}
	var options map[string]json.RawMessage
	if err := json.Unmarshal(raw, &options); err != nil || len(options) > 1 {
		return nil, false
	}
	for key, value := range options {
		value = bytes.TrimSpace(value)
		if key != costing || len(value) == 0 || value[0] != '{' || len(value) > maxCostingOptionsBytes {
			return nil, false
		}
	}
	return options, true
}

// ValhallaRoute handles POST /valhalla/route. It accepts a fixed set of fields,
// builds the Valhalla request itself and answers Valhalla's body unchanged.
func ValhallaRoute(e *core.RequestEvent) error {
	base, err := resolveValhalla()
	if err != nil {
		return err
	}

	var body valhallaRouteBody
	if err := decodeStrict(e, &body); err != nil {
		return err
	}
	locations, ok := upstreamPoints(body.Locations, 2, maxRouteLocations)
	if !ok {
		return invalidParams("locations")
	}
	if len(body.Costing) > maxCostingLength || !costingPattern.MatchString(body.Costing) {
		return invalidParams("costing")
	}
	options, ok := routeCostingOptions(body.CostingOptions, body.Costing)
	if !ok {
		return invalidParams("costing_options")
	}
	switch body.DirectionsType {
	case "", "none", "maneuvers", "instructions":
	default:
		return invalidParams("directions_type")
	}

	upstream, err := json.Marshal(valhallaRouteRequest{
		Locations:      locations,
		Costing:        body.Costing,
		CostingOptions: options,
		DirectionsType: body.DirectionsType,
	})
	if err != nil {
		return valhallaError(http.StatusInternalServerError, "internal_error", nil)
	}
	status, raw, err := valhalla.Post(e.Request.Context(), base, "/route", upstream)
	return answerUpstream(e, "/route", status, raw, err)
}

type valhallaHeightBody struct {
	EncodedPolyline *string         `json:"encoded_polyline"`
	Shape           []valhallaPoint `json:"shape"`
}

// valhallaHeightRequest carries only the field that was sent.
type valhallaHeightRequest struct {
	EncodedPolyline string          `json:"encoded_polyline,omitempty"`
	Shape           []upstreamPoint `json:"shape,omitempty"`
}

// validPolyline reports whether s is a non-empty string of polyline characters.
func validPolyline(s string) bool {
	if s == "" {
		return false
	}
	for i := 0; i < len(s); i++ {
		if s[i] < 63 || s[i] > 126 {
			return false
		}
	}
	return true
}

// ValhallaHeight handles POST /valhalla/height. The body holds either an
// encoded polyline or a list of points.
func ValhallaHeight(e *core.RequestEvent) error {
	base, err := resolveValhalla()
	if err != nil {
		return err
	}

	var body valhallaHeightBody
	if err := decodeStrict(e, &body); err != nil {
		return err
	}
	if (body.EncodedPolyline == nil) == (body.Shape == nil) {
		return invalidParams("invalid_body")
	}
	var request valhallaHeightRequest
	if body.EncodedPolyline != nil {
		if !validPolyline(*body.EncodedPolyline) {
			return invalidParams("encoded_polyline")
		}
		request.EncodedPolyline = *body.EncodedPolyline
	} else {
		shape, ok := upstreamPoints(body.Shape, 1, maxHeightShapePoints)
		if !ok {
			return invalidParams("shape")
		}
		request.Shape = shape
	}

	upstream, err := json.Marshal(request)
	if err != nil {
		return valhallaError(http.StatusInternalServerError, "internal_error", nil)
	}
	status, raw, err := valhalla.Post(e.Request.Context(), base, "/height", upstream)
	return answerUpstream(e, "/height", status, raw, err)
}

// upstreamErrorData is the data of a valhalla_error: Valhalla's own error text,
// cut to a fixed length, and the status it answered with.
func upstreamErrorData(status int, raw []byte) map[string]any {
	if len(raw) > maxUpstreamDetailBytes {
		raw = raw[:maxUpstreamDetailBytes]
	}
	return map[string]any{
		"detail":          strings.ToValidUTF8(string(raw), ""),
		"upstream_status": status,
	}
}

// answerUpstream turns Valhalla's answer into the response. A 2xx JSON body is
// passed through byte for byte. 401 and 403 from Valhalla become 502 so that a
// credential problem between db and Valhalla never reads as the caller's own
// session ending.
func answerUpstream(e *core.RequestEvent, path string, status int, raw []byte, err error) error {
	if err != nil {
		return upstreamFailed(e, path, err)
	}
	if status < 200 || status > 299 {
		answered := status
		if status < 400 || status > 599 || status == http.StatusUnauthorized || status == http.StatusForbidden {
			answered = http.StatusBadGateway
		}
		return valhallaError(answered, "valhalla_error", upstreamErrorData(status, raw))
	}
	if !json.Valid(raw) {
		return valhallaError(http.StatusBadGateway, "valhalla_error", map[string]any{"detail": "unexpected response shape"})
	}
	return e.Blob(http.StatusOK, "application/json", raw)
}

const (
	maxTraceShapePoints = 500
	// maxTraceSections bounds how many map matches one trace-route request may add
	// when its track is matched in sections.
	maxTraceSections = 6
	// traceSectionsTimeout bounds those map matches together.
	traceSectionsTimeout = 30 * time.Second
)

// valhallaTraceBody is the body of the navigate and trace-route routes. Unknown
// fields are ignored. Only navigate uses the language.
type valhallaTraceBody struct {
	Shape    []valhallaPoint `json:"shape"`
	Costing  *string         `json:"costing"`
	Language json.RawMessage `json:"language"`
}

// valhallaTraceRequest is the map-match request sent to Valhalla.
type valhallaTraceRequest struct {
	Shape          []upstreamPoint `json:"shape"`
	Costing        string          `json:"costing"`
	DirectionsType string          `json:"directions_type,omitempty"`
	Language       string          `json:"language,omitempty"`
	ShapeMatch     string          `json:"shape_match"`
	CostingOptions map[string]any  `json:"costing_options,omitempty"`
}

func unexpectedShape() error {
	return valhallaError(http.StatusBadGateway, "valhalla_error", map[string]any{"detail": "unexpected response shape"})
}

// traceLanguage returns the language tag of a map-match request, or an empty
// string when it is absent or not a tag. A bad tag is dropped instead of refused:
// Valhalla then answers in its default language, as it does for a tag it does not
// know, and navigation still starts.
func traceLanguage(raw json.RawMessage) string {
	var language string
	if err := json.Unmarshal(raw, &language); err != nil || len(language) > maxLanguageLength || !languagePattern.MatchString(language) {
		return ""
	}
	return language
}

// decodeTraceBody reads and validates the body of a map-match route. An absent
// or null costing means pedestrian.
func decodeTraceBody(e *core.RequestEvent) (shape []upstreamPoint, costing, language string, err error) {
	raw, err := io.ReadAll(e.Request.Body)
	if err != nil {
		return nil, "", "", valhallaError(http.StatusRequestEntityTooLarge, "request_body_too_large", nil)
	}
	var body valhallaTraceBody
	if err := json.Unmarshal(raw, &body); err != nil {
		return nil, "", "", invalidParams("invalid_body")
	}
	if len(body.Shape) < 2 {
		return nil, "", "", invalidParams("at_least_two_shape_points")
	}
	shape, ok := upstreamPoints(body.Shape, 2, maxTraceShapePoints)
	if !ok {
		return nil, "", "", invalidParams("shape")
	}
	costing = "pedestrian"
	if body.Costing != nil {
		costing = *body.Costing
	}
	if costing != "pedestrian" && costing != "bicycle" {
		return nil, "", "", invalidParams("costing")
	}
	return shape, costing, traceLanguage(body.Language), nil
}

// decodeTraceRequest returns the Valhalla to ask and the validated body of a
// map-match route.
func decodeTraceRequest(e *core.RequestEvent) (base string, shape []upstreamPoint, costing, language string, err error) {
	base, err = resolveValhalla()
	if err != nil {
		return "", nil, "", "", err
	}
	shape, costing, language, err = decodeTraceBody(e)
	return base, shape, costing, language, err
}

// traceRouteUpstream map-matches the shape on Valhalla and returns the legs of
// every matched piece and the language of their instructions. Any Valhalla
// failure, including a non-2xx answer whatever its status, answers 502 so that
// the caller's own request is never reported as the faulty one.
func traceRouteUpstream(ctx context.Context, e *core.RequestEvent, base string, shape []upstreamPoint, costing, language string, withInstructions bool) ([][]any, string, error) {
	request := valhallaTraceRequest{
		Shape:          shape,
		Costing:        costing,
		ShapeMatch:     "map_snap",
		CostingOptions: valhalla.TraceCostingOptions(costing),
		Language:       language,
	}
	if withInstructions {
		request.DirectionsType = "instructions"
	}
	upstream, err := json.Marshal(request)
	if err != nil {
		return nil, "", valhallaError(http.StatusInternalServerError, "internal_error", nil)
	}

	status, raw, err := valhalla.Post(ctx, base, "/trace_route", upstream)
	if err != nil {
		return nil, "", upstreamFailed(e, "/trace_route", err)
	}
	if status < 200 || status > 299 {
		return nil, "", valhallaError(http.StatusBadGateway, "valhalla_error", upstreamErrorData(status, raw))
	}
	var data any
	if err := json.Unmarshal(raw, &data); err != nil {
		return nil, "", unexpectedShape()
	}
	trips := valhalla.TraceRouteTrips(data)
	if len(trips) == 0 {
		return nil, "", unexpectedShape()
	}
	return trips, valhalla.TraceRouteLanguage(data), nil
}

func partialMatch() error {
	return valhallaError(http.StatusBadGateway, "valhalla_error", map[string]any{"detail": "partial_match"})
}

// matchSections map-matches a track that did not match in one piece section by
// section, cut at its turnarounds: Valhalla does not turn around in the middle
// of a way, so a track that does breaks there. It answers partial_match unless
// every section matches in one piece and the sections join up along the track.
func matchSections(e *core.RequestEvent, base string, shape []upstreamPoint, costing string) ([]valhalla.ShapePoint, error) {
	track := make([]valhalla.ShapePoint, len(shape))
	for i, p := range shape {
		track[i] = valhalla.ShapePoint(p)
	}
	sections := valhalla.SplitAtTurnarounds(track)
	if len(sections) < 2 || len(sections) > maxTraceSections {
		return nil, partialMatch()
	}

	ctx, cancel := context.WithTimeout(e.Request.Context(), traceSectionsTimeout)
	defer cancel()
	matched := make([][]valhalla.ShapePoint, 0, len(sections))
	start := 0
	for _, section := range sections {
		trips, _, err := traceRouteUpstream(ctx, e, base, shape[start:start+len(section)], costing, "", false)
		if err != nil {
			return nil, err
		}
		if len(trips) > 1 {
			return nil, partialMatch()
		}
		points, err := valhalla.TraceRouteShape(trips[0])
		if err != nil {
			return nil, unexpectedShape()
		}
		matched = append(matched, points)
		start += len(section) - 1
	}

	joined, ok := valhalla.JoinSections(sections, matched)
	if !ok {
		return nil, partialMatch()
	}
	return joined, nil
}

// ValhallaNavigate handles POST /valhalla/navigate. It answers the maneuvers and
// the shape of the map-matched trail, stitched across every matched piece.
func ValhallaNavigate(e *core.RequestEvent) error {
	base, shape, costing, language, err := decodeTraceRequest(e)
	if err != nil {
		return err
	}
	trips, language, err := traceRouteUpstream(e.Request.Context(), e, base, shape, costing, language, true)
	if err != nil {
		return err
	}
	response, err := valhalla.StitchNavigateTrips(trips)
	if err != nil {
		return unexpectedShape()
	}
	response.Language = language
	return e.JSON(http.StatusOK, response)
}

// ValhallaTraceRoute handles POST /valhalla/trace-route. It answers the shape of
// the map-matched trail when the whole trace matched. More than one piece means
// the match broke somewhere: the first piece alone drops the rest of the track,
// and joining the pieces bridges each gap with a straight line, and either would
// be saved as the track. A break at a turnaround is repaired by matchSections;
// any other break (a path missing from OSM) is refused, which keeps the
// recording, since the app falls back to it on any error.
func ValhallaTraceRoute(e *core.RequestEvent) error {
	base, track, costing, _, err := decodeTraceRequest(e)
	if err != nil {
		return err
	}
	trips, _, err := traceRouteUpstream(e.Request.Context(), e, base, track, costing, "", false)
	if err != nil {
		return err
	}
	var shape []valhalla.ShapePoint
	if len(trips) > 1 {
		if shape, err = matchSections(e, base, track, costing); err != nil {
			return err
		}
	} else if shape, err = valhalla.TraceRouteShape(trips[0]); err != nil {
		return unexpectedShape()
	}
	return e.JSON(http.StatusOK, map[string]any{"shape": shape})
}

// RegisterValhalla registers the routing routes for logged-in users only. db is
// the only service that talks to Valhalla; web forwards to these routes.
func RegisterValhalla(r *router.Router[*core.RequestEvent]) {
	r.POST("/valhalla/route", ValhallaRoute).Bind(apis.BodyLimit(valhallaRouteBodyLimit), apis.RequireAuth())
	r.POST("/valhalla/height", ValhallaHeight).Bind(apis.BodyLimit(valhallaShapeBodyLimit), apis.RequireAuth())
	r.POST("/valhalla/navigate", ValhallaNavigate).Bind(apis.BodyLimit(valhallaShapeBodyLimit), apis.RequireAuth())
	r.POST("/valhalla/trace-route", ValhallaTraceRoute).Bind(apis.BodyLimit(valhallaShapeBodyLimit), apis.RequireAuth())
}
