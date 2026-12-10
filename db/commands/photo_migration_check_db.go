package commands

import (
	"context"
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"net/url"
	"os"
	"path/filepath"
	"unicode/utf8"

	"github.com/pocketbase/pocketbase/core" // also registers PocketBase's sqlite driver
	"github.com/pocketbase/pocketbase/tools/list"
	"github.com/pocketbase/pocketbase/tools/security"
)

// The check accepts only a stopped, checkpointed database or a snapshot of
// one, not a live WAL database. Even mode=ro alone can create WAL/SHM files.
// Reject any sidecars (including empty ones) before and after using immutable.
func inspectPhotoCheckSnapshot(path string) (os.FileInfo, error) {
	info, err := os.Lstat(path)
	if errors.Is(err, os.ErrNotExist) {
		return nil, errors.New("data.db is absent at the selected --dir; use an existing legacy database or a matching offline backup")
	}
	if err != nil || !info.Mode().IsRegular() {
		return nil, errors.New("data.db is not an accessible regular file")
	}
	for _, suffix := range []string{"-wal", "-shm", "-journal"} {
		if _, err := os.Lstat(path + suffix); !errors.Is(err, os.ErrNotExist) {
			return nil, errors.New("cannot rule out SQLite sidecars (WAL, SHM or journal); stop all writers and use a cleanly closed, checkpointed backup")
		}
	}
	return info, nil
}

func openPhotoCheckDB(path string) (*sql.DB, error) {
	uri := url.URL{Scheme: "file", Path: filepath.ToSlash(path), RawQuery: "mode=ro&immutable=1&_pragma=temp_store(2)&_pragma=trusted_schema(0)"}
	db, err := sql.Open("sqlite", uri.String())
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)
	return db, nil
}

type photoCheckCollection struct{ name, id, fieldID string }

func legacyPhotoCollections(ctx context.Context, db *sql.DB) ([]photoCheckCollection, error) {
	var createdAssets, migrated bool
	err := db.QueryRowContext(ctx, `SELECT
		EXISTS(SELECT 1 FROM _migrations WHERE file = '1791800003_created_assets.go'),
		EXISTS(SELECT 1 FROM _migrations WHERE file = '1791800004_migrate_photos_to_assets.go')`).Scan(&createdAssets, &migrated)
	if err != nil {
		return nil, errors.New("cannot read Wanderer migration history; check the database path, permissions and legacy schema")
	}
	if migrated {
		return nil, errors.New("photo migration is already recorded in this database; unset PHOTO_MIGRATION_MODE for normal startup, or use a matching pre-upgrade backup for the one-off check")
	}
	errMixed := errors.New("unsupported or partially migrated asset schema; use the matching pre-upgrade database and media")
	var assetTables, derivedTables int
	err = db.QueryRowContext(ctx, `SELECT
		count(*) FILTER (WHERE name IN ('assets', 'trail_assets', 'waypoint_assets', 'summit_log_assets')),
		count(*) FILTER (WHERE name IN ('_asset_legacy_photo_aliases', '_photo_migration_cleanup'))
		FROM sqlite_schema WHERE type IN ('table', 'view')`).Scan(&assetTables, &derivedTables)
	if err != nil {
		return nil, errors.New("cannot inspect the legacy database schema")
	}
	if derivedTables != 0 || !createdAssets && assetTables != 0 || createdAssets && assetTables != 4 {
		return nil, errMixed
	}
	// If 003 was applied separately, its four collections must still be
	// empty before 004. A normal failed upgrade can roll back both.
	if createdAssets {
		var populated, hasCatalog bool
		err := db.QueryRowContext(ctx, `SELECT
			EXISTS(SELECT 1 FROM assets) OR EXISTS(SELECT 1 FROM trail_assets)
			OR EXISTS(SELECT 1 FROM waypoint_assets) OR EXISTS(SELECT 1 FROM summit_log_assets),
			(SELECT count(*) FROM _collections AS c JOIN sqlite_schema AS s ON s.name=c.name AND s.type='table'
			 WHERE c.type='base' AND c.name IN ('assets', 'trail_assets', 'waypoint_assets', 'summit_log_assets')) = 4`).Scan(&populated, &hasCatalog)
		if err != nil || populated || !hasCatalog {
			return nil, errMixed
		}
	}

	const catalog = `SELECT c.id, c.fields FROM _collections AS c JOIN sqlite_schema AS s
		ON s.name = c.name AND s.type = 'table' WHERE c.name = ? AND c.type = 'base'`
	loadFields := func(name string, id *string) (fields core.FieldsList, err error) {
		var raw []byte
		if err = db.QueryRowContext(ctx, catalog, name).Scan(id, &raw); err != nil {
			return nil, err
		}
		err = json.Unmarshal(raw, &fields)
		return fields, err
	}
	var actorID string
	actors, err := loadFields("activitypub_actors", &actorID)
	if err != nil || actors.GetByName("id") == nil || !photoCheckRelation(actors, "user") {
		return nil, errors.New("cannot read the legacy actor schema needed to resolve photo owners")
	}
	collections := []photoCheckCollection{
		{name: "trails", fieldID: "aqbpyawe"},
		{name: "waypoints", fieldID: "tfhs3juh"},
		{name: "summit_logs", fieldID: "ixnksbkt"},
	}
	for i := range collections {
		c := &collections[i]
		fields, err := loadFields(c.name, &c.id)
		if err != nil || !photoCheckComponent(c.id) || c.id == "assetcollect001" {
			return nil, fmt.Errorf("cannot read the legacy %s collection; use a matching pre-upgrade database", c.name)
		}
		photos, _ := fields.GetByName("photos").(*core.FileField)
		_, thumbnail := fields.GetByName("thumbnail").(*core.NumberField)
		if photos == nil || photos.Id != c.fieldID || !photos.IsMultiple() ||
			fields.GetByName("id") == nil || !photoCheckRelation(fields, "author") ||
			c.name == "trails" && !thumbnail || c.name == "waypoints" && !photoCheckRelation(fields, "trail") {
			return nil, fmt.Errorf("unsupported or partly migrated %s photo schema; use a matching pre-upgrade database", c.name)
		}
	}
	return collections, nil
}

