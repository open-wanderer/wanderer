package routeimage

import (
	"errors"
	"fmt"
	"hash/fnv"
	"slices"
	"strings"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"
	"pocketbase/gpx"
	"pocketbase/services/gpxfile"
)

// placeholderName is the stored name of a generated photo up to PocketBase's
// random suffix, so generated photos can be told apart from uploaded ones.
const placeholderName = "wanderer_route_placeholder"

func IsPlaceholder(filename string) bool {
	return strings.HasPrefix(filename, placeholderName+"_")
}

// WithoutPlaceholder lists the photos to attach to an activity. The
// placeholder is left out: Mastodon and other servers can't show SVG, and
// receiving wanderer instances render their own.
func WithoutPlaceholder(photos []string) []string {
	return slices.DeleteFunc(slices.Clone(photos), IsPlaceholder)
}

// Apply keeps the generated photo of a trail or summit log in step with its
// route, before the record is written, so the image exists as soon as the
// save returns.
//
// It drops the placeholder once the author adds photos of their own, and
// renders one when the record has a route but no photos: on create, when
// the route changes, and when the author removes the last photo. Records of
// remote authors get one too: activities leave the placeholder out, because
// other servers can't show SVG attachments, so every wanderer instance
// renders its own from the federated route.
func Apply(app core.App, record *core.Record) (err error) {
	defer func() {
		if r := recover(); r != nil {
			err = fmt.Errorf("panic: %v", r)
		}
	}()

	DropPlaceholder(record)
	if !needsPlaceholder(record) || !outdated(record) {
		return nil
	}
	p, ok := gpxfile.Stashed(record)
	if !ok {
		var loadErr error
		p, loadErr = gpxfile.Load(app, record, "")
		switch {
		case errors.Is(loadErr, gpx.ErrNoTrack):
			return nil
		case p == nil:
			return loadErr
		case loadErr != nil:
			return fmt.Errorf("parse gpx: %w", loadErr)
		}
	}
	if p.Result == nil {
		return nil
	}
	segments := Segments(p.Result)
	if len(segments) == 0 {
		return nil
	}

	file, err := filesystem.NewFileFromBytes(Render(segments, seed(p.Content)), placeholderName+".svg")
	if err != nil {
		return err
	}
	record.Set("photos", []any{file})
	if hasThumbnail(record) {
		record.Set("thumbnail", 0)
	}
	return nil
}

// needsPlaceholder is true when the record has a route and either no photos
// or only an earlier placeholder.
func needsPlaceholder(record *core.Record) bool {
	if !hasGPX(record) {
		return false
	}
	photos := photoEntries(record)
	if len(photos) == 0 {
		return true
	}
	name, ok := photos[0].(string)
	return len(photos) == 1 && ok && IsPlaceholder(name)
}

// outdated is true when the record has no placeholder for its current route.
// Other edits keep the one it has.
func outdated(record *core.Record) bool {
	if record.IsNew() || len(record.GetUnsavedFiles("gpx")) > 0 {
		return true
	}
	original := record.Original()
	if record.GetString("gpx") != original.GetString("gpx") {
		return true
	}
	return len(photoEntries(record)) == 0
}

func hasGPX(record *core.Record) bool {
	return record.GetString("gpx") != "" || len(record.GetUnsavedFiles("gpx")) > 0
}

// DropPlaceholder removes a generated photo once the author adds their own.
// On trails the thumbnail keeps pointing at the same photo.
func DropPlaceholder(record *core.Record) {
	photos := photoEntries(record)
	if len(photos) < 2 {
		return
	}
	i := slices.IndexFunc(photos, func(p any) bool {
		name, ok := p.(string)
		return ok && IsPlaceholder(name)
	})
	if i < 0 {
		return
	}

	record.Set("photos", slices.Delete(photos, i, i+1))
	if !hasThumbnail(record) {
		return
	}
	thumbnail := record.GetInt("thumbnail")
	switch {
	case thumbnail == i:
		thumbnail = 0
	case thumbnail > i:
		thumbnail--
	}
	record.Set("thumbnail", thumbnail)
}

// hasThumbnail is true for trails, which pick their cover photo by index.
func hasThumbnail(record *core.Record) bool {
	return record.Collection().Fields.GetByName("thumbnail") != nil
}

// photoEntries lists the stored names and, before a save, the files uploaded
// with it. GetStringSlice drops the whole list while it holds files.
func photoEntries(record *core.Record) []any {
	switch v := record.GetRaw("photos").(type) {
	case []any:
		return slices.Clone(v)
	case []string:
		entries := make([]any, len(v))
		for i, name := range v {
			entries[i] = name
		}
		return entries
	case string:
		if v != "" {
			return []any{v}
		}
	}
	return nil
}

// Segments returns the measured segments of a parsed GPX, in file order: its
// tracks, or its routes when it has no track. It is the point set the trail's
// metrics and polyline come from.
func Segments(res *gpx.Result) [][]Point {
	var segments [][]Point
	for _, seg := range res.Segments() {
		points := make([]Point, len(seg))
		for i, p := range seg {
			points[i] = Point{Lat: p.Lat, Lon: p.Lon}
		}
		segments = append(segments, points)
	}
	return segments
}

// seed gives every route its own contour pattern that stays the same when
// the placeholder is rendered again.
func seed(gpxContent []byte) float64 {
	h := fnv.New32a()
	h.Write(gpxContent)
	return float64(h.Sum32()%10000) / 100
}
