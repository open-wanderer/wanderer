package valhalla

import (
	"errors"

	"github.com/twpayne/go-polyline"
)

// ErrUnexpectedShape means a Valhalla answer did not have the structure the
// caller needs.
var ErrUnexpectedShape = errors.New("valhalla: unexpected response shape")

// destinationManeuver reports whether t is one of Valhalla's maneuver types
// kDestination, kDestinationRight and kDestinationLeft.
func destinationManeuver(t int) bool {
	return t == 4 || t == 5 || t == 6
}

// decodePolyline6 decodes a precision-6 polyline into [lat, lon] pairs. The
// deltas are summed as integers and each sum is divided once, so every
// coordinate is the nearest float to the encoded integer. The codec's own
// coordinate decoder adds floats instead, which drifts in the last digits.
func decodePolyline6(s string) ([][2]float64, error) {
	buf := []byte(s)
	var lat, lon int
	out := make([][2]float64, 0, len(buf)/4)
	for len(buf) > 0 {
		dLat, rest, err := polyline.DecodeInt(buf)
		if err != nil {
			return nil, err
		}
		dLon, rest, err := polyline.DecodeInt(rest)
		if err != nil {
			return nil, err
		}
		buf = rest
		lat += dLat
		lon += dLon
		out = append(out, [2]float64{float64(lat) / 1e6, float64(lon) / 1e6})
	}
	return out, nil
}

// tripLegs returns the legs of a trip object, or false when v is not an object
// with a legs array.
func tripLegs(v any) ([]any, bool) {
	trip, ok := v.(map[string]any)
	if !ok {
		return nil, false
	}
	legs, ok := trip["legs"].([]any)
	return legs, ok
}

// TraceRouteTrips collects the legs of every matched piece of a trace_route
// answer. When the map match has a discontinuity, Valhalla returns the first
// continuous piece in trip and every later piece, in trace order, in alternates.
// No topk is sent, so the alternates are pieces of one match, not alternative
// matchings; reading only trip would end the route where the first piece ends.
//
// The answer is walked as untyped JSON so that a malformed alternate is skipped
// instead of failing the whole document. It returns nothing when trip has no
// legs array.
func TraceRouteTrips(data any) [][]any {
	root, _ := data.(map[string]any)
	legs, ok := tripLegs(root["trip"])
	if !ok {
		return nil
	}
	trips := [][]any{legs}
	alternates, _ := root["alternates"].([]any)
	for _, a := range alternates {
		alt, _ := a.(map[string]any)
		if legs, ok := tripLegs(alt["trip"]); ok {
			trips = append(trips, legs)
		}
	}
	return trips
}

// TraceRouteLanguage returns the language Valhalla wrote the instructions of a
// trace_route answer in, which is its default when it does not know the requested
// one. It returns an empty string when the pieces that TraceRouteTrips collects do
// not all name the same language.
func TraceRouteLanguage(data any) string {
	root, _ := data.(map[string]any)
	trip, _ := root["trip"].(map[string]any)
	language, _ := trip["language"].(string)
	alternates, _ := root["alternates"].([]any)
	for _, a := range alternates {
		alt, _ := a.(map[string]any)
		if _, ok := tripLegs(alt["trip"]); !ok {
			continue
		}
		if other, _ := alt["trip"].(map[string]any)["language"].(string); other != language {
			return ""
		}
	}
	return language
}

// NavigateManeuver is one turn instruction with its position in the stitched
// shape.
type NavigateManeuver struct {
	Instruction     string  `json:"instruction"`
	Length          float64 `json:"length"`
	BeginShapeIndex int     `json:"begin_shape_index"`
	Bearing         float64 `json:"bearing"`
	Type            int     `json:"type"`
}

// NavigateResponse is the navigation answer: maneuvers and the shape as
// [lat, lon] pairs. Both lists are never null. Language is the language of the
// instructions, left out when Valhalla does not name it.
type NavigateResponse struct {
	Maneuvers []NavigateManeuver `json:"maneuvers"`
	Shape     [][2]float64       `json:"shape"`
	Language  string             `json:"language,omitempty"`
}

