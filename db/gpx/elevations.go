package gpx

import (
	"errors"
	"fmt"
	"math"
)

// ApplyElevations replaces the elevation of every measured point with heights
// and re-measures gain and loss the same way a file's own elevations are.
//
// heights must hold one value per measured point, in Segments() order. A value
// the parser would reject as an <ele> counts as no elevation for that point.
// When the length differs from PointCount, or the heights would leave the
// result without usable elevation, nothing changes and an error is returned.
//
// Only ElevationGain, ElevationLoss, HasElevation and DEMElevation change.
func (r *Result) ApplyElevations(heights []float64) error {
	if r.PointCount == 0 {
		return errors.New("gpx: no points to apply elevations to")
	}
	if len(heights) != r.PointCount {
		return fmt.Errorf("gpx: %d heights for %d points", len(heights), r.PointCount)
	}
	usable := false
	for _, h := range heights {
		if usableHeight(h) {
			usable = true
			break
		}
	}
	if !usable {
		return errors.New("gpx: no usable height")
	}

	// Validated: write in the order Segments() and measure() walk the points.
	// Each segment gets a fresh slice and keeps its previous one, so a
	// rejection below restores the points exactly.
	type previous struct {
		seg *measuredSegment
		ele []float64
	}
	var saved []previous
	i := 0
	for ti := range r.tracks {
		for si := range r.tracks[ti].segments {
			seg := &r.tracks[ti].segments[si]
			saved = append(saved, previous{seg, seg.ele})
			written := make([]float64, len(seg.ele))
			for j := range written {
				if usableHeight(heights[i]) {
					written[j] = heights[i]
				} else {
					written[j] = math.NaN()
				}
				i++
			}
			seg.ele = written
		}
	}

	if !hasElevation(r.tracks) {
		for _, p := range saved {
			p.seg.ele = p.ele
		}
		return errors.New("gpx: heights give no usable elevation")
	}

	m := measure(r.tracks)
	r.ElevationGain = m.gain
	r.ElevationLoss = m.loss
	r.HasElevation = true
	r.DEMElevation = true
	return nil
}

// usableHeight is the elevation rule of the parser: finite and within
// maxAbsElevation.
func usableHeight(h float64) bool {
	return !math.IsNaN(h) && !math.IsInf(h, 0) && math.Abs(h) <= maxAbsElevation
}
