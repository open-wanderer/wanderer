package importer

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"mime"
	"net/http"
	"net/url"
	"os"
	urlpath "path"
	"path/filepath"
	"slices"
	"strings"
	"time"
	"unicode/utf8"

	"pocketbase/gpx"
	"pocketbase/pluginsystem"
	"pocketbase/services/dem"
	"pocketbase/services/gpxfile"
	"pocketbase/util"

	"github.com/gabriel-vasile/mimetype"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"
	"github.com/pocketbase/pocketbase/tools/security"
)

type Options struct {
	UserID                      string
	ActorID                     string
	DefaultPublic               bool
	CreateSummitLogForCompleted bool
	CategoryMapping             map[string]CategoryMappingValue
	Manifest                    pluginsystem.Manifest
	Policy                      pluginsystem.RequestPolicyContext
	Auth                        map[string]any
}

// Result tells the sync loop whether a plugin item created a new trail or was
// skipped because the same provider/external id had already been imported.
type Result struct {
	TrailID string
	Created bool
	Skipped bool
}

type CategoryMappingTarget struct {
	CategoryID    string
	SubcategoryID string
}

type CategoryMappingValue struct {
	Category    string
	Subcategory string
}

// ImportTrail is the boundary between plugin output and wanderer records. It
// validates the provider identity, deduplicates by trail_external_reference,
// stores the GPX/photos, maps GPX metrics onto the trail record, and creates the
// optional related waypoints and summit log.
func ImportTrail(ctx context.Context, app core.App, item pluginsystem.TrailImport, opts Options) (*Result, error) {
	if item.Source.Provider == "" || item.Source.ExternalID == "" {
		return nil, fmt.Errorf("source provider and externalId are required")
	}
	if existing, err := util.FindTrailByExternalReferenceForUser(app, opts.UserID, item.Source.Provider, item.Source.ExternalID); err != nil {
		return nil, err
	} else if existing != nil {
		return &Result{TrailID: existing.Id, Skipped: true}, nil
	}
	// Fail before saving a trail or its deduplication reference if the related
	// local summit log cannot be given its canonical identity.
	if opts.CreateSummitLogForCompleted && item.Kind == "completed" && os.Getenv("ORIGIN") == "" {
		return nil, fmt.Errorf("ORIGIN not set")
	}
	difficulty := normalizedDifficulty(item.Difficulty)

	collection, err := app.FindCollectionByNameOrId("trails")
	if err != nil {
		return nil, err
	}
	// A trails collection without a gpx file field is a schema fault, not a bad
	// track, so it aborts the sync.
	maxBytes, err := gpxfile.MaxSize(collection)
	if err != nil {
		return nil, err
	}

	gpxBytes, res, err := decodeAndParseGPX(item.Track, maxBytes)
	if err != nil {
		return nil, err
	}

	// Runs outside the transaction below, so a slow Valhalla holds no database
	// lock. Skipped when the provider's numbers override it anyway.
	if res != nil && !providerSuppliesElevation(item.Metadata) {
		dem.Correct(ctx, app.Logger(), res)
	}

	metrics := metricsFromResult(res)
	trackIndex := trackDistanceIndex{}
	gpxName := ""
	if res != nil {
		gpxName = res.Name
		trackIndex = trackDistanceIndexFromSegments(res.Segments())
	} else {
		// Without a track there is no start to take from the file, so the trail
		// is placed by the provider or by its first waypoint, never at 0, 0.
		start, ok := tracklessStart(item)
		if !ok {
			return nil, fmt.Errorf("%w: parse GPX: %w", ErrUnusableTrack, gpx.ErrNoTrack)
		}
		metrics.StartLat = start.Lat
		metrics.StartLon = start.Lon
	}

	// The plugin's name wins, then the GPX's own, so an import without a name
	// still gets a real one.
	name := resolveName(item.Name, gpxName, gpxfile.NameMax(collection))
	gpxFile, err := filesystem.NewFileFromBytes(gpxBytes, safeGPXFileName(name))
	if err != nil {
		return nil, err
	}

	record := core.NewRecord(collection)
	applyProviderStart(&metrics, trackIndex, item.Metadata)
	applyProviderMetrics(&metrics, item.Metadata)
	public := publicFromPrivacy(item.Privacy, opts.DefaultPublic)
	categoryTarget := CategoryTargetForImport(app, item, opts.CategoryMapping)
	date := dateFromImport(item, metrics)
	mediaBudget := &pluginMediaBudget{}
	mediaContext := pluginMediaLogContext{
		Provider:        item.Source.Provider,
		TrailExternalID: item.Source.ExternalID,
		TrailName:       name,
	}
	photos := photoFiles(ctx, app, collection, item.Photos, opts, mediaBudget, mediaContext)

	record.Load(map[string]any{
		"name":           name,
		"description":    item.Description,
		"public":         public,
		"completed":      item.Kind == "completed",
		"distance":       metrics.Distance,
		"elevation_gain": metrics.ElevationGain,
		"elevation_loss": metrics.ElevationLoss,
		"duration":       metrics.Duration,
		"date":           date,
		"lat":            metrics.StartLat,
		"lon":            metrics.StartLon,
		"category":       categoryTarget.CategoryID,
		"subcategory":    categoryTarget.SubcategoryID,
		"author":         opts.ActorID,
	})
	record.Set("difficulty", difficulty)
	if item.Kind == "completed" {
		record.Set("completed_at", date)
	}
	record.Set("gpx", gpxFile)
	// The track hook encodes this already DEM-corrected result, so the stored
	// track carries the heights the stored gain and loss came from (D-14)
	// without a second Valhalla call, and the placeholder hook reuses the same
	// bytes. The record is not marked derived: the after-success SavePolyline
	// still has to run for imports.
	gpxfile.Stash(record, &gpxfile.Parsed{Content: gpxBytes, Result: res})
	if len(photos) > 0 {
		record.Set("photos", photos)
	}

	util.SanitizeHTMLFieldsWithLimits(record)
	// photoFiles drops the remaining photos once the sync is cancelled. Saving
	// then would keep a trail that later syncs skip as already imported.
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	// The trail and its external reference are saved together, so a trail never
	// exists without the reference that stops later syncs from importing it
	// again. The trail's after-create hooks run once this commits; if one of
	// them fails, the error is returned but both records stay.
	err = app.RunInTransaction(func(txApp core.App) error {
		if err := txApp.Save(record); err != nil {
			return err
		}
		return util.EnsureTrailExternalReference(txApp, record.Id, item.Source.Provider, item.Source.ExternalID, opts.Manifest.ID, ProviderCategoryFromImport(item))
	})
	if err != nil {
		return nil, err
	}
	// The reference now makes later syncs skip this trail, so save its
	// waypoints even if the sync is cancelled.
	ctx, cancel := finishContext(ctx, importFinishTimeout)
	defer cancel()

	if err := createWaypoints(ctx, app, item.Waypoints, opts, mediaBudget, record.Id, trackIndex, mediaContext); err != nil {
		return nil, err
	}

	if opts.CreateSummitLogForCompleted && item.Kind == "completed" {
		if err := createSummitLog(app, record.Id, opts.ActorID, date, metrics); err != nil {
			return nil, err
		}
	}

	return &Result{TrailID: record.Id, Created: true}, nil
}

