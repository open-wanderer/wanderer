package valhalla

import (
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"reflect"
	"testing"

	"github.com/twpayne/go-polyline"
)

type coord = [2]float64

// line builds count points of a slow climb, start steps from the origin.
func line(count, start int) []coord {
	points := make([]coord, count)
	for i := range points {
		points[i] = coord{47 + float64(start+i)*0.001, 11 + float64(start+i)*0.0005}
	}
	return points
}

func encode(points []coord) string {
	flat := make([][]float64, len(points))
	for i, p := range points {
		flat[i] = []float64{p[0], p[1]}
	}
	return string(polyline.Codec{Dim: 2, Scale: 1e6}.EncodeCoords(nil, flat))
}

func sameCoords(got, want []coord) bool {
	if len(got) != len(want) {
		return false
	}
	for i := range want {
		for j := range want[i] {
			if math.Abs(got[i][j]-want[i][j]) > 1e-9 {
				return false
			}
		}
	}
	return true
}

type maneuverSpec struct {
	typ    any
	begin  int
	before any
	after  any
}

// legJSON is a leg of the shape of line holding the maneuvers.
func legJSON(points []coord, maneuvers ...maneuverSpec) map[string]any {
	list := make([]any, 0, len(maneuvers))
	for _, m := range maneuvers {
		item := map[string]any{
			"instruction":       fmt.Sprintf("m%v", m.typ),
			"length":            1,
			"begin_shape_index": m.begin,
		}
		if m.typ != nil {
			item["type"] = m.typ
		}
		if m.before != nil {
			item["bearing_before"] = m.before
		}
		if m.after != nil {
			item["bearing_after"] = m.after
		}
		list = append(list, item)
	}
	return map[string]any{"shape": encode(points), "maneuvers": list}
}

// parse round-trips v through JSON so it has the shape of a decoded Valhalla
// answer.
func parse(t *testing.T, v any) any {
	t.Helper()
	raw, err := json.Marshal(v)
	if err != nil {
		t.Fatal(err)
	}
	var out any
	if err := json.Unmarshal(raw, &out); err != nil {
		t.Fatal(err)
	}
	return out
}

func parseText(t *testing.T, text string) any {
	t.Helper()
	var out any
	if err := json.Unmarshal([]byte(text), &out); err != nil {
		t.Fatal(err)
	}
	return out
}

func TestTraceRouteTrips(t *testing.T) {
	trip := func(n int) map[string]any {
		return map[string]any{"legs": []any{legJSON(line(2, n))}}
	}
	a, b, c := trip(0), trip(1), trip(2)
	legsOf := func(trips ...map[string]any) [][]any {
		out := make([][]any, len(trips))
		for i, tr := range trips {
			out[i] = parse(t, tr).(map[string]any)["legs"].([]any)
		}
		return out
	}

	cases := []struct {
		name string
		data any
		want [][]any
	}{
		{"returns only the trip when there are no alternates",
			parse(t, map[string]any{"trip": a}), legsOf(a)},
		{"returns the trip followed by the alternates in order",
			parse(t, map[string]any{"trip": a, "alternates": []any{map[string]any{"trip": b}, map[string]any{"trip": c}}}),
			legsOf(a, b, c)},
		{"skips alternates without a legs array",
			parseText(t, fmt.Sprintf(`{"trip":%s,"alternates":[{},{"trip":{}},{"trip":{"legs":"x"}},null,{"trip":%s}]}`,
				jsonOf(t, a), jsonOf(t, b))),
			legsOf(a, b)},
		{"ignores a non-array alternates",
			parse(t, map[string]any{"trip": a, "alternates": map[string]any{"trip": b}}), legsOf(a)},
		{"returns nothing when trip is missing, even with alternates",
			parse(t, map[string]any{"alternates": []any{map[string]any{"trip": b}}}), nil},
		{"returns nothing when trip.legs is missing, even with alternates",
			parse(t, map[string]any{"trip": map[string]any{}, "alternates": []any{map[string]any{"trip": b}}}), nil},
		{"returns nothing when trip is not an object",
			parseText(t, `{"trip":"x","alternates":[]}`), nil},
		{"returns nothing for null", parseText(t, `null`), nil},
		{"returns nothing for an empty object", parseText(t, `{}`), nil},
		{"returns nothing for a nil value", nil, nil},
		{"counts a trip with an empty legs array",
			parseText(t, `{"trip":{"legs":[]}}`), [][]any{{}}},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			got := TraceRouteTrips(c.data)
			if len(got) == 0 && len(c.want) == 0 {
				return
			}
			if !reflect.DeepEqual(got, c.want) {
				t.Errorf("TraceRouteTrips = %v, want %v", got, c.want)
			}
		})
	}
}

