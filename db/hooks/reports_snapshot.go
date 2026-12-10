package hooks

import (
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net/url"
	"os"
	"time"
	"unicode/utf8"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"
)

// The caps keep the largest possible snapshot below the size of the column even
// when every character is written as six bytes of JSON.
const (
	reportNameLimit                = 200
	reportTextLimit                = 5000
	reportLongTextLimit            = 10000
	reportWaypointDescriptionLimit = 1000
	reportLinkLimit                = 2000
	reportListTrailIRILimit        = 500
	reportMaxWaypoints             = 100
	reportMaxTags                  = 50
	reportMaxListTrails            = 100
	reportMaxListTrailLookups      = 300
)

// reportActorHandle is the @user@host form of an actor.
func reportActorHandle(actor *core.Record) string {
	name := actor.GetString("preferred_username")
	if name == "" {
		name = actor.GetString("username")
	}
	host := ""
	if actor.GetBool("is_local") {
		if origin, err := url.Parse(os.Getenv("ORIGIN")); err == nil {
			host = origin.Host
		}
	} else {
		host = actor.GetString("domain")
	}
	if host == "" {
		if iri, err := url.Parse(actor.GetString("iri")); err == nil {
			host = iri.Host
		}
	}
	return "@" + name + "@" + host
}

type reportSnapshotBuilder struct {
	app       core.App
	info      *core.RequestInfo
	kind      string
	truncated []string

	fsys    *filesystem.System
	fsysErr error
	fsysSet bool
}

// buildReportSnapshot captures the text of the reported object and the file
// names and the GPX hash, as they are now. It reads the item's own fields from
// the record that was loaded to check access, so one version of the item goes
// into the snapshot, and it must run before the write transaction opens.
func buildReportSnapshot(app core.App, info *core.RequestInfo, target *reportTarget) (map[string]any, error) {
	b := &reportSnapshotBuilder{app: app, info: info, kind: target.kind}
	defer b.close()

	snapshot := map[string]any{
		"version": 1,
		"kind":    target.kind,
		"id":      target.record.Id,
		"iri":     target.iri,
		"author": map[string]any{
			"id":       target.author.Id,
			"iri":      target.author.GetString("iri"),
			"handle":   reportActorHandle(target.author),
			"is_local": target.author.GetBool("is_local"),
		},
		"taken_at": time.Now().UTC().Format(time.RFC3339),
	}

	var err error
	switch target.kind {
	case "trail":
		err = b.trail(snapshot, target.record)
	case "list":
		err = b.list(snapshot, target.record)
	case "summit_log":
		err = b.summitLog(snapshot, target.record)
	case "comment":
		err = b.comment(snapshot, target.record)
	case "actor":
		err = b.actor(snapshot, target.record)
	default:
		err = fmt.Errorf("no snapshot for kind %q", target.kind)
	}
	if err != nil {
		return nil, err
	}
	snapshot["truncated"] = append([]string{}, b.truncated...)
	return snapshot, nil
}

func (b *reportSnapshotBuilder) close() {
	if b.fsys != nil {
		b.fsys.Close()
	}
}

// text cuts value after limit code points, never inside one, and notes the
// path of a value that was cut.
func (b *reportSnapshotBuilder) text(path, value string, limit int) string {
	if utf8.RuneCountInString(value) <= limit {
		return value
	}
	b.truncated = append(b.truncated, path)
	return string([]rune(value)[:limit])
}

func (b *reportSnapshotBuilder) trail(snapshot map[string]any, record *core.Record) error {
	category, err := b.category(record)
	if err != nil {
		return err
	}
	tags, err := b.tags(record)
	if err != nil {
		return err
	}
	waypoints, count, err := b.waypoints(record)
	if err != nil {
		return err
	}
	snapshot["public"] = record.GetBool("public")
	snapshot["name"] = b.text("name", record.GetString("name"), reportTextLimit)
	snapshot["description"] = b.text("description", record.GetString("description"), reportLongTextLimit)
	snapshot["location"] = b.text("location", record.GetString("location"), reportTextLimit)
	snapshot["lat"] = record.GetFloat("lat")
	snapshot["lon"] = record.GetFloat("lon")
	snapshot["distance"] = record.GetFloat("distance")
	snapshot["elevation_gain"] = record.GetFloat("elevation_gain")
	snapshot["elevation_loss"] = record.GetFloat("elevation_loss")
	snapshot["duration"] = record.GetFloat("duration")
	snapshot["date"] = reportDate(record, "date")
	snapshot["difficulty"] = record.GetString("difficulty")
	snapshot["category"] = category
	snapshot["tags"] = tags
	snapshot["waypoints"] = waypoints
	snapshot["waypoint_count"] = count
	snapshot["files"] = map[string]any{"photos": reportNames(record, "photos"), "gpx": b.gpx(record)}
	return nil
}