func normalizedDifficulty(value string) string {
	switch value {
	case "easy", "moderate", "difficult":
		return value
	default:
		return ""
	}
}

type trailMetrics struct {
	Distance      float64
	ElevationGain float64
	ElevationLoss float64
	Duration      float64
	StartLat      float64
	StartLon      float64
	StartTime     time.Time
	// HasStartTime tells a GPX start instant from the zero value, since the
	// instant 0001-01-01T00:00:00Z is the zero time.
	HasStartTime bool
}

type geoPoint struct {
	Lat float64
	Lon float64
}

type trackDistanceIndex struct {
	points   []indexedTrackPoint
	segments []indexedTrackSegment
}

type indexedTrackPoint struct {
	point    geoPoint
	distance float64
}

type indexedTrackSegment struct {
	start         geoPoint
	end           geoPoint
	startDistance float64
	length        float64
}

const maxProviderStartDistanceMeters = 1000

// ErrUnusableTrack marks plugin track content the host cannot import. The sync
// loop skips the item and retries it on the next sync. App failures (database,
// ORIGIN, a cancelled context, a schema fault) never carry it and abort the sync.
var ErrUnusableTrack = errors.New("unusable plugin track")

// decodeAndParseGPX decodes the plugin's base64 GPX and measures it with
// db/gpx under maxBytes, the byte cap of the trails collection's gpx field.
// Plugins must return GPX so the host can compute canonical trail metrics
// itself. A file without a usable track or route point returns its content with
// a nil Result: ImportTrail then measures nothing and stores no geometry, as an
// API upload of the same file does. Every other failure wraps ErrUnusableTrack:
// all of them are properties of the plugin's track content, since a
// bytes.Reader cannot fail.
func decodeAndParseGPX(track pluginsystem.Track, maxBytes int64) ([]byte, *gpx.Result, error) {
	if track.Format != "gpx" {
		return nil, nil, fmt.Errorf("%w: unsupported track format %q", ErrUnusableTrack, track.Format)
	}
	if track.ContentBase64 == "" {
		return nil, nil, fmt.Errorf("%w: track contentBase64 is required", ErrUnusableTrack)
	}

	content, err := base64.StdEncoding.DecodeString(track.ContentBase64)
	if err != nil {
		return nil, nil, fmt.Errorf("%w: decode GPX: %w", ErrUnusableTrack, err)
	}
	// Parse stops at the root close, so trailing bytes can exceed the cap without
	// ErrTooLarge, and PocketBase would then reject the file at Save and abort the
	// sync.
	if int64(len(content)) > maxBytes {
		return nil, nil, fmt.Errorf("%w: decoded GPX exceeds %d bytes: %w", ErrUnusableTrack, maxBytes, gpx.ErrTooLarge)
	}

	// The empty fallback name lets res.Name == "" mean "the GPX names nothing".
	res, err := gpx.Parse(bytes.NewReader(content), maxBytes, "")
	if errors.Is(err, gpx.ErrNoTrack) {
		return content, nil, nil
	}
	if err != nil {
		return nil, nil, fmt.Errorf("%w: parse GPX: %w", ErrUnusableTrack, err)
	}

	return content, res, nil
}

// metricsFromResult derives fallback trail fields from the parsed GPX. An
// import without provider metrics stores what an API upload of the same file
// stores. Provider metadata may override summary metrics and, when plausible,
// the displayed start point. A nil res gives zero metrics.
func metricsFromResult(res *gpx.Result) trailMetrics {
	if res == nil {
		return trailMetrics{}
	}
	metrics := trailMetrics{
		Distance: res.Distance,
		Duration: float64(res.DurationMs) / 1000,
		StartLat: res.Start.Lat,
		StartLon: res.Start.Lon,
	}
	// db/gpx does not zero gain and loss when HasElevation is false.
	if res.HasElevation {
		metrics.ElevationGain = res.ElevationGain
		metrics.ElevationLoss = res.ElevationLoss
	}
	// StartTime is only meaningful where StartDate is set.
	if res.StartDate != "" {
		metrics.StartTime = res.StartTime
		metrics.HasStartTime = true
	}
	return metrics
}

