package gpx

import "time"

// plannedYear is the year the web planner's point times start in. They only carry
// durations; see PLANNED_ROUTE_START in web/src/lib/stores/valhalla_store.svelte.ts.
const plannedYear = 1970

// firstPoint is the first stored point of the measured source in file order.
func firstPoint(tracks []measuredTrack) (LatLon, bool) {
	for ti := range tracks {
		if len(tracks[ti].segments) > 0 {
			seg := &tracks[ti].segments[0]
			return LatLon{Lat: seg.lat[0], Lon: seg.lon[0]}, true
		}
	}
	return LatLon{}, false
}

// hasElevation's population is every stored point of the measured source (the
// same set as PointCount); a usable elevation is a
// non-NaN ele, which already passed parseNumber, so a literal 0 counts. The
// flag is false when fewer than half of the points carry one (exactly half
// passes) or when every usable elevation is identical, which includes a single
// usable value. It only drives the GeoJSON marker: gain and loss are never
// altered by it.
func hasElevation(tracks []measuredTrack) bool {
	population, usable := 0, 0
	var lo, hi float64
	for ti := range tracks {
		for si := range tracks[ti].segments {
			for _, ele := range tracks[ti].segments[si].ele {
				population++
				if ele != ele { // NaN: no usable elevation
					continue
				}
				if usable == 0 || ele < lo {
					lo = ele
				}
				if usable == 0 || ele > hi {
					hi = ele
				}
				usable++
			}
		}
	}
	if usable*2 < population {
		return false
	}
	return usable > 0 && lo != hi
}

// firstNonEmpty mirrors the TypeScript `||` chain: an empty string falls
// through to the next candidate.
func firstNonEmpty(candidates ...string) string {
	for _, c := range candidates {
		if c != "" {
			return c
		}
	}
	return ""
}

// deriveTrail fills the trail fields of r that come from the document's text
// and from the first point, mirroring gpx2trail in web/src/lib/util/gpx_util.ts.
// The measurement fields are already set.
//
// The final name fallback is the empty string: a pure package never invents a
// timestamp name, so the caller decides what an unnamed trail is called.
func (b *builder) deriveTrail(r *Result, fallbackName string) {
	// Tracks and routes without a usable point supply no name, start or date.
	var trkName, rteName string
	if t := firstWithPoints(b.tracks); t != nil {
		trkName = t.name
	}
	if t := firstWithPoints(b.routes); t != nil {
		rteName = t.name
	}
	r.Name = firstNonEmpty(b.metaText.name, trkName, rteName, fallbackName)
	r.Description = b.metaText.desc
	for _, t := range r.tracks {
		if len(t.segments) > 0 && t.typ != "" {
			r.ActivityType = t.typ
			break
		}
	}
	r.HasElevation = hasElevation(r.tracks)

	// Start is the first stored point of the measured source, in file order.
	r.Start, _ = firstPoint(r.tracks)

	// The date and the start instant need the first segment's first and last
	// time. firstTimes is that of the first <trkseg> of the first measured
	// <trk> with a usable point, or of the first such <rte>.
	//
	// StartDate and StartTime are both set or both left empty. StartDate is a
	// four-digit-year date or nothing: the corpus and the stored
	// date field take YYYY-MM-DD or null, and TS's toISOString().substring(0, 10)
	// of an expanded-year string such as "+012345-01-01" is not a date.
	// Nobody recorded a track that starts in plannedYear, so it has no date.
	if r.firstTimes.start != noTime && r.firstTimes.end != noTime {
		if t := time.UnixMilli(r.firstTimes.start).UTC(); t.Year() >= 0 && t.Year() <= 9999 && t.Year() != plannedYear {
			r.StartDate = t.Format("2006-01-02")
			r.StartTime = t
		}
	}

	r.Waypoints = b.resultWaypoints()
}

func (b *builder) resultWaypoints() []Waypoint {
	var out []Waypoint
	for _, w := range b.waypoints {
		out = append(out, Waypoint{
			Lat:         w.lat,
			Lon:         w.lon,
			Name:        w.text.name,
			Description: w.text.desc,
			Icon:        iconFor(w.text.sym),
		})
	}
	return out
}