// number reads a JSON number.
func number(v any) (float64, bool) {
	f, ok := v.(float64)
	return f, ok
}

// numberOr returns the first of the keys that holds a number, else fallback. A
// JSON null counts as absent.
func numberOr(m map[string]any, fallback float64, keys ...string) float64 {
	for _, key := range keys {
		if f, ok := number(m[key]); ok {
			return f
		}
	}
	return fallback
}

// legPoints decodes the shape of a leg.
func legPoints(leg any) (map[string]any, [][2]float64, error) {
	m, ok := leg.(map[string]any)
	if !ok {
		return nil, nil, ErrUnexpectedShape
	}
	encoded, ok := m["shape"].(string)
	if !ok {
		return nil, nil, ErrUnexpectedShape
	}
	points, err := decodePolyline6(encoded)
	if err != nil {
		return nil, nil, ErrUnexpectedShape
	}
	return m, points, nil
}

// StitchNavigateTrips concatenates the shape and maneuvers of every piece in
// trace order. Only the last maneuver of the whole list may be a destination, so
// the final maneuver is the real end of the trail rather than the end of a
// piece. Start maneuvers of later pieces are kept, and a gap between pieces
// stays one straight segment of the shape.
func StitchNavigateTrips(trips [][]any) (NavigateResponse, error) {
	shape := make([][2]float64, 0)
	maneuvers := make([]NavigateManeuver, 0)

	for _, legs := range trips {
		for _, leg := range legs {
			m, points, err := legPoints(leg)
			if err != nil {
				return NavigateResponse{}, err
			}
			offset := len(shape)
			shape = append(shape, points...)

			list, _ := m["maneuvers"].([]any)
			for _, item := range list {
				mm, ok := item.(map[string]any)
				if !ok {
					return NavigateResponse{}, ErrUnexpectedShape
				}
				instruction, _ := mm["instruction"].(string)
				maneuvers = append(maneuvers, NavigateManeuver{
					Instruction:     instruction,
					Length:          numberOr(mm, 0, "length"),
					BeginShapeIndex: offset + int(numberOr(mm, 0, "begin_shape_index")),
					Bearing:         numberOr(mm, 0, "bearing_after", "bearing_before"),
					Type:            int(numberOr(mm, 0, "type")),
				})
			}
		}
	}

	last := len(maneuvers) - 1
	kept := make([]NavigateManeuver, 0, len(maneuvers))
	for i, m := range maneuvers {
		if i == last || !destinationManeuver(m.Type) {
			kept = append(kept, m)
		}
	}
	return NavigateResponse{Maneuvers: kept, Shape: shape}, nil
}

// ShapePoint is one point of a snapped trace.
type ShapePoint struct {
	Lat float64 `json:"lat"`
	Lon float64 `json:"lon"`
}

// TraceRouteShape flattens the legs of one trip into the points of its shape.
func TraceRouteShape(legs []any) ([]ShapePoint, error) {
	shape := make([]ShapePoint, 0)
	for _, leg := range legs {
		_, points, err := legPoints(leg)
		if err != nil {
			return nil, err
		}
		for _, p := range points {
			shape = append(shape, ShapePoint{Lat: p[0], Lon: p[1]})
		}
	}
	return shape, nil
}

// TraceCostingOptions returns the costing options sent with a map match.
// Valhalla's default pedestrian max_hiking_difficulty is 1, so trail edges rated
// sac_scale 2 and up get no match candidates and the trace splits into pieces; 6
// matches the route editor's default. Other costings need no options.
func TraceCostingOptions(costing string) map[string]any {
	if costing == "pedestrian" {
		return map[string]any{"pedestrian": map[string]any{"max_hiking_difficulty": 6}}
	}
	return nil
}