// tracklessStart picks the start of an item whose GPX has no track point: the
// provider's start from the metadata, then the first waypoint with usable
// coordinates. A coordinate pair of exactly 0, 0 counts as missing.
func tracklessStart(item pluginsystem.TrailImport) (geoPoint, bool) {
	if start, ok := providerStartFromMetadata(item.Metadata); ok && !isOrigin(start) {
		return start, true
	}
	for _, waypoint := range item.Waypoints {
		start := geoPoint{Lat: waypoint.Lat, Lon: waypoint.Lon}
		if math.Abs(start.Lat) <= 90 && math.Abs(start.Lon) <= 180 && !isOrigin(start) {
			return start, true
		}
	}
	return geoPoint{}, false
}

func isOrigin(point geoPoint) bool {
	return point.Lat == 0 && point.Lon == 0
}

// applyProviderStart lets providers correct the displayed trail start when the
// provider's intended start is close to the imported GPX track. Implausible
// starts are ignored so broken metadata does not move trails off their geometry.
func applyProviderStart(metrics *trailMetrics, trackIndex trackDistanceIndex, metadata map[string]any) {
	if metrics == nil || len(metadata) == 0 {
		return
	}
	start, ok := providerStartFromMetadata(metadata)
	if !ok || !providerStartNearTrack(trackIndex, start) {
		return
	}
	metrics.StartLat = start.Lat
	metrics.StartLon = start.Lon
}

func providerStartFromMetadata(metadata map[string]any) (geoPoint, bool) {
	raw, ok := metadata["providerStart"]
	if !ok {
		return geoPoint{}, false
	}
	values, ok := raw.(map[string]any)
	if !ok {
		return geoPoint{}, false
	}
	lat, ok := floatMetadata(values, "lat")
	if !ok {
		lat, ok = floatMetadata(values, "latitude")
	}
	if !ok {
		return geoPoint{}, false
	}
	lon, ok := floatMetadata(values, "lon")
	if !ok {
		lon, ok = floatMetadata(values, "longitude")
	}
	if !ok || lat < -90 || lat > 90 || lon < -180 || lon > 180 {
		return geoPoint{}, false
	}
	return geoPoint{Lat: lat, Lon: lon}, true
}

func providerStartNearTrack(trackIndex trackDistanceIndex, start geoPoint) bool {
	distance, ok := trackIndex.nearest(start)
	return ok && distance.offTrack <= maxProviderStartDistanceMeters
}

type trackDistance struct {
	fromStart float64
	offTrack  float64
}

func trackDistanceIndexFromSegments(segments [][]gpx.LatLon) trackDistanceIndex {
	index := trackDistanceIndex{}
	// The distance runs on across the gaps between segments and tracks, as the
	// web's distance from start does, but a gap is no recorded track that a
	// waypoint could be projected onto.
	totalDistance := 0.0
	var previous geoPoint
	hasPrevious := false
	for _, segment := range segments {
		for i, point := range segment {
			current := geoPoint{Lat: point.Lat, Lon: point.Lon}
			if !hasPrevious {
				index.points = append(index.points, indexedTrackPoint{
					point:    current,
					distance: totalDistance,
				})
				previous = current
				hasPrevious = true
				continue
			}
			length := util.HaversineDistanceMeters(previous.Lat, previous.Lon, current.Lat, current.Lon)
			if length > 0 && i > 0 {
				index.segments = append(index.segments, indexedTrackSegment{
					start:         previous,
					end:           current,
					startDistance: totalDistance,
					length:        length,
				})
			}
			totalDistance += length
			index.points = append(index.points, indexedTrackPoint{
				point:    current,
				distance: totalDistance,
			})
			previous = current
		}
	}
	return index
}

func (index trackDistanceIndex) nearest(point geoPoint) (trackDistance, bool) {
	var nearest trackDistance
	found := false
	for _, candidate := range index.points {
		offTrack := util.HaversineDistanceMeters(point.Lat, point.Lon, candidate.point.Lat, candidate.point.Lon)
		if !found || offTrack < nearest.offTrack {
			nearest = trackDistance{fromStart: candidate.distance, offTrack: offTrack}
			found = true
		}
	}
	for _, segment := range index.segments {
		offTrack, t := pointToSegmentProjectionMeters(point, segment.start, segment.end)
		fromStart := segment.startDistance + segment.length*t
		if !found || offTrack < nearest.offTrack {
			nearest = trackDistance{fromStart: fromStart, offTrack: offTrack}
			found = true
		}
	}
	return nearest, found
}

func pointToSegmentProjectionMeters(point geoPoint, start geoPoint, end geoPoint) (float64, float64) {
	const earthRadius = 6371000.0
	latRad := point.Lat * math.Pi / 180
	toXY := func(p geoPoint) (float64, float64) {
		x := (p.Lon - point.Lon) * math.Pi / 180 * math.Cos(latRad) * earthRadius
		y := (p.Lat - point.Lat) * math.Pi / 180 * earthRadius
		return x, y
	}

	startX, startY := toXY(start)
	endX, endY := toXY(end)
	dx := endX - startX
	dy := endY - startY
	lengthSquared := dx*dx + dy*dy
	if lengthSquared == 0 {
		return math.Hypot(startX, startY), 0
	}
	t := -(startX*dx + startY*dy) / lengthSquared
	if t < 0 {
		t = 0
	} else if t > 1 {
		t = 1
	}
	closestX := startX + t*dx
	closestY := startY + t*dy
	return math.Hypot(closestX, closestY), t
}

