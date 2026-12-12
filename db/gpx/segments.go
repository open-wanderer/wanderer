package gpx

// Segments returns the measured source as one []LatLon per stored segment, in
// file order: the file's tracks, or its routes promoted one segment each when
// no <trk> has a usable point. It is the same point set that Distance, Bounds
// and Polyline are computed from. Every returned slice is a fresh copy.
func (r *Result) Segments() [][]LatLon {
	var out [][]LatLon
	for ti := range r.tracks {
		for si := range r.tracks[ti].segments {
			seg := &r.tracks[ti].segments[si]
			points := make([]LatLon, len(seg.lat))
			for i := range seg.lat {
				points[i] = LatLon{Lat: seg.lat[i], Lon: seg.lon[i]}
			}
			out = append(out, points)
		}
	}
	return out
}
