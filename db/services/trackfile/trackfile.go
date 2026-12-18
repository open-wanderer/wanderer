// Package trackfile is the one writer of the stored track: the gzipped GeoJSON
// that the track field of a trail or summit log holds.
//
// It may import only PocketBase, pocketbase/gpx, services/gpxfile and
// services/dem: util imports services/routeimage, so anything more risks an
// import cycle, and dem imports only gpx and services/slot. Only the backfill
// writer calls Valhalla; saves never wait on it, and their DEM heights reach the
// file through the gpx.Result that the request hook or the importer stashed.
//
// Apply and Replace set elevation_dem and file_has_elevation from the
// measurement they write. A rebuild of an unchanged gpx keeps elevation_dem:
// Apply leaves a corrected row without file heights to the backfill, and Write
// keeps elevation_dem, sets only file_has_elevation and restores the terrain
// heights of a corrected row without file heights.
package trackfile

import (
	"bytes"
	"errors"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"

	"pocketbase/gpx"
	"pocketbase/services/gpxfile"
)

// FileName is the name handed to PocketBase. PocketBase appends a random
// suffix, so every write gets a new stored name, which the serving route uses
// as the ETag.
const FileName = "track.geojson.gz"

// Outcome says what Apply did to the record.
type Outcome int

const (
	// Unchanged: the gpx did not change, or the collection has no track field.
	Unchanged Outcome = iota
	// Written: a new track and the current format version were set.
	Written
	// Terminal: the gpx has no usable track or its GeoJSON is too large. The
	// track is empty and the version is the current one, so the backfill does
	// not retry the row.
	Terminal
	// Cleared: the gpx was removed, so the track and its version were reset.
	Cleared
	// Failed: the gpx could not be read or the track could not be encoded. The
	// track is empty and the version 0, so the backfill retries the row.
	Failed
	// Skipped: another write won a race. Only the backfill writer returns it.
	Skipped
	// Deferred: the row needs terrain heights that could not be fetched now.
	// Nothing was written and the version is unchanged, so the next start tries
	// again. Only the backfill writer returns it.
	Deferred
)

// Encode writes the measured tracks of res as a gzipped GeoJSON document.
func Encode(res *gpx.Result) ([]byte, error) {
	var buf bytes.Buffer
	if err := res.EncodeGeoJSON(&buf); err != nil {
		return nil, err
	}
	return buf.Bytes(), nil
}

// NewFile encodes res into a file ready to be set on the track field.
func NewFile(res *gpx.Result) (*filesystem.File, error) {
	b, err := Encode(res)
	if err != nil {
		return nil, err
	}
	return filesystem.NewFileFromBytes(b, FileName)
}