// applyProviderMetrics lets plugins preserve provider-provided summary metrics
// where those values are more authoritative than values recalculated from a
// simplified/import GPX. GPX parsing remains mandatory and provides fallback
// metrics plus the start coordinate; a file without a usable point contributes
// zero metrics.
func applyProviderMetrics(metrics *trailMetrics, metadata map[string]any) {
	if metrics == nil || len(metadata) == 0 {
		return
	}
	if value, ok := positiveFloatMetadata(metadata, "distance"); ok {
		metrics.Distance = value
	}
	if value, ok := positiveFloatMetadata(metadata, "elevationGain"); ok {
		metrics.ElevationGain = value
	}
	if value, ok := positiveFloatMetadata(metadata, "elevationLoss"); ok {
		metrics.ElevationLoss = value
	}
	if value, ok := positiveFloatMetadata(metadata, "duration"); ok {
		metrics.Duration = value
	}
}

// providerSuppliesElevation reports whether metadata carries a positive
// elevationGain and a positive elevationLoss. applyProviderMetrics then
// overrides both values, so a DEM result would be discarded.
func providerSuppliesElevation(metadata map[string]any) bool {
	_, gain := positiveFloatMetadata(metadata, "elevationGain")
	_, loss := positiveFloatMetadata(metadata, "elevationLoss")
	return gain && loss
}

func positiveFloatMetadata(metadata map[string]any, key string) (float64, bool) {
	value, ok := floatMetadata(metadata, key)
	return value, ok && value > 0
}

func floatMetadata(metadata map[string]any, key string) (float64, bool) {
	switch value := metadata[key].(type) {
	case float64:
		return value, true
	case float32:
		floatValue := float64(value)
		return floatValue, true
	case int:
		floatValue := float64(value)
		return floatValue, true
	case int64:
		floatValue := float64(value)
		return floatValue, true
	case int32:
		floatValue := float64(value)
		return floatValue, true
	case json.Number:
		parsed, err := value.Float64()
		return parsed, err == nil
	default:
		return 0, false
	}
}

// publicFromPrivacy respects explicit provider privacy when present and falls
// back to the user's wanderer default when the plugin leaves privacy unset.
func publicFromPrivacy(privacy *string, defaultPublic bool) bool {
	if privacy == nil || *privacy == "" {
		return defaultPublic
	}
	return *privacy == "public"
}

// dateFromImport chooses the best available trail date: provider start time,
// the GPX start instant, then the import time.
func dateFromImport(item pluginsystem.TrailImport, metrics trailMetrics) time.Time {
	if item.StartedAt != nil {
		return *item.StartedAt
	}
	if metrics.HasStartTime {
		return metrics.StartTime
	}
	return time.Now()
}

// createWaypoints persists plugin-provided waypoints after the trail exists so
// they can reference the imported trail record.
func createWaypoints(ctx context.Context, app core.App, waypoints []pluginsystem.Waypoint, opts Options, mediaBudget *pluginMediaBudget, trailID string, trackIndex trackDistanceIndex, mediaContext pluginMediaLogContext) error {
	if len(waypoints) == 0 {
		return nil
	}

	collection, err := app.FindCollectionByNameOrId("waypoints")
	if err != nil {
		return err
	}

	for _, waypoint := range waypoints {
		record := core.NewRecord(collection)
		icon := waypoint.Icon
		if icon == "" {
			icon = "circle"
		}
		distanceFromStart := 0.0
		if distance, ok := trackIndex.nearest(geoPoint{Lat: waypoint.Lat, Lon: waypoint.Lon}); ok {
			distanceFromStart = distance.fromStart
		}
		waypointMediaContext := mediaContext
		waypointMediaContext.WaypointName = waypoint.Name
		photos := photoFiles(ctx, app, collection, waypoint.Photos, opts, mediaBudget, waypointMediaContext)
		// An unnamed waypoint is only there for its photos, so skip it without them.
		if waypoint.Name == "" && waypoint.Description == "" && len(waypoint.Photos) > 0 && len(photos) == 0 {
			continue
		}
		record.Load(map[string]any{
			"name":                waypoint.Name,
			"description":         waypoint.Description,
			"lat":                 waypoint.Lat,
			"lon":                 waypoint.Lon,
			"icon":                icon,
			"author":              opts.ActorID,
			"distance_from_start": distanceFromStart,
			"trail":               trailID,
		})
		if len(photos) > 0 {
			record.Set("photos", photos)
		}
		util.SanitizeHTMLFieldsWithLimits(record)
		if err := app.Save(record); err != nil {
			return err
		}
	}

	return nil
}

// photoFiles converts plugin photo descriptors into PocketBase file objects.
// Individual photo failures are logged and skipped so one broken media URL does
// not fail the whole trail import.
//
// pluginMediaBudget tracks bytes across the whole import (trail plus all of its
// waypoints) so total media size stays bounded regardless of waypoint count.
// The item count, by contrast, is capped per photoFiles call (i.e. per trail or
// per waypoint) so a trail's own photos cannot starve every waypoint's photos.
type pluginMediaBudget struct {
	bytes int64
}

type pluginMediaLogContext struct {
	Provider        string
	TrailExternalID string
	TrailName       string
	WaypointName    string
}

var pluginMediaRetryDelays = []time.Duration{time.Second, 3 * time.Second}

// importFinishTimeout bounds the waypoint photo downloads of a saved trail
// once its sync has ended; photoFiles skips the rest when it runs out.
const importFinishTimeout = 5 * time.Minute

