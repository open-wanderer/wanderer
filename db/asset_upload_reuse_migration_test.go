package main

import (
	"bytes"
	"crypto/sha256"
	"fmt"
	"maps"
	"net/http"
	"os"
	"path/filepath"
	"reflect"
	"regexp"
	"testing"
	"time"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"
	"pocketbase/util"
)

func TestAssetUploadExactReuseMigratedWaypoint(t *testing.T) {
	const cutoff = "1791800003_created_assets.go"
	app := newRealSchemaAppThrough(t, cutoff)
	// Save through PocketBase's old typed file field before binding any
	// production record hooks. The registered migration must do the copy,
	// hash, link and alias work itself.
	seed := &assetUploadFixture{recordHooksFixture: &recordHooksFixture{t: t, app: app}}
	owner := seed.localActor("legacy-reuse-owner")
	a := seed.reuseTrail(owner, false)
	waypoints, err := app.FindCollectionByNameOrId("waypoints")
	if err != nil {
		t.Fatal(err)
	}
	png := assetUploadTestPNG(t)
	file, err := filesystem.NewFileFromBytes(png, reuseTestName)
	if err != nil {
		t.Fatal(err)
	}
	legacyName := file.Name
	if !regexp.MustCompile(`^ridge_photo_[a-z0-9]{10}\.png$`).MatchString(legacyName) {
		t.Fatalf("expected an ordinary PocketBase-generated legacy name, got %q", legacyName)
	}
	point := core.NewRecord(waypoints)
	point.Load(map[string]any{"name": "Legacy waypoint", "author": owner.Id,
		"trail": a.Id, "photos": []*filesystem.File{file}})
	if err := app.Save(point); err != nil {
		t.Fatal(err)
	}
	if names := point.GetStringSlice("photos"); !reflect.DeepEqual(names, []string{legacyName}) {
		t.Fatalf("legacy waypoint photos=%v, want [%q]", names, legacyName)
	}
	legacyDiskPath := filepath.Join(app.DataDir(), core.LocalStorageDirName, point.BaseFilesPath(), legacyName)
	if data, err := os.ReadFile(legacyDiskPath); err != nil || !bytes.Equal(data, png) {
		t.Fatalf("pre-migration legacy file did not contain the submitted PNG: %v", err)
	}

	// Distinct bytes keep the second photo out of the first-publication lookup.
	const gpsName = "old_ridge.png"
	gpsPNG := append(bytes.Clone(png), 'x')
	gpsFile, err := filesystem.NewFileFromBytes(gpsPNG, gpsName)
	if err != nil {
		t.Fatal(err)
	}
	gpsFile.Name = gpsName // Old stored form without a PocketBase-generated suffix.
	gpsPoint := core.NewRecord(waypoints)
	gpsPoint.Load(map[string]any{"name": "Legacy GPS waypoint", "author": owner.Id,
		"trail": a.Id, "lat": 47, "lon": 8, "photos": []*filesystem.File{gpsFile}})
	if err := app.Save(gpsPoint); err != nil {
		t.Fatal(err)
	}

	applyRealSchemaMigrations(t, app, cutoff, "")
	waypoints, err = app.FindCollectionByNameOrId("waypoints")
	if err != nil || waypoints.Fields.GetByName("photos") != nil {
		t.Fatalf("legacy photo field not migrated: %v", err)
	}
	f := newExactReuseFixtureOn(t, app)
	f.counts(2, 0, 2, 0, 0, 2)
	oldLink, err := app.FindFirstRecordByData("waypoint_assets", "waypoint", point.Id)
	if err != nil {
		t.Fatal(err)
	}
	id := oldLink.GetString("asset")
	migrated, err := app.FindRecordById("assets", id)
	if err != nil {
		t.Fatal(err)
	}
	wantMetadata := map[string]any{"content_hash": fmt.Sprintf("%x", sha256.Sum256(png))}
	var metadata map[string]any
	if err := migrated.UnmarshalJSONField("metadata", &metadata); err != nil || !reflect.DeepEqual(metadata, wantMetadata) {
		t.Fatalf("migration public metadata=%v want %v, err=%v", metadata, wantMetadata, err)
	}
	if migrated.GetString("author") != owner.Id || migrated.GetString("file") != legacyName ||
		migrated.GetString("created") == "" || migrated.GetString("updated") == "" {
		t.Fatalf("migration did not preserve the name, set the owner and populate the technical timestamps: %v", migrated.FieldsData())
	}
	assetBefore, oldLinkBefore := migrated.FieldsData(), oldLink.FieldsData()
	gpsLink, err := app.FindFirstRecordByData("waypoint_assets", "waypoint", gpsPoint.Id)
	if err != nil {
		t.Fatal(err)
	}
	gpsID := gpsLink.GetString("asset")
	wantAliases := []migratedReuseAlias{
		{Asset: id, Collection: "waypoints", Record: point.Id, File: legacyName},
		{Asset: gpsID, Collection: "waypoints", Record: gpsPoint.Id, File: gpsName},
	}
	if id > gpsID { // migratedReuseAliases returns rows ordered by asset ID.
		wantAliases[0], wantAliases[1] = wantAliases[1], wantAliases[0]
	}
	if got := f.migratedReuseAliases(); !reflect.DeepEqual(got, wantAliases) {
		t.Fatalf("migration aliases=%v want %v", got, wantAliases)
	}

	token := f.token(owner)
	gpsAsset := f.reuseRead(reuseRecordPath("assets", gpsID), token)
	if gpsAsset["lat"] != float64(47) || gpsAsset["lon"] != float64(8) || gpsAsset["file"] != gpsName {
		t.Fatalf("migration lost the legacy waypoint GPS or stored filename: %v", gpsAsset)
	}
	canonical := reuseRecordPath("assets", id)
	sourcePaths := []string{reuseRecordPath("trails", a.Id), reuseRecordPath("waypoints", point.Id), reuseRecordPath("waypoint_assets", oldLink.Id)}
	legacyURL := fmt.Sprintf("/api/files/waypoints/%s/%s", point.Id, legacyName)
	original := f.reuseRead(canonical, token)
	if original["lat"] != float64(0) || original["lon"] != float64(0) || original["taken_at"] != "" {
		t.Fatalf("wrong original modeled photo fields: %v", original)
	}
	// Owner enrichment includes migration provenance; the public GET must
	// preserve the modeled fields while exposing only the public metadata.
	wantPublic := maps.Clone(original)
	wantPublic["metadata"] = wantMetadata
	filePath := reuseFilePath(original)
	diskPath := filepath.Join(app.DataDir(), core.LocalStorageDirName, migrated.BaseFilesPath(), legacyName)
	past := time.Date(2022, 1, 2, 3, 4, 5, 0, time.UTC)
	if err := os.Chtimes(diskPath, past, past); err != nil {
		t.Fatal(err)
	}
	checkFile := func(auth string) {
		t.Helper()
		rr := f.reuseGET(filePath, auth, http.StatusOK)
		if !bytes.Equal(rr.Body.Bytes(), png) || rr.Header().Get("Last-Modified") != past.Format(http.TimeFormat) {
			t.Fatalf("download %s changed the legacy bytes or Last-Modified: %q", filePath, rr.Header().Get("Last-Modified"))
		}
	}
	checkRedirect := func(path, auth, destination string) {
		t.Helper()
		rr := f.reuseGET(path, auth, http.StatusTemporaryRedirect)
		if location := rr.Header().Get("Location"); location != destination || rr.Header().Get("Cache-Control") != "private, max-age=3600" {
			t.Fatalf("redirect from %s: Location=%q want %q, headers=%v", path, location, destination, rr.Header())
		}
	}
	checkSource := func() {
		t.Helper()
		for _, path := range sourcePaths {
			f.reuseGET(path, token, http.StatusOK)
			f.reuseGET(path, "", http.StatusNotFound)
		}
		checkRedirect(legacyURL, token, filePath)
		if rr := f.reuseGET(legacyURL, "", http.StatusNotFound); rr.Header().Get("Location") != "" || rr.Header().Get("Cache-Control") != "no-store" {
			t.Fatalf("private legacy URL disclosed a redirect or became cacheable: %v", rr.Header())
		}
		checkFile(token)
	}
	checkSource()
	f.reuseGET(canonical, "", http.StatusNotFound)
	f.reuseGET(filePath, "", http.StatusNotFound)

	b := f.reuseTrail(owner, true)
	f.reuseGET(reuseRecordPath("trails", b.Id), "", http.StatusOK)
	targetURL := fmt.Sprintf("/api/files/trails/%s/%s", b.Id, legacyName)
	f.reuseGET(targetURL, "", http.StatusNotFound)
	fields := map[string]string{"trail": b.Id, "uploadKey": uploadTestOtherKey, "reuseExactPhoto": "true"}
	got := uploadedAsset(t, f.reusePost(token, reuseTestName, fields))
	if got["id"] != id {
		t.Fatalf("private migrated asset %s was not reused on the public target: %v", id, got)
	}
	bLink := f.reuseLink("trail_assets", "trail", b.Id, id)
	f.assertReuseReceipt(owner.Id, uploadTestOtherKey, got, bLink.Id)
	bLinkPath := reuseRecordPath("trail_assets", bLink.Id)
	public := f.reuseRead(canonical, "")
	if !reflect.DeepEqual(public, wantPublic) {
		t.Fatalf("reuse changed the public projection of the original: got %v, want %v", public, wantPublic)
	}
	expanded := f.reuseRead(bLinkPath+"?expand=asset", "")
	if expand, ok := expanded["expand"].(map[string]any); !ok || !reflect.DeepEqual(expand["asset"], public) {
		t.Fatalf("new public target link did not expand its actual asset: %v", expanded)
	}
	reverse := f.reuseRead(canonical+"?expand=waypoint_assets_via_asset,trail_assets_via_asset", "")
	expand, _ := reverse["expand"].(map[string]any)
	links, ok := expand["trail_assets_via_asset"].([]any)
	if expand["waypoint_assets_via_asset"] != nil || !ok || len(links) != 1 || links[0].(map[string]any)["id"] != bLink.Id {
		t.Fatalf("public reverse expand must show only the public target link: %v", reverse)
	}
	// The trail can now resolve the linked filename without adding an alias row.
	checkRedirect(targetURL, "", filePath)
	if replay := uploadedAsset(t, f.reusePost(token, reuseTestName, fields)); !reflect.DeepEqual(replay, got) {
		t.Fatalf("replay changed the occurrence result: got %v, want %v", replay, got)
	}
	checkFile("")
	checkSource()
	gpsURL := fmt.Sprintf("/api/files/waypoints/%s/%s", gpsPoint.Id, gpsName)
	gpsFilePath := reuseFilePath(gpsAsset)
	checkRedirect(gpsURL, token, gpsFilePath)
	if rr := f.reuseGET(gpsFilePath, token, http.StatusOK); !bytes.Equal(rr.Body.Bytes(), gpsPNG) {
		t.Fatal("download did not serve the unsuffixed legacy waypoint photo")
	}
	f.reuseGET(gpsURL, "", http.StatusNotFound)
	f.reuseGET(gpsFilePath, "", http.StatusNotFound)
	if authorized := f.reuseRead(canonical, token); !reflect.DeepEqual(authorized, original) {
		t.Fatalf("upload changed the authorized asset projection: %v", authorized)
	}
	if after := f.reuseAssetFields(id); !reflect.DeepEqual(after, assetBefore) {
		t.Fatalf("upload changed the original persisted asset: %v", after)
	}
	linkAfter := f.reuseLink("waypoint_assets", "waypoint", point.Id, id)
	if !reflect.DeepEqual(linkAfter.FieldsData(), oldLinkBefore) {
		t.Fatalf("upload changed the old waypoint link: %v", linkAfter.FieldsData())
	}
	if got := f.migratedReuseAliases(); !reflect.DeepEqual(got, wantAliases) {
		t.Fatalf("upload changed the migration aliases: %v", got)
	}
	f.counts(2, 1, 2, 0, 1, 2)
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
