package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/json"
	"fmt"
	"maps"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"
	"pocketbase/hooks"
	"pocketbase/routes"
	"pocketbase/util"
)

const reuseTestName = "ridge_photo.png"

func newExactReuseFixture(t *testing.T) *assetUploadFixture {
	t.Helper()
	return newExactReuseFixtureOn(t, newRealSchemaApp(t))
}

func newExactReuseFixtureOn(t *testing.T, app *core.BaseApp) *assetUploadFixture {
	t.Helper()
	f := newAssetUploadFixtureOn(t, app)
	f.app.OnRecordEnrich("assets").BindFunc(hooks.HideAssetSourceMetadata())
	f.app.OnFileDownloadRequest("assets").BindFunc(hooks.AuthorizeAssetFileDownload())
	f.app.OnRecordUpdateRequest("assets").BindFunc(hooks.PreventAssetFileReplacement())
	f.app.OnRecordUpdateRequest("assets").BindFunc(hooks.PreserveAssetSourceMetadata())
	f.app.OnRecordUpdate("assets").BindFunc(hooks.StoreAssetSourceMetadata())
	f.app.OnRecordUpdate("assets").BindFunc(hooks.InvalidateAssetContentHashOnFileChange())
	f.app.OnRecordUpdate("assets").BindFunc(hooks.HashAssetPhotoOnWrite())
	r, err := apis.NewRouter(f.app)
	if err != nil {
		t.Fatal(err)
	}
	r.BindFunc(hooks.PrepareAssetFileResponse, routes.ProjectAssetFileDownloadRecord, routes.LegacyPhotoFileRedirect)
	routes.RegisterAssetUpload(r)
	r.DELETE("/assets/{id}", routes.AssetDelete)
	f.mux, err = r.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	return f
}

func (f *assetUploadFixture) reuseTrail(owner *core.Record, public bool) *core.Record {
	f.t.Helper()
	trail := f.save("trails", map[string]any{"name": "Test trail", "author": owner.Id, "public": public})
	trail.Set("iri", "https://example.com/api/v1/trail/"+trail.Id)
	if err := f.app.SaveNoValidate(trail); err != nil {
		f.t.Fatal(err)
	}
	return trail
}

func (f *assetUploadFixture) reusePost(token, name string, fields map[string]string) *httptest.ResponseRecorder {
	f.t.Helper()
	return f.serve(f.request(token, name, f.png, fields, nil))
}

func (f *assetUploadFixture) reuseGET(path, token string, want int) *httptest.ResponseRecorder {
	f.t.Helper()
	req := httptest.NewRequest(http.MethodGet, path, nil)
	if token != "" {
		req.Header.Set("Authorization", token)
	}
	rr := f.serve(req)
	requireUploadStatus(f.t, rr, want)
	return rr
}

func reuseRecordPath(collection, id string) string {
	return "/api/collections/" + collection + "/records/" + id
}

func reuseFilePath(asset map[string]any) string {
	return fmt.Sprintf("/api/files/%s/%s/%s", asset["collectionId"], asset["id"], asset["file"])
}

func (f *assetUploadFixture) reuseRead(path, token string) map[string]any {
	f.t.Helper()
	return uploadedAsset(f.t, f.reuseGET(path, token, 200))
}

func (f *assetUploadFixture) reuseLink(links, field, target, asset string) *core.Record {
	f.t.Helper()
	rows, err := f.app.FindAllRecords(links, dbx.HashExp{"asset": asset, field: target})
	if err != nil || len(rows) != 1 {
		f.t.Fatalf("%s link for %s -> %s: %d matches, err=%v", links, target, asset, len(rows), err)
	}
	return rows[0]
}

func (f *assetUploadFixture) assertReuseReceipt(actorID, key string, asset map[string]any, links ...string) {
	f.t.Helper()
	var assetID, fileHash, rawLinks string
	err := f.app.DB().Select("asset_id", "file_hash", "link_ids").From("_asset_upload_receipts").
		Where(dbx.HashExp{"actor_id": actorID, "key_hash": fmt.Sprintf("%x", sha256.Sum256([]byte(key)))}).
		Row(&assetID, &fileHash, &rawLinks)
	if err != nil {
		f.t.Fatal(err)
	}
	var linkIDs []string
	if err := json.Unmarshal([]byte(rawLinks), &linkIDs); err != nil {
		f.t.Fatal(err)
	}
	if assetID != asset["id"] || fileHash != fmt.Sprintf("%x", sha256.Sum256([]byte(asset["file"].(string)))) ||
		!slices.Equal(linkIDs, links) {
		f.t.Fatalf("receipt for %q: asset=%q file digest=%q links=%v, want asset=%v with stored file %v and links %v",
			key, assetID, fileHash, linkIDs, asset["id"], asset["file"], links)
	}
}

func (f *assetUploadFixture) reuseDelete(token, id, targetQuery string) {
	f.t.Helper()
	req := httptest.NewRequest(http.MethodDelete, "/assets/"+id+targetQuery, nil)
	req.Header.Set("Authorization", token)
	requireUploadStatus(f.t, f.serve(req), 200)
}

func (f *assetUploadFixture) reuseFieldUpdate(assetID string, fields dbx.Params) {
	f.t.Helper()
	if _, err := f.app.DB().Update("assets", fields, dbx.HashExp{"id": assetID}).Execute(); err != nil {
		f.t.Fatal(err)
	}
}

func (f *assetUploadFixture) reuseChangeRule(name string, edit func(*core.Collection)) {
	f.t.Helper()
	collection, err := f.app.FindCollectionByNameOrId(name)
	if err != nil {
		f.t.Fatal(err)
	}
	edit(collection)
	if err := f.app.Save(collection); err != nil {
		f.t.Fatal(err)
	}
}

func TestAssetUploadExactReuseAcrossPublicTrails(t *testing.T) {
	f := newExactReuseFixture(t)
	owner, reader := f.localActor("reuse-owner"), f.localActor("reuse-reader")
	a, b := f.reuseTrail(owner, true), f.reuseTrail(owner, true)
	f.save("trail_share", map[string]any{"trail": a.Id, "actor": reader.Id, "permission": "view"})
	token := f.token(owner)
	for _, trail := range []*core.Record{a, b} {
		f.reuseGET(reuseRecordPath("trails", trail.Id), "", 200)
	}
	before := uploadedAsset(t, f.reusePost(token, reuseTestName, map[string]string{
		"uploadKey": uploadTestKey, "trail": a.Id, "metadata": `{"caption":"Ridge","view":{"width":1,"height":2}}`,
	}))
	id := before["id"].(string)
	oldLink := f.reuseLink("trail_assets", "trail", a.Id, id)
	assetPath := reuseRecordPath("assets", id)
	publicBefore := f.reuseRead(assetPath, "")
	f.reuseGET(reuseRecordPath("trail_assets", oldLink.Id), "", 200)

	fields := map[string]string{"uploadKey": uploadTestOtherKey, "trail": b.Id,
		"reuseExactPhoto": "true", "metadata": `{"view":{"height":2,"width":1},"caption":"Ridge"}`}
	got := uploadedAsset(t, f.reusePost(token, "different_name.png", fields))
	if !reflect.DeepEqual(got, before) {
		t.Fatalf("second public trail did not reuse the unchanged asset: got %v want %v", got, before)
	}
	newLink := f.reuseLink("trail_assets", "trail", b.Id, id)
	if newLink.Id == oldLink.Id {
		t.Fatal("receipt borrowed a link instead of creating one")
	}
	for _, link := range []*core.Record{oldLink, newLink} {
		path := reuseRecordPath("trail_assets", link.Id)
		f.reuseGET(path, "", 200) // Plain headerless, tokenless GET.
		expanded := f.reuseRead(path+"?expand=asset", "")["expand"].(map[string]any)
		if !reflect.DeepEqual(expanded["asset"], publicBefore) {
			t.Fatalf("public link changed the stored asset projection: %v", expanded)
		}
	}
	f.assertStoredPNG(got)
	f.counts(1, 2, 0, 0, 2, 1)
	f.reuseDelete(token, id, "?trail="+b.Id)
	requireUploadConflict(t, f.reusePost(token, "different_name.png", fields))
	f.reuseGET(reuseRecordPath("trail_assets", oldLink.Id), "", 200)
	f.assertStoredPNG(before)
	f.counts(1, 1, 0, 0, 2, 1)
}