// finishContext outlives ctx, and runs out timeout after ctx ends, so an
// uncancelled sync is not capped.
func finishContext(ctx context.Context, timeout time.Duration) (context.Context, context.CancelFunc) {
	finish, cancel := context.WithCancel(context.WithoutCancel(ctx))
	stop := context.AfterFunc(ctx, func() {
		timer := time.NewTimer(timeout)
		defer timer.Stop()
		select {
		case <-timer.C:
			cancel()
		case <-finish.Done():
		}
	})
	return finish, func() {
		stop()
		cancel()
	}
}

func (b *pluginMediaBudget) remainingBytes() int64 {
	remaining := util.DefaultPluginMaxImportMediaBytes - b.bytes
	if remaining < util.DefaultPluginMediaMaxBytes {
		return remaining
	}
	return util.DefaultPluginMediaMaxBytes
}

func photoFiles(ctx context.Context, app core.App, collection *core.Collection, photos []pluginsystem.Photo, opts Options, budget *pluginMediaBudget, mediaContext pluginMediaLogContext) []*filesystem.File {
	if len(photos) == 0 {
		return nil
	}

	files := make([]*filesystem.File, 0, len(photos))
	allowedMimeTypes := photoMimeTypes(collection)
	now := time.Now()
	items := 0
	for _, photo := range photos {
		if items >= util.DefaultPluginMaxMediaItemsPerEntity {
			logSkippedPluginPhoto(app, "skipping plugin photo because photo item limit was reached", mediaContext, photo, "limit", util.DefaultPluginMaxMediaItemsPerEntity)
			continue
		}
		if err := ctx.Err(); err != nil {
			logSkippedPluginPhoto(app, "skipping plugin photo because import context was cancelled", mediaContext, photo, "error", err)
			return files
		}
		if photo.Source.ExpiresAt != nil && photo.Source.ExpiresAt.Before(now) {
			logSkippedPluginPhoto(app, "skipping expired plugin photo", mediaContext, photo)
			continue
		}
		maxBytes := budget.remainingBytes()
		if maxBytes <= 0 {
			logSkippedPluginPhoto(app, "skipping plugin photo because aggregate media byte limit was reached", mediaContext, photo, "limit", util.DefaultPluginMaxImportMediaBytes)
			continue
		}

		file, bytesRead, err := photoFile(ctx, photo, opts, maxBytes, allowedMimeTypes)
		if err != nil {
			logSkippedPluginPhoto(app, "skipping invalid plugin photo", mediaContext, photo, "error", err)
			continue
		}
		if file != nil {
			files = append(files, file)
			items++
			budget.bytes += bytesRead
		}
	}

	return files
}

func photoMimeTypes(collection *core.Collection) []string {
	if collection == nil {
		return nil
	}
	field, _ := collection.Fields.GetByName("photos").(*core.FileField)
	if field == nil {
		return nil
	}
	return field.MimeTypes
}

func logSkippedPluginPhoto(app core.App, message string, mediaContext pluginMediaLogContext, photo pluginsystem.Photo, extra ...any) {
	attrs := []any{
		"provider", mediaContext.Provider,
		"trail_external_id", mediaContext.TrailExternalID,
		"trail_name", mediaContext.TrailName,
		"photo_external_id", photo.ExternalID,
		"filename", photo.Filename,
		"source_type", photo.Source.Type,
	}
	if mediaContext.WaypointName != "" {
		attrs = append(attrs, "waypoint_name", mediaContext.WaypointName)
	}
	app.Logger().Warn(message, append(attrs, extra...)...)
}

// photoFile fetches one plugin-provided photo source. URL sources are validated
// before PocketBase performs the server-side download.
func photoFile(ctx context.Context, photo pluginsystem.Photo, opts Options, maxBytes int64, allowedMimeTypes []string) (*filesystem.File, int64, error) {
	var fetch func() (*util.SafeFetchResult, error)
	switch photo.Source.Type {
	case "url":
		if photo.Source.URL == "" {
			return nil, 0, fmt.Errorf("photo URL is empty")
		}
		if err := validateRemoteMediaURLSyntax(photo.Source.URL); err != nil {
			return nil, 0, err
		}
		fetch = func() (*util.SafeFetchResult, error) {
			return util.FetchPublicURL(ctx, photo.Source.URL, maxBytes)
		}
	case "connector":
		fetch = func() (*util.SafeFetchResult, error) {
			return fetchConnectorMedia(ctx, photo, opts, maxBytes)
		}
	default:
		return nil, 0, fmt.Errorf("unsupported photo source type %q", photo.Source.Type)
	}

	fetched, err := fetchPluginMediaWithRetry(ctx, pluginMediaRetryDelays, fetch)
	if err != nil {
		return nil, 0, err
	}
	if err := validatePhotoMimeType(fetched.Body, allowedMimeTypes); err != nil {
		return nil, int64(len(fetched.Body)), err
	}
	file, err := filesystem.NewFileFromBytes(fetched.Body, safeMediaFileName(photo.Filename, urlPathBase(fetched.FinalURL), fetched.ContentType, photo.ContentType))
	return file, int64(len(fetched.Body)), err
}

func fetchPluginMediaWithRetry(ctx context.Context, retryDelays []time.Duration, fetch func() (*util.SafeFetchResult, error)) (*util.SafeFetchResult, error) {
	for attempt := 0; ; attempt++ {
		fetched, err := fetch()
		if err == nil {
			return fetched, nil
		}
		if !util.IsRetryablePluginMediaError(err) || attempt >= len(retryDelays) {
			if attempt == 0 {
				return nil, err
			}
			return nil, fmt.Errorf("plugin media fetch failed after %d attempts: %w", attempt+1, err)
		}

		timer := time.NewTimer(retryDelays[attempt])
		select {
		case <-ctx.Done():
			if !timer.Stop() {
				<-timer.C
			}
			return nil, ctx.Err()
		case <-timer.C:
		}
	}
}

