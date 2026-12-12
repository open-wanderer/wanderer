package util

import (
	"fmt"
	"math"
	"strings"
	"testing"

	"github.com/pocketbase/pocketbase/core"
	pbtests "github.com/pocketbase/pocketbase/tests"
	"github.com/twpayne/go-polyline"
)

func gpxTrail(t *testing.T, name, content string) (core.App, *core.Record) {
	t.Helper()
	app, err := pbtests.NewTestApp(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(app.Cleanup)
	collection := core.NewBaseCollection("geometry_trails")
	collection.Fields.Add(&core.TextField{Name: "gpx"})
	if err := app.Save(collection); err != nil {
		t.Fatal(err)
	}
	trail := core.NewRecord(collection)
	if err := app.Save(trail); err != nil {
		t.Fatal(err)
	}
	trail.Set("gpx", name)
	fsys, err := app.NewFilesystem()
	if err != nil {
		t.Fatal(err)
	}
	defer fsys.Close()
	if err := fsys.Upload([]byte(content), trail.BaseFilesPath()+"/"+name); err != nil {
		t.Fatal(err)
	}
	return app, trail
}

// A loop whose start and end nearly coincide: the route runs 1 km east and
// comes back along a slightly different road, ending 1 m from the start.
func nearlyClosedLoopGPX() string {
	var b strings.Builder
	b.WriteString(`<?xml version="1.0" encoding="UTF-8"?><gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1"><trk><trkseg>`)
	const lat0, lon0 = 53.639, -1.8063
	write := func(lat, lon float64) {
		fmt.Fprintf(&b, `<trkpt lat="%.7f" lon="%.7f"></trkpt>`, lat, lon)
	}
	for i := 0; i <= 100; i++ {
		f := float64(i) / 100
		write(lat0+0.00004*f*(1-f), lon0+f*0.0135)
	}
	for i := 0; i <= 100; i++ {
		f := float64(i) / 100
		write(lat0+0.00003*f*(1-f), lon0+0.0135-f*0.0135+0.00001)
	}
	b.WriteString(`</trkseg></trk></gpx>`)
	return b.String()
}

// distanceToPolylineMeters measures p against each segment of line in a local
// equirectangular projection (accurate to well under a metre at this scale).
func distanceToPolylineMeters(p []float64, line [][]float64) float64 {
	best := math.Inf(1)
	for i := 0; i+1 < len(line); i++ {
		a, b := line[i], line[i+1]
		cosLat := math.Cos(a[0] * math.Pi / 180)
		toXY := func(q []float64) (float64, float64) {
			return (q[1] - a[1]) * math.Pi / 180 * 6371000 * cosLat, (q[0] - a[0]) * math.Pi / 180 * 6371000
		}
		bx, by := toXY(b)
		px, py := toXY(p)
		t := 0.0
		if l2 := bx*bx + by*by; l2 > 0 {
			t = math.Max(0, math.Min(1, (px*bx+py*by)/l2))
		}
		if d := math.Hypot(px-t*bx, py-t*by); d < best {
			best = d
		}
	}
	return best
}

// The stored polyline must stay within the simplification tolerance of every
// GPX point, including on a loop whose start and end coincide.
func TestComputePolylineKeepsNearlyClosedLoopShape(t *testing.T) {
	app, trail := gpxTrail(t, "loop.gpx", nearlyClosedLoopGPX())
	geometry, err := ComputeTrailGeometry(app, trail)
	if err != nil {
		t.Fatal(err)
	}
	decoded, _, err := polyline.DecodeCoords([]byte(geometry.Polyline))
	if err != nil {
		t.Fatal(err)
	}
	original := [][]float64{}
	for i := 0; i <= 100; i++ {
		f := float64(i) / 100
		original = append(original, []float64{53.639 + 0.00004*f*(1-f), -1.8063 + f*0.0135})
	}
	for i := 0; i <= 100; i++ {
		f := float64(i) / 100
		original = append(original, []float64{53.639 + 0.00003*f*(1-f), -1.8063 + 0.0135 - f*0.0135 + 0.00001})
	}
	worst, worstIndex := 0.0, -1
	for i, p := range original {
		if d := distanceToPolylineMeters(p, decoded); d > worst {
			worst, worstIndex = d, i
		}
	}
	if worst > 51 {
		t.Fatalf("point %d deviates %.0fm from the stored polyline (tolerance 50m)", worstIndex, worst)
	}
}
