package gpx

import (
	"bytes"
	"math"
	"regexp"
	"testing"
)

// stripEle removes every <ele> element, so the file keeps its points and loses
// its elevation.
var stripEle = regexp.MustCompile(`<ele>[^<]*</ele>|<ele\s*/>`)

// pointElevations returns the stored elevation of every point in Segments()
// order, NaN where a point has none.
func pointElevations(r *Result) []float64 {
	var out []float64
	for ti := range r.tracks {
		for si := range r.tracks[ti].segments {
			out = append(out, r.tracks[ti].segments[si].ele...)
		}
	}
	return out
}

// TestApplyElevationsMatchesFileElevation is the oracle: applying the heights a
// file carried to the same file without elevation reproduces the file's own
// gain and loss exactly, so DEM and file elevations share one filter.
func TestApplyElevationsMatchesFileElevation(t *testing.T) {
	qualified := 0
	for _, f := range loadCorpus(t) {
		original, err := Parse(bytes.NewReader(f.input), parseLimit, "")
		if err != nil || !original.HasElevation {
			continue
		}
		qualified++
		t.Run(f.dir, func(t *testing.T) {
			stripped, err := Parse(bytes.NewReader(stripEle.ReplaceAll(f.input, nil)), parseLimit, "")
			if err != nil {
				t.Fatal(err)
			}
			if stripped.PointCount != original.PointCount {
				t.Fatalf("stripped PointCount = %d, want %d", stripped.PointCount, original.PointCount)
			}
			if stripped.HasElevation {
				t.Fatal("the stripped file must have no elevation")
			}

			if err := stripped.ApplyElevations(pointElevations(original)); err != nil {
				t.Fatal(err)
			}

			if stripped.ElevationGain != original.ElevationGain {
				t.Errorf("ElevationGain = %v, want %v", stripped.ElevationGain, original.ElevationGain)
			}
			if stripped.ElevationLoss != original.ElevationLoss {
				t.Errorf("ElevationLoss = %v, want %v", stripped.ElevationLoss, original.ElevationLoss)
			}
			if stripped.HasElevation != original.HasElevation {
				t.Errorf("HasElevation = %v, want %v", stripped.HasElevation, original.HasElevation)
			}
			if !stripped.DEMElevation {
				t.Error("DEMElevation = false, want true")
			}
			if stripped.Distance != original.Distance {
				t.Errorf("Distance = %v, want %v", stripped.Distance, original.Distance)
			}
			if stripped.Bounds != original.Bounds {
				t.Errorf("Bounds = %v, want %v", stripped.Bounds, original.Bounds)
			}
		})
	}
	if qualified < 3 {
		t.Fatalf("only %d corpus fixtures carry elevation, want at least 3", qualified)
	}
}

const twoPointGpx = `<gpx><trk><trkseg>` +
	`<trkpt lat="47.0" lon="11.0"/><trkpt lat="47.001" lon="11.001"/>` +
	`</trkseg></trk></gpx>`

func parseNoElevation(t *testing.T) *Result {
	t.Helper()
	res, err := Parse(bytes.NewReader([]byte(twoPointGpx)), parseLimit, "")
	if err != nil {
		t.Fatal(err)
	}
	return res
}

func TestApplyElevationsRejectsUnusableHeightsAndChangesNothing(t *testing.T) {
	cases := map[string][]float64{
		"too few":       {100},
		"too many":      {100, 110, 120},
		"empty":         {},
		"all NaN":       {math.NaN(), math.NaN()},
		"all infinite":  {math.Inf(1), math.Inf(-1)},
		"all too large": {2e6, -2e6},
	}
	for name, heights := range cases {
		t.Run(name, func(t *testing.T) {
			res := parseNoElevation(t)
			before := *res
			beforeEle := pointElevations(res)

			if err := res.ApplyElevations(heights); err == nil {
				t.Fatal("want an error")
			}

			if res.ElevationGain != before.ElevationGain || res.ElevationLoss != before.ElevationLoss ||
				res.HasElevation != before.HasElevation || res.DEMElevation != before.DEMElevation {
				t.Errorf("result changed: %+v, want %+v", res, before)
			}
			for i, ele := range pointElevations(res) {
				if !math.IsNaN(ele) || !math.IsNaN(beforeEle[i]) {
					t.Errorf("point %d elevation = %v, want it untouched (NaN)", i, ele)
				}
			}
		})
	}
}

func TestApplyElevationsRejectsEmptyResult(t *testing.T) {
	res := &Result{}
	if err := res.ApplyElevations(nil); err == nil {
		t.Fatal("want an error for a result without points")
	}
	if res.DEMElevation || res.HasElevation {
		t.Errorf("result changed: %+v", res)
	}
}

const threePointGpx = `<gpx><trk><trkseg>` +
	`<trkpt lat="47.0" lon="11.0"/><trkpt lat="47.001" lon="11.001"/><trkpt lat="47.002" lon="11.002"/>` +
	`</trkseg></trk></gpx>`

func parseThreePointNoElevation(t *testing.T) *Result {
	t.Helper()
	res, err := Parse(bytes.NewReader([]byte(threePointGpx)), parseLimit, "")
	if err != nil {
		t.Fatal(err)
	}
	return res
}

// TestApplyElevationsRejectsHeightsWithoutUsableElevation: heights that would
// leave the result without usable elevation by the parser's rule
// (fewer than half the points usable, or every usable height identical) are
// rejected as a whole and the points are restored.
func TestApplyElevationsRejectsHeightsWithoutUsableElevation(t *testing.T) {
	nan := math.NaN()
	cases := []struct {
		name    string
		parse   func(*testing.T) *Result
		heights []float64
	}{
		{"identical heights", parseThreePointNoElevation, []float64{120, 120, 120}},
		{"under half usable", parseThreePointNoElevation, []float64{100, nan, nan}},
		{"one usable of two", parseNoElevation, []float64{100, nan}},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			res := c.parse(t)
			before := *res

			if err := res.ApplyElevations(c.heights); err == nil {
				t.Fatal("want an error")
			}

			if res.ElevationGain != before.ElevationGain || res.ElevationLoss != before.ElevationLoss ||
				res.HasElevation || res.DEMElevation {
				t.Errorf("result changed: %+v, want %+v", res, before)
			}
			for i, ele := range pointElevations(res) {
				if !math.IsNaN(ele) {
					t.Errorf("point %d elevation = %v, want it restored (NaN)", i, ele)
				}
			}
		})
	}
}

func TestApplyElevationsTreatsOneNaNAsNoElevation(t *testing.T) {
	res := parseThreePointNoElevation(t)
	if err := res.ApplyElevations([]float64{100, math.NaN(), 110}); err != nil {
		t.Fatal(err)
	}
	got := pointElevations(res)
	if got[0] != 100 || !math.IsNaN(got[1]) || got[2] != 110 {
		t.Errorf("point elevations = %v, want [100 NaN 110]", got)
	}
	if !res.HasElevation {
		t.Error("HasElevation = false, want true")
	}
	if !res.DEMElevation {
		t.Error("DEMElevation = false, want true")
	}
}