func validatePhotoMimeType(body []byte, allowedMimeTypes []string) error {
	if len(allowedMimeTypes) == 0 {
		return nil
	}
	detected := mimetype.Detect(body)
	for _, allowed := range allowedMimeTypes {
		if detected.Is(allowed) {
			return nil
		}
	}
	return fmt.Errorf("detected MIME type %q is not allowed (allowed: %s)", detected.String(), strings.Join(allowedMimeTypes, ", "))
}

func fetchConnectorMedia(ctx context.Context, photo pluginsystem.Photo, opts Options, maxBytes int64) (*util.SafeFetchResult, error) {
	if photo.Source.MediaRef == nil {
		return nil, fmt.Errorf("connector mediaRef is required")
	}
	ref := *photo.Source.MediaRef
	if ref.AssetID != "" && ref.Path == "" {
		return nil, fmt.Errorf("mediaRef.assetId is metadata only; path is required")
	}
	target := pluginsystem.RequestTarget{
		Type:      "connector",
		Connector: ref.Connector,
		Path:      ref.Path,
		Query:     ref.Query,
	}
	resolved, err := pluginsystem.ResolveRequestTarget(opts.Manifest, target, opts.Policy)
	if err != nil {
		return nil, err
	}
	if ref.Auth != "" {
		if !resolved.Connector.SupportsMediaAuth {
			return nil, fmt.Errorf("connector %q does not support media auth", ref.Connector)
		}
		if len(resolved.Connector.Auth) > 0 && !slices.Contains(resolved.Connector.Auth, ref.Auth) {
			return nil, fmt.Errorf("auth context %q is not permitted for connector %q", ref.Auth, ref.Connector)
		}
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, resolved.URL.String(), nil)
	if err != nil {
		return nil, err
	}
	if err := pluginsystem.InjectRequestAuthForContext(opts.Manifest, opts.Auth, ref.Auth, req); err != nil {
		return nil, err
	}
	var storageRedirect *storageRedirectTarget
	client, err := util.ConnectorHTTPClient(util.ConnectorHTTPPolicy{
		BaseURL:      resolved.Connector.BaseURL,
		AllowPrivate: resolved.Connector.AllowPrivate,
		TLSMode:      resolved.Connector.TLS.Mode,
		TLSCABundle:  resolved.Connector.TLS.CABundle,
	}, func(req *http.Request, via []*http.Request) error {
		if len(via) >= 10 {
			return fmt.Errorf("too many redirects")
		}
		previous := resolved.URL
		if len(via) > 0 {
			previous = via[len(via)-1].URL
		}
		if err := pluginsystem.ValidateConnectorRedirect(resolved.Connector, previous, req.URL); err == nil {
			return nil
		}
		origin, err := pluginsystem.ConnectorStorageRedirectOrigin(resolved.Connector, previous, req.URL)
		if err != nil {
			return err
		}
		stripConnectorAuth(req, opts.Manifest, ref.Auth)
		storageRedirect = &storageRedirectTarget{
			URL:    req.URL.String(),
			Origin: origin,
		}
		return http.ErrUseLastResponse
	})
	if err != nil {
		return nil, err
	}
	resp, err := client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if storageRedirect != nil && resp.StatusCode >= 300 && resp.StatusCode < 400 {
		return fetchStorageRedirectMedia(ctx, *storageRedirect, maxBytes)
	}
	if err := util.ValidatePluginMediaStatus(resp.StatusCode); err != nil {
		return nil, err
	}
	body, err := util.ReadBoundedForPlugin(resp.Body, maxBytes)
	if err != nil {
		return nil, err
	}
	return &util.SafeFetchResult{Body: body, ContentType: resp.Header.Get("Content-Type"), FinalURL: resp.Request.URL.String()}, nil
}

type storageRedirectTarget struct {
	URL    string
	Origin pluginsystem.ResolvedConnectorOrigin
}

func fetchStorageRedirectMedia(ctx context.Context, redirect storageRedirectTarget, maxBytes int64) (*util.SafeFetchResult, error) {
	storageConnector := pluginsystem.ResolvedConnectorTarget{
		Name:                redirect.Origin.Name,
		BaseURL:             redirect.Origin.BaseURL,
		BasePath:            redirect.Origin.BasePath,
		AllowPrivate:        redirect.Origin.AllowPrivate,
		TLS:                 redirect.Origin.TLS,
		AllowedPathPrefixes: []string{"/"},
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, redirect.URL, nil)
	if err != nil {
		return nil, err
	}
	client, err := util.ConnectorHTTPClient(util.ConnectorHTTPPolicy{
		BaseURL:      redirect.Origin.BaseURL,
		AllowPrivate: redirect.Origin.AllowPrivate,
		TLSMode:      redirect.Origin.TLS.Mode,
		TLSCABundle:  redirect.Origin.TLS.CABundle,
	}, func(req *http.Request, via []*http.Request) error {
		if len(via) >= 10 {
			return fmt.Errorf("too many redirects")
		}
		previous := req.URL
		if len(via) > 0 {
			previous = via[len(via)-1].URL
		}
		return pluginsystem.ValidateConnectorRedirect(storageConnector, previous, req.URL)
	})
	if err != nil {
		return nil, err
	}
	resp, err := client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if err := util.ValidatePluginMediaStatus(resp.StatusCode); err != nil {
		return nil, err
	}
	body, err := util.ReadBoundedForPlugin(resp.Body, maxBytes)
	if err != nil {
		return nil, err
	}
	return &util.SafeFetchResult{Body: body, ContentType: resp.Header.Get("Content-Type"), FinalURL: resp.Request.URL.String()}, nil
}