func jsonOf(t *testing.T, v any) string {
	t.Helper()
	raw, err := json.Marshal(v)
	if err != nil {
		t.Fatal(err)
	}
	return string(raw)
}

func TestStitchNavigateTrips(t *testing.T) {
	// trips builds the input of StitchNavigateTrips: one slice of legs per piece.
	trips := func(pieces ...[]map[string]any) [][]any {
		out := make([][]any, len(pieces))
		for i, legs := range pieces {
			out[i] = parse(t, legs).([]any)
		}
		return out
	}
	types := func(r NavigateResponse) []int {
		out := []int{}
		for _, m := range r.Maneuvers {
			out = append(out, m.Type)
		}
		return out
	}
	begins := func(r NavigateResponse) []int {
		out := []int{}
		for _, m := range r.Maneuvers {
			out = append(out, m.BeginShapeIndex)
		}
		return out
	}
	bearings := func(r NavigateResponse) []float64 {
		out := []float64{}
		for _, m := range r.Maneuvers {
			out = append(out, m.Bearing)
		}
		return out
	}

	t.Run("maps a single piece one to one", func(t *testing.T) {
		points := line(3, 0)
		got, err := StitchNavigateTrips(trips([]map[string]any{
			legJSON(points,
				maneuverSpec{typ: 1, begin: 0, before: 10, after: 20},
				maneuverSpec{typ: 15, begin: 1, before: 30},
				maneuverSpec{typ: 4, begin: 2}),
		}))
		if err != nil {
			t.Fatal(err)
		}
		if !sameCoords(got.Shape, points) {
			t.Errorf("shape = %v, want %v", got.Shape, points)
		}
		if want := []int{0, 1, 2}; !reflect.DeepEqual(begins(got), want) {
			t.Errorf("begin indexes = %v, want %v", begins(got), want)
		}
		if want := []float64{20, 30, 0}; !reflect.DeepEqual(bearings(got), want) {
			t.Errorf("bearings = %v, want %v", bearings(got), want)
		}
		if want := []int{1, 15, 4}; !reflect.DeepEqual(types(got), want) {
			t.Errorf("types = %v, want %v", types(got), want)
		}
		if want := (NavigateManeuver{Instruction: "m1", Length: 1, BeginShapeIndex: 0, Bearing: 20, Type: 1}); got.Maneuvers[0] != want {
			t.Errorf("first maneuver = %+v, want %+v", got.Maneuvers[0], want)
		}
	})

	t.Run("falls back to type 0 when a maneuver has no type", func(t *testing.T) {
		got, err := StitchNavigateTrips(trips([]map[string]any{legJSON(line(2, 0), maneuverSpec{begin: 0})}))
		if err != nil {
			t.Fatal(err)
		}
		if got.Maneuvers[0].Type != 0 {
			t.Errorf("type = %d, want 0", got.Maneuvers[0].Type)
		}
	})

	t.Run("concatenates pieces in trace order and keeps only the final destination", func(t *testing.T) {
		pieces := [][]coord{line(3, 0), line(2, 10), line(2, 20)}
		got, err := StitchNavigateTrips(trips(
			[]map[string]any{legJSON(pieces[0], maneuverSpec{typ: 1, begin: 0}, maneuverSpec{typ: 4, begin: 2})},
			[]map[string]any{legJSON(pieces[1], maneuverSpec{typ: 2, begin: 0}, maneuverSpec{typ: 5, begin: 1})},
			[]map[string]any{legJSON(pieces[2], maneuverSpec{typ: 3, begin: 0}, maneuverSpec{typ: 6, begin: 1})},
		))
		if err != nil {
			t.Fatal(err)
		}
		var want []coord
		for _, p := range pieces {
			want = append(want, p...)
		}
		if len(got.Shape) != 7 || !sameCoords(got.Shape, want) {
			t.Errorf("shape = %v, want %v", got.Shape, want)
		}
		if w := []int{1, 2, 3, 6}; !reflect.DeepEqual(types(got), w) {
			t.Errorf("types = %v, want %v", types(got), w)
		}
		if w := []int{0, 3, 5, 6}; !reflect.DeepEqual(begins(got), w) {
			t.Errorf("begin indexes = %v, want %v", begins(got), w)
		}
	})

	t.Run("offsets the second leg of a piece by the first leg point count", func(t *testing.T) {
		first, second := line(3, 0), line(2, 10)
		got, err := StitchNavigateTrips(trips([]map[string]any{
			legJSON(first, maneuverSpec{typ: 1, begin: 0}, maneuverSpec{typ: 15, begin: 2}),
			legJSON(second, maneuverSpec{typ: 15, begin: 0}, maneuverSpec{typ: 4, begin: 1}),
		}))
		if err != nil {
			t.Fatal(err)
		}
		if !sameCoords(got.Shape, append(append([]coord{}, first...), second...)) {
			t.Errorf("shape = %v", got.Shape)
		}
		if w := []int{0, 2, 3, 4}; !reflect.DeepEqual(begins(got), w) {
			t.Errorf("begin indexes = %v, want %v", begins(got), w)
		}
	})

	t.Run("falls back to bearing_before when bearing_after is null", func(t *testing.T) {
		leg := legJSON(line(2, 0), maneuverSpec{typ: 1, begin: 0, before: 33})
		leg["maneuvers"].([]any)[0].(map[string]any)["bearing_after"] = nil
		got, err := StitchNavigateTrips(trips([]map[string]any{leg}))
		if err != nil {
			t.Fatal(err)
		}
		if got.Maneuvers[0].Bearing != 33 {
			t.Errorf("bearing = %v, want 33", got.Maneuvers[0].Bearing)
		}
	})

	t.Run("a leg without maneuvers adds points only", func(t *testing.T) {
		first, second := line(2, 0), line(2, 10)
		bare := map[string]any{"shape": encode(second)}
		got, err := StitchNavigateTrips(trips([]map[string]any{
			legJSON(first, maneuverSpec{typ: 1, begin: 0}, maneuverSpec{typ: 15, begin: 1}),
			bare,
		}))
		if err != nil {
			t.Fatal(err)
		}
		if len(got.Shape) != 4 || len(got.Maneuvers) != 2 {
			t.Errorf("shape %d points and %d maneuvers, want 4 and 2", len(got.Shape), len(got.Maneuvers))
		}
	})

	t.Run("a leg whose shape is a number is an unexpected shape", func(t *testing.T) {
		_, err := StitchNavigateTrips(trips([]map[string]any{{"shape": 12, "maneuvers": []any{}}}))
		if !errors.Is(err, ErrUnexpectedShape) {
			t.Errorf("err = %v, want ErrUnexpectedShape", err)
		}
	})

	t.Run("a leg that is not an object is an unexpected shape", func(t *testing.T) {
		_, err := StitchNavigateTrips([][]any{{"x"}})
		if !errors.Is(err, ErrUnexpectedShape) {
			t.Errorf("err = %v, want ErrUnexpectedShape", err)
		}
	})

	t.Run("a truncated shape is an unexpected shape", func(t *testing.T) {
		_, err := StitchNavigateTrips(trips([]map[string]any{{"shape": encode(line(2, 0))[:5]}}))
		if !errors.Is(err, ErrUnexpectedShape) {
			t.Errorf("err = %v, want ErrUnexpectedShape", err)
		}
	})

	t.Run("a maneuver that is not an object is an unexpected shape", func(t *testing.T) {
		_, err := StitchNavigateTrips(trips([]map[string]any{{"shape": encode(line(2, 0)), "maneuvers": []any{nil}}}))
		if !errors.Is(err, ErrUnexpectedShape) {
			t.Errorf("err = %v, want ErrUnexpectedShape", err)
		}
	})

	t.Run("no maneuvers at all marshals as an empty list", func(t *testing.T) {
		got, err := StitchNavigateTrips(trips([]map[string]any{{"shape": encode(line(2, 0))}}))
		if err != nil {
			t.Fatal(err)
		}
		raw, _ := json.Marshal(got)
		if !reflect.DeepEqual(parseText(t, string(raw)).(map[string]any)["maneuvers"], []any{}) {
			t.Errorf("marshalled = %s, want \"maneuvers\":[]", raw)
		}
	})

	t.Run("no trips marshals as empty lists", func(t *testing.T) {
		got, err := StitchNavigateTrips(nil)
		if err != nil {
			t.Fatal(err)
		}
		raw, _ := json.Marshal(got)
		if string(raw) != `{"maneuvers":[],"shape":[]}` {
			t.Errorf("marshalled = %s, want empty lists", raw)
		}
	})
}

