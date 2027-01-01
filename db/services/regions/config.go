// Package regions implements the seeded `regions` table's id-validation and
// the filesystem path builders for pre-built region archives (vector + DEM
// PMTiles). It is a parallel, independent build path alongside
// pocketbase/services/tiles' existing per-cell cache. The seeded `regions`
// PocketBase collection is the sole source of truth for the region
// catalog.
package regions

import (
	"path/filepath"
	"regexp"
	"strings"

	"github.com/pocketbase/pocketbase/core"
)

// CacheDir returns the on-disk root under which every region's pre-built
// archives are stored, one subdirectory per region id:
// CacheDir/{id}/vector.pmtiles and CacheDir/{id}/dem.pmtiles. The instance-wide
// world archive sits next to them, in CacheDir/_world/world.pmtiles. It lives
// inside the PocketBase data directory so archives follow --dir.
func CacheDir(app core.App) string {
	return filepath.Join(app.DataDir(), "region_archives")
}

// worldArchiveDir is the directory of the world archive below CacheDir. A
// leading underscore is not a valid region id, so no region route can address
// it.
const worldArchiveDir = "_world"

// BackupExcludeEntry returns CacheDir in the form core.BackupEvent.Exclude
// expects, relative to the data dir. ok is false when CacheDir is not inside
// the data dir, because a backup then never reaches it.
func BackupExcludeEntry(app core.App) (entry string, ok bool) {
	return relativeInside(app.DataDir(), CacheDir(app))
}

// relativeInside returns path relative to root, if path is strictly inside it.
func relativeInside(root, path string) (string, bool) {
	relative, err := filepath.Rel(root, path)
	if err != nil || relative == "." || relative == ".." ||
		strings.HasPrefix(relative, ".."+string(filepath.Separator)) {
		return "", false
	}
	return relative, true
}

// regionIDPattern is the allow-list a region id must satisfy before it is
// ever used to build a filesystem path. It now guards a seeded materialized
// `path` value from the `regions` table, not merely an
// admin-typed slug — the trailing character class allows `.` (the
// materialized-path separator, e.g. "algeria.algeria_central") and `'`
// (e.g. "people's_republic_of_china"). The leading character stays
// [a-z0-9] so a leading dot/hyphen/apostrophe is still rejected. Defense in
// depth against a path-traversal id (e.g. "../etc") ever reaching
// filepath.Join is additionally enforced by the explicit ".." substring
// guard in IsValidRegionID below.
var regionIDPattern = regexp.MustCompile(`^[a-z0-9][a-z0-9_.'-]*$`)

// IsValidRegionID reports whether id satisfies the allow-list regex. It is
// exported so callers outside this package (e.g. the download route added
// in a later plan) can re-validate an untrusted URL path param before using
// it to build a filesystem path.
func IsValidRegionID(id string) bool {
	return regionIDPattern.MatchString(id) && !strings.Contains(id, "..")
}

// RegionArchivePath returns the on-disk path to a region's pre-built vector
// PMTiles archive.
func RegionArchivePath(app core.App, id string) string {
	return filepath.Join(CacheDir(app), id, "vector.pmtiles")
}

// WorldArchivePath returns the on-disk path to the instance's world vector
// PMTiles archive.
func WorldArchivePath(app core.App) string {
	return filepath.Join(CacheDir(app), worldArchiveDir, "world.pmtiles")
}

// RegionDemPath returns the on-disk path to a region's pre-built DEM
// PMTiles archive.
func RegionDemPath(app core.App, id string) string {
	return filepath.Join(CacheDir(app), id, "dem.pmtiles")
}