func stripConnectorAuth(req *http.Request, manifest pluginsystem.Manifest, authName string) {
	req.Header.Del(pluginsystem.AuthHeaderAuthorization)
	if authName == "" {
		return
	}
	authContext, ok := manifest.Auth.Contexts[authName]
	if !ok {
		return
	}
	if authContext.Name != "" {
		req.Header.Del(authContext.Name)
		req.URL.RawQuery = removeRawQueryParamOrdered(req.URL.RawQuery, authContext.Name)
	}
	if authContext.SecretField != "" {
		req.Header.Del(authContext.SecretField)
		req.URL.RawQuery = removeRawQueryParamOrdered(req.URL.RawQuery, authContext.SecretField)
	}
}

func validateRemoteMediaURLSyntax(rawURL string) error {
	parsed, err := url.Parse(rawURL)
	if err != nil {
		return fmt.Errorf("invalid media URL: %w", err)
	}
	if parsed.Scheme != "http" && parsed.Scheme != "https" {
		return fmt.Errorf("unsupported media URL scheme %q", parsed.Scheme)
	}
	host := parsed.Hostname()
	if host == "" {
		return fmt.Errorf("media URL has no host")
	}
	return nil
}

func urlPathBase(rawURL string) string {
	parsed, err := url.Parse(rawURL)
	if err != nil {
		return ""
	}
	return urlpath.Base(parsed.Path)
}

func removeRawQueryParamOrdered(rawQuery string, name string) string {
	if rawQuery == "" || name == "" {
		return rawQuery
	}
	parts := strings.Split(rawQuery, "&")
	kept := make([]string, 0, len(parts))
	for _, part := range parts {
		if part == "" {
			continue
		}
		rawName := part
		if idx := strings.Index(rawName, "="); idx >= 0 {
			rawName = rawName[:idx]
		}
		decodedName, err := url.QueryUnescape(rawName)
		if err == nil && decodedName == name {
			continue
		}
		kept = append(kept, part)
	}
	return strings.Join(kept, "&")
}

// createSummitLog mirrors completed imported trails into summit_logs when the
// user has enabled that compatibility option.
func createSummitLog(app core.App, trailID string, actorID string, date time.Time, metrics trailMetrics) error {
	origin := os.Getenv("ORIGIN")
	if origin == "" {
		return fmt.Errorf("ORIGIN not set")
	}
	collection, err := app.FindCollectionByNameOrId("summit_logs")
	if err != nil {
		return err
	}

	record := core.NewRecord(collection)
	// Server-side imports bypass the native Summit Book request hook. Allocate
	// the ID first so the initial save includes the same local IRI.
	record.Id = security.RandomStringWithAlphabet(core.DefaultIdLength, core.DefaultIdAlphabet)
	record.Load(map[string]any{
		"iri":            fmt.Sprintf("%s/api/v1/summit-log/%s", origin, record.Id),
		"distance":       metrics.Distance,
		"elevation_gain": metrics.ElevationGain,
		"elevation_loss": metrics.ElevationLoss,
		"duration":       metrics.Duration,
		"date":           date,
		"author":         actorID,
		"trail":          trailID,
	})

	return app.Save(record)
}

func CategoryTargetForImport(app core.App, item pluginsystem.TrailImport, mapping map[string]CategoryMappingValue) CategoryMappingTarget {
	if categoryTarget, matched := CategoryTargetFromProviderMapping(app, ProviderCategoryFromImport(item), mapping); matched {
		return categoryTarget
	}
	return categoryTargetForActivityType(app, item.ActivityType)
}

func categoryIDForImport(app core.App, item pluginsystem.TrailImport, mapping map[string]CategoryMappingValue) string {
	return CategoryTargetForImport(app, item, mapping).CategoryID
}

func ProviderCategoryFromImport(item pluginsystem.TrailImport) string {
	value, _ := item.Metadata["providerCategory"].(string)
	if strings.TrimSpace(value) != "" {
		return strings.TrimSpace(value)
	}
	value, _ = item.Metadata["sourceSport"].(string)
	return strings.TrimSpace(value)
}

func CategoryFromProviderMapping(app core.App, providerCategory string, mapping map[string]CategoryMappingValue) (string, bool) {
	target, matched := CategoryTargetFromProviderMapping(app, providerCategory, mapping)
	return target.CategoryID, matched
}

func CategoryTargetFromProviderMapping(app core.App, providerCategory string, mapping map[string]CategoryMappingValue) (CategoryMappingTarget, bool) {
	providerCategory = strings.TrimSpace(providerCategory)
	if providerCategory == "" || len(mapping) == 0 {
		return CategoryMappingTarget{}, false
	}
	mappingTarget, matched := mapping[providerCategory]
	if !matched {
		return CategoryMappingTarget{}, false
	}
	if mappingTarget.Category == "" && mappingTarget.Subcategory == "" {
		return CategoryMappingTarget{}, true
	}

	return resolveCategoryMappingTarget(app, mappingTarget)
}

// categoryIDForActivityType maps common provider activity labels to wanderer's
// built-in categories. Unknown labels intentionally leave the category empty.
func categoryIDForActivityType(app core.App, activityType string) string {
	return categoryTargetForActivityType(app, activityType).CategoryID
}

func categoryTargetForActivityType(app core.App, activityType string) CategoryMappingTarget {
	name := categoryNameForActivityType(activityType)
	if name == "" {
		return CategoryMappingTarget{}
	}

	target, matched := resolveCategoryMappingTarget(app, CategoryMappingValue{Category: name})
	if !matched {
		return CategoryMappingTarget{}
	}
	return target
}

