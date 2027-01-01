// Package gpx parses a GPX document into the measurements Wanderer stores for
// a trail.
//
// The package is PocketBase-free: it imports nothing from PocketBase or from
// db/util, so it can be used from any caller and tested in isolation. It
// streams its input through a byte cap and a tolerant stdlib XML decoder into
// compact struct-of-arrays storage, so memory stays bounded by the size limit
// rather than by the shape of the document.
//
// The oracle for every measurement is the corrected TypeScript implementation
// in web/src/lib/models/gpx plus the shared corpus in fixtures/gpx-corpus,
// never a third-party GPX library. Go is a third corpus-exact measurer beside
// TypeScript and Dart.
//
// Parse takes the byte limit as a required argument and has no default. A
// limit of zero or less is a zero-byte budget: any non-empty input is too
// large.
//
// Parse returns (nil, err) on every failure and never a partial result. The
// errors callers can test with errors.Is are ErrTruncated, ErrNoTrack,
// ErrTooLarge, ErrMalformed and ErrTooComplex. An ErrNoTrack is always a
// *NoTrackError, which callers can read with errors.As.
package gpx

import (
	"errors"
	"io"
	"time"
)

var (
	// ErrTruncated reports a document that ends before its root element closes.
	// Content after the root closes is not parsed, so an incomplete tail after a
	// complete root is not truncation.
	ErrTruncated = errors.New("gpx: truncated document")
	// ErrNoTrack reports a document without a usable point in its measured
	// source (its tracks, or its routes when it has no track element). Parse
	// returns it as a *NoTrackError.
	ErrNoTrack = errors.New("gpx: no usable track or route point")
	// ErrTooLarge reports input that runs past the byte limit before its root
	// element closes, or over a structural cap: text length, or the counts of
	// tracks and routes, segments, points and waypoints. Nesting deeper than
	// maxDepth and a run of more than maxRun bytes without a '<' are
	// ErrMalformed, not ErrTooLarge.
	ErrTooLarge = errors.New("gpx: input exceeds size limit")
	// ErrMalformed reports a document the decoder refuses for any other reason,
	// including a root element other than <gpx>, nesting deeper than maxDepth, a run of more than maxRun bytes
	// without a '<', and a measurement out of range: a non-finite distance,
	// elevation total or centroid, or a summed duration that overflows. The run
	// limit covers character data and tags; comments, CDATA sections and
	// processing instructions are bounded by the byte limit alone.
	ErrMalformed = errors.New("gpx: malformed document")
	// ErrTooComplex reports a track whose simplification exceeds its work budget.
	ErrTooComplex = errors.New("gpx: track too complex to simplify")
)

// LatLon is a position in degrees, exactly as the file spells it.
type LatLon struct{ Lat, Lon float64 }

// Bounds is the bounding box of the measured points. Its values are the file's
// own and are never clipped or wrapped.
type Bounds struct{ MinLat, MaxLat, MinLon, MaxLon float64 }

// Waypoint is a named point of interest from a <wpt> element.
type Waypoint struct {
	Lat, Lon                float64
	Name, Description, Icon string
}

// Result is the measurement of one GPX document.
type Result struct {
	// Name comes from the metadata name, then the first track's name,
	// then the first route's name, then fallbackName, and is "" when all are empty.
	// Description comes from the metadata description only.
	Name, Description string
	// ActivityType is the first non-empty <type> of the measured source's
	// tracks with a usable point, or of its routes when they are promoted, and
	// "" when none has one.
	ActivityType string
	// Start is the first usable point of the measured source.
	Start LatLon
	// StartDate is the UTC date ("YYYY-MM-DD") of the first segment's first
	// point. It is "" when the first segment lacks a start or end time, or when
	// its start falls outside the years 0000-9999 (unlike TS, whose substring of
	// an expanded-year ISO string is not a date) or in plannedYear.
	StartDate string
	// StartTime is the instant behind StartDate: the time of the first
	// segment's first point, in UTC, at the millisecond precision the parser
	// keeps. It is set under the same conditions as StartDate and is the zero
	// time when StartDate is empty.
	StartTime time.Time
	// Distance is the raw haversine sum in metres.
	Distance float64
	// ElevationGain and ElevationLoss are the final, filtered totals in metres.
	ElevationGain, ElevationLoss float64
	// DurationMs is the summed leg duration of the measured source.
	DurationMs int64
	// PointCount is the number of usable points of the measured source.
	PointCount int
	Bounds     Bounds
	Centroid   LatLon
	// HasElevation is false when fewer than half of the measured points carry a
	// usable elevation, or when every usable elevation is identical. Gain and
	// loss are never zeroed by it.
	HasElevation bool
	// DEMElevation is true when ApplyElevations replaced the file's elevations
	// with externally measured heights (a DEM). It is only ever true together
	// with HasElevation.
	DEMElevation bool
	// Waypoints are the usable <wpt> elements, in file order.
	Waypoints []Waypoint

	// tracks is the measured source in file order: the file's tracks, or its
	// routes promoted one segment each when no <trk> has a usable point.
	tracks []measuredTrack
	// firstTimes is the first and last point time of the first segment.
	firstTimes segmentTimes
}

// Parse reads one GPX document. maxBytes is required and has no default.
// fallbackName names the result when the document names nothing.
//
// Parse reads the first top-level element and stops when it closes. What follows
// is not parsed, as the node (xml2js) path of the TypeScript reader does. A stray
// end tag that closes the root early is ErrMalformed.
func Parse(r io.Reader, maxBytes int64, fallbackName string) (*Result, error) {
	res, err := decode(newPipeline(r, maxBytes), fallbackName)
	if err != nil {
		return nil, err
	}
	return res, nil
}

// NoTrackError is the ErrNoTrack of a document that was read to its end. It
// carries what the document says about itself, so a waypoint-only file still
// has a name, a description and waypoints.
type NoTrackError struct {
	// Name is the metadata name, else the fallback name passed to Parse.
	Name        string
	Description string
	Waypoints   []Waypoint
}

func (e *NoTrackError) Error() string { return ErrNoTrack.Error() }

func (e *NoTrackError) Unwrap() error { return ErrNoTrack }
