package gpx

import (
	"bytes"
	"compress/gzip"
	"encoding/json"
	"errors"
	"io"
	"strconv"
)

// GeoJSONVersion is the wanderer.v of the files this encoder writes. The
// startup backfill re-selects rows whose stored version is lower, so raising it
// rewrites every stored track once.
const GeoJSONVersion = 1

// MaxGeoJSONBytes caps the uncompressed size of the document EncodeGeoJSON
// writes. It is the same number as the maxSize of the stored track field and
// the cap the web and app readers put on the gunzipped size, so a track the
// server stores can always be read back.
const MaxGeoJSONBytes int64 = 64 << 20

// ErrGeoJSONTooLarge reports that the document would pass MaxGeoJSONBytes. A
// track repeats its name and description on every segment, so a small file can
// grow far beyond its own size.
var ErrGeoJSONTooLarge = errors.New("gpx: geojson output exceeds MaxGeoJSONBytes")

// flushThreshold is the size at which the encoder hands its buffer to gzip. The
// buffer never holds more than this plus one position or one feature header.
const flushThreshold = 32 << 10

// geoJSONWriter streams JSON text into a gzip writer through one reused buffer.
// The first write error is kept and every later write is skipped.
type geoJSONWriter struct {
	gz      *gzip.Writer
	buf     []byte
	err     error
	written int64 // uncompressed bytes handed to gzip
	max     int64 // the most uncompressed bytes the document may have
}

// flush writes the buffer to gzip and empties it. A buffer that would take the
// document past max is dropped and ends the encode with ErrGeoJSONTooLarge.
func (g *geoJSONWriter) flush() {
	if g.err == nil && len(g.buf) > 0 {
		if g.written+int64(len(g.buf)) > g.max {
			g.err = ErrGeoJSONTooLarge
		} else {
			var n int
			n, g.err = g.gz.Write(g.buf)
			g.written += int64(n)
		}
	}
	g.buf = g.buf[:0]
}

// maybeFlush flushes once the buffer has passed the threshold.
func (g *geoJSONWriter) maybeFlush() {
	if len(g.buf) >= flushThreshold {
		g.flush()
	}
}

func (g *geoJSONWriter) str(s string) { g.buf = append(g.buf, s...) }

func (g *geoJSONWriter) float(v float64) { g.buf = strconv.AppendFloat(g.buf, v, 'f', -1, 64) }

// appendJSONString appends s as a JSON string literal. It goes through
// encoding/json so a hostile name or description cannot leave its string, and
// leaves '<', '>' and '&' alone because the file is data, not HTML.
func appendJSONString(dst []byte, s string) []byte {
	var b bytes.Buffer
	enc := json.NewEncoder(&b)
	enc.SetEscapeHTML(false)
	if err := enc.Encode(s); err != nil { // cannot happen for a string
		return append(dst, `""`...)
	}
	out := b.Bytes()
	return append(dst, out[:len(out)-1]...) // drop the newline Encode adds
}

// stringProperty writes `,"key":"value"` unless value is empty.
func (g *geoJSONWriter) stringProperty(key, value string) {
	if value == "" {
		return
	}
	g.buf = append(g.buf, '"')
	g.buf = append(g.buf, key...)
	g.buf = append(g.buf, '"', ':')
	g.buf = appendJSONString(g.buf, value)
	g.buf = append(g.buf, ',')
}

