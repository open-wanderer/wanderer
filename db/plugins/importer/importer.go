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
	"regexp"
	"slices"
	"strings"
	"time"

	"pocketbase/pluginsystem"
	"pocketbase/util"

	"github.com/gabriel-vasile/mimetype"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"
	"github.com/pocketbase/pocketbase/tools/security"
	"github.com/tkrajina/gpxgo/gpx"
)

type Options struct {
	UserID                      string
	ActorID                     string
	DefaultPublic               bool
	CreateSummitLogForCompleted bool
	maxImportedPhotosPerTarget  int
	CategoryMapping             map[string]CategoryMappingValue
	Manifest                    pluginsystem.Manifest
	Policy                      pluginsystem.RequestPolicyContext
	Auth                        map[string]any
}

var fetchPublicPluginMedia = util.FetchPublicURL

// Result tells the sync loop whether a plugin item created a new trail or was
// skipped because the same provider/external id had already been imported.
type Result struct {
	TrailID string
	Created bool
	Skipped bool
}

type PhotoAssetTarget struct {
	Trail       string
	Waypoint    string
	SummitLog   string
	PublicTrail bool
}

type PhotoAssetOmission struct {
	AssetID    string `json:"assetId"`
	Reason     string `json:"reason"`
	Filename   string `json:"filename,omitempty"`
	Retryable  bool   `json:"retryable,omitempty"`
	Cause      string `json:"-"`
	Status     int    `json:"-"`
	SourceType string `json:"-"`
}

var errPhotoUnsupported = errors.New("unsupported photo media")
var errPhotoSourceExpired = errors.New("photo source expired")
var errPhotoSourceInvalid = errors.New("invalid photo source")
var photoCauseURL = regexp.MustCompile(`(?i)\b[a-z][a-z0-9+.-]*://[^\s<>"']+`)

func photoOmissionCause(err error) string {
	if err == nil {
		return "unknown download failure"
	}
	var transport *url.Error
	for errors.As(err, &transport) {
		if transport.Err == nil {
			return "network request failed"
		}
		err = transport.Err
	}
	return photoCauseURL.ReplaceAllString(err.Error(), "[url]")
}

func photoDownloadOmission(photo pluginsystem.Photo, err error) PhotoAssetOmission {
	item := PhotoAssetOmission{AssetID: photo.ExternalID, Filename: filepath.Base(photo.Filename), Reason: "download_failed", Retryable: true, Cause: photoOmissionCause(err), SourceType: photo.Source.Type}
	if photo.Filename == "" {
		item.Filename = ""
	}
	var status util.HTTPStatusError
	switch {
	case errors.As(err, &status):
		item.Status = status.StatusCode
		item.Cause = fmt.Sprintf("HTTP status %d", status.StatusCode)
		switch status.StatusCode {
		case http.StatusNotFound, http.StatusGone:
			item.Reason, item.Retryable = "not_found", false
		case http.StatusUnauthorized, http.StatusForbidden:
			item.Reason, item.Retryable = "access_denied", false
		case http.StatusRequestEntityTooLarge:
			item.Reason, item.Retryable = "photo_too_large", false
		case http.StatusUnsupportedMediaType:
			item.Reason, item.Retryable = "unsupported_media", false
		}
	case errors.Is(err, errPhotoSourceExpired):
		item.Reason, item.Retryable = "source_expired", false
	case errors.Is(err, errPhotoSourceInvalid):
		item.Reason, item.Retryable = "invalid_source", false
	case errors.Is(err, errPhotoUnsupported):
		item.Reason, item.Retryable = "unsupported_media", false
	case errors.Is(err, util.ErrPluginMediaTooLarge):
		item.Reason, item.Retryable = "photo_too_large", false
	}
	return item
}

type photoImportContext struct {
	Provider        string
	TrailExternalID string
	TrailName       string
	WaypointName    string
}