func (b *reportSnapshotBuilder) list(snapshot map[string]any, record *core.Record) error {
	refs := record.GetStringSlice("trails")
	trails := []map[string]any{}
	lookups := 0
	for _, id := range refs {
		if len(trails) >= reportMaxListTrails || lookups >= reportMaxListTrailLookups {
			b.truncated = append(b.truncated, "trails")
			break
		}
		lookups++
		trail, err := b.app.FindRecordById("trails", id)
		if errors.Is(err, sql.ErrNoRows) {
			continue
		}
		if err != nil {
			return err
		}
		viewable, err := b.app.CanAccessRecord(trail, b.info, trail.Collection().ViewRule)
		if err != nil {
			return err
		}
		if !viewable {
			continue
		}
		iri := reportTargetIRI("trail", trail)
		if utf8.RuneCountInString(iri) > reportListTrailIRILimit {
			iri = ""
		}
		trails = append(trails, map[string]any{
			"name": b.text(fmt.Sprintf("trails.%d.name", len(trails)), trail.GetString("name"), reportNameLimit),
			"iri":  iri,
		})
	}

	snapshot["public"] = record.GetBool("public")
	snapshot["name"] = b.text("name", record.GetString("name"), reportTextLimit)
	snapshot["description"] = b.text("description", record.GetString("description"), reportLongTextLimit)
	snapshot["files"] = map[string]any{"avatar": record.GetString("avatar")}
	snapshot["trail_count"] = len(refs)
	snapshot["trails"] = trails
	return nil
}

func (b *reportSnapshotBuilder) summitLog(snapshot map[string]any, record *core.Record) error {
	parent, public, err := b.parent(record)
	if err != nil {
		return err
	}
	snapshot["public"] = public
	snapshot["date"] = reportDate(record, "date")
	snapshot["text"] = b.text("text", record.GetString("text"), reportLongTextLimit)
	snapshot["distance"] = record.GetFloat("distance")
	snapshot["elevation_gain"] = record.GetFloat("elevation_gain")
	snapshot["elevation_loss"] = record.GetFloat("elevation_loss")
	snapshot["duration"] = record.GetFloat("duration")
	snapshot["files"] = map[string]any{"photos": reportNames(record, "photos"), "gpx": b.gpx(record)}
	snapshot["parent"] = parent
	return nil
}

func (b *reportSnapshotBuilder) comment(snapshot map[string]any, record *core.Record) error {
	parent, public, err := b.parent(record)
	if err != nil {
		return err
	}
	snapshot["public"] = public
	snapshot["text"] = b.text("text", record.GetString("text"), reportLongTextLimit)
	snapshot["created"] = reportDate(record, "created")
	snapshot["updated"] = reportDate(record, "updated")
	snapshot["parent"] = parent
	return nil
}

func (b *reportSnapshotBuilder) actor(snapshot map[string]any, record *core.Record) error {
	summary, avatar := record.GetString("summary"), record.GetString("icon")
	if record.GetBool("is_local") {
		settings, err := reportProfileSettings(b.app, record)
		if err != nil {
			return err
		}
		user, err := b.app.FindRecordById("users", record.GetString("user"))
		if err != nil {
			return err
		}
		summary, avatar = settings.GetString("bio"), user.GetString("avatar")
	}
	snapshot["public"] = true
	snapshot["username"] = b.text("username", record.GetString("username"), reportNameLimit)
	snapshot["preferred_username"] = b.text("preferred_username", record.GetString("preferred_username"), reportNameLimit)
	snapshot["domain"] = b.text("domain", record.GetString("domain"), reportNameLimit)
	snapshot["summary"] = b.text("summary", summary, reportLongTextLimit)
	snapshot["published"] = reportDate(record, "published")
	snapshot["actor_type"] = record.GetString("actor_type")
	snapshot["files"] = map[string]any{"avatar": b.text("files.avatar", avatar, reportLinkLimit)}
	return nil
}

// parent describes the trail a summit log or comment belongs to, and whether
// that trail is public. A trail that is gone gives no parent and is not public.
func (b *reportSnapshotBuilder) parent(record *core.Record) (map[string]any, bool, error) {
	id := record.GetString("trail")
	if id == "" {
		return nil, false, nil
	}
	trail, err := b.app.FindRecordById("trails", id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, false, nil
	}
	if err != nil {
		return nil, false, err
	}
	return map[string]any{
		"kind": "trail",
		"id":   trail.Id,
		"iri":  reportTargetIRI("trail", trail),
		"name": b.text("parent.name", trail.GetString("name"), reportTextLimit),
	}, trail.GetBool("public"), nil
}

