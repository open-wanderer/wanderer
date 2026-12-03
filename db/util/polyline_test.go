package util

import (
	"fmt"
	"math"
	"strings"
	"testing"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tests"
	"github.com/twpayne/go-polyline"
)

const metersPerDegree = 111195.0

// trackTrail stores a track given in meters from a start point, with one point
// about every step meters.
func trackTrail(t *testing.T, corners [][2]float64, step float64) (core.App, *core.Record, [][2]float64) {
	t.Helper()
	app, err := tests.NewTestApp(t.TempDir())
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

	track := [][2]float64{corners[0]}
	for i := 1; i < len(corners); i++ {
		from, to := corners[i-1], corners[i]
		n := math.Ceil(math.Hypot(to[0]-from[0], to[1]-from[1]) / step)
		for k := 1.0; k <= n; k++ {
			track = append(track, [2]float64{from[0] + (to[0]-from[0])*k/n, from[1] + (to[1]-from[1])*k/n})
		}
	}
	var content strings.Builder
	content.WriteString(`<gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1"><trk><trkseg>`)
	for _, p := range track {
		fmt.Fprintf(&content, `<trkpt lat="%f" lon="%f"></trkpt>`, p[1]/metersPerDegree, p[0]/metersPerDegree)
	}
	content.WriteString(`</trkseg></trk></gpx>`)

	fsys, err := app.NewFilesystem()
	if err != nil {
		t.Fatal(err)
	}
	defer fsys.Close()
	trail.Set("gpx", "track.gpx")
	if err := fsys.Upload([]byte(content.String()), trail.BaseFilesPath()+"/track.gpx"); err != nil {
		t.Fatal(err)
	}
	return app, trail, track
}

func savedLine(t *testing.T, app core.App, trail *core.Record) [][2]float64 {
	t.Helper()
	geometry, err := ComputeTrailGeometry(app, trail)
	if err != nil {
		t.Fatal(err)
	}
	coords, _, err := polyline.DecodeCoords([]byte(geometry.Polyline))
	if err != nil {
		t.Fatal(err)
	}
	line := make([][2]float64, len(coords))
	for i, c := range coords {
		line[i] = [2]float64{c[1] * metersPerDegree, c[0] * metersPerDegree}
	}
	return line
}

func farthestFromLine(track, line [][2]float64) float64 {
	farthest := 0.0
	for _, p := range track {
		nearest := math.Inf(1)
		for i := 1; i < len(line); i++ {
			a, b := line[i-1], line[i]
			bx, by := b[0]-a[0], b[1]-a[1]
			f := 0.0
			if l := bx*bx + by*by; l > 0 {
				f = math.Max(0, math.Min(1, ((p[0]-a[0])*bx+(p[1]-a[1])*by)/l))
			}
			nearest = math.Min(nearest, math.Hypot(p[0]-a[0]-f*bx, p[1]-a[1]-f*by))
		}
		farthest = math.Max(farthest, nearest)
	}
	return farthest
}

// A 1.9 km loop through streets, with corners about 40 m off the straight line.
func TestPolylineKeepsTheCornersOfAShortLoop(t *testing.T) {
	app, trail, track := trackTrail(t, [][2]float64{
		{0, 0}, {30, -38}, {285, 66}, {320, 24}, {230, -70}, {50, -280}, {-290, -320}, {-460, -70}, {-380, -35}, {-290, 8}, {-190, -35}, {0, 0},
	}, 15)

	line := savedLine(t, app, trail)
	if got := farthestFromLine(track, line); got > 10 {
		t.Fatalf("the line is up to %.0f m away from the track, want at most 10 m (%d of %d points kept)", got, len(line), len(track))
	}
	if len(line) >= len(track) {
		t.Fatalf("kept all %d points, want a simplified line", len(line))
	}
}

func TestPolylineOfALongTrailStaysCoarse(t *testing.T) {
	var corners [][2]float64
	for i := 0.0; i <= 200; i++ {
		corners = append(corners, [2]float64{i * 200, math.Mod(i, 2) * 40})
	}
	app, trail, track := trackTrail(t, corners, 50)

	if line := savedLine(t, app, trail); len(line) > 10 {
		t.Fatalf("kept %d of %d points for 40 m bends on a 40 km trail, want at most 10", len(line), len(track))
	}
}

func TestSimplifyTolerance(t *testing.T) {
	for diagonal, want := range map[float64]float64{0: 5, 1_000: 5, 5_000: 10, 15_000: 30, 25_000: 50, 400_000: 50} {
		if got := simplifyTolerance(diagonal); math.Abs(got-want) > 1e-9 {
			t.Errorf("simplifyTolerance(%v) = %v, want %v", diagonal, got, want)
		}
	}
}
