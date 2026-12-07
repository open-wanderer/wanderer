// Package elevation measures the terrain correction of a GPX and bounds how much
// of that work runs at once. Every caller measures through Remeasure so a
// preview and a later save of the same file give the same numbers.
//
// It must not import routes, hooks, util or gpxmeasure, which all import it.
package elevation

import (
	"context"
	"errors"
	"net/http"
	"sync"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/router"

	"pocketbase/gpx"
	"pocketbase/services/dem"
)

// DirectionDEM replaces every height with the terrain height from Valhalla;
// DirectionFile keeps the file's own.
const (
	DirectionDEM  = "dem"
	DirectionFile = "file"
)

var (
	ErrBusy          = errors.New("elevation: every correction slot is taken")
	ErrInProgress    = errors.New("elevation: this record is being corrected")
	ErrNoFileHeights = errors.New("elevation: the file has no usable heights")
)

// slots bounds the terrain work that runs at once: parsing up to 500 000 points
// and waiting up to 30 s on Valhalla. A full set answers server_busy at once
// instead of queueing.
var slots = make(chan struct{}, 2)

// running holds the records being corrected, keyed "collection/id".
var running sync.Map

// Acquire takes a shared slot without waiting (ErrBusy when none is free) and,
// for a non-empty key, the per-record guard (ErrInProgress when it is held).
// The slot is taken first so a busy server answers the same for every record.
func Acquire(key string) (release func(), err error) {
	releaseSlot, releaseGuard, err := AcquireSplit(key)
	if err != nil {
		return nil, err
	}
	return func() {
		releaseGuard()
		releaseSlot()
	}, nil
}

// AcquireSplit is Acquire with separate releases, for a caller that holds the
// guard longer than the slot. Each release is idempotent.
func AcquireSplit(key string) (releaseSlot, releaseGuard func(), err error) {
	select {
	case slots <- struct{}{}:
	default:
		return nil, nil, ErrBusy
	}
	var slotOnce sync.Once
	releaseSlot = func() { slotOnce.Do(func() { <-slots }) }
	if key == "" {
		return releaseSlot, func() {}, nil
	}
	if _, held := running.LoadOrStore(key, struct{}{}); held {
		releaseSlot()
		return nil, nil, ErrInProgress
	}
	var guardOnce sync.Once
	return releaseSlot, func() { guardOnce.Do(func() { running.Delete(key) }) }, nil
}

// Remeasure re-measures res in place and reports whether the file had usable
// heights of its own before any terrain step. DirectionFile leaves res as it is.
// DirectionDEM waits on the network, so never call it inside a transaction.
func Remeasure(ctx context.Context, res *gpx.Result, direction string) (fileHeights bool, err error) {
	if res == nil {
		return false, dem.ErrNoPoints
	}
	fileHeights = res.HasElevation
	if direction == DirectionFile {
		if !fileHeights {
			return false, ErrNoFileHeights
		}
		return true, nil
	}
	if err := dem.Apply(ctx, res); err != nil {
		return fileHeights, err
	}
	return fileHeights, nil
}

// Coded builds the ApiError directly because NewApiError would turn the code
// into a sentence, and clients match the exact string.
func Coded(status int, code string) error {
	return &router.ApiError{Status: status, Message: code, Data: map[string]any{}}
}

// APIError maps errors of Acquire and Remeasure to coded errors; anything else
// is a Valhalla failure.
func APIError(err error) error {
	switch {
	case errors.Is(err, dem.ErrNotConfigured), errors.Is(err, dem.ErrUnusableURL):
		return Coded(http.StatusServiceUnavailable, "terrain_unavailable")
	case errors.Is(err, dem.ErrNoUsableHeights):
		return Coded(http.StatusUnprocessableEntity, "no_terrain_data")
	case errors.Is(err, dem.ErrNoPoints):
		return Coded(http.StatusUnprocessableEntity, "gpx_unusable")
	case errors.Is(err, ErrNoFileHeights):
		return Coded(http.StatusUnprocessableEntity, "no_file_heights")
	case errors.Is(err, ErrBusy):
		return Coded(http.StatusServiceUnavailable, "server_busy")
	case errors.Is(err, ErrInProgress):
		return Coded(http.StatusConflict, "correction_in_progress")
	default:
		return Coded(http.StatusBadGateway, "terrain_failed")
	}
}

// LocalAuthor reports whether the author of r is a local actor. The metrics of
// a federated copy belong to its origin instance.
func LocalAuthor(app core.App, r *core.Record) bool {
	actor, err := app.FindRecordById("activitypub_actors", r.GetString("author"))
	return err == nil && actor.GetBool("is_local")
}