func TestDecodePolyline6(t *testing.T) {
	t.Run("decodes exactly the nearest float of each integer", func(t *testing.T) {
		got, err := decodePolyline6("_p~iF~ps|U_ulLnnqC_mqNvxq`@")
		if err != nil {
			t.Fatal(err)
		}
		want := [][2]float64{{3.85, -12.02}, {4.07, -12.095}, {4.3252, -12.6453}}
		if !reflect.DeepEqual(got, want) {
			t.Errorf("decoded = %v, want %v", got, want)
		}
	})

	t.Run("round-trips an encoded line", func(t *testing.T) {
		points := line(2, 0)
		got, err := decodePolyline6(encode(points))
		if err != nil {
			t.Fatal(err)
		}
		if !sameCoords(got, points) {
			t.Errorf("decoded = %v, want %v", got, points)
		}
	})

	t.Run("a long line equals the integer arithmetic", func(t *testing.T) {
		points := line(500, 0)
		got, err := decodePolyline6(encode(points))
		if err != nil {
			t.Fatal(err)
		}
		for i, p := range points {
			want := coord{math.Round(p[0]*1e6) / 1e6, math.Round(p[1]*1e6) / 1e6}
			if got[i] != want {
				t.Fatalf("point %d = %v, want %v", i, got[i], want)
			}
		}
	})

	t.Run("a truncated string is an error", func(t *testing.T) {
		if _, err := decodePolyline6(encode(line(2, 0))[:5]); err == nil {
			t.Error("err = nil, want an error")
		}
	})

	t.Run("an odd number of components is an error", func(t *testing.T) {
		if _, err := decodePolyline6("_p~iF"); err == nil {
			t.Error("err = nil, want an error")
		}
	})

	t.Run("an empty string is an empty list", func(t *testing.T) {
		got, err := decodePolyline6("")
		if err != nil || got == nil || len(got) != 0 {
			t.Errorf("got %v, %v, want an empty non-nil list", got, err)
		}
	})
}