func TestAssetUploadExactReuseNewlyPublicMatchingMetadata(t *testing.T) {
	f := newExactReuseFixture(t)
	owner := f.localActor("reuse-publication")
	a, b := f.reuseTrail(owner, false), f.reuseTrail(owner, true)
	token := f.token(owner)
	original := uploadedAsset(t, f.reusePost(token, reuseTestName, map[string]string{
		"uploadKey": uploadTestKey, "trail": a.Id, "metadata": `{"caption":"Ridge"}`,
	}))
	id := original["id"].(string)
	link := f.reuseLink("trail_assets", "trail", a.Id, id)
	linkPath := reuseRecordPath("trail_assets", link.Id)
	assetPath, filePath := reuseRecordPath("assets", id), reuseFilePath(original)
	const created, updated = "2020-01-02 03:04:05.000Z", "2021-01-02 03:04:05.000Z"
	// Ordinary upload and generated filename, plus a fixture-only legacy alias.
	// The actual pre/post migration fixture is a separate integration case.
	f.reuseFieldUpdate(id, dbx.Params{"created": created, "updated": updated, "source_metadata": fmt.Sprintf(`{"source_collection":"trails","source_record":%q,"source_file":"legacy.png","source_external_provider":"hint"}`, a.Id)})
	record, err := f.app.FindRecordById("assets", id)
	if err != nil {
		t.Fatal(err)
	}
	if err := f.app.RunInTransaction(func(tx core.App) error { return util.SyncAssetLegacyPhotoAliases(tx, record) }); err != nil {
		t.Fatal(err)
	}
	legacyPath := fmt.Sprintf("/api/files/trails/%s/legacy.png", a.Id)
	fsPath := filepath.Join(f.app.DataDir(), core.LocalStorageDirName, record.BaseFilesPath(), record.GetString("file"))
	past := time.Date(2022, 1, 2, 3, 4, 5, 0, time.UTC)
	if err := os.Chtimes(fsPath, past, past); err != nil {
		t.Fatal(err)
	}
	for _, path := range []string{reuseRecordPath("trails", a.Id), linkPath, assetPath, filePath, legacyPath} {
		f.reuseGET(path, "", 404)
	}
	f.reuseGET(reuseRecordPath("trails", b.Id), "", 200)
	authorizedBefore := f.reuseRead(assetPath, token)
	linkBefore := f.reuseRead(linkPath, token)
	nativeBefore := f.reuseGET(filePath, token, 200)
	redirectBefore := f.reuseGET(legacyPath, token, 307).Header().Get("Location")
	if redirectBefore != filePath || nativeBefore.Header().Get("Last-Modified") != past.Format(http.TimeFormat) {
		t.Fatalf("fixture did not establish an old object timestamp and usable legacy redirect: %s, %s",
			nativeBefore.Header().Get("Last-Modified"), redirectBefore)
	}

	got := uploadedAsset(t, f.reusePost(token, reuseTestName, map[string]string{
		"uploadKey": uploadTestOtherKey, "trail": b.Id, "metadata": `{"caption":"Ridge"}`, "reuseExactPhoto": "true",
	}))
	if got["id"] != id || got["file"] != original["file"] || got["created"] != created || got["updated"] != updated {
		t.Fatalf("old technical timestamps alone must not block first publication: %v", got)
	}
	newLink := f.reuseLink("trail_assets", "trail", b.Id, id)
	f.reuseGET(reuseRecordPath("trail_assets", newLink.Id), "", 200)
	public := f.reuseRead(assetPath, "")
	if !reflect.DeepEqual(public, got) {
		t.Fatalf("unexpected anonymous asset projection: %v", public)
	}
	expanded := f.reuseRead(reuseRecordPath("trail_assets", newLink.Id)+"?expand=asset", "")["expand"].(map[string]any)
	if !reflect.DeepEqual(expanded["asset"], public) {
		t.Fatalf("first-publication link did not expand the original photo: %v", expanded)
	}
	anonFile := f.reuseGET(filePath, "", 200)
	if !bytes.Equal(anonFile.Body.Bytes(), f.png) || anonFile.Header().Get("Last-Modified") != nativeBefore.Header().Get("Last-Modified") ||
		anonFile.Header().Get("Content-Disposition") != nativeBefore.Header().Get("Content-Disposition") {
		t.Fatal("first publication changed the bytes, visible filename or file mtime")
	}
	for _, path := range []string{reuseRecordPath("trails", a.Id), linkPath, legacyPath} {
		f.reuseGET(path, "", 404)
	}
	reverse := f.reuseRead(assetPath+"?expand=trail_assets_via_asset", "")["expand"].(map[string]any)
	links, ok := reverse["trail_assets_via_asset"].([]any)
	if !ok || len(links) != 1 || links[0].(map[string]any)["id"] != newLink.Id {
		t.Fatalf("anonymous reverse expand exposed a private link: %v", reverse)
	}
	if after := f.reuseRead(assetPath, token); !reflect.DeepEqual(after, authorizedBefore) {
		t.Fatalf("reuse changed the authorized record: %v", after)
	}
	if after := f.reuseRead(linkPath, token); !reflect.DeepEqual(after, linkBefore) {
		t.Fatalf("reuse changed the original link: %v", after)
	}
	if after := f.reuseGET(legacyPath, token, 307).Header().Get("Location"); after != redirectBefore {
		t.Fatalf("legacy alias redirect changed: %q", after)
	}
	f.counts(1, 2, 0, 0, 2, 1)
}