func logPhotoOmission(app core.App, context photoImportContext, omission PhotoAssetOmission) {
	fields := []any{
		"provider", context.Provider, "trail_external_id", context.TrailExternalID,
		"trail_name", context.TrailName, "waypoint_name", context.WaypointName,
		"external_id", omission.AssetID, "reason", omission.Reason, "retryable", omission.Retryable,
		"filename", omission.Filename, "source_type", omission.SourceType, "cause", omission.Cause,
	}
	if omission.Status != 0 {
		fields = append(fields, "status", omission.Status)
	}
	app.Logger().Warn("plugin photo omitted", fields...)
}

func preparePhotoAssets(ctx context.Context, app core.App, photos []pluginsystem.Photo, opts Options, mediaBudget *pluginMediaBudget, logContext photoImportContext) ([]util.PhotoAssetInput, []PhotoAssetOmission, error) {
	omitted := []PhotoAssetOmission{}
	omit := func(photo pluginsystem.Photo, omission PhotoAssetOmission) {
		omission.SourceType = photo.Source.Type
		if photo.Filename != "" {
			omission.Filename = filepath.Base(photo.Filename)
		}
		omitted = append(omitted, omission)
		logPhotoOmission(app, logContext, omission)
	}
	if len(photos) == 0 {
		return []util.PhotoAssetInput{}, omitted, nil
	}
	limit := opts.maxImportedPhotosPerTarget
	allowedMimeTypes, err := photoAssetMimeTypes(app)
	if err != nil {
		return nil, omitted, err
	}
	inputs := make([]util.PhotoAssetInput, 0, len(photos))
	for index, photo := range photos {
		if err := ctx.Err(); err != nil {
			return inputs, omitted, err
		}
		if limit > 0 && len(inputs) >= limit {
			for _, remaining := range photos[index:] {
				omit(remaining, PhotoAssetOmission{AssetID: remaining.ExternalID, Reason: "photo_limit_reached"})
			}
			break
		}
		input := photoAssetInput(opts, PhotoAssetTarget{}, photo)
		if input.StorageMode == "copy" {
			maxBytes := mediaBudget.remainingBytes()
			if maxBytes <= 0 {
				omit(photo, PhotoAssetOmission{AssetID: photo.ExternalID, Reason: "media_budget_exhausted"})
				continue
			}
			file, bytesRead, err := fetchPhotoFileForAsset(ctx, photo, opts, maxBytes, allowedMimeTypes)
			if err != nil {
				if cancelled := ctx.Err(); cancelled != nil {
					return inputs, omitted, cancelled
				}
				// Log a classified omission without provider URLs or credentials.
				omit(photo, photoDownloadOmission(photo, err))
				continue
			}
			input.File = file
			if input.File == nil {
				omit(photo, PhotoAssetOmission{AssetID: photo.ExternalID, Reason: "no_file"})
				continue
			}
			mediaBudget.add(bytesRead)
		}
		inputs = append(inputs, input)
	}
	return inputs, omitted, nil
}

// Persist the already downloaded files in the same transaction as their targets.
func persistPhotoAssets(ctx context.Context, app core.App, inputs []util.PhotoAssetInput, target PhotoAssetTarget) error {
	for _, input := range inputs {
		if err := ctx.Err(); err != nil {
			return err
		}
		input.Trail, input.Waypoint, input.SummitLog = target.Trail, target.Waypoint, target.SummitLog
		if _, err := util.CreatePhotoAsset(app, input); err != nil {
			return err
		}
	}
	return ctx.Err()
}

func photoAssetInput(opts Options, target PhotoAssetTarget, photo pluginsystem.Photo) util.PhotoAssetInput {
	input := util.PhotoAssetInput{
		Author:           photoAssetAuthor(opts),
		Trail:            target.Trail,
		Waypoint:         target.Waypoint,
		SummitLog:        target.SummitLog,
		StorageMode:      "copy",
		Metadata:         map[string]any{},
		ExternalProvider: opts.Manifest.ID,
		ExternalID:       photo.ExternalID,
	}
	input.TakenAt = photo.TakenAt
	if photo.Lat != nil {
		input.Lat = *photo.Lat
		input.HasLat = true
	}
	if photo.Lon != nil {
		input.Lon = *photo.Lon
		input.HasLon = true
	}
	return input
}

func photoAssetAuthor(opts Options) string {
	if strings.TrimSpace(opts.ActorID) != "" {
		return opts.ActorID
	}
	return opts.UserID
}

