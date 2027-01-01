// Package gpxmeasure decides which values a GPX file yields for a request. The
// save hook and the preview endpoint both go through Measure, so a preview shows
// what the save stores, except the gain and loss of a file without elevation:
// only the save applies DEM.
//
// It must not be imported by util, services/gpxfile or services/routeimage.
package gpxmeasure

import (
	"context"
	"errors"
	"log/slog"
	"math"
	"path"
	"strings"

	validation "github.com/go-ozzo/ozzo-validation/v4"
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"pocketbase/gpx"
	"pocketbase/services/dem"
	"pocketbase/services/gpxfile"
	"pocketbase/util"
)

// ElevationSource values of Measurement.ElevationSource.
const (
	SourceFile = "file"
	SourceDEM  = "dem"
	SourceNone = "none"
)

// Waypoint is one usable <wpt> of the file.
type Waypoint struct {
	Lat         float64 `json:"lat"`
	Lon         float64 `json:"lon"`
	Name        string  `json:"name"`
	Description string  `json:"description"`
	Icon        string  `json:"icon"`
}

// Measurement is what a GPX file yields, with every derived value already
// mapped the way the save stores it. Its JSON is the response of
// POST /gpx/measure, which web and app both decode, so a field must never be
// renamed or removed.
type Measurement struct {
	Name                string     `json:"name"`
	Description         string     `json:"description"`
	Date                string     `json:"date"`
	Lat                 float64    `json:"lat"`
	Lon                 float64    `json:"lon"`
	Distance            float64    `json:"distance"`
	Duration            float64    `json:"duration"`
	ElevationGain       float64    `json:"elevation_gain"`
	ElevationLoss       float64    `json:"elevation_loss"`
	MinLat              float64    `json:"min_lat"`
	MaxLat              float64    `json:"max_lat"`
	MinLon              float64    `json:"min_lon"`
	MaxLon              float64    `json:"max_lon"`
	BoundingBoxDiagonal float64    `json:"bounding_box_diagonal"`
	PointCount          int        `json:"point_count"`
	HasElevation        bool       `json:"has_elevation"`
	ElevationSource     string     `json:"elevation_source"`
	Waypoints           []Waypoint `json:"waypoints"`
	// ActivityType is the file's track <type>, such as "running", as written.
	ActivityType string `json:"activity_type"`

	// HasDuration is true when the file carries timing. The save keeps a
	// client-sent duration otherwise; a preview has none, so it reports 0.
	HasDuration bool `json:"-"`
}

// FieldError maps a gpx.Parse sentinel to a 400 field error on "gpx".
//
// The codes are a client-visible contract: clients translate them by code, so
// renaming one breaks every client translation. Only the four sentinels that
// make a file unusable reject. gpx.ErrNoTrack never does (the web editor
// uploads a track-less gpx when the user deletes every anchor), nil does not,
// and neither does an I/O failure, which stays a 500.
//
// The messages are static English. The parser's own error text can carry line
// numbers and is never returned or logged. Messages end with a period because
// PocketBase sentenizes them.
func FieldError(err error) error {
	var code, message string
	switch {
	case errors.Is(err, gpx.ErrTruncated):
		code, message = "validation_gpx_truncated", "The GPX file is incomplete."
	case errors.Is(err, gpx.ErrMalformed):
		code, message = "validation_gpx_malformed", "The GPX file could not be read."
	case errors.Is(err, gpx.ErrTooLarge):
		code, message = "validation_gpx_too_large", "The GPX file is too large."
	case errors.Is(err, gpx.ErrTooComplex):
		code, message = "validation_gpx_too_complex", "The GPX track is too complex to process."
	default:
		return nil
	}
	return apis.NewBadRequestError("The GPX file is unusable.", validation.Errors{
		"gpx": validation.NewError(code, message),
	})
}

// FallbackName derives the name a file would get when the gpx names itself
// nowhere: the upload's file name without directories and extension. An empty
// result or "blob" (what a browser Blob upload arrives as) means no name.
func FallbackName(originalName string) string {
	name := originalName
	if i := strings.LastIndexAny(name, `/\`); i >= 0 {
		name = name[i+1:]
	}
	name = strings.TrimSpace(strings.TrimSuffix(name, path.Ext(name)))
	if strings.EqualFold(name, "blob") {
		return ""
	}
	return name
}

// FiniteOrZero keeps NaN and Inf out of number fields, which reject them.
func FiniteOrZero(v float64) float64 {
	if math.IsNaN(v) || math.IsInf(v, 0) {
		return 0
	}
	return v
}

// FromResult maps a parsed file to a Measurement without any DEM step. A nil
// res (gpx.ErrNoTrack) gives the zero value with source "none" and an empty,
// non-nil waypoint list, so the JSON carries [] rather than null.
func FromResult(res *gpx.Result, c *core.Collection) Measurement {
	m := Measurement{ElevationSource: SourceNone, Waypoints: []Waypoint{}}
	if res == nil {
		return m
	}

	m.Distance = FiniteOrZero(res.Distance)
	if res.DurationMs > 0 {
		m.HasDuration = true
		m.Duration = FiniteOrZero(float64(res.DurationMs) / 1000)
	}
	if res.HasElevation {
		m.ElevationGain = FiniteOrZero(res.ElevationGain)
		m.ElevationLoss = FiniteOrZero(res.ElevationLoss)
		m.HasElevation = true
		m.ElevationSource = SourceFile
		if res.DEMElevation {
			m.ElevationSource = SourceDEM
		}
	}
	m.Name = gpxfile.TruncateRunes(res.Name, gpxfile.NameMax(c))
	m.Description = res.Description
	m.ActivityType = res.ActivityType
	m.Date = res.StartDate
	m.Lat = FiniteOrZero(res.Start.Lat)
	m.Lon = FiniteOrZero(res.Start.Lon)

	bounds := util.BoundsGeometry(res)
	m.MinLat, m.MaxLat = bounds.MinLat, bounds.MaxLat
	m.MinLon, m.MaxLon = bounds.MinLon, bounds.MaxLon
	m.BoundingBoxDiagonal = bounds.BoundingBoxDiagonal
	m.PointCount = res.PointCount

	for _, w := range res.Waypoints {
		m.Waypoints = append(m.Waypoints, Waypoint{
			Lat: w.Lat, Lon: w.Lon, Name: w.Name, Description: w.Description, Icon: w.Icon,
		})
	}
	return m
}

// FromNoTrack maps a document without a usable point: the measurement stays
// zero, and the name, description and waypoints the document carries are kept.
func FromNoTrack(e *gpx.NoTrackError, c *core.Collection) Measurement {
	m := FromResult(nil, c)
	m.Name = gpxfile.TruncateRunes(e.Name, gpxfile.NameMax(c))
	m.Description = e.Description
	for _, w := range e.Waypoints {
		m.Waypoints = append(m.Waypoints, Waypoint{
			Lat: w.Lat, Lon: w.Lon, Name: w.Name, Description: w.Description, Icon: w.Icon,
		})
	}
	return m
}

// Measure is the entry point for request paths. withDEM decides whether a file
// without elevation gets DEM heights before the mapping; res is corrected in
// place when it is true.
func Measure(ctx context.Context, logger *slog.Logger, res *gpx.Result, c *core.Collection, withDEM bool) Measurement {
	if withDEM && res != nil {
		dem.Correct(ctx, logger, res)
	}
	return FromResult(res, c)
}