func TestAssetUploadExactReuseFirstPublicationCustomFields(t *testing.T) {
	const note, oldDate = "Ridge field note", "2020-01-02 03:04:05.000Z"
	for _, tc := range []struct {
		name              string
		note, details     string
		wantDetails       any
		public, wantReuse bool
	}{
		{name: "extra-visible-text", note: note, details: "null"},
		{name: "extra-visible-json", details: `{"surface":"rock"}`, wantDetails: map[string]any{"surface": "rock"}},
		{name: "default-equal-hidden-and-autodate", details: "null", wantReuse: true},
		{name: "already-public", note: note, details: "null", public: true, wantReuse: true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			f := newExactReuseFixture(t)
			assets, err := f.app.FindCollectionByNameOrId("assets")
			if err != nil {
				t.Fatal(err)
			}
			assets.Fields.Add(
				&core.TextField{Name: "ridge_note"},
				&core.JSONField{Name: "ridge_details"},
				&core.TextField{Name: "internal_note", Hidden: true},
				&core.AutodateField{Name: "fixture_touched_at", OnCreate: true},
			)
			if err := f.app.Save(assets); err != nil {
				t.Fatal(err)
			}
			owner := f.localActor("reuse-custom-fields")
			a, b := f.reuseTrail(owner, tc.public), f.reuseTrail(owner, true)
			token := f.token(owner)
			original := uploadedAsset(t, f.reusePost(token, reuseTestName, map[string]string{
				"uploadKey": uploadTestKey, "trail": a.Id,
			}))
			id := original["id"].(string)
			// The explicit JSON null has the same export as the fresh draft's default.
			f.reuseFieldUpdate(id, dbx.Params{
				"ridge_note": tc.note, "ridge_details": tc.details, "internal_note": "fixture only", "fixture_touched_at": oldDate,
			})
			path := reuseRecordPath("assets", id)
			before := f.reuseRead(path, token)
			if details, ok := before["ridge_details"]; !ok || !reflect.DeepEqual(details, tc.wantDetails) ||
				before["ridge_note"] != tc.note || before["fixture_touched_at"] != oldDate {
				t.Fatalf("fixture did not export its custom fields: %v", before)
			}
			if tc.public {
				if public := f.reuseRead(path, ""); public["ridge_note"] != note {
					t.Fatalf("fixture note is not already public: %v", public)
				}
			} else {
				f.reuseGET(path, "", 404)
			}

			got := uploadedAsset(t, f.reusePost(token, reuseTestName, map[string]string{
				"uploadKey": uploadTestOtherKey, "trail": b.Id, "reuseExactPhoto": "true",
			}))
			newID := got["id"].(string)
			if (newID == id) != tc.wantReuse {
				t.Fatalf("reused=%t, want %t for custom fields; public upload returned %v", newID == id, tc.wantReuse, got)
			}
			f.reuseLink("trail_assets", "trail", b.Id, newID)
			public := f.reuseRead(reuseRecordPath("assets", newID), "")
			if _, present := public["internal_note"]; present {
				t.Fatalf("hidden field exported: %v", public)
			}
			if tc.wantReuse {
				if public["ridge_note"] != tc.note || public["fixture_touched_at"] != oldDate {
					t.Fatalf("reuse changed custom fields: %v", public)
				}
				f.counts(1, 2, 0, 0, 2, 1)
			} else {
				if public["ridge_note"] != "" || public["ridge_details"] != nil {
					t.Fatalf("fresh upload did not have custom field defaults: %v", public)
				}
				f.reuseGET(path, "", 404)
				f.counts(2, 2, 0, 0, 2, 2)
			}
			if after := f.reuseRead(path, token); !reflect.DeepEqual(after, before) {
				t.Fatalf("upload changed the original record: %v", after)
			}
		})
	}
}

func TestAssetUploadExactReuseFirstPublicationChecksUnrequestedRules(t *testing.T) {
	for _, tc := range []struct {
		name, collection string
		list             bool
	}{
		{"link-view-only", "waypoint_assets", false},
		{"link-list-only", "waypoint_assets", true},
		{"target-view-only", "waypoints", false},
		{"target-list-only", "waypoints", true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			f := newExactReuseFixture(t)
			owner := f.localActor("reuse-publication-rule")
			a, b := f.reuseTrail(owner, false), f.reuseTrail(owner, true)
			point := f.save("waypoints", map[string]any{"trail": a.Id, "author": owner.Id})
			token := f.token(owner)
			original := uploadedAsset(t, f.reusePost(token, reuseTestName, map[string]string{
				"uploadKey": uploadTestKey, "waypoint": point.Id,
			}))
			id := original["id"].(string)
			link := f.reuseLink("waypoint_assets", "waypoint", point.Id, id)
			f.reuseChangeRule(tc.collection, func(c *core.Collection) {
				rule := &c.ViewRule
				if tc.list {
					rule = &c.ListRule
				}
				// Narrow just this rule. The fixture never grants any new read access.
				narrowed := `@request.auth.id != "" && (` + **rule + `)`
				*rule = &narrowed
			})

			pointPath := reuseRecordPath("waypoints", point.Id)
			linkPath := reuseRecordPath("waypoint_assets", link.Id)
			assetPath := reuseRecordPath("assets", id)
			checkGuest := func() {
				t.Helper()
				for _, path := range []string{pointPath, linkPath, assetPath, reuseFilePath(original)} {
					f.reuseGET(path, "", 404)
				}
				for _, collection := range []string{"waypoints", "waypoint_assets"} {
					list := f.reuseRead("/api/collections/"+collection+"/records", "")
					if list["totalItems"] != float64(0) {
						t.Fatalf("private %s records must stay out of anonymous lists: %v", collection, list)
					}
				}
			}
			f.reuseGET(reuseRecordPath("trails", b.Id), "", 200)
			f.reuseGET(pointPath, token, 200)
			linkBefore := f.reuseRead(linkPath, token)
			checkGuest()

			fresh := uploadedAsset(t, f.reusePost(token, reuseTestName, map[string]string{
				"uploadKey": uploadTestOtherKey, "trail": b.Id, "reuseExactPhoto": "true",
			}))
			freshID := fresh["id"].(string)
			if freshID == id {
				t.Fatalf("first publication under a non-pinned %s policy must allocate", tc.name)
			}
			checkGuest()
			if after := f.reuseRead(linkPath, token); !reflect.DeepEqual(after, linkBefore) {
				t.Fatalf("existing private link changed: before=%v after=%v", linkBefore, after)
			}
			publicLink := f.reuseLink("trail_assets", "trail", b.Id, freshID)
			f.reuseGET(reuseRecordPath("trail_assets", publicLink.Id)+"?expand=asset", "", 200)
			f.reuseGET(reuseFilePath(fresh), "", 200)
			f.counts(2, 1, 1, 0, 2, 2)

			if tc.name == "link-list-only" {
				// Do not let the first-publication proof become a global check.
				for i, public := range []bool{true, false} {
					c := f.reuseTrail(owner, public)
					got := uploadedAsset(t, f.reusePost(token, reuseTestName, map[string]string{
						"uploadKey": fmt.Sprintf("%032x", i+1), "trail": c.Id, "reuseExactPhoto": "true",
					}))
					if got["id"] != freshID {
						t.Fatalf("unrelated rule prevented reuse of an already-public asset (destination public=%t): %v", public, got)
					}
				}
				checkGuest()
				f.counts(2, 3, 1, 0, 4, 2)
			}
		})
	}
}

func TestAssetUploadExactReusePrivateToPublic(t *testing.T) {
	for _, coordinate := range []string{"lat", "lon"} {
		t.Run(coordinate+"-only", func(t *testing.T) {
			f := newExactReuseFixture(t)
			owner := f.localActor("reuse-gps")
			a, b := f.reuseTrail(owner, false), f.reuseTrail(owner, true)
			token := f.token(owner)
			const share = "local-fixture-guest-key"
			f.save("trail_link_share", map[string]any{"trail": a.Id, "token": share})
			before := uploadedAsset(t, f.reusePost(token, reuseTestName, map[string]string{
				"uploadKey": uploadTestKey, "trail": a.Id, "metadata": `{"caption":"Ridge"}`,
			}))
			id := before["id"].(string)
			f.reuseFieldUpdate(id, dbx.Params{coordinate: 47})
			assetPath := reuseRecordPath("assets", id)
			trailPath := reuseRecordPath("trails", a.Id)
			original := f.reuseRead(assetPath, token)
			f.reuseGET(trailPath+"?share="+share, "", 200)
			f.reuseGET(assetPath+"?share="+share, "", 200)
			f.reuseGET(trailPath, "", 404)
			f.reuseGET(assetPath, "", 404)
			f.reuseGET(reuseRecordPath("trails", b.Id), "", 200)

			got := uploadedAsset(t, f.reusePost(token, reuseTestName, map[string]string{
				"uploadKey": uploadTestOtherKey, "trail": b.Id, "metadata": `{"caption":"Ridge"}`, "reuseExactPhoto": "true",
			}))
			newID := got["id"].(string)
			if newID == id {
				t.Fatal("additional modeled GPS alone must prevent first publication by reuse")
			}
			newLink := f.reuseLink("trail_assets", "trail", b.Id, newID)
			f.reuseGET(reuseRecordPath("trail_assets", newLink.Id), "", 200)
			public := f.reuseRead(reuseRecordPath("assets", newID), "")
			if public["lat"] != float64(0) || public["lon"] != float64(0) || public["taken_at"] != "" {
				t.Fatalf("public new asset did not use normal modeled defaults: %v", public)
			}
			link := f.reuseLink("trail_assets", "trail", a.Id, id)
			for _, path := range []string{trailPath, reuseRecordPath("trail_assets", link.Id), assetPath, reuseFilePath(before)} {
				f.reuseGET(path, "", 404)
			}
			if after := f.reuseRead(assetPath, token); !reflect.DeepEqual(after, original) {
				t.Fatalf("original asset changed after fallback: %v", after)
			}
			f.assertStoredPNG(before)
			f.assertStoredPNG(got)
			f.counts(2, 2, 0, 0, 2, 2)
		})
	}
}