func categoryNameForActivityType(activityType string) string {
	categoryMap := map[string]string{
		"hiking":     "Hiking",
		"hike":       "Hiking",
		"walking":    "Walking",
		"walk":       "Walking",
		"running":    "Running",
		"run":        "Running",
		"virtualrun": "Running",
		"trailrun":   "Running",
		"jogging":    "Running",
		"biking":     "Biking",
		"cycling":    "Biking",
		"ride":       "Biking",
		"mtb":        "Biking",
		"skiing":     "Skiing",
		"canoeing":   "Canoeing",
		"climbing":   "Climbing",
	}

	return categoryMap[strings.ToLower(strings.TrimSpace(activityType))]
}

func resolveCategoryMappingTarget(app core.App, target CategoryMappingValue) (CategoryMappingTarget, bool) {
	categoryNameOrID := strings.TrimSpace(target.Category)
	subcategoryNameOrID := strings.TrimSpace(target.Subcategory)
	if categoryNameOrID == "" && subcategoryNameOrID == "" {
		return CategoryMappingTarget{}, false
	}

	if subcategoryNameOrID != "" {
		if subcategory, err := app.FindRecordById("subcategories", subcategoryNameOrID); err == nil && subcategory != nil {
			categoryID := subcategory.GetString("category")
			if categoryID == "" {
				return CategoryMappingTarget{}, false
			}
			return CategoryMappingTarget{CategoryID: categoryID, SubcategoryID: subcategory.Id}, true
		}
		category, subcategory, err := util.ResolveCategoryAndSubcategoryByNormalizedNames(app, categoryNameOrID, subcategoryNameOrID)
		if err == nil && category != nil && subcategory != nil {
			return CategoryMappingTarget{CategoryID: category.Id, SubcategoryID: subcategory.Id}, true
		}
		return CategoryMappingTarget{}, false
	}

	if category, err := app.FindRecordById("categories", categoryNameOrID); err == nil && category != nil {
		return CategoryMappingTarget{CategoryID: category.Id}, true
	}

	if subcategory, err := app.FindRecordById("subcategories", categoryNameOrID); err == nil && subcategory != nil {
		categoryID := subcategory.GetString("category")
		if categoryID == "" {
			return CategoryMappingTarget{}, false
		}
		return CategoryMappingTarget{CategoryID: categoryID, SubcategoryID: subcategory.Id}, true
	}

	category, _ := util.FindCategoryByNormalizedName(app, categoryNameOrID)
	if category != nil {
		return CategoryMappingTarget{CategoryID: category.Id}, true
	}

	return CategoryMappingTarget{}, false
}

// resolveName picks the trail name: the plugin's own name, passed through
// unchanged, else the GPX's name cut to the trails limit so a hostile <name>
// cannot fail the save and abort the sync, else the generic fallback.
func resolveName(itemName, gpxName string, max int) string {
	if strings.TrimSpace(itemName) != "" {
		return itemName
	}
	if gpxName != "" {
		return gpxfile.TruncateRunes(gpxName, max)
	}
	return fallbackName("")
}

func fallbackName(name string) string {
	if strings.TrimSpace(name) != "" {
		return name
	}
	return "Imported trail"
}

// safeGPXFileName turns provider trail names into filesystem-safe GPX filenames.
func safeGPXFileName(name string) string {
	name = strings.TrimSpace(name)
	if name == "" {
		name = "imported-trail"
	}
	name = filepath.Base(name)
	name = strings.TrimSuffix(name, filepath.Ext(name))
	name = strings.Map(func(r rune) rune {
		switch r {
		case '/', '\\', ':', '*', '?', '"', '<', '>', '|':
			return '-'
		default:
			return r
		}
	}, name)
	return truncateBytesAtRune(name, maxGPXFileStemBytes) + ".gpx"
}

// maxGPXFileStemBytes keeps a stored GPX file name well under the 300 bytes
// PocketBase keeps of an upload's name. PocketBase cuts a longer name by bytes,
// which splits a multibyte character and fails the upload, so a long GPX name
// could otherwise abort the sync.
const maxGPXFileStemBytes = 100

// truncateBytesAtRune cuts s to at most max bytes without splitting a character.
func truncateBytesAtRune(s string, max int) string {
	if len(s) <= max {
		return s
	}
	for max > 0 && !utf8.RuneStart(s[max]) {
		max--
	}
	return s[:max]
}

// safeMediaFileName picks the first safe candidate filename and adds a best
// effort extension when providers only expose a content type.
func safeMediaFileName(candidates ...string) string {
	filename := ""
	for _, candidate := range candidates {
		candidate = strings.TrimSpace(candidate)
		if candidate == "" || strings.Contains(candidate, "/") {
			continue
		}
		base := filepath.Base(candidate)
		if base == "." || base == ".." {
			continue
		}
		filename = candidate
		break
	}
	if filename == "" {
		filename = "photo"
	}
	filename = filepath.Base(filename)
	filename = strings.Map(func(r rune) rune {
		switch r {
		case '/', '\\', ':', '*', '?', '"', '<', '>', '|':
			return '-'
		default:
			return r
		}
	}, filename)
	if ext := filepath.Ext(filename); ext == "" || ext == "." {
		filename += extensionFromContentTypes(candidates...)
	}
	return filename
}

func extensionFromContentTypes(candidates ...string) string {
	for _, candidate := range candidates {
		if extensions, err := mime.ExtensionsByType(strings.TrimSpace(candidate)); err == nil && len(extensions) > 0 {
			return extensions[0]
		}
	}
	return ".jpg"
}