func fetchPhotoFileForAsset(ctx context.Context, photo pluginsystem.Photo, opts Options, maxBytes int64, allowedMimeTypes []string) (*filesystem.File, int64, error) {
	now := time.Now()
	if photo.Source.ExpiresAt != nil && photo.Source.ExpiresAt.Before(now) {
		return nil, 0, errPhotoSourceExpired
	}
	return photoFile(ctx, photo, opts, maxBytes, allowedMimeTypes)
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
	opts.maxImportedPhotosPerTarget = util.DefaultPluginMaxMediaItemsPerEntity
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

	gpxBytes, parsedGPX, err := decodeAndParseGPX(item.Track)
	if err != nil {
		return nil, err
	}

	gpxFile, err := filesystem.NewFileFromBytes(gpxBytes, safeGPXFileName(item.Name))
	if err != nil {
		return nil, err
	}

	collection, err := app.FindCollectionByNameOrId("trails")
	if err != nil {
		return nil, err
	}

	record := core.NewRecord(collection)
	metrics := metricsFromGPX(parsedGPX)
	trackIndex := trackDistanceIndexFromGPX(parsedGPX)
	applyProviderStart(&metrics, trackIndex, item.Metadata)
	applyProviderMetrics(&metrics, item.Metadata)
	public := publicFromPrivacy(item.Privacy, opts.DefaultPublic)
	categoryTarget := CategoryTargetForImport(app, item, opts.CategoryMapping)
	date := dateFromImport(item, metrics)
	mediaBudget := &pluginMediaBudget{}

	record.Load(map[string]any{
		"name":           fallbackName(item.Name),
		"description":    item.Description,
		"public":         false,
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

	util.SanitizeHTMLFieldsWithLimits(record)
	// Download before writing the trail and its deduplication reference. A
	// cancelled transfer leaves no partial import that later syncs would skip.
	trailPhotos, _, err := preparePhotoAssets(ctx, app, item.Photos, opts, mediaBudget, photoImportContext{Provider: item.Source.Provider, TrailExternalID: item.Source.ExternalID, TrailName: item.Name})
	if err != nil {
		return nil, err
	}
	waypointPhotos := make([][]util.PhotoAssetInput, len(item.Waypoints))
	for i, waypoint := range item.Waypoints {
		waypointPhotos[i], _, err = preparePhotoAssets(ctx, app, waypoint.Photos, opts, mediaBudget, photoImportContext{Provider: item.Source.Provider, TrailExternalID: item.Source.ExternalID, TrailName: item.Name, WaypointName: waypoint.Name})
		if err != nil {
			return nil, err
		}
	}
	if err := ctx.Err(); err != nil {
		return nil, err
	}

	// Keep the trail, its reference and material photo writes together.
	// Cancellation rolls back the whole import, including reused photo changes.
	// Other related-record errors retain the trail and its deduplication
	// reference, matching the existing partial-import behavior.
	committed := false
	var relatedErr error
	err = app.RunInTransaction(func(txApp core.App) error {
		txApp.TxInfo().OnComplete(func(txErr error) error { committed = txErr == nil; return nil })
		if err := ctx.Err(); err != nil {
			return err
		}
		if err := txApp.Save(record); err != nil {
			return err
		}
		if err := util.EnsureTrailExternalReference(txApp, record.Id, item.Source.Provider, item.Source.ExternalID, opts.Manifest.ID, ProviderCategoryFromImport(item)); err != nil {
			return err
		}
		relatedErr = func() error {
			if err := persistPhotoAssets(ctx, txApp, trailPhotos, PhotoAssetTarget{Trail: record.Id, PublicTrail: public}); err != nil {
				return err
			}
			if err := createWaypoints(ctx, txApp, item.Waypoints, waypointPhotos, opts, record.Id, public, trackIndex); err != nil {
				return err
			}
			if opts.CreateSummitLogForCompleted && item.Kind == "completed" {
				return createSummitLog(txApp, record.Id, opts.ActorID, date, metrics)
			}
			return nil
		}()
		// PocketBase commits immediately after this callback succeeds. Check
		// the sync context even after the last write (including a ref-only
		// import); there is no finishing grace for uncommitted data.
		return ctx.Err()
	})
	err = errors.Join(err, relatedErr)
	if err != nil && !committed {
		return nil, err
	}
	// Publication is a separate save outside the sync context. Once committed,
	// keep the requested visibility even if the sync timed out in a post-commit
	// hook or a related record or hook failed; return any error afterwards.
	if public {
		if publishErr := publishImportedTrail(app, record.Id); publishErr != nil {
			return nil, errors.Join(err, publishErr)
		}
	}
	if err != nil {
		return nil, err
	}

	return &Result{TrailID: record.Id, Created: true}, nil
}

func publishImportedTrail(app core.App, trailID string) error {
	committed := false
	err := app.RunInTransaction(func(txApp core.App) error {
		txApp.TxInfo().OnComplete(func(txErr error) error {
			committed = txErr == nil
			return nil
		})
		trail, err := txApp.FindRecordById("trails", trailID)
		if err != nil {
			return err
		}
		trail.Set("public", true)
		return txApp.Save(trail)
	})
	if err != nil && committed {
		app.Logger().Warn("imported trail published but follow-up processing failed", "trail", trailID, "error", err)
		return nil
	}
	return err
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

// decodeAndParseGPX keeps the importer strict for now: plugins must return GPX
// as base64 so the host can compute canonical trail metrics itself.
func decodeAndParseGPX(track pluginsystem.Track) ([]byte, *gpx.GPX, error) {
	if track.Format != "gpx" {
		return nil, nil, fmt.Errorf("unsupported track format %q", track.Format)
	}
	if track.ContentBase64 == "" {
		return nil, nil, fmt.Errorf("track contentBase64 is required")
	}

	content, err := base64.StdEncoding.DecodeString(track.ContentBase64)
	if err != nil {
		return nil, nil, fmt.Errorf("decode GPX: %w", err)
	}

	parsed, err := gpx.Parse(bytes.NewReader(content))
	if err != nil {
		return nil, nil, fmt.Errorf("parse GPX: %w", err)
	}

	return content, parsed, nil
}

// metricsFromGPX derives fallback trail fields from the GPX. Provider metadata
// may override summary metrics and, when plausible, the displayed start point.
func metricsFromGPX(gpxData *gpx.GPX) trailMetrics {
	uphillDownhill := gpxData.UphillDownhill()
	movingData := gpxData.MovingData()
	timeBounds := gpxData.TimeBounds()

	metrics := trailMetrics{
		Distance:      gpxData.Length2D(),
		ElevationGain: uphillDownhill.Uphill,
		ElevationLoss: uphillDownhill.Downhill,
		Duration:      movingData.MovingTime + movingData.StoppedTime,
		StartTime:     timeBounds.StartTime,
	}

	for _, track := range gpxData.Tracks {
		for _, segment := range track.Segments {
			if len(segment.Points) == 0 {
				continue
			}
			metrics.StartLat = segment.Points[0].Latitude
			metrics.StartLon = segment.Points[0].Longitude
			return metrics
		}
	}

	return metrics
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

func trackDistanceIndexFromGPX(gpxData *gpx.GPX) trackDistanceIndex {
	index := trackDistanceIndex{}
	if gpxData == nil {
		return index
	}
	// The distance runs on across the gaps between segments and tracks, as the
	// web's distance from start does, but a gap is no recorded track that a
	// waypoint could be projected onto.
	totalDistance := 0.0
	var previous geoPoint
	hasPrevious := false
	for _, track := range gpxData.Tracks {
		for _, segment := range track.Segments {
			for i, point := range segment.Points {
				current := geoPoint{Lat: point.Latitude, Lon: point.Longitude}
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
// metrics plus the start coordinate.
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
// GPX start time, then the import time.
func dateFromImport(item pluginsystem.TrailImport, metrics trailMetrics) time.Time {
	if item.StartedAt != nil {
		return *item.StartedAt
	}
	if !metrics.StartTime.IsZero() {
		return metrics.StartTime
	}
	return time.Now()
}

// createWaypoints persists plugin-provided waypoints after the trail exists so
// they can reference the imported trail record.
func createWaypoints(ctx context.Context, app core.App, waypoints []pluginsystem.Waypoint, photos [][]util.PhotoAssetInput, opts Options, trailID string, publicTrail bool, trackIndex trackDistanceIndex) error {
	if len(waypoints) == 0 {
		return nil
	}
	if err := ctx.Err(); err != nil {
		return err
	}

	collection, err := app.FindCollectionByNameOrId("waypoints")
	if err != nil {
		return err
	}

	for index, waypoint := range waypoints {
		record := core.NewRecord(collection)
		icon := waypoint.Icon
		if icon == "" {
			icon = "circle"
		}
		distanceFromStart := 0.0
		if distance, ok := trackIndex.nearest(geoPoint{Lat: waypoint.Lat, Lon: waypoint.Lon}); ok {
			distanceFromStart = distance.fromStart
		}
		// An unnamed waypoint is only there for its photos, so skip it without them.
		if waypoint.Name == "" && waypoint.Description == "" && len(waypoint.Photos) > 0 && len(photos[index]) == 0 {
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
		util.SanitizeHTMLFieldsWithLimits(record)
		if err := app.Save(record); err != nil {
			return err
		}
		if err := persistPhotoAssets(ctx, app, photos[index], PhotoAssetTarget{Trail: trailID, Waypoint: record.Id, PublicTrail: publicTrail}); err != nil {
			return err
		}
	}

	return nil
}

// pluginMediaBudget tracks bytes across the whole import (trail plus all of its
// waypoints) so total media size stays bounded regardless of waypoint count.
type pluginMediaBudget struct {
	bytes int64
}

var pluginMediaRetryDelays = []time.Duration{time.Second, 3 * time.Second}

func (b *pluginMediaBudget) add(bytesRead int64) {
	if b != nil {
		b.bytes += bytesRead
	}
}

func (b *pluginMediaBudget) remainingBytes() int64 {
	remaining := util.DefaultPluginMaxImportMediaBytes - b.bytes
	if remaining < util.DefaultPluginMediaMaxBytes {
		return remaining
	}
	return util.DefaultPluginMediaMaxBytes
}

// photoFile fetches one plugin-provided photo source. URL sources are validated
// before PocketBase performs the server-side download.
func photoFile(ctx context.Context, photo pluginsystem.Photo, opts Options, maxBytes int64, allowedMimeTypes []string) (*filesystem.File, int64, error) {
	var fetch func() (*util.SafeFetchResult, error)
	switch photo.Source.Type {
	case "url":
		if photo.Source.URL == "" {
			return nil, 0, fmt.Errorf("%w: URL is empty", errPhotoSourceInvalid)
		}
		if err := validateRemoteMediaURLSyntax(photo.Source.URL); err != nil {
			return nil, 0, fmt.Errorf("%w: %w", errPhotoSourceInvalid, err)
		}
		fetch = func() (*util.SafeFetchResult, error) {
			return fetchPublicPluginMedia(ctx, photo.Source.URL, maxBytes)
		}
	case "connector":
		fetch = func() (*util.SafeFetchResult, error) {
			return fetchConnectorMedia(ctx, photo, opts, maxBytes)
		}
	default:
		return nil, 0, fmt.Errorf("%w: unsupported source type %q", errPhotoSourceInvalid, photo.Source.Type)
	}

	fetched, err := fetchPluginMediaWithRetry(ctx, pluginMediaRetryDelays, fetch)
	if err != nil {
		return nil, 0, err
	}
	if fetched == nil {
		return nil, 0, nil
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
	return fmt.Errorf("%w: detected MIME type %q is not allowed (allowed: %s)", errPhotoUnsupported, detected.String(), strings.Join(allowedMimeTypes, ", "))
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
	return name + ".gpx"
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

func photoAssetMimeTypes(app core.App) ([]string, error) {
	collection, err := app.FindCollectionByNameOrId("assets")
	if err != nil {
		return nil, err
	}
	field, _ := collection.Fields.GetByName("file").(*core.FileField)
	if field == nil {
		return nil, fmt.Errorf("assets.file is not a file field")
	}
	return field.MimeTypes, nil
}