func TestAssetUploadExactReuseNewlyPublicMetadataMismatch(t *testing.T) {
	for _, tc := range []struct {
		name, originalName string
		fields             dbx.Params
	}{
		{"capture-time", reuseTestName, dbx.Params{"taken_at": "2020-01-02 03:04:05.000Z"}},
		{"visible-name", "ridge_photo_abcdefghij.png", nil}, // user text, not the outgoing technical suffix
		{"remote-error", reuseTestName, dbx.Params{"remote_error": "fixture diagnostic"}},
		{"remote-check", reuseTestName, dbx.Params{"remote_checked_at": "2020-01-02 03:04:05.000Z"}},
		{"remote-missing-since", reuseTestName, dbx.Params{"remote_missing_since": "2020-01-02 03:04:05.000Z"}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			f := newExactReuseFixture(t)
			owner := f.localActor("reuse-metadata")
			a, b := f.reuseTrail(owner, false), f.reuseTrail(owner, true)
			token := f.token(owner)
			before := uploadedAsset(t, f.reusePost(token, tc.originalName, map[string]string{
				"uploadKey": uploadTestKey, "trail": a.Id,
			}))
			id := before["id"].(string)
			if len(tc.fields) != 0 {
				f.reuseFieldUpdate(id, tc.fields)
			}
			path := reuseRecordPath("assets", id)
			original := f.reuseRead(path, token)
			got := uploadedAsset(t, f.reusePost(token, reuseTestName, map[string]string{
				"uploadKey": uploadTestOtherKey, "trail": b.Id, "reuseExactPhoto": "true",
			}))
			if got["id"] == id {
				t.Fatalf("%s must be compared at first publication", tc.name)
			}
			f.reuseGET(path, "", 404)
			if after := f.reuseRead(path, token); !reflect.DeepEqual(after, original) {
				t.Fatalf("fallback changed the original record: %v", after)
			}
			f.counts(2, 2, 0, 0, 2, 2)
		})
	}
}

func TestAssetUploadExactReuseAlreadyPublicMixed(t *testing.T) {
	for _, revoke := range []bool{false, true} {
		t.Run(fmt.Sprintf("prior-public-revoked=%t", revoke), func(t *testing.T) {
			f := newExactReuseFixture(t)
			owner := f.localActor("reuse-mixed")
			a, b := f.reuseTrail(owner, true), f.reuseTrail(owner, false)
			token := f.token(owner)
			first := uploadedAsset(t, f.reusePost(token, reuseTestName, map[string]string{
				"uploadKey": uploadTestKey, "trail": a.Id,
			}))
			id := first["id"].(string)
			f.reuseFieldUpdate(id, dbx.Params{"lat": 47, "lon": 8, "taken_at": "2020-01-02 03:04:05.000Z"})
			path := reuseRecordPath("assets", id)
			publicBefore := f.reuseRead(path, "")
			if revoke {
				a.Set("public", false)
				if err := f.app.SaveNoValidate(a); err != nil {
					t.Fatal(err)
				}
				f.reuseGET(path, "", 404)
			}
			got := uploadedAsset(t, f.reusePost(token, "different_name.png", map[string]string{
				"uploadKey": uploadTestOtherKey, "trail": b.Id, "reuseExactPhoto": "true",
			}))
			newID := got["id"].(string)
			privateLink := f.reuseLink("trail_assets", "trail", b.Id, newID)
			f.reuseGET(reuseRecordPath("trails", b.Id), "", 404)
			f.reuseGET(reuseRecordPath("trail_assets", privateLink.Id), "", 404)
			if revoke {
				if newID == id {
					t.Fatal("remembered public visibility crossed independent private roots")
				}
				f.reuseGET(reuseRecordPath("assets", newID), "", 404)
				f.counts(2, 2, 0, 0, 2, 2)
			} else {
				if newID != id || !reflect.DeepEqual(f.reuseRead(path, ""), publicBefore) {
					t.Fatalf("adding a private target changed the already-public asset: %v", got)
				}
				reverse := f.reuseRead(path+"?expand=trail_assets_via_asset", "")
				if strings.Contains(fmt.Sprint(reverse["expand"]), privateLink.Id) {
					t.Fatalf("private link disclosed via expand: %v", reverse)
				}
				f.counts(1, 2, 0, 0, 2, 1)
			}
		})
	}
}

func TestAssetUploadExactReuseWithinTrailBoundary(t *testing.T) {
	f := newExactReuseFixture(t)
	owner, reader := f.localActor("reuse-root"), f.localActor("reuse-root-reader")
	trail := f.reuseTrail(owner, false)
	point := f.save("waypoints", map[string]any{"trail": trail.Id, "author": owner.Id})
	const meta = `{"caption":"Private","data":{"a":1,"b":[2,3]}}`
	token, readerToken := f.token(owner), f.token(reader)
	start := map[string]string{"uploadKey": uploadTestKey, "trail": trail.Id, "metadata": meta}
	first := uploadedAsset(t, f.reusePost(token, reuseTestName, start))
	id := first["id"].(string)
	newFields := map[string]string{"uploadKey": uploadTestOtherKey, "trail": trail.Id, "waypoint": point.Id,
		"reuseExactPhoto": "true", "metadata": `{"data":{"b":[2,3],"a":1.0},"caption":"Private"}`}
	got := uploadedAsset(t, f.reusePost(token, "alternate.png", newFields))
	if !reflect.DeepEqual(first, got) {
		t.Fatalf("the different original name and implied trail changed the reused asset: %v", got)
	}
	link := f.reuseLink("waypoint_assets", "waypoint", point.Id, id)
	var fileHash, linkIDs string
	if err := f.app.DB().Select("file_hash", "link_ids").From("_asset_upload_receipts").
		Where(dbx.HashExp{"key_hash": fmt.Sprintf("%x", sha256.Sum256([]byte(uploadTestOtherKey)))}).Row(&fileHash, &linkIDs); err != nil ||
		fileHash != fmt.Sprintf("%x", sha256.Sum256([]byte(first["file"].(string)))) || linkIDs != fmt.Sprintf(`[%q]`, link.Id) {
		t.Fatalf("receipt did not bind to selected filename and actual link: hash=%q links=%q err=%v", fileHash, linkIDs, err)
	}
	f.counts(1, 1, 1, 0, 2, 1)
	rootLink := f.reuseLink("trail_assets", "trail", trail.Id, id)
	assetPath := reuseRecordPath("assets", id)
	paths := []string{assetPath, reuseRecordPath("trail_assets", rootLink.Id), reuseRecordPath("waypoint_assets", link.Id)}
	share := f.save("trail_share", map[string]any{"trail": trail.Id, "actor": reader.Id, "permission": "view"})
	for _, path := range paths {
		f.reuseGET(path, readerToken, 200)
	}
	if err := f.app.Delete(share); err != nil {
		t.Fatal(err)
	}
	for _, path := range paths {
		f.reuseGET(path, readerToken, 404)
	}
	f.reuseDelete(token, id, "?waypoint="+point.Id)
	requireUploadConflict(t, f.reusePost(token, "alternate.png", newFields))
	f.save("waypoint_assets", map[string]any{"asset": id, "waypoint": point.Id})
	requireUploadConflict(t, f.reusePost(token, "alternate.png", newFields))
	if replay := uploadedAsset(t, f.reusePost(token, reuseTestName, start)); replay["id"] != id {
		t.Fatalf("targeted delete disturbed the source receipt: %v", replay)
	}
	f.assertStoredPNG(first)
	f.counts(1, 1, 1, 0, 2, 1)
}

