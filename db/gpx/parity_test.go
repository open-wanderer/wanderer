package gpx

import (
	"testing"
)

// TestTrailFieldParity pins the trail-field rows of the Phase 47 parity record
// (D-08) that TestNameFallback, TestStartDate, TestNoTrack and TestCorpusTrail
// do not already pin. The server fills name, date and start point from this
// package only when the client left them empty, so every row here is a shape
// where a client would have sent something different.
//
// The TS reference is web/src/lib/util/gpx_util.ts gpx2trail and the Dart one
// is app/lib/util/gpx/conversion.dart trailFromGpx.
func TestTrailFieldParity(t *testing.T) {
	times := func(first, last string) func(int) string {
		return func(i int) string {
			switch i {
			case 0:
				return first
			case 2:
				return last
			}
			return ""
		}
	}
	rte := func(points string) string { return "<rte>" + points + "</rte>" }

	t.Run("an empty first trkseg still gives a start point but no date", func(t *testing.T) {
		// The start point is the first stored point, so it comes from the second
		// segment. The date reads the times of the literal first <trkseg>, as TS
		// does with trk[0].trkseg[0].fileTimes, so an empty first segment gives
		// no date even when the second one has times.
		doc := gpxDoc("", `<trk><trkseg></trkseg><trkseg>`+"\n"+
			trkpts(3, nil, times("2024-06-02T08:00:00Z", "2024-06-02T09:00:00Z"))+`</trkseg></trk>`)
		res := mustParse(t, doc, "")
		if want := (LatLon{Lat: 47, Lon: 11}); res.Start != want {
			t.Errorf("Start = %+v, want %+v (first point of the first stored segment)", res.Start, want)
		}
		if res.StartDate != "" {
			t.Errorf("StartDate = %q, want empty (the first <trkseg> has no times)", res.StartDate)
		}
	})

	t.Run("a route-only file starts at its first usable rtept", func(t *testing.T) {
		doc := gpxDoc("", rte(`<rtept lat="N/A" lon="11.0"/>`+
			`<rtept lat="47.5" lon="11.5"/><rtept lat="47.6" lon="11.6"/>`))
		res := mustParse(t, doc, "")
		if want := (LatLon{Lat: 47.5, Lon: 11.5}); res.Start != want {
			t.Errorf("Start = %+v, want %+v", res.Start, want)
		}
	})

	t.Run("a mixed file with the rte first starts at the first trkpt", func(t *testing.T) {
		doc := gpxDoc("", rte(`<rtept lat="48.9" lon="12.9"/><rtept lat="48.95" lon="12.95"/>`)+
			trk("T", trkpts(2, nil, nil)))
		res := mustParse(t, doc, "")
		if want := (LatLon{Lat: 47, Lon: 11}); res.Start != want {
			t.Errorf("Start = %+v, want %+v (never the route point)", res.Start, want)
		}
	})

	t.Run("a metadata name is trimmed at the ends only", func(t *testing.T) {
		doc := gpxDoc("<name>  Alpine  Loop \n</name>", trk("", trkpts(2, nil, nil)))
		res := mustParse(t, doc, "")
		if res.Name != "Alpine  Loop" {
			t.Errorf("Name = %q, want %q", res.Name, "Alpine  Loop")
		}
	})

	t.Run("the fallback name names a file that names itself nowhere", func(t *testing.T) {
		doc := gpxDoc("", trk("", trkpts(3, nil, times("2024-06-02T08:00:00Z", "2024-06-02T09:00:00Z"))))
		if got := mustParse(t, doc, "Morning Hike").Name; got != "Morning Hike" {
			t.Errorf("Name with fallback = %q, want %q", got, "Morning Hike")
		}
		if got := mustParse(t, doc, "").Name; got != "" {
			t.Errorf("Name without fallback = %q, want empty, never a time-based name", got)
		}
	})
}
