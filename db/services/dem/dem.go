// Package dem gives a GPX without elevation its heights from a Valhalla
// /height service. A file with its own elevation keeps it.
//
// The requests go through services/valhalla, which resolves the URL and never
// follows a redirect, caps the answer and bounds each request; only coordinates
// are sent, to the fixed path /height.
//
// Correct and Apply block on the network, so they must never be called while a
// database transaction is open.
package dem

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"math"
	"net/http"
	"sync"
	"time"

	"github.com/twpayne/go-polyline"
	"pocketbase/gpx"
	"pocketbase/services/slot"
	"pocketbase/services/valhalla"
)

// Limits. They are variables so tests can lower them.
var (
	// chunkSize is the most points sent in one request.
	chunkSize = 20000
	// totalTimeout bounds the whole correction of one file.
	totalTimeout = 30 * time.Second
	// correctSlots bounds the corrections that wait on Valhalla at once; its
	// capacity is the limit.
	correctSlots = make(chan struct{}, 3)
	// slotWait is the longest Correct waits for a free slot before it skips the
	// correction.
	slotWait = 5 * time.Second
)

// disabledOnce logs the unconfigured state once per process, not once per save.
var disabledOnce sync.Once

// codec is the polyline6 encoding Valhalla reads by default; coordinates are
// [lat, lon].
var codec = polyline.Codec{Dim: 2, Scale: 1e6}

type heightRequest struct {
	EncodedPolyline string `json:"encoded_polyline"`
}

type heightResponse struct {
	// Height has one entry per input location; a location without data is null.
	Height []*float64 `json:"height"`
}

// heights asks Valhalla for the height of every point, in order, in requests of
// at most chunkSize points sent one after the other. A null height becomes NaN.
// Any other answer than one height per point is an error, and an error in any
// chunk discards the heights of every chunk before it: DEM and file values are
// never mixed.
func heights(ctx context.Context, base string, points []gpx.LatLon) ([]float64, error) {
	out := make([]float64, 0, len(points))
	for start := 0; start < len(points); start += chunkSize {
		end := min(start+chunkSize, len(points))
		chunk, err := heightsChunk(ctx, base, points[start:end])
		if err != nil {
			return nil, err
		}
		out = append(out, chunk...)
	}
	return out, nil
}

// heightsChunk is one POST to <base>/height.
func heightsChunk(ctx context.Context, base string, points []gpx.LatLon) ([]float64, error) {
	coords := make([][]float64, len(points))
	for i, p := range points {
		coords[i] = []float64{p.Lat, p.Lon}
	}
	body, err := json.Marshal(heightRequest{EncodedPolyline: string(codec.EncodeCoords(nil, coords))})
	if err != nil {
		return nil, err
	}

	status, raw, err := valhalla.Post(ctx, base, "/height", body)
	if err != nil {
		return nil, err
	}
	if status != http.StatusOK {
		return nil, fmt.Errorf("valhalla answered status %d", status)
	}
	var decoded heightResponse
	if err := json.Unmarshal(raw, &decoded); err != nil {
		return nil, fmt.Errorf("decode valhalla height response: %w", err)
	}
	if len(decoded.Height) != len(points) {
		return nil, fmt.Errorf("valhalla returned %d heights for %d points", len(decoded.Height), len(points))
	}
	out := make([]float64, len(decoded.Height))
	for i, h := range decoded.Height {
		if h == nil {
			out[i] = math.NaN()
		} else {
			out[i] = *h
		}
	}
	return out, nil
}

var (
	// ErrNotConfigured and ErrUnusableURL are the client's own errors, so a
	// caller can match them with errors.Is whichever package it asked.
	ErrNotConfigured = valhalla.ErrNotConfigured
	ErrUnusableURL   = valhalla.ErrUnusableURL
	ErrNoPoints      = errors.New("dem: no points")
	// ErrNoUsableHeights: Valhalla answered with heights the parser does not
	// count as elevation, e.g. a flat track.
	ErrNoUsableHeights = errors.New("dem: valhalla heights give no usable elevation")
)

// ConfigError returns nil when a usable Valhalla URL is set, ErrNotConfigured
// when none is set and ErrUnusableURL when the set one has no host.
func ConfigError() error {
	_, err := valhalla.Resolve()
	return err
}

// Configured reports whether a usable Valhalla URL is set.
func Configured() bool {
	return valhalla.Configured()
}

// Apply replaces every height of res with Valhalla's, even when res has its
// own, and re-measures gain and loss. Every error leaves res untouched.
func Apply(ctx context.Context, res *gpx.Result) error {
	if res == nil || res.PointCount == 0 {
		return ErrNoPoints
	}
	base, err := valhalla.Resolve()
	if err != nil {
		return err
	}

	ctx, cancel := context.WithTimeout(ctx, totalTimeout)
	defer cancel()

	var points []gpx.LatLon
	for _, segment := range res.Segments() {
		points = append(points, segment...)
	}
	h, err := heights(ctx, base, points)
	if err != nil {
		return fmt.Errorf("valhalla heights: %w", err)
	}
	if err := res.ApplyElevations(h); err != nil {
		return fmt.Errorf("%w: %v", ErrNoUsableHeights, err)
	}
	return nil
}

// Correct applies Valhalla heights only when res has no elevation of its own
// and reports whether it did. Failures leave res untouched and are logged
// without coordinates.
//
// At most cap(correctSlots) corrections run at once. A call that finds no free
// slot within slotWait, or whose context ends while it waits, is skipped like a
// failure, and the wait counts against the same totalTimeout deadline.
func Correct(ctx context.Context, logger *slog.Logger, res *gpx.Result) bool {
	if res == nil || res.PointCount == 0 || res.HasElevation {
		return false
	}
	if logger == nil {
		logger = slog.Default()
	}

	err := ApplyBounded(ctx, res)
	switch {
	case err == nil:
		return true
	case errors.Is(err, ErrNotConfigured):
		disabledOnce.Do(func() {
			logger.Info("dem correction disabled: VALHALLA_URL is not set")
		})
	case errors.Is(err, ErrUnusableURL):
		logger.Warn("dem correction skipped", "error", "VALHALLA_URL is not a usable URL", "points", res.PointCount)
	default:
		logger.Warn("dem correction skipped", "error", err, "points", res.PointCount)
	}
	return false
}

// ApplyBounded is Apply limited by the same slots and deadline as Correct, for
// callers that need the error kind. At most cap(correctSlots) calls wait on
// Valhalla at once; a call that finds no free slot within slotWait returns
// slot.ErrNoSlot, and the wait counts against the totalTimeout deadline.
func ApplyBounded(ctx context.Context, res *gpx.Result) error {
	ctx, cancel := context.WithTimeout(ctx, totalTimeout)
	defer cancel()

	// An unconfigured URL fails in Apply at once, so only a real request waits.
	if Configured() {
		release, err := slot.Acquire(ctx, correctSlots, slotWait)
		if err != nil {
			return err
		}
		defer release()
	}
	return Apply(ctx, res)
}