func TestAssetUploadExactReuseAccessNeedsEveryTarget(t *testing.T) {
	for _, denied := range []string{"", "summit_logs", "summit_log_assets"} {
		t.Run("modified-rule="+denied, func(t *testing.T) {
			f := newExactReuseFixture(t)
			owner := f.localActor("reuse-targets")
			a, b := f.reuseTrail(owner, true), f.reuseTrail(owner, true)
			point := f.save("waypoints", map[string]any{"trail": b.Id, "author": owner.Id})
			entry := f.save("summit_logs", map[string]any{"trail": b.Id, "author": owner.Id})
			token := f.token(owner)
			first := uploadedAsset(t, f.reusePost(token, reuseTestName, map[string]string{
				"uploadKey": uploadTestKey, "trail": a.Id,
			}))
			if denied != "" {
				f.reuseChangeRule(denied, func(c *core.Collection) {
					rule := `@request.auth.id != "" && (` + *c.ViewRule + `)`
					c.ViewRule = &rule
				})
			}
			f.reuseGET(reuseRecordPath("waypoints", point.Id), "", 200)
			entryPath := reuseRecordPath("summit_logs", entry.Id)
			if denied == "summit_logs" {
				f.reuseGET(entryPath, "", 404)
				f.reuseGET(entryPath, token, 200)
			} else {
				f.reuseGET(entryPath, "", 200)
			}
			fields := map[string]string{"uploadKey": uploadTestOtherKey, "waypoint": point.Id, "summit_log": entry.Id, "reuseExactPhoto": "true"}
			got := uploadedAsset(t, f.reusePost(token, reuseTestName, fields))
			id := got["id"].(string)
			if (id == first["id"]) != (denied == "") {
				t.Fatalf("reuse did not account for both target/link rules, got %v", got)
			}
			f.reuseLink("waypoint_assets", "waypoint", point.Id, id)
			link := f.reuseLink("summit_log_assets", "summit_log", entry.Id, id)
			if denied == "summit_log_assets" {
				f.reuseGET(reuseRecordPath("summit_log_assets", link.Id), "", 404)
				f.reuseGET(reuseRecordPath("summit_log_assets", link.Id), token, 200)
			} else {
				f.reuseGET(reuseRecordPath("summit_log_assets", link.Id), "", 200)
			}
			if uploadedAsset(t, f.reusePost(token, reuseTestName, fields))["id"] != id {
				t.Fatal("multi-link result did not replay")
			}
			wantAssets := 1
			if denied != "" {
				wantAssets = 2
			}
			f.counts(wantAssets, 1, 1, 1, 2, wantAssets)
		})
	}
}

func TestAssetUploadExactReuseNonpublicNeedsSharedBoundary(t *testing.T) {
	for _, outsideLink := range []bool{false, true} {
		t.Run(fmt.Sprintf("outside-link=%t", outsideLink), func(t *testing.T) {
			f := newExactReuseFixture(t)
			owner, entryAuthor := f.localActor("reuse-boundary"), f.localActor("reuse-entry-author")
			a := f.reuseTrail(owner, false)
			entry := f.save("summit_logs", map[string]any{"trail": a.Id, "author": entryAuthor.Id})
			point := f.save("waypoints", map[string]any{"trail": a.Id, "author": owner.Id})
			token := f.token(owner)
			first := uploadedAsset(t, f.reusePost(token, reuseTestName, map[string]string{"uploadKey": uploadTestKey, "trail": a.Id}))
			id := first["id"].(string)
			links := 1
			fields := map[string]string{"uploadKey": uploadTestOtherKey, "summit_log": entry.Id, "reuseExactPhoto": "true"}
			if outsideLink {
				b := f.reuseTrail(owner, false)
				f.save("trail_assets", map[string]any{"trail": b.Id, "asset": id})
				links++
				delete(fields, "summit_log")
				fields["waypoint"] = point.Id
			}
			entryToken := f.token(entryAuthor)
			f.reuseGET(reuseRecordPath("summit_logs", entry.Id), entryToken, 200)
			f.reuseGET(reuseRecordPath("assets", id), entryToken, 404)
			got := uploadedAsset(t, f.reusePost(token, reuseTestName, fields))
			if got["id"] == id {
				t.Fatalf("nonpublic attachments are not proven equivalent: outside-link=%t", outsideLink)
			}
			f.reuseGET(reuseRecordPath("assets", id), entryToken, 404)
			if outsideLink {
				f.counts(2, links, 1, 0, 2, 2)
			} else {
				f.counts(2, links, 0, 1, 2, 2)
			}
		})
	}
}

func TestAssetUploadExactReuseExclusions(t *testing.T) {
	for _, name := range []string{"hash", "owner", "user-json", "missing-user-json", "noncopy", "unavailable", "fileless", "provider", "external-id",
		"generated", "stored-preview-name", "hidden-renderer-proof", "copy-lineage", "handover", "remote-metadata", "malformed-hidden", "malformed-public"} {
		t.Run(name, func(t *testing.T) {
			f := newExactReuseFixture(t)
			owner, other := f.localActor("reuse-excludes"), f.localActor("reuse-elsewhere")
			a, b := f.reuseTrail(owner, true), f.reuseTrail(owner, true)
			token := f.token(owner)
			const userJSON = `{"gps":{"lat":47,"lon":8}}`
			first := uploadedAsset(t, f.reusePost(token, reuseTestName, map[string]string{"uploadKey": uploadTestKey, "trail": a.Id, "metadata": userJSON}))
			id := first["id"].(string)
			fields := map[string]string{"uploadKey": uploadTestOtherKey, "trail": b.Id, "metadata": userJSON, "reuseExactPhoto": "true"}
			png := f.png
			legacy := fmt.Sprintf(`"source_collection":"trails","source_record":%q,"source_file":"legacy.png","source_external_provider":"hint"`, a.Id)
			set := dbx.Params{"source_metadata": "{" + legacy + "}"}
			switch name {
			case "hash":
				png = append(bytes.Clone(png), 'x')
				// An ordinary owner metadata edit cannot replace the authoritative hash.
				edit := httptest.NewRequest(http.MethodPatch, reuseRecordPath("assets", id),
					strings.NewReader(fmt.Sprintf(`{"metadata":{"gps":{"lat":47,"lon":8},"content_hash":%q}}`, fmt.Sprintf("%x", sha256.Sum256(png)))))
				edit.Header.Set("Content-Type", "application/json")
				edit.Header.Set("Authorization", token)
				requireUploadStatus(t, f.serve(edit), 200)
			case "owner":
				set["author"] = other.Id
			case "user-json":
				fields["metadata"] = `{"gps":{"lat":47,"lon":9}}`
			case "missing-user-json":
				delete(fields, "metadata")
			case "noncopy":
				set["storage_mode"] = "link_private"
			case "unavailable":
				set["remote_status"] = "inaccessible"
			case "fileless":
				set["file"] = ""
			case "provider":
				set["external_provider"] = "fixture"
			case "external-id":
				set["external_id"] = "fixture-id"
			case "stored-preview-name":
				set["file"] = "wanderer_route_preview_abcdefghij.png"
			case "hidden-renderer-proof":
				proof := fmt.Sprintf("%s/%s/%s", first["collectionId"], id, first["file"])
				set["source_metadata"] = fmt.Sprintf(`{%q:%q}`, util.AssetRoutePreviewProofKey, proof)
			case "generated", "remote-metadata":
				addition := map[string]any{"kind": "route-preview"}
				key := "generated"
				if name == "remote-metadata" {
					key, addition = "remote", map[string]any{"filename": "remote.png"}
				}
				public := first["metadata"].(map[string]any)
				public[key] = addition
				raw, err := json.Marshal(public)
				if err != nil {
					t.Fatal(err)
				}
				set["metadata"] = string(raw)
			case "copy-lineage":
				set["source_metadata"] = "{" + legacy + `,"copied_from":"source000000001"}`
			case "handover":
				set["source_metadata"] = "{" + legacy + `,"source_handover_internal":true}`
			case "malformed-hidden":
				set["source_metadata"] = `["not an object"]`
			case "malformed-public":
				set["metadata"] = `not JSON`
			}
			f.reuseFieldUpdate(id, set)
			post := f.serve(f.request(token, reuseTestName, png, fields, nil))
			if got := uploadedAsset(t, post); got["id"] == id {
				t.Fatalf("reused an ineligible %s candidate: %v", name, got)
			}
			f.reuseLink("trail_assets", "trail", a.Id, id)
			f.assertStoredPNG(first)
			f.counts(2, 2, 0, 0, 2, 2)
		})
	}
}

