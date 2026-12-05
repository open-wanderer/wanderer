package main

import (
	"bytes"
	"crypto/sha256"
	"fmt"
	"maps"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"reflect"
	"regexp"
	"strings"
	"testing"
	"time"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"
	"pocketbase/util"
)

func TestAssetUploadExactReuseMigratedWaypoint(t *testing.T) {
	const cutoff = "1791800003_created_assets.go"
	const captureTime = "2020-01-02 03:04:05.000Z"
	for _, tc := range []struct {
		name                     string
		publicSource, alsoPublic bool
		lat, lon                 float64
		takenAt                  string
		unsupportedName          bool
		wantReuse                bool
	}{
		{name: "public-defaults", publicSource: true, wantReuse: true},
		{name: "public-gps-and-capture", publicSource: true, lat: 47, lon: 8, takenAt: captureTime, wantReuse: true},
		{name: "first-publication-defaults", wantReuse: true},
		{name: "first-publication-latitude-only", lat: 47},
		{name: "first-publication-longitude-only", lon: 8},
		{name: "first-publication-unsupported-name", unsupportedName: true},
		{name: "private-source-already-public-via-another-link", alsoPublic: true, lat: 47, lon: 8, takenAt: captureTime, wantReuse: true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			app := newRealSchemaAppThrough(t, cutoff)
			// Save through PocketBase's old typed file field before binding any
			// production record hooks. The registered migration must do the copy,
			// hash, link and alias work itself.
			seed := &assetUploadFixture{recordHooksFixture: &recordHooksFixture{t: t, app: app}}
			owner := seed.localActor("legacy-reuse-owner")
			a := seed.reuseTrail(owner, tc.publicSource)
			waypoints, err := app.FindCollectionByNameOrId("waypoints")
			if err != nil {
				t.Fatal(err)
			}
			png := assetUploadTestPNG(t)
			file, err := filesystem.NewFileFromBytes(png, reuseTestName)
			if err != nil {
				t.Fatal(err)
			}
			if tc.unsupportedName {
				file.Name = reuseTestName // older stored form with no generated segment
			} else if !regexp.MustCompile(`^ridge_photo_[a-z0-9]{10}\.png$`).MatchString(file.Name) {
				t.Fatalf("expected an ordinary PocketBase-generated legacy name, got %q", file.Name)
			}
			point := core.NewRecord(waypoints)
			point.Load(map[string]any{"name": "Legacy waypoint", "author": owner.Id,
				"trail": a.Id, "lat": tc.lat, "lon": tc.lon, "photos": []*filesystem.File{file}})
			if err := app.Save(point); err != nil {
				t.Fatal(err)
			}
			legacyName := file.Name
			if names := point.GetStringSlice("photos"); !reflect.DeepEqual(names, []string{legacyName}) {
				t.Fatalf("legacy waypoint photos=%v, want [%q]", names, legacyName)
			}
			legacyDiskPath := filepath.Join(app.DataDir(), core.LocalStorageDirName, point.BaseFilesPath(), legacyName)
			if data, err := os.ReadFile(legacyDiskPath); err != nil || !bytes.Equal(data, png) {
				t.Fatalf("pre-migration legacy file did not contain the submitted PNG: %v", err)
			}

			applyRealSchemaMigrations(t, app, cutoff, "")
			waypoints, err = app.FindCollectionByNameOrId("waypoints")
			if err != nil || waypoints.Fields.GetByName("photos") != nil {
				t.Fatalf("legacy photo field not migrated: %v", err)
			}
			f := newExactReuseFixtureOn(t, app)
			f.counts(1, 0, 1, 0, 0, 1)
			oldLink, err := app.FindFirstRecordByData("waypoint_assets", "waypoint", point.Id)
			if err != nil {
				t.Fatal(err)
			}
			id := oldLink.GetString("asset")
			if tc.takenAt != "" {
				f.reuseFieldUpdate(id, dbx.Params{"taken_at": tc.takenAt})
			}
			migrated, err := app.FindRecordById("assets", id)
			if err != nil {
				t.Fatal(err)
			}
			var metadata map[string]any
			wantMetadata := map[string]any{"content_hash": fmt.Sprintf("%x", sha256.Sum256(png))}
			if err := migrated.UnmarshalJSONField("metadata", &metadata); err != nil || !reflect.DeepEqual(metadata, wantMetadata) {
				t.Fatalf("migration public metadata=%v want %v, err=%v", metadata, wantMetadata, err)
			}
			if migrated.GetString("author") != owner.Id || migrated.GetString("file") != legacyName ||
				migrated.GetString("created") == "" || migrated.GetString("updated") == "" {
				t.Fatalf("migration did not preserve the name, set the owner and populate the technical timestamps: %v", migrated.FieldsData())
			}
			assetBefore, oldLinkBefore := migrated.FieldsData(), oldLink.FieldsData()
			wantAlias := []migratedReuseAlias{{Asset: id, Collection: "waypoints", Record: point.Id, File: legacyName}}
			if got := f.migratedReuseAliases(); !reflect.DeepEqual(got, wantAlias) {
				t.Fatalf("migration aliases=%v want %v", got, wantAlias)
			}

			token := f.token(owner)
			canonical, linkPath := reuseRecordPath("assets", id), reuseRecordPath("waypoint_assets", oldLink.Id)
			sourcePaths := []string{reuseRecordPath("trails", a.Id), reuseRecordPath("waypoints", point.Id), linkPath}
			legacyURL := fmt.Sprintf("/api/files/waypoints/%s/%s", point.Id, legacyName)
			original := f.reuseRead(canonical, token)
			if original["lat"] != tc.lat || original["lon"] != tc.lon || original["taken_at"] != tc.takenAt {
				t.Fatalf("wrong original modeled photo fields: %v", original)
			}
			// Owner enrichment includes migration provenance. A public GET must
			// preserve every modeled field but expose only the public metadata.
			wantPublic := maps.Clone(original)
			wantPublic["metadata"] = wantMetadata
			filePath := reuseFilePath(original)
			diskPath := filepath.Join(app.DataDir(), core.LocalStorageDirName, migrated.BaseFilesPath(), legacyName)
			past := time.Date(2022, 1, 2, 3, 4, 5, 0, time.UTC)
			if err := os.Chtimes(diskPath, past, past); err != nil {
				t.Fatal(err)
			}
			checkFile := func(url, auth string, preserveMtime bool) {
				t.Helper()
				rr := f.reuseGET(url, auth, http.StatusOK)
				if !bytes.Equal(rr.Body.Bytes(), png) {
					t.Fatalf("download %s did not serve the original PNG", url)
				}
				if preserveMtime && rr.Header().Get("Last-Modified") != past.Format(http.TimeFormat) {
					t.Fatalf("download %s changed the original Last-Modified: %q", url, rr.Header().Get("Last-Modified"))
				}
			}
			checkRedirect := func(auth string) {
				t.Helper()
				rr := f.reuseGET(legacyURL, auth, http.StatusTemporaryRedirect)
				if location := rr.Header().Get("Location"); location != filePath || rr.Header().Get("Cache-Control") != "private, max-age=3600" {
					t.Fatalf("legacy redirect Location=%q want %q, headers=%v", location, filePath, rr.Header())
				}
				checkFile(filePath, auth, true)
			}
			checkSource := func() {
				t.Helper()
				for _, path := range sourcePaths {
					f.reuseGET(path, token, http.StatusOK)
					if tc.publicSource {
						f.reuseGET(path, "", http.StatusOK)
					} else {
						f.reuseGET(path, "", http.StatusNotFound)
					}
				}
				checkRedirect(token)
				if tc.publicSource {
					checkRedirect("")
				} else if rr := f.reuseGET(legacyURL, "", http.StatusNotFound); rr.Header().Get("Location") != "" || rr.Header().Get("Cache-Control") != "no-store" {
					t.Fatalf("a private legacy URL disclosed a redirect or became cacheable: %v", rr.Header())
				}
			}
			if tc.alsoPublic {
				c := f.reuseTrail(owner, true)
				req := httptest.NewRequest(http.MethodPost, "/api/collections/trail_assets/records",
					strings.NewReader(fmt.Sprintf(`{"trail":%q,"asset":%q}`, c.Id, id)))
				req.Header.Set("Authorization", token)
				req.Header.Set("Content-Type", "application/json")
				existingPublicLink := uploadedAsset(t, f.serve(req))
				f.reuseGET(reuseRecordPath("trail_assets", existingPublicLink["id"].(string)), "", http.StatusOK)
			}
			checkSource()
			if tc.publicSource || tc.alsoPublic {
				if public := f.reuseRead(canonical, ""); !reflect.DeepEqual(public, wantPublic) {
					t.Fatalf("wrong public projection before reuse: got %v, want %v", public, wantPublic)
				}
				checkFile(filePath, "", true)
			} else {
				f.reuseGET(canonical, "", http.StatusNotFound)
				f.reuseGET(filePath, "", http.StatusNotFound)
			}
			b := f.reuseTrail(owner, true)
			bPath := reuseRecordPath("trails", b.Id)
			f.reuseGET(bPath, "", http.StatusOK)
			fields := map[string]string{"trail": b.Id, "uploadKey": uploadTestOtherKey, "reuseExactPhoto": "true"}
			got := uploadedAsset(t, f.reusePost(token, reuseTestName, fields))
			gotID := got["id"].(string)
			if (gotID == id) != tc.wantReuse {
				t.Fatalf("migrated asset %s, new response %v: want reuse=%t", id, got, tc.wantReuse)
			}
			bLink := f.reuseLink("trail_assets", "trail", b.Id, gotID)
			f.assertReuseReceipt(owner.Id, uploadTestOtherKey, got, bLink.Id)
			bLinkPath := reuseRecordPath("trail_assets", bLink.Id)
			f.reuseGET(bLinkPath, "", http.StatusOK)
			public := f.reuseRead(reuseRecordPath("assets", gotID), "")
			expanded := f.reuseRead(bLinkPath+"?expand=asset", "")
			if expand, ok := expanded["expand"].(map[string]any); !ok || !reflect.DeepEqual(expand["asset"], public) {
				t.Fatalf("new public target link did not expand its actual asset: %v", expanded)
			}
			if replay := uploadedAsset(t, f.reusePost(token, reuseTestName, fields)); !reflect.DeepEqual(replay, got) {
				t.Fatalf("replay changed the occurrence result: got %v, want %v", replay, got)
			}
			if tc.wantReuse {
				if !reflect.DeepEqual(public, wantPublic) {
					t.Fatalf("reuse changed the public projection of the original: got %v, want %v", public, wantPublic)
				}
				if !tc.publicSource {
					reverse := f.reuseRead(canonical+"?expand=waypoint_assets_via_asset,trail_assets_via_asset", "")
					if expand, ok := reverse["expand"].(map[string]any); !ok || expand["waypoint_assets_via_asset"] != nil {
						t.Fatalf("public asset expand revealed the private legacy link or omitted all links: %v", reverse)
					}
				}
				checkFile(filePath, "", true)
				trailLinks := 1
				if tc.alsoPublic {
					trailLinks++
				}
				f.counts(1, trailLinks, 1, 0, 1, 1)
			} else {
				if public["lat"] != float64(0) || public["lon"] != float64(0) || public["taken_at"] != "" {
					t.Fatalf("fallback published additional modeled metadata: %v", public)
				}
				f.reuseGET(canonical, "", http.StatusNotFound)
				f.reuseGET(filePath, "", http.StatusNotFound)
				checkFile(reuseFilePath(public), "", false)
				f.counts(2, 1, 1, 0, 1, 2)
			}

			checkSource()
			if authorized := f.reuseRead(canonical, token); !reflect.DeepEqual(authorized, original) {
				t.Fatalf("upload changed the authorized asset projection: %v", authorized)
			}
			after, err := app.FindRecordById("assets", id)
			if err != nil || !reflect.DeepEqual(after.FieldsData(), assetBefore) {
				t.Fatalf("upload changed the original persisted asset %s, err=%v", id, err)
			}
			linkAfter := f.reuseLink("waypoint_assets", "waypoint", point.Id, id)
			if !reflect.DeepEqual(linkAfter.FieldsData(), oldLinkBefore) {
				t.Fatalf("upload changed the old waypoint link: %v", linkAfter.FieldsData())
			}
			if got := f.migratedReuseAliases(); !reflect.DeepEqual(got, wantAlias) {
				t.Fatalf("upload changed the migration aliases: %v", got)
			}
		})
	}
}

type migratedReuseAlias struct {
	Asset      string `db:"asset"`
	Collection string `db:"source_collection"`
	Record     string `db:"source_record"`
	File       string `db:"source_file"`
}

func (f *assetUploadFixture) migratedReuseAliases() []migratedReuseAlias {
	f.t.Helper()
	var aliases []migratedReuseAlias
	if err := f.app.DB().Select("asset", "source_collection", "source_record", "source_file").
		From(util.LegacyPhotoAliasTable).OrderBy("asset", "source_collection", "source_record", "source_file").All(&aliases); err != nil {
		f.t.Fatal(err)
	}
	return aliases
}
