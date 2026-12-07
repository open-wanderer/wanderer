package gpx

// Segments returns the measured source as one []LatLon per stored segment, in
// file order: the file's tracks, or its routes promoted one segment each when
// the file has no <trk>. It is the same point set that Distance, Bounds and
// Polyline are computed from (46-D-04, 46-D-06), so a consumer that draws or
// compares the route sees exactly what the metrics measured.
//
// Segments without a usable point are never stored, so none appears here. Every
// returned slice is a fresh copy: the caller may modify it freely.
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