func TestAssetUploadExactReuseSkipsExistingTargetLinks(t *testing.T) {
	for _, childOverlap := range []bool{false, true} {
		t.Run(fmt.Sprintf("child-overlap=%t", childOverlap), func(t *testing.T) {
			f := newExactReuseFixture(t)
			owner := f.localActor("reuse-overlap")
			trail := f.reuseTrail(owner, false)
			token := f.token(owner)
			source := map[string]string{"uploadKey": uploadTestKey, "trail": trail.Id}
			request := map[string]string{"uploadKey": uploadTestOtherKey, "trail": trail.Id, "reuseExactPhoto": "true"}
			unlink := "?trail=" + trail.Id
			if childOverlap {
				point := f.save("waypoints", map[string]any{"trail": trail.Id, "author": owner.Id})
				entry := f.save("summit_logs", map[string]any{"trail": trail.Id, "author": owner.Id})
				source["waypoint"], request["waypoint"], request["summit_log"] = point.Id, point.Id, entry.Id
				unlink = "?waypoint=" + point.Id + "&summit_log=" + entry.Id
			}
			first := uploadedAsset(t, f.reusePost(token, reuseTestName, source))
			second := uploadedAsset(t, f.reusePost(token, reuseTestName, request))
			if first["id"] == second["id"] {
				t.Fatal("new key borrowed an overlapping existing target link")
			}
			if uploadedAsset(t, f.reusePost(token, reuseTestName, source))["id"] != first["id"] ||
				uploadedAsset(t, f.reusePost(token, reuseTestName, request))["id"] != second["id"] {
				t.Fatal("distinct links did not replay independently")
			}
			if childOverlap {
				f.counts(2, 0, 2, 1, 2, 2)
			} else {
				f.counts(2, 2, 0, 0, 2, 2)
			}
			f.reuseDelete(token, second["id"].(string), unlink)
			requireUploadConflict(t, f.reusePost(token, reuseTestName, request))
			f.assertStoredPNG(first)
			if uploadedAsset(t, f.reusePost(token, reuseTestName, source))["id"] != first["id"] {
				t.Fatal("cancelling the new result disturbed the original link")
			}
		})
	}
}

func TestAssetUploadExactReuseReceiptFlagFlip(t *testing.T) {
	f := newExactReuseFixture(t)
	owner := f.localActor("reuse-flips")
	original, other := f.reuseTrail(owner, false), f.reuseTrail(owner, false)
	point := f.save("waypoints", map[string]any{"trail": original.Id, "author": owner.Id})
	token := f.token(owner)
	fields := map[string]string{"uploadKey": uploadTestKey, "trail": original.Id, "metadata": `{"caption":"Ridge"}`}
	first := uploadedAsset(t, f.reusePost(token, reuseTestName, fields))
	fields["reuseExactPhoto"] = "true"
	if got := uploadedAsset(t, f.reusePost(token, reuseTestName, fields)); !reflect.DeepEqual(got, first) {
		t.Fatal("opt-in upgrade of old receipt was not a replay")
	}
	fields["uploadKey"], fields["waypoint"] = uploadTestOtherKey, point.Id
	if got := uploadedAsset(t, f.reusePost(token, "incoming.png", fields)); !reflect.DeepEqual(got, first) {
		t.Fatalf("new key did not reuse: %v", got)
	}
	f.counts(1, 1, 1, 0, 2, 1)
	for _, flag := range []string{"false", ""} {
		if flag == "" {
			delete(fields, "reuseExactPhoto")
		} else {
			fields["reuseExactPhoto"] = flag
		}
		if got := uploadedAsset(t, f.reusePost(token, "incoming.png", fields)); !reflect.DeepEqual(got, first) {
			t.Fatalf("flag=%q did not replay reused receipt: %v", flag, got)
		}
	}
	requireUploadConflict(t, f.reusePost(token, reuseTestName, fields)) // stored name is not this occurrence's bound input name
	requireUploadConflict(t, f.serve(f.request(token, "incoming.png", append(bytes.Clone(f.png), 'x'), fields, nil)))
	different := maps.Clone(fields)
	different["metadata"] = `{"caption":"Another"}`
	requireUploadConflict(t, f.reusePost(token, "incoming.png", different))
	different = maps.Clone(fields)
	delete(different, "waypoint")
	different["trail"] = other.Id
	requireUploadConflict(t, f.reusePost(token, "incoming.png", different))
	f.counts(1, 1, 1, 0, 2, 1)

	// Same target, sanitized inputs and original name; only the occurrence
	// key and the flag differ. The stored hashes must not depend on the flag.
	for i, flag := range []string{"false", ""} {
		next := maps.Clone(fields)
		next["uploadKey"] = fmt.Sprintf("%032x", i+1)
		if flag != "" {
			next["reuseExactPhoto"] = flag
		}
		got := uploadedAsset(t, f.reusePost(token, "incoming.png", next))
		if got["id"] == first["id"] || strings.Contains(fmt.Sprint(got["metadata"]), "reuseExactPhoto") {
			t.Fatalf("opt-out did not allocate normally: %v", got)
		}
	}
	var distinct int
	if err := f.app.DB().NewQuery(`SELECT COUNT(DISTINCT target_hash || payload_hash) FROM _asset_upload_receipts
		WHERE key_hash != {:old}`).Bind(dbx.Params{"old": fmt.Sprintf("%x", sha256.Sum256([]byte(uploadTestKey)))}).Row(&distinct); err != nil || distinct != 1 {
		t.Fatalf("flag altered receipt hashes: distinct=%d err=%v", distinct, err)
	}
	f.counts(3, 1, 3, 0, 4, 3)
	f.reuseDelete(token, first["id"].(string), "")
	requireUploadConflict(t, f.reusePost(token, "incoming.png", fields))
	f.countRows(2, 0, 2, 0, 4)
}

