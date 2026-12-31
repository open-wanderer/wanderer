package valhalla

import (
	"math"
	"testing"
)

// metersTrack builds a track from x/y offsets in meters, with a point every step
// meters along each segment.
func metersTrack(step float64, corners ...[2]float64) []ShapePoint {
	at := func(x, y float64) ShapePoint {
		return ShapePoint{Lat: 52 + y/111320, Lon: 4.7 + x/(111320*math.Cos(52*math.Pi/180))}
	}
	track := []ShapePoint{at(corners[0][0], corners[0][1])}
	for i := 1; i < len(corners); i++ {
		a, b := corners[i-1], corners[i]
		n := int(math.Ceil(math.Hypot(b[0]-a[0], b[1]-a[1]) / step))
		for k := 1; k <= n; k++ {
			t := float64(k) / float64(n)
			track = append(track, at(a[0]+t*(b[0]-a[0]), a[1]+t*(b[1]-a[1])))
		}
	}
	return track
}

func TestSplitAtTurnarounds(t *testing.T) {
	cases := map[string]struct {
		track []ShapePoint
		cuts  [][2]float64
	}{
		"straight":          {metersTrack(5, [2]float64{0, 0}, [2]float64{0, 500}), nil},
		"right angle":       {metersTrack(5, [2]float64{0, 0}, [2]float64{0, 300}, [2]float64{300, 300}), nil},
		"closed loop":       {metersTrack(5, [2]float64{0, 0}, [2]float64{0, 200}, [2]float64{200, 200}, [2]float64{200, 0}, [2]float64{0, 0}), nil},
		"out and back":      {metersTrack(5, [2]float64{0, 0}, [2]float64{0, 500}, [2]float64{4, 500}, [2]float64{4, 0}), [][2]float64{{0, 500}}},
		"sparse points":     {metersTrack(120, [2]float64{0, 0}, [2]float64{0, 600}, [2]float64{0, 0}), [][2]float64{{0, 600}}},
		"two dead ends":     {metersTrack(5, [2]float64{0, 0}, [2]float64{0, 300}, [2]float64{0, 100}, [2]float64{0, 400}), [][2]float64{{0, 300}, {0, 100}}},
		"repeated position": {metersTrack(5, [2]float64{0, 0}, [2]float64{0, 0}, [2]float64{0, 200}), nil},
	}
	for name, c := range cases {
		t.Run(name, func(t *testing.T) {
			sections := SplitAtTurnarounds(c.track)
			if len(sections) != len(c.cuts)+1 {
				t.Fatalf("got %d sections, want %d", len(sections), len(c.cuts)+1)
			}
			total := 1
			for i, section := range sections {
				total += len(section) - 1
				if i == 0 {
					continue
				}
				previous := sections[i-1]
				if previous[len(previous)-1] != section[0] {
					t.Errorf("section %d does not start where the previous one ends", i)
				}
				want := metersTrack(1, c.cuts[i-1])[0]
				p := planar(want, []ShapePoint{want, section[0]})
				if d := p[0].distance(p[1]); d > 10 {
					t.Errorf("cut %d is %.0f m from the turnaround", i, d)
				}
			}
			if total != len(c.track) {
				t.Errorf("sections cover %d points, want %d", total, len(c.track))
			}
		})
	}
}

func TestJoinSections(t *testing.T) {
	sections := [][]ShapePoint{
		metersTrack(5, [2]float64{0, 0}, [2]float64{0, 500}),
		metersTrack(5, [2]float64{0, 500}, [2]float64{0, 0}),
	}
	out := metersTrack(20, [2]float64{0, 0}, [2]float64{0, 500})
	back := metersTrack(20, [2]float64{0, 500}, [2]float64{0, 0})

	joined, ok := JoinSections(sections, [][]ShapePoint{out, back})
	if !ok || len(joined) != len(out)+len(back)-1 {
		t.Errorf("joined %d points, ok %v, want %d and true", len(joined), ok, len(out)+len(back)-1)
	}

	refused := map[string][][]ShapePoint{
		"gap":              {out, metersTrack(20, [2]float64{0, 440}, [2]float64{0, 0})},
		"lost dead end":    {metersTrack(20, [2]float64{0, 0}, [2]float64{0, 400}), metersTrack(20, [2]float64{0, 400}, [2]float64{0, 0})},
		"return cut short": {out, metersTrack(20, [2]float64{0, 500}, [2]float64{0, 300})},
		"start missing":    {metersTrack(20, [2]float64{0, 200}, [2]float64{0, 500}), back},
		// Every point is covered, but the track would end at the wrong place.
		"return ends elsewhere": {out, metersTrack(20, [2]float64{0, 500}, [2]float64{0, 0}, [2]float64{0, 200})},
		"empty section":         {out, nil},
		"missing section":       {out},
		"no sections":           nil,
	}
	for name, shapes := range refused {
		if _, ok := JoinSections(sections, shapes); ok {
			t.Errorf("%s: joined, want refused", name)
		}
	}
}