// EncodeGeoJSON writes the measured tracks of r to w as one gzipped GeoJSON
// FeatureCollection in the shape of GPX.toGeoJSON() in web/src/lib/models/gpx.
//
// There is one LineString Feature per stored segment of each measured track,
// in file order. A route-only file is measured as promoted tracks, so its
// routes appear as track features named from the route; the routes of a file
// that also has a track are not part of the measured source and are not
// written. Waypoints are never written: they are separate records.
//
// A position is [lon, lat, ele] when the point has a usable elevation and
// [lon, lat] otherwise. No elevation is fabricated, not even for a track whose
// elevation marker is "none"; its real values are kept. Coordinates use the
// shortest decimal form that round-trips and are never rounded.
//
// The properties of a Feature are, in this order: name, desc and type (each
// omitted when empty), number (only when the file had a usable one), featureId
// and segmentId (both the segment's position among its track's segments, so a
// skipped empty segment does not renumber the later ones), coordinateProperties
// with times (an ISO string with milliseconds and Z, or null), and anchors.
// Years outside 0000-9999 use the six-digit signed form, exactly as toISOString
// does.
//
// anchors is always present. It lists indices into that Feature's own
// coordinates for the points marked as route anchors, at positions 1 through
// len-2 only, which are the only ones the leg duration honours. A point
// without a position is dropped, so the leg-summed duration can be rebuilt
// exactly from times plus anchors only for a segment in which no such point
// was dropped; the time of a dropped point is lost.
//
// After the features come bbox, [minLon, minLat, maxLon, maxLat], and the
// foreign member wanderer: {"v": GeoJSONVersion, "elevation": ...}. The
// elevation value is "none" when Result.HasElevation is false, "file" when the
// positions carry the file's own heights, and "dem" when ApplyElevations put
// terrain-model heights on them (Result.DEMElevation).
//
// This is a costly contract. The server stores these bytes and serves them, so
// every property name and marker value is part of the on-disk format, and
// wanderer.v exists so the format can evolve. Compare the output only after
// decompression: the deflate bytes may change between Go releases.
//
// Two read-path dependencies are recorded here for whoever reads the file. A
// position has two elements where a point has no elevation, so the reader must
// handle both lengths. The file is gzipped, so the reader must cap the
// gunzipped size against a decompression bomb; the encoder itself stops with
// ErrGeoJSONTooLarge once its output would pass MaxGeoJSONBytes.
//
// EncodeGeoJSON streams through a reused 32 KiB buffer into gzip and never
// holds the document. The caller owns w: the gzip stream is finished but w is
// never closed. The first write error is returned.
func (r *Result) EncodeGeoJSON(w io.Writer) error {
	return r.encodeGeoJSON(w, MaxGeoJSONBytes)
}

// encodeGeoJSON is EncodeGeoJSON with the output cap as a parameter.
func (r *Result) encodeGeoJSON(w io.Writer, max int64) error {
	g := &geoJSONWriter{gz: gzip.NewWriter(w), buf: make([]byte, 0, flushThreshold+4096), max: max}

	g.str(`{"type":"FeatureCollection","features":[`)
	first := true
	for ti := range r.tracks {
		t := &r.tracks[ti]
		for si := range t.segments {
			if !first {
				g.str(",")
			}
			first = false
			g.writeFeature(t, &t.segments[si])
			g.maybeFlush()
			if g.err != nil {
				break
			}
		}
		if g.err != nil {
			break
		}
	}

	g.str(`],"bbox":[`)
	g.float(r.Bounds.MinLon)
	g.str(",")
	g.float(r.Bounds.MinLat)
	g.str(",")
	g.float(r.Bounds.MaxLon)
	g.str(",")
	g.float(r.Bounds.MaxLat)
	elevation := "none"
	if r.HasElevation {
		elevation = "file"
		if r.DEMElevation {
			elevation = "dem"
		}
	}
	g.str(`],"wanderer":{"v":` + strconv.Itoa(GeoJSONVersion) + `,"elevation":"` + elevation + `"}}`)
	g.flush()

	// Close finishes the gzip stream. It does not close w.
	if err := g.gz.Close(); g.err == nil {
		g.err = err
	}
	return g.err
}

// writeFeature writes one LineString Feature for a stored segment.
func (g *geoJSONWriter) writeFeature(t *measuredTrack, s *measuredSegment) {
	g.str(`{"type":"Feature","geometry":{"type":"LineString","coordinates":[`)
	for i := range s.lat {
		if g.err != nil {
			return
		}
		if i > 0 {
			g.str(",")
		}
		g.str("[")
		g.float(s.lon[i])
		g.str(",")
		g.float(s.lat[i])
		if e := s.ele[i]; e == e { // not NaN: the point has an elevation
			g.str(",")
			g.float(e)
		}
		g.str("]")
		g.maybeFlush()
	}
	g.str(`]},"properties":{`)

	g.stringProperty("name", t.name)
	g.stringProperty("desc", t.desc)
	g.stringProperty("type", t.typ)
	if t.hasNumber {
		g.str(`"number":`)
		g.float(t.number)
		g.str(",")
	}
	id := strconv.Itoa(s.fileIndex)
	g.str(`"featureId":` + id + `,"segmentId":` + id + `,`)

	g.str(`"coordinateProperties":{"times":[`)
	for i, ms := range s.timeMs {
		if g.err != nil {
			return
		}
		if i > 0 {
			g.str(",")
		}
		if ms == noTime {
			g.str("null")
		} else {
			g.buf = append(g.buf, '"')
			g.buf = appendISOMillis(g.buf, ms)
			g.buf = append(g.buf, '"')
		}
		g.maybeFlush()
	}
	g.str(`]},"anchors":[`)
	n := 0
	for _, a := range s.anchors {
		if a < 1 || a > len(s.lat)-2 {
			continue
		}
		if n > 0 {
			g.str(",")
		}
		g.buf = strconv.AppendInt(g.buf, int64(a), 10)
		n++
	}
	g.str(`]}}`)
}