func TestAssetUploadExactReusePermissionAndForm(t *testing.T) {
	t.Run("multipart", func(t *testing.T) {
		f := newExactReuseFixture(t)
		owner := f.localActor("reuse-input")
		trail := f.reuseTrail(owner, false)
		token := f.token(owner)
		valid := map[string]string{"uploadKey": uploadTestKey, "trail": trail.Id, "reuseExactPhoto": "true"}
		for _, bad := range []string{"", "TRUE", "1", " true", "false ", "null"} {
			fields := maps.Clone(valid)
			fields["reuseExactPhoto"] = bad
			requireUploadStatus(t, f.reusePost(token, reuseTestName, fields), 400)
		}
		for _, extra := range []func(*multipart.Writer) error{
			func(form *multipart.Writer) error { return form.WriteField("reuseExactPhoto", "true") },
			func(form *multipart.Writer) error { return form.WriteField("reuseExactPhoto", "false") },
			func(form *multipart.Writer) error {
				part, err := form.CreateFormFile("reuseExactPhoto", "flag.txt")
				if err != nil {
					return err
				}
				_, err = part.Write([]byte("true"))
				return err
			},
			func(form *multipart.Writer) error { return form.WriteField("lat", "47") },
			func(form *multipart.Writer) error { return form.WriteField("lon", "8") },
			func(form *multipart.Writer) error { return form.WriteField("taken_at", "2020-01-02") },
		} {
			requireUploadStatus(t, f.serve(f.request(token, reuseTestName, f.png, valid, extra)), 400)
		}
		noKey := maps.Clone(valid)
		delete(noKey, "uploadKey")
		requireUploadStatus(t, f.reusePost(token, reuseTestName, noKey), 400)
		requireUploadStatus(t, f.serve(f.request(token, reuseTestName, nil, valid, nil)), 400)
		requireUploadStatus(t, f.serve(f.request(token, "", f.png, valid, nil)), 400)
		f.counts(0, 0, 0, 0, 0, 0)
		for _, name := range []string{"assets", "trail_assets"} {
			f.reuseChangeRule(name, func(c *core.Collection) {
				rule := `(` + *c.CreateRule + `) && @request.body.reuseExactPhoto:isset = false`
				c.CreateRule = &rule
			})
		}
		requireUploadStatus(t, f.reusePost(token, reuseTestName, valid), 200)
	})

	t.Run("current-view", func(t *testing.T) {
		f := newExactReuseFixture(t)
		owner := f.localActor("reuse-hidden")
		a, b := f.reuseTrail(owner, true), f.reuseTrail(owner, true)
		token := f.token(owner)
		first := uploadedAsset(t, f.reusePost(token, reuseTestName, map[string]string{"uploadKey": uploadTestKey, "trail": a.Id}))
		f.reuseChangeRule("assets", func(c *core.Collection) {
			rule := fmt.Sprintf("(%s) && (id != %q || @request.auth.id = \"\")", *c.ViewRule, first["id"])
			c.ViewRule = &rule
		})
		path := reuseRecordPath("assets", first["id"].(string))
		f.reuseGET(path, "", 200)
		f.reuseGET(path, token, 404)
		got := uploadedAsset(t, f.reusePost(token, reuseTestName, map[string]string{
			"uploadKey": uploadTestOtherKey, "trail": b.Id, "reuseExactPhoto": "true",
		}))
		if got["id"] == first["id"] {
			t.Fatal("anonymous availability did not imply uploader view authorization")
		}
		f.counts(2, 2, 0, 0, 2, 2)
	})

	t.Run("selected-link-create-rule", func(t *testing.T) {
		f := newExactReuseFixture(t)
		owner := f.localActor("reuse-create")
		a, b := f.reuseTrail(owner, true), f.reuseTrail(owner, true)
		token := f.token(owner)
		first := uploadedAsset(t, f.reusePost(token, reuseTestName, map[string]string{"uploadKey": uploadTestKey, "trail": a.Id}))
		fields := map[string]string{"uploadKey": uploadTestOtherKey, "trail": b.Id, "reuseExactPhoto": "true"}
		var original string
		f.reuseChangeRule("trail_assets", func(c *core.Collection) {
			original = *c.CreateRule
			rule := fmt.Sprintf("(%s) && asset != %q", original, first["id"])
			c.CreateRule = &rule
		})
		requireUploadStatus(t, f.reusePost(token, reuseTestName, fields), 400)
		f.counts(1, 1, 0, 0, 1, 1)
		f.reuseChangeRule("trail_assets", func(c *core.Collection) {
			rule := fmt.Sprintf("(%s) && asset = %q", original, first["id"])
			c.CreateRule = &rule
		})
		if got := uploadedAsset(t, f.reusePost(token, reuseTestName, fields)); got["id"] != first["id"] {
			t.Fatalf("current create rule was not checked with the reused asset ID: %v", got)
		}
		f.counts(1, 2, 0, 0, 2, 1)
	})
}

func TestAssetUploadExactReuseRollback(t *testing.T) {
	f := newExactReuseFixture(t)
	owner := f.localActor("reuse-rollback")
	a := f.reuseTrail(owner, false)
	point := f.save("waypoints", map[string]any{"trail": a.Id, "author": owner.Id})
	entry := f.save("summit_logs", map[string]any{"trail": a.Id, "author": owner.Id})
	token := f.token(owner)
	first := uploadedAsset(t, f.reusePost(token, reuseTestName, map[string]string{"uploadKey": uploadTestKey, "trail": a.Id}))
	id := first["id"].(string)
	noSave := func(_ *core.RecordEvent) error {
		return fmt.Errorf("reuse must not save a draft or existing asset")
	}
	f.app.OnRecordCreate("assets").BindFunc(noSave)
	f.app.OnRecordUpdate("assets").BindFunc(noSave)
	fields := map[string]string{"uploadKey": uploadTestOtherKey, "waypoint": point.Id, "summit_log": entry.Id, "reuseExactPhoto": "true"}
	var seen int
	f.app.OnRecordCreate("summit_log_assets").BindFunc(func(e *core.RecordEvent) error {
		seen++
		if e.Record.GetString("asset") != id {
			t.Error("late failure did not exercise the selected original")
		}
		if _, err := e.App.FindFirstRecordByFilter("waypoint_assets", "asset={:id} && waypoint={:point}", dbx.Params{"id": id, "point": point.Id}); err != nil {
			t.Errorf("expected the first fresh link before the failing write: %v", err)
		}
		return e.Next()
	})
	for _, table := range []string{"summit_log_assets", "_asset_upload_receipts"} {
		if _, err := f.app.DB().NewQuery("CREATE TRIGGER fail_reuse BEFORE INSERT ON " + table +
			" BEGIN SELECT RAISE(ABORT, 'forced late reuse error'); END").Execute(); err != nil {
			t.Fatal(err)
		}
		requireUploadStatus(t, f.reusePost(token, "staged.png", fields), 500)
		f.counts(1, 1, 0, 0, 1, 1)
		f.assertStoredPNG(first)
		f.reuseLink("trail_assets", "trail", a.Id, id)
		if _, err := f.app.DB().NewQuery("DROP TRIGGER fail_reuse").Execute(); err != nil {
			t.Fatal(err)
		}
	}
	if seen != 2 {
		t.Fatalf("expected 2 failures after reuse selection and first link, got %d", seen)
	}
	if got := uploadedAsset(t, f.reusePost(token, "staged.png", fields)); !reflect.DeepEqual(got, first) {
		t.Fatalf("retry of rolled-back reuse did not keep the existing asset: %v", got)
	}
	f.counts(1, 1, 1, 1, 2, 1)
}