// Apply keeps the track of r in step with its gpx, before the record is
// written. It never returns an error: a track is derived data and never fails a
// save.
//
// The source is the Result the request hook stashed when the upload is pending,
// so the API save parses the gpx once and the file carries the DEM heights. Any
// other save with a new or changed gpx loads the gpx from this instance.
func Apply(app core.App, r *core.Record) Outcome {
	if r.Collection().Fields.GetByName("track") == nil {
		return Unchanged
	}

	var (
		p   *gpxfile.Parsed
		err error
		// keep is set when the gpx is unchanged, so elevation_dem is too.
		keep bool
	)
	switch {
	case len(r.GetUnsavedFiles("gpx")) > 0:
		// Pending uploads come first: GetString("gpx") is "" while a file is pending.
		if stashed, ok := gpxfile.Stashed(r); ok {
			p = stashed
		} else {
			p, err = gpxfile.Load(app, r, "")
		}
	case r.GetString("gpx") == "":
		if r.GetString("track") == "" && r.GetInt("track_version") == 0 && len(r.GetUnsavedFiles("track")) == 0 {
			return Unchanged
		}
		set(r, "", 0)
		setElevationState(r, false, false)
		return Cleared
	case r.IsNew() || r.GetString("gpx") != r.Original().GetString("gpx"):
		p, err = gpxfile.Load(app, r, "")
	case r.GetInt("track_version") < gpx.GeoJSONVersion:
		// The stored track is missing or of an older format, so this save
		// rebuilds it from the stored gpx. A save of a copy loaded before the
		// backfill wrote its track therefore leaves the row with a track.
		//
		// The gpx and the stored gain and loss are unchanged, so elevation_dem
		// is too. A corrected row without file heights needs Valhalla for its
		// track, which a save does not wait on: the backfill restores it at the
		// next start, and until then clients draw the previous track or the gpx.
		if r.Collection().Fields.GetByName("elevation_dem") != nil && r.GetBool("elevation_dem") &&
			!r.GetBool("file_has_elevation") {
			return Unchanged
		}
		keep = true
		p, err = gpxfile.Load(app, r, "")
	default:
		return Unchanged
	}
	terrain := keep && r.GetBool("elevation_dem")

	if p == nil {
		// Nothing was read. A new or replaced gpx had nothing measured from it,
		// so the saved numbers are not terrain numbers; a rebuild of an
		// unchanged gpx keeps the stored state.
		warn(app, r, err)
		set(r, "", 0)
		if !keep {
			setElevationState(r, false, false)
		}
		return Failed
	}
	if err != nil || p.Result == nil {
		// The file has no usable track: derived, nothing to draw.
		set(r, "", gpx.GeoJSONVersion)
		setElevationState(r, terrain, false)
		return Terminal
	}

	res := p.Result
	// After a terrain step, Result no longer tells whether the file had heights.
	fileHeights := res.HasElevation && !res.DEMElevation
	if p.FileHeights != nil {
		fileHeights = *p.FileHeights
	}
	// The request hook measured gain and loss from this Result, so the state
	// follows it even when the track cannot be written.
	setElevationState(r, res.DEMElevation || terrain, fileHeights)

	file, err := NewFile(res)
	switch {
	case errors.Is(err, gpx.ErrGeoJSONTooLarge):
		warn(app, r, err)
		set(r, "", gpx.GeoJSONVersion)
		return Terminal
	case err != nil:
		warn(app, r, err)
		set(r, "", 0)
		return Failed
	}
	set(r, file, gpx.GeoJSONVersion)
	return Written
}

// Replace encodes res onto a record whose gpx is unchanged (Apply would skip
// it), without saving. A nil res or a track over the GeoJSON cap empties the
// track (Terminal); on Failed r is untouched and must not be saved.
func Replace(r *core.Record, res *gpx.Result, fileHasElevation bool) Outcome {
	if r.Collection().Fields.GetByName("track") == nil {
		return Unchanged
	}
	dem := res != nil && res.DEMElevation
	if res == nil {
		set(r, "", gpx.GeoJSONVersion)
		setElevationState(r, dem, fileHasElevation)
		return Terminal
	}
	file, err := NewFile(res)
	switch {
	case errors.Is(err, gpx.ErrGeoJSONTooLarge):
		set(r, "", gpx.GeoJSONVersion)
		setElevationState(r, dem, fileHasElevation)
		return Terminal
	case err != nil:
		return Failed
	}
	set(r, file, gpx.GeoJSONVersion)
	setElevationState(r, dem, fileHasElevation)
	return Written
}

func setElevationState(r *core.Record, dem, fileHeights bool) {
	fields := r.Collection().Fields
	if fields.GetByName("elevation_dem") != nil {
		r.Set("elevation_dem", dem)
	}
	if fields.GetByName("file_has_elevation") != nil {
		r.Set("file_has_elevation", fileHeights)
	}
}

func set(r *core.Record, track any, version int) {
	r.Set("track", track)
	r.Set("track_version", version)
}

func warn(app core.App, r *core.Record, err error) {
	app.Logger().Warn("track not written", "collection", r.Collection().Name, "id", r.Id, "error", err)
}