// category is the name of the trail's category, or the one a remote server
// sent when the trail has none here.
func (b *reportSnapshotBuilder) category(record *core.Record) (string, error) {
	if id := record.GetString("category"); id != "" {
		category, err := b.app.FindRecordById("categories", id)
		if err == nil {
			return b.text("category", category.GetString("name"), reportNameLimit), nil
		}
		if !errors.Is(err, sql.ErrNoRows) {
			return "", err
		}
	}
	return b.text("category", record.GetString("federated_category_name"), reportNameLimit), nil
}

// tags returns the names of the trail's tags in the stored order.
func (b *reportSnapshotBuilder) tags(record *core.Record) ([]string, error) {
	ids := record.GetStringSlice("tags")
	if len(ids) > reportMaxTags {
		b.truncated = append(b.truncated, "tags")
		ids = ids[:reportMaxTags]
	}
	names := []string{}
	if len(ids) == 0 {
		return names, nil
	}
	rows, err := b.app.FindRecordsByIds("tags", ids)
	if err != nil {
		return nil, err
	}
	byID := make(map[string]*core.Record, len(rows))
	for _, row := range rows {
		byID[row.Id] = row
	}
	for i, id := range ids {
		if row, ok := byID[id]; ok {
			names = append(names, b.text(fmt.Sprintf("tags.%d", i), row.GetString("name"), reportNameLimit))
		}
	}
	return names, nil
}

// waypoints returns the first waypoints of a trail by distance from the start,
// and how many the trail has.
func (b *reportSnapshotBuilder) waypoints(trail *core.Record) ([]map[string]any, int64, error) {
	count, err := b.app.CountRecords("waypoints", dbx.HashExp{"trail": trail.Id})
	if err != nil {
		return nil, 0, err
	}
	rows, err := b.app.FindRecordsByFilter("waypoints", "trail = {:trail}", "distance_from_start,id", reportMaxWaypoints, 0,
		dbx.Params{"trail": trail.Id})
	if err != nil {
		return nil, 0, err
	}
	if count > int64(len(rows)) {
		b.truncated = append(b.truncated, "waypoints")
	}
	waypoints := make([]map[string]any, 0, len(rows))
	for i, row := range rows {
		waypoints = append(waypoints, map[string]any{
			"name":        b.text(fmt.Sprintf("waypoints.%d.name", i), row.GetString("name"), reportNameLimit),
			"description": b.text(fmt.Sprintf("waypoints.%d.description", i), row.GetString("description"), reportWaypointDescriptionLimit),
			"lat":         row.GetFloat("lat"),
			"lon":         row.GetFloat("lon"),
		})
	}
	return waypoints, count, nil
}

// gpx describes the stored GPX file. The hash is taken over the stored bytes
// while they are still there; a file that can't be read is marked as missing,
// because a storage problem must not stop a report.
func (b *reportSnapshotBuilder) gpx(record *core.Record) any {
	name := record.GetString("gpx")
	if name == "" {
		return nil
	}
	missing := map[string]any{"name": name, "missing": true}

	if !b.fsysSet {
		b.fsys, b.fsysErr = b.app.NewFilesystem()
		b.fsysSet = true
	}
	if b.fsysErr != nil {
		b.app.Logger().Error("report snapshot: opening the file storage failed", "kind", b.kind, "error", b.fsysErr)
		return missing
	}
	size, sum, err := hashReportFile(b.fsys, record.BaseFilesPath()+"/"+name)
	if err != nil {
		if !errors.Is(err, filesystem.ErrNotFound) {
			b.app.Logger().Error("report snapshot: reading the gpx file failed", "kind", b.kind, "error", err)
		}
		return missing
	}
	return map[string]any{"name": name, "size": size, "sha256": sum}
}

// hashReportFile returns the size and the hex SHA-256 of a stored file. It
// streams the file, so a large GPX is never held in memory.
func hashReportFile(fsys *filesystem.System, key string) (size int64, sum string, err error) {
	reader, err := fsys.GetReader(key)
	if err != nil {
		return 0, "", err
	}
	defer reader.Close()

	hash := sha256.New()
	if size, err = io.Copy(hash, reader); err != nil {
		return 0, "", err
	}
	return size, hex.EncodeToString(hash.Sum(nil)), nil
}

// reportNames returns the file names of a file field.
func reportNames(record *core.Record, field string) []string {
	return append([]string{}, record.GetStringSlice(field)...)
}

// reportDate formats a date field, or returns an empty string when it is not set.
func reportDate(record *core.Record, field string) string {
	date := record.GetDateTime(field)
	if date.IsZero() {
		return ""
	}
	return date.Time().UTC().Format(time.RFC3339)
}