func TestAssetUploadExactReuseInspectsOnlyCandidatePrefix(t *testing.T) {
	const budget, cohortSize = 32, 35
	candidateID := func(n int) string { return fmt.Sprintf("c%014d", n) }
	for _, tc := range []struct {
		name          string
		firstEligible int
		wantReuse     bool
	}{
		{"last-in-prefix", 32, true},
		{"only-beyond-prefix", 33, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			f := newExactReuseFixture(t)
			owner := f.localActor("reuse-prefix")
			a, b := f.reuseTrail(owner, true), f.reuseTrail(owner, true)
			token := f.token(owner)
			seeded := make(map[string]bool, cohortSize)
			// Insert in reverse ID order. Lower IDs already attached to B
			// cost a real compatibility/overlap check but cannot be reused there.
			for n := cohortSize; n >= 1; n-- {
				file, err := filesystem.NewFileFromBytes(f.png, reuseTestName)
				if err != nil {
					t.Fatal(err)
				}
				id := candidateID(n)
				photo := f.save("assets", map[string]any{"id": id, "author": owner.Id, "type": "photo",
					"storage_mode": "copy", "remote_status": "available", "file": file})
				if photo.Id != id {
					t.Fatalf("fixture did not retain fixed ID: got %q want %q", photo.Id, id)
				}
				target := b
				if n >= tc.firstEligible {
					target = a
				}
				f.save("trail_assets", map[string]any{"asset": id, "trail": target.Id})
				seeded[id] = true
			}
			var inspected []string
			rr := func() *httptest.ResponseRecorder {
				database := f.app.NonconcurrentDB().(*dbx.DB)
				old := database.QueryLogFunc
				defer func() { database.QueryLogFunc = old }()
				database.QueryLogFunc = func(_ context.Context, _ time.Duration, query string, _ *sql.Rows, _ error) {
					rest, ok := strings.CutPrefix(query, "SELECT `assets`.* FROM `assets` WHERE `assets`.`id`=")
					if ok {
						quoted, _, _ := strings.Cut(rest, " LIMIT ")
						if id := strings.Trim(quoted, "'"); seeded[id] {
							inspected = append(inspected, id)
						}
					}
				}
				return f.reusePost(token, reuseTestName, map[string]string{
					"uploadKey": uploadTestKey, "trail": b.Id, "reuseExactPhoto": "true",
				})
			}()
			got := uploadedAsset(t, rr)
			wantInspected := make([]string, budget)
			for i := range wantInspected {
				wantInspected[i] = candidateID(i + 1)
			}
			if !reflect.DeepEqual(inspected, wantInspected) {
				t.Errorf("writer inspected %d candidates: %v; want the first %d in ID order", len(inspected), inspected, budget)
			}
			wantAssets := cohortSize
			if tc.wantReuse {
				if got["id"] != candidateID(tc.firstEligible) {
					t.Fatalf("expected the lowest eligible candidate inside the budget; got %v", got)
				}
			} else {
				if seeded[got["id"].(string)] {
					t.Fatalf("expected ordinary allocation when the budget has no eligible candidate; got %v", got)
				}
				wantAssets++
			}
			f.assertStoredPNG(got)
			f.counts(wantAssets, cohortSize+1, 0, 0, 1, wantAssets)
		})
	}
}

func TestAssetUploadExactReuseConcurrentDifferentKeys(t *testing.T) {
	f := newExactReuseFixture(t)
	owner := f.localActor("reuse-local-concurrent")
	root := f.reuseTrail(owner, false)
	point := f.save("waypoints", map[string]any{"trail": root.Id, "author": owner.Id})
	token := f.token(owner)
	requests := []*http.Request{
		f.request(token, reuseTestName, f.png, map[string]string{
			"trail": root.Id, "uploadKey": uploadTestKey, "reuseExactPhoto": "true",
		}, nil),
		f.request(token, "different_name.png", f.png, map[string]string{
			"waypoint": point.Id, "uploadKey": uploadTestOtherKey, "reuseExactPhoto": "true",
		}, nil),
	}
	var uploads sync.WaitGroup
	t.Cleanup(uploads.Wait)
	start, release := makeUploadGate(t)
	ready := make(chan struct{}, len(requests))
	replies := make(chan *httptest.ResponseRecorder, len(requests))
	for _, req := range requests {
		uploads.Go(func() {
			ready <- struct{}{}
			<-start
			replies <- f.serve(req)
		})
	}
	for range requests {
		awaitAssetUpload(t, ready)
	}
	release()
	one := uploadedAsset(t, awaitAssetUpload(t, replies))
	two := uploadedAsset(t, awaitAssetUpload(t, replies))
	if two["id"] != one["id"] || two["file"] != one["file"] {
		t.Fatalf("distinct keys on the same root did not share the winning original: %v / %v", one, two)
	}
	id := one["id"].(string)
	a := f.reuseLink("trail_assets", "trail", root.Id, id)
	b := f.reuseLink("waypoint_assets", "waypoint", point.Id, id)
	f.assertReuseReceipt(owner.Id, uploadTestKey, one, a.Id)
	f.assertReuseReceipt(owner.Id, uploadTestOtherKey, one, b.Id)
	f.counts(1, 1, 1, 0, 2, 1)
	f.assertStoredPNG(one)
}

func TestAssetUploadExactReuseUsesIndex(t *testing.T) {
	for _, statistics := range []bool{false, true} {
		t.Run(fmt.Sprintf("analyzed=%t", statistics), func(t *testing.T) {
			f := newExactReuseFixture(t)
			owner, other := f.localActor("reuse-index"), f.localActor("reuse-noise")
			a := f.reuseTrail(owner, false)
			point := f.save("waypoints", map[string]any{"trail": a.Id, "author": owner.Id})
			token := f.token(owner)
			first := uploadedAsset(t, f.reusePost(token, reuseTestName, map[string]string{"uploadKey": uploadTestKey, "trail": a.Id}))
			const seed = `WITH RECURSIVE photos(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM photos WHERE n < 50000)
				INSERT INTO assets (id, author, type, storage_mode, remote_status, file, metadata)
				SELECT printf('s%014d', n), CASE WHEN n % 3 = 0 THEN {:other} ELSE {:actor} END,
					'photo','copy','available','noise_abcdefghij.png',
					CASE WHEN n = 1 THEN 'invalid' ELSE json_object('content_hash', CASE
						WHEN n IN (2, 3) THEN {:hash} ELSE printf('%064x', n) END) END
				FROM photos`
			if _, err := f.app.DB().NewQuery(seed).Bind(dbx.Params{
				"actor": owner.Id, "other": other.Id, "hash": fmt.Sprintf("%x", sha256.Sum256(f.png)),
			}).Execute(); err != nil {
				t.Fatal(err)
			}
			if statistics {
				if _, err := f.app.NonconcurrentDB().NewQuery("ANALYZE").Execute(); err != nil {
					t.Fatal(err)
				}
			}
			req := f.request(token, reuseTestName, f.png, map[string]string{
				"uploadKey": uploadTestOtherKey, "waypoint": point.Id, "reuseExactPhoto": "true",
			}, nil)
			var captured []string
			rr := func() *httptest.ResponseRecorder {
				database := f.app.NonconcurrentDB().(*dbx.DB)
				old := database.QueryLogFunc
				defer func() { database.QueryLogFunc = old }()
				database.QueryLogFunc = func(_ context.Context, _ time.Duration, query string, _ *sql.Rows, err error) {
					if strings.HasPrefix(query, "SELECT ") && strings.Contains(query, "json_extract(metadata, '$.content_hash')") {
						captured = append(captured, query)
					}
					if err != nil && err != sql.ErrNoRows {
						t.Logf("writer query error: %v; SQL: %s", err, query)
					}
				}
				return f.serve(req)
			}()
			if got := uploadedAsset(t, rr); got["id"] != first["id"] || len(captured) != 1 {
				t.Fatalf("actual reuse query was not captured or matched the wrong asset: %v, SQL=%v", got, captured)
			}
			var plan []struct{ Detail string }
			if err := f.app.NonconcurrentDB().NewQuery("EXPLAIN QUERY PLAN " + captured[0]).All(&plan); err != nil {
				t.Fatal(err)
			}
			t.Logf("actual writer SQL: %s", captured[0])
			for _, row := range plan {
				t.Log(row.Detail)
			}
			found := false
			for _, row := range plan {
				if strings.Contains(row.Detail, "SCAN assets") {
					t.Fatalf("writer scanned the asset library: %v", plan)
				}
				found = found || strings.Contains(row.Detail, "idx_assets_author_type_content_hash (author=? AND type=? AND <expr>=?)")
			}
			if !found {
				t.Fatalf("writer did not constrain author/type/hash through the expression index: %v", plan)
			}
		})
	}
}