func TestTraceCostingOptions(t *testing.T) {
	t.Run("pedestrian allows hiking trails up to difficulty 6", func(t *testing.T) {
		want := map[string]any{"pedestrian": map[string]any{"max_hiking_difficulty": 6}}
		if got := TraceCostingOptions("pedestrian"); !reflect.DeepEqual(got, want) {
			t.Errorf("options = %v, want %v", got, want)
		}
	})
	t.Run("bicycle has none", func(t *testing.T) {
		if got := TraceCostingOptions("bicycle"); got != nil {
			t.Errorf("options = %v, want nil", got)
		}
	})
}

func TestTraceRouteShape(t *testing.T) {
	t.Run("flattens the legs of one trip in order", func(t *testing.T) {
		first, second := line(3, 0), line(2, 10)
		legs := parse(t, []any{legJSON(first), legJSON(second)}).([]any)

		got, err := TraceRouteShape(legs)
		if err != nil {
			t.Fatal(err)
		}
		want := append(append([]coord{}, first...), second...)
		if len(got) != len(want) {
			t.Fatalf("shape has %d points, want %d", len(got), len(want))
		}
		for i, p := range got {
			if math.Abs(p.Lat-want[i][0]) > 1e-9 || math.Abs(p.Lon-want[i][1]) > 1e-9 {
				t.Errorf("point %d = %+v, want %v", i, p, want[i])
			}
		}
	})

	t.Run("no legs is an empty list", func(t *testing.T) {
		got, err := TraceRouteShape(nil)
		raw, _ := json.Marshal(got)
		if err != nil || string(raw) != "[]" {
			t.Errorf("got %s, %v, want []", raw, err)
		}
	})

	t.Run("a bad leg is an unexpected shape", func(t *testing.T) {
		legs := parse(t, []any{legJSON(line(2, 0)), map[string]any{"shape": nil}}).([]any)
		if _, err := TraceRouteShape(legs); !errors.Is(err, ErrUnexpectedShape) {
			t.Errorf("err = %v, want ErrUnexpectedShape", err)
		}
	})
}