func photoCheckRelation(fields core.FieldsList, name string) bool {
	field, ok := fields.GetByName(name).(*core.RelationField)
	return ok && !field.IsMultiple()
}

func photoCheckSettings(ctx context.Context, db *sql.DB, key string) (core.S3Config, error) {
	var raw []byte
	if err := db.QueryRowContext(ctx, `SELECT value FROM _params WHERE id = 'settings'`).Scan(&raw); err != nil {
		return core.S3Config{}, errors.New("cannot read persisted PocketBase settings; the check will not create defaults")
	}
	return decodePhotoCheckSettings(raw, key)
}

// PocketBase v0.38 stores either a JSON object or unquoted base64-encoded
// AES-GCM data. Use its decryption helper with the selected --encryptionEnv.
func decodePhotoCheckSettings(raw []byte, key string) (core.S3Config, error) {
	var settings *core.Settings
	if err := json.Unmarshal(raw, &settings); err == nil && settings != nil {
		return settings.S3, nil
	}
	badSettings := errors.New("cannot decode persisted PocketBase settings; verify the original --encryptionEnv and its key")
	// security.Decrypt assumes at least the 12-byte nonce is present.
	wire, err := base64.StdEncoding.DecodeString(string(raw))
	if key == "" || err != nil || len(wire) < 12 {
		return core.S3Config{}, badSettings
	}
	decrypted, err := security.Decrypt(string(raw), key)
	settings = nil
	if err != nil || json.Unmarshal(decrypted, &settings) != nil || settings == nil {
		return core.S3Config{}, badSettings
	}
	return settings.S3, nil
}

const photoCheckBatchSize = 64

func scanLegacyPhotos(ctx context.Context, db *sql.DB, src photoCheckCollection, handle func([]photoCheckRef) error) error {
	// Mirrors eligibility in 004: actor ID or genuine legacy user lookup;
	// waypoints use the parent-trail owner if resolvable, then their own.
	// A failed SQL read is not an absent owner.
	const owner = `(%[1]s.author != '' AND (
		EXISTS(SELECT 1 FROM activitypub_actors AS a WHERE a.id = %[1]s.author)
		OR EXISTS(SELECT 1 FROM activitypub_actors AS a WHERE a.user = %[1]s.author AND a.user != ''))) `
	owned, cover, parent := fmt.Sprintf(owner, "target"), "-1", ""
	switch src.name {
	case "trails":
		cover = "target.thumbnail"
	case "waypoints":
		parent = " LEFT JOIN trails AS parent ON parent.id = target.trail"
		owned = fmt.Sprintf(owner, "parent") + " OR " + owned
	}
	dbError := fmt.Errorf("cannot read legacy %s photos or resolve owners; check database integrity and schema", src.name)
	// Only fixed table/column names from legacyPhotoCollections are used here.
	rows, err := db.QueryContext(ctx, `SELECT target.id, target.photos, `+cover+`, `+owned+
		` FROM `+src.name+` AS target`+parent+` WHERE target.photos IS NOT '[]' ORDER BY target.id`)
	if err != nil {
		return dbError
	}
	defer rows.Close()
	batch := make([]photoCheckRef, 0, photoCheckBatchSize)
	for rows.Next() {
		var id string
		var raw []byte
		var cover float64
		var owned bool
		if err := rows.Scan(&id, &raw, &cover, &owned); err != nil {
			return dbError
		}
		var names []string
		if !utf8.Valid(raw) || json.Unmarshal(raw, &names) != nil || names == nil {
			return fmt.Errorf("malformed legacy photo list in %s record %q; restore or inspect the legacy database", src.name, photoCheckRecordLabel(id))
		}
		// PocketBase GetStringSlice removes empty and repeated names before
		// 004 applies the zero-based position and cover index.
		names = list.NonzeroUniques(names)
		for i, name := range names {
			ref := photoCheckRefFor(src, id, name, i, float64(i) == math.Trunc(cover), owned)
			ref.legacyNames = names
			batch = append(batch, ref)
			if len(batch) == cap(batch) {
				if err := handle(batch); err != nil {
					return err
				}
				batch = batch[:0]
			}
		}
	}
	if len(batch) > 0 {
		if err := handle(batch); err != nil {
			return err
		}
	}
	if err := rows.Err(); err != nil {
		return dbError
	}
	return nil
}
