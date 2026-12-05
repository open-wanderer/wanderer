package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"maps"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/dbutils"
	"pocketbase/hooks"
	"pocketbase/routes"
	"pocketbase/util"
)

const uploadTestKey = "0123456789abcdef0123456789abcdef"
const uploadTestOtherKey = "fedcba9876543210fedcba9876543210"

type assetUploadFixture struct {
	*recordHooksFixture
	mux http.Handler
	png []byte
}

func newAssetUploadFixture(t *testing.T) *assetUploadFixture {
	t.Helper()
	return newAssetUploadFixtureOn(t, newRealSchemaApp(t))
}

func newAssetUploadFixtureOn(t *testing.T, app *core.BaseApp) *assetUploadFixture {
	t.Helper()
	f := &recordHooksFixture{t: t, app: app}
	f.app.OnRecordCreateRequest("assets").BindFunc(hooks.PreserveAssetSourceMetadata())
	f.app.OnRecordCreate("assets").BindFunc(hooks.StoreAssetSourceMetadata())
	f.app.OnRecordCreate("assets").BindFunc(hooks.HashAssetPhotoOnWrite())
	f.app.OnRecordCreate("waypoint_assets").BindFunc(hooks.WithWaypointAssetLinkTransaction)
	f.app.OnRecordDelete("activitypub_actors").BindFunc(hooks.HandOverContributedAssetsOnActorDelete())
	r, err := apis.NewRouter(f.app)
	if err != nil {
		t.Fatal(err)
	}
	routes.RegisterAssetUpload(r)
	r.DELETE("/assets/{id}", routes.AssetDelete)
	mux, err := r.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	return &assetUploadFixture{recordHooksFixture: f, mux: mux, png: assetUploadTestPNG(t)}
}

func assetUploadTestPNG(t *testing.T) []byte {
	t.Helper()
	png, err := base64.StdEncoding.DecodeString("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=")
	if err != nil {
		t.Fatal(err)
	}
	return png
}

func (f *assetUploadFixture) token(actor *core.Record) string {
	f.t.Helper()
	user, err := f.app.FindRecordById("users", actor.GetString("user"))
	if err != nil {
		f.t.Fatal(err)
	}
	token, err := user.NewAuthToken()
	if err != nil {
		f.t.Fatal(err)
	}
	return token
}

func (f *assetUploadFixture) request(token, filename string, file []byte, fields map[string]string, extra func(*multipart.Writer) error) *http.Request {
	f.t.Helper()
	var body bytes.Buffer
	form := multipart.NewWriter(&body)
	for key, value := range fields {
		if err := form.WriteField(key, value); err != nil {
			f.t.Fatal(err)
		}
	}
	if filename != "" {
		part, err := form.CreateFormFile("file", filename)
		if err != nil {
			f.t.Fatal(err)
		}
		if _, err := part.Write(file); err != nil {
			f.t.Fatal(err)
		}
	}
	if extra != nil {
		if err := extra(form); err != nil {
			f.t.Fatal(err)
		}
	}
	if err := form.Close(); err != nil {
		f.t.Fatal(err)
	}
	req := httptest.NewRequest(http.MethodPost, "/assets/upload", &body)
	req.Header.Set("Content-Type", form.FormDataContentType())
	if token != "" {
		req.Header.Set("Authorization", token)
	}
	return req
}

func (f *assetUploadFixture) serve(req *http.Request) *httptest.ResponseRecorder {
	rr := httptest.NewRecorder()
	f.mux.ServeHTTP(rr, req)
	return rr
}

func requireUploadStatus(t *testing.T, rr *httptest.ResponseRecorder, status int) {
	t.Helper()
	if rr.Code != status {
		t.Fatalf("status=%d want %d: %s", rr.Code, status, rr.Body.String())
	}
}

func requireUploadConflict(t *testing.T, rr *httptest.ResponseRecorder) {
	t.Helper()
	requireUploadStatus(t, rr, 409)
	var body map[string]string
	if err := json.Unmarshal(rr.Body.Bytes(), &body); err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(body, map[string]string{
		"code": "upload_key_conflict", "message": "Upload key conflicts with an existing upload",
	}) {
		t.Fatalf("conflict exposed receipt or asset data: %v", body)
	}
}

func uploadedAsset(t *testing.T, rr *httptest.ResponseRecorder) map[string]any {
	t.Helper()
	requireUploadStatus(t, rr, 200)
	var body map[string]any
	if err := json.Unmarshal(rr.Body.Bytes(), &body); err != nil {
		t.Fatal(err)
	}
	return body
}

func (f *assetUploadFixture) countRows(assets, trailLinks, waypointLinks, summitLinks, receipts int) {
	f.t.Helper()
	for table, want := range map[string]int{
		"assets": assets, "trail_assets": trailLinks, "waypoint_assets": waypointLinks,
		"summit_log_assets": summitLinks, "_asset_upload_receipts": receipts,
	} {
		var count int
		if err := f.app.DB().Select("count(*)").From(table).Row(&count); err != nil || count != want {
			f.t.Fatalf("%s count=%d want %d, err=%v", table, count, want, err)
		}
	}
}

func (f *assetUploadFixture) counts(assets, trailLinks, waypointLinks, summitLinks, receipts, files int) {
	f.t.Helper()
	f.countRows(assets, trailLinks, waypointLinks, summitLinks, receipts)
	fsys, err := f.app.NewFilesystem()
	if err != nil {
		f.t.Fatal(err)
	}
	defer fsys.Close()
	objects, err := fsys.List("assetcollect001/")
	if err != nil {
		f.t.Fatal(err)
	}
	var stored []string
	for _, object := range objects {
		if object.Key != "assetcollect001/.photo-migration-committed" {
			stored = append(stored, object.Key)
		}
	}
	if len(stored) != files {
		f.t.Fatalf("stored objects=%v want %d", stored, files)
	}
}

func (f *assetUploadFixture) awaitDeletedFile(key string) {
	f.t.Helper()
	fsys, err := f.app.NewFilesystem()
	if err != nil {
		f.t.Fatal(err)
	}
	defer fsys.Close()
	deadline := time.NewTimer(3 * time.Second)
	defer deadline.Stop()
	tick := time.NewTicker(10 * time.Millisecond)
	defer tick.Stop()
	for {
		exists, err := fsys.Exists(key)
		if err != nil {
			f.t.Fatal(err)
		}
		if !exists {
			return
		}
		select {
		case <-tick.C:
		case <-deadline.C:
			f.t.Fatalf("PocketBase background deletion did not remove the original file %q", key)
		}
	}
}

func (f *assetUploadFixture) assertStoredPNG(asset map[string]any) {
	f.t.Helper()
	fsys, err := f.app.NewFilesystem()
	if err != nil {
		f.t.Fatal(err)
	}
	defer fsys.Close()
	reader, err := fsys.GetReader(asset["collectionId"].(string) + "/" + asset["id"].(string) + "/" + asset["file"].(string))
	if err != nil {
		f.t.Fatal(err)
	}
	defer reader.Close()
	data, err := io.ReadAll(reader)
	if err != nil || !bytes.Equal(data, f.png) {
		f.t.Fatalf("stored upload does not match submitted bytes, err=%v", err)
	}
}

func TestAssetUploadExactReuseIndexUpgrade(t *testing.T) {
	const parent = "1791800006_asset_upload_receipts.go"
	const upgrade = "1791800007_asset_upload_content_hash_index.go"
	const indexName = "idx_assets_author_type_content_hash"

	app := newRealSchemaAppThrough(t, parent)
	f := newAssetUploadFixtureOn(t, app)
	owner := f.localActor("upload-index-upgrade")
	trail := f.save("trails", map[string]any{"name": "Before upgrade", "author": owner.Id})
	token := f.token(owner)
	hash := fmt.Sprintf("%x", sha256.Sum256(f.png))
	upload := func(key, name string) map[string]any {
		t.Helper()
		asset := uploadedAsset(t, f.serve(f.request(token, name, f.png, map[string]string{
			"trail": trail.Id, "uploadKey": key,
		}, nil)))
		if metadata, ok := asset["metadata"].(map[string]any); !ok || metadata["content_hash"] != hash {
			t.Fatalf("upload did not store the expected hash: %v", asset["metadata"])
		}
		return asset
	}
	first := upload(uploadTestKey, "first.png")
	sibling := upload(uploadTestOtherKey, "sibling.png")
	// Bypass record hooks and JSON field normalization to model old malformed data.
	if _, err := app.DB().Insert("assets", dbx.Params{
		"id": "invalidmetadata", "author": owner.Id, "type": "photo",
		"storage_mode": "copy", "remote_status": "available", "metadata": `{"content_hash":`,
	}).Execute(); err != nil {
		t.Fatal(err)
	}
	f.counts(3, 2, 0, 0, 2, 2)

	readAssets := func() *core.Collection {
		t.Helper()
		assets, err := app.FindCollectionByNameOrId("assets")
		if err != nil {
			t.Fatal(err)
		}
		return assets
	}
	rows := func(query string) []dbx.NullStringMap {
		t.Helper()
		var result []dbx.NullStringMap
		if err := app.DB().NewQuery(query).All(&result); err != nil {
			t.Fatalf("%s: %v", query, err)
		}
		return result
	}
	sqliteIndexes := func() map[string]string {
		t.Helper()
		indexes := make(map[string]string)
		for _, row := range rows(`SELECT name, sql FROM sqlite_schema WHERE type = 'index' AND tbl_name = 'assets'`) {
			indexes[row["name"].String] = row["sql"].String
		}
		return indexes
	}
	snapshot := func() map[string][]dbx.NullStringMap {
		t.Helper()
		result := make(map[string][]dbx.NullStringMap)
		for _, query := range []string{
			`SELECT * FROM assets ORDER BY id`,
			`SELECT * FROM trail_assets ORDER BY id`,
			`SELECT * FROM _asset_upload_receipts ORDER BY actor_id, key_hash`,
			`SELECT fields, listRule, viewRule, createRule, updateRule, deleteRule FROM _collections WHERE name = 'assets'`,
		} {
			result[query] = rows(query)
		}
		return result
	}
	assertUnchanged := func(before map[string][]dbx.NullStringMap) {
		t.Helper()
		for query, after := range snapshot() {
			if !reflect.DeepEqual(after, before[query]) {
				t.Fatalf("%s changed:\nbefore: %v\nafter: %v", query, before[query], after)
			}
		}
	}
	before := snapshot()
	oldManaged, oldPhysical := readAssets().Indexes, sqliteIndexes()
	assertIndexes := func(added bool) {
		t.Helper()
		assets := readAssets()
		managed := assets.GetIndex(indexName)
		physical := sqliteIndexes()
		ddl := physical[indexName]
		delete(physical, indexName)
		wantManaged := oldManaged
		if added {
			wantCols := []dbutils.IndexColumn{
				{Name: "author"}, {Name: "type"},
				{Name: "(CASE WHEN json_valid(metadata) THEN json_extract(metadata, '$.content_hash') END)"},
			}
			for _, sql := range []string{managed, ddl} {
				index := dbutils.ParseIndex(sql)
				if index.IndexName != indexName || index.TableName != "assets" || index.Unique ||
					index.Where != "" || !slices.Equal(index.Columns, wantCols) {
					t.Fatalf("missing or incorrect nonunique content hash index: %q", sql)
				}
			}
			wantManaged = append(slices.Clone(oldManaged), managed)
		} else if managed != "" || ddl != "" {
			t.Fatalf("unexpected content hash index: managed=%q SQLite=%q", managed, ddl)
		}
		if !slices.Equal(assets.Indexes, wantManaged) || !maps.Equal(physical, oldPhysical) {
			t.Fatalf("earlier asset indexes changed: managed=%v SQLite=%v", assets.Indexes, physical)
		}
	}
	assertIndexes(false)

	var migration *core.Migration
	for _, registered := range core.AppMigrations.Items() {
		if registered.File == upgrade {
			migration = registered
			break
		}
	}
	if migration == nil {
		t.Fatalf("missing registered migration %s", upgrade)
	}
	if err := app.RunInTransaction(migration.Up); err != nil {
		t.Fatalf("apply %s: %v", upgrade, err)
	}
	assertIndexes(true)
	assertUnchanged(before)
	f.assertStoredPNG(first)
	f.assertStoredPNG(sibling)

	if err := app.Save(readAssets()); err != nil {
		t.Fatalf("re-save assets collection: %v", err)
	}
	assertIndexes(true)
	if replay := upload(uploadTestKey, "first.png"); !reflect.DeepEqual(first, replay) {
		t.Fatalf("pre-upgrade receipt replay changed: %v", replay)
	}
	assertUnchanged(before)

	third := upload("00112233445566778899aabbccddeeff", "third.png")
	f.assertStoredPNG(third)
	f.counts(4, 3, 0, 0, 3, 3)
	beforeDown := snapshot()
	if err := app.RunInTransaction(migration.Down); err != nil {
		t.Fatalf("revert %s: %v", upgrade, err)
	}
	assertIndexes(false)
	assertUnchanged(beforeDown)
}

func TestAssetUploadLostAcknowledgementAndBinding(t *testing.T) {
	f := newAssetUploadFixture(t)
	owner, editor := f.localActor("upload-owner"), f.localActor("upload-editor")
	trail := f.save("trails", map[string]any{"name": "Upload", "author": owner.Id})
	other := f.save("trails", map[string]any{"name": "Other", "author": owner.Id})
	f.save("trail_share", map[string]any{"trail": trail.Id, "actor": editor.Id, "permission": "edit"})
	token := f.token(owner)
	fields := map[string]string{"trail": trail.Id, "uploadKey": uploadTestKey, "metadata": `{
		"caption":"Weekend", "width":1, "content_hash":"forged", "source_collection":"trails",
		"source_record":"foreign00000001", "source_file":"aliased.png", "copied_from":"foreign00000001",
		"generated":{"kind":"route-preview"}, "remote":{"filename":"wanderer-route-preview.png"}
	}`}
	const name = "wanderer-route-preview.png"
	// Abandon the first response before consuming its bytes. The receipt is
	// already committed, so a new authenticated request must find the row.
	first := f.serve(f.request(token, name, f.png, fields, nil))
	requireUploadStatus(t, first, 200)
	f.counts(1, 1, 0, 0, 1, 1)

	fields["metadata"] = `{"width":1.0,"caption":"Weekend"}`
	replayed := uploadedAsset(t, f.serve(f.request(token, name, f.png, fields, nil)))
	if !reflect.DeepEqual(uploadedAsset(t, first), replayed) || replayed["author"] != owner.Id ||
		replayed["type"] != "photo" || replayed["storage_mode"] != "copy" || replayed["remote_status"] != "available" {
		t.Fatalf("replay did not return the same owned local asset: %v", replayed)
	}
	hash, err := util.PhotoContentHash(bytes.NewReader(f.png))
	if err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(replayed["metadata"], map[string]any{"caption": "Weekend", "width": float64(1), "content_hash": hash}) {
		t.Fatalf("untrusted upload metadata was retained: %v", replayed["metadata"])
	}
	stored, err := f.app.FindRecordById("assets", replayed["id"].(string))
	if err != nil {
		t.Fatal(err)
	}
	if _, exported := replayed["source_metadata"]; exported || len(util.AssetProvenanceMetadata(stored)) != 0 || util.IsGeneratedRoutePreviewAsset(stored) {
		t.Fatalf("raw upload could forge provenance or a generated preview: %v", replayed)
	}
	f.assertStoredPNG(replayed)
	var keyHash, fileHash, targetHash, payloadHash string
	err = f.app.DB().Select("key_hash", "file_hash", "target_hash", "payload_hash").From("_asset_upload_receipts").
		Row(&keyHash, &fileHash, &targetHash, &payloadHash)
	if err != nil || keyHash != fmt.Sprintf("%x", sha256.Sum256([]byte(uploadTestKey))) ||
		fileHash != fmt.Sprintf("%x", sha256.Sum256([]byte(replayed["file"].(string)))) ||
		len(targetHash) != 64 || strings.Contains(targetHash, trail.Id) || len(payloadHash) != 64 ||
		strings.Contains(first.Body.String(), uploadTestKey) {
		t.Fatalf("receipt did not minimize identifying data (err=%v)", err)
	}
	var storedColumns int
	if err := f.app.DB().NewQuery(`SELECT count(*) FROM pragma_table_info('_asset_upload_receipts')
		WHERE name IN ('target', 'file_name', 'original_filename')`).Row(&storedColumns); err != nil || storedColumns != 0 {
		t.Fatalf("receipt retains raw targets or filenames (err=%v)", err)
	}
	probe := httptest.NewRequest(http.MethodGet, "/api/collections/_asset_upload_receipts/records", nil)
	probe.Header.Set("Authorization", token)
	requireUploadStatus(t, f.serve(probe), 404)

	requireUploadConflict(t, f.serve(f.request(token, name, append(bytes.Clone(f.png), 'x'), fields, nil)))
	requireUploadConflict(t, f.serve(f.request(token, "renamed.png", f.png, fields, nil)))
	fields["metadata"] = `{"caption":"Changed"}`
	requireUploadConflict(t, f.serve(f.request(token, name, f.png, fields, nil)))
	fields["metadata"] = `{"caption":"Weekend","width":1}`
	fields["trail"] = other.Id
	requireUploadConflict(t, f.serve(f.request(token, name, f.png, fields, nil)))
	f.counts(1, 1, 0, 0, 1, 1)

	fields["trail"] = trail.Id
	crossAccount := uploadedAsset(t, f.serve(f.request(f.token(editor), name, f.png, fields, nil)))
	fields["uploadKey"] = uploadTestOtherKey
	newUpload := uploadedAsset(t, f.serve(f.request(token, name, f.png, fields, nil)))
	if crossAccount["author"] != editor.Id || crossAccount["id"] == replayed["id"] ||
		newUpload["id"] == replayed["id"] || newUpload["id"] == crossAccount["id"] {
		t.Fatal("upload keys must be scoped to the authenticated actor, not globally deduplicate file bytes")
	}
	f.assertStoredPNG(crossAccount)
	f.assertStoredPNG(newUpload)
	f.counts(3, 3, 0, 0, 3, 3)
}

func TestAssetUploadConcurrentKey(t *testing.T) {
	f := newAssetUploadFixture(t)
	owner := f.localActor("upload-concurrent")
	trail := f.save("trails", map[string]any{"name": "Concurrent", "author": owner.Id})
	token := f.token(owner)
	start := make(chan struct{})
	const requests = 8
	responses := make(chan *httptest.ResponseRecorder, requests)
	for range requests {
		req := f.request(token, "photo.png", f.png, map[string]string{"uploadKey": uploadTestKey, "trail": trail.Id}, nil)
		go func() {
			<-start
			responses <- f.serve(req)
		}()
	}
	close(start)
	var id any
	for range requests {
		result := uploadedAsset(t, <-responses)
		if id != nil && result["id"] != id {
			t.Fatalf("concurrent replay returned %v instead of %v", result["id"], id)
		}
		id = result["id"]
	}
	f.counts(1, 1, 0, 0, 1, 1)
}

func TestAssetUploadReauthorizesTargetsBeforeReplay(t *testing.T) {
	f := newAssetUploadFixture(t)
	owner, editor := f.localActor("target-owner"), f.localActor("target-editor")
	trail := f.save("trails", map[string]any{"name": "Private", "author": owner.Id})
	other := f.save("trails", map[string]any{"name": "Different trail", "author": owner.Id})
	point := f.save("waypoints", map[string]any{"trail": trail.Id, "author": editor.Id})
	entry := f.save("summit_logs", map[string]any{"trail": trail.Id, "author": editor.Id})
	otherEntry := f.save("summit_logs", map[string]any{"trail": trail.Id, "author": owner.Id})
	share := f.save("trail_share", map[string]any{"trail": trail.Id, "actor": editor.Id, "permission": "edit"})
	token := f.token(editor)
	fields := map[string]string{"uploadKey": uploadTestKey, "trail": other.Id, "waypoint": point.Id, "summit_log": entry.Id}
	upload := func(auth string) *httptest.ResponseRecorder {
		return f.serve(f.request(auth, "photo.png", f.png, fields, nil))
	}
	requireUploadStatus(t, upload(token), 400)
	fields["trail"] = trail.Id
	fields["summit_log"] = otherEntry.Id
	requireUploadStatus(t, upload(token), 403)
	f.counts(0, 0, 0, 0, 0, 0)
	fields["summit_log"] = entry.Id
	first := uploadedAsset(t, upload(token))
	delete(fields, "trail")
	if got := uploadedAsset(t, upload(token)); got["id"] != first["id"] {
		t.Fatal("explicit trail context and its implied parent did not resolve to one receipt")
	}
	f.counts(1, 0, 1, 1, 1, 1)

	if err := f.app.Delete(share); err != nil {
		t.Fatal(err)
	}
	requireUploadStatus(t, upload(token), 404) // The private parent is no longer readable.
	trail.Set("public", true)
	if err := f.app.SaveNoValidate(trail); err != nil {
		t.Fatal(err)
	}
	requireUploadStatus(t, upload(token), 403) // Public visibility is not edit access.
	delete(fields, "waypoint")
	fields["trail"] = trail.Id
	fields["uploadKey"] = uploadTestOtherKey
	trail.Set("public", false)
	if err := f.app.SaveNoValidate(trail); err != nil {
		t.Fatal(err)
	}
	entryPhoto := uploadedAsset(t, upload(token)) // Entry author can edit its private entry without trail access.
	if got := uploadedAsset(t, upload(token)); got["id"] != entryPhoto["id"] {
		t.Fatal("summit-log author's replay failed without access to the private trail")
	}
	f.counts(2, 0, 1, 2, 2, 2)
	requireUploadStatus(t, upload(f.token(owner)), 200) // Trail owner may also attach to the entry.

	// A child's logical attachment survives a move between trails. The new
	// parent still governs authorization and any explicitly supplied context.
	delete(fields, "trail")
	delete(fields, "summit_log")
	fields["waypoint"] = point.Id
	fields["uploadKey"] = uploadTestKey
	ownerToken := f.token(owner)
	waypointPhoto := uploadedAsset(t, upload(ownerToken))
	point.Set("trail", other.Id)
	if err := f.app.SaveNoValidate(point); err != nil {
		t.Fatal(err)
	}
	fields["trail"] = trail.Id
	requireUploadStatus(t, upload(ownerToken), 400)
	fields["trail"] = other.Id
	if replayed := uploadedAsset(t, upload(ownerToken)); replayed["id"] != waypointPhoto["id"] {
		t.Fatal("move changed the receipt for the same waypoint")
	}
	delete(fields, "trail")
	if replayed := uploadedAsset(t, upload(ownerToken)); replayed["id"] != waypointPhoto["id"] {
		t.Fatal("replay with implied new parent must return the same waypoint photo")
	}
	differentPoint := f.save("waypoints", map[string]any{"trail": other.Id, "author": owner.Id})
	fields["waypoint"] = differentPoint.Id
	requireUploadConflict(t, upload(ownerToken))
	fields["waypoint"] = point.Id
	other.Set("author", editor.Id)
	other.Set("public", true)
	if err := f.app.SaveNoValidate(other); err != nil {
		t.Fatal(err)
	}
	requireUploadStatus(t, upload(ownerToken), 403)
	f.counts(4, 0, 2, 3, 4, 4)
}

func TestAssetUploadDoesNotResurrectLinksOrAssets(t *testing.T) {
	f := newAssetUploadFixture(t)
	owner, other := f.localActor("remove-owner"), f.localActor("remove-other")
	trail := f.save("trails", map[string]any{"name": "Private", "author": owner.Id})
	point := f.save("waypoints", map[string]any{"trail": trail.Id, "author": owner.Id})
	entry := f.save("summit_logs", map[string]any{"trail": trail.Id, "author": owner.Id})
	token := f.token(owner)
	fields := map[string]string{"uploadKey": uploadTestKey, "waypoint": point.Id, "summit_log": entry.Id}
	post := func() *httptest.ResponseRecorder {
		return f.serve(f.request(token, "photo.png", f.png, fields, nil))
	}
	original := uploadedAsset(t, post())
	id := original["id"].(string)
	deleteRequest := func(query string) {
		t.Helper()
		req := httptest.NewRequest(http.MethodDelete, "/assets/"+id+query, nil)
		req.Header.Set("Authorization", token)
		requireUploadStatus(t, f.serve(req), 200)
	}
	deleteRequest("?waypoint=" + point.Id)
	requireUploadConflict(t, post())
	f.counts(1, 0, 0, 1, 1, 1)
	f.save("waypoint_assets", map[string]any{"asset": id, "waypoint": point.Id})
	requireUploadConflict(t, post()) // A replacement link does not restore the original receipt.
	deleteRequest("")
	requireUploadConflict(t, post())
	f.countRows(0, 0, 0, 0, 1)
	// Explicit asset deletion uses PocketBase's asynchronous file manager.
	// Only the old known object may need time to disappear; don't wait for
	// the database or for unrelated/unexpected objects.
	f.awaitDeletedFile(original["collectionId"].(string) + "/" + id + "/" + original["file"].(string))
	f.counts(0, 0, 0, 0, 1, 0)

	fields["uploadKey"] = uploadTestOtherKey
	id = uploadedAsset(t, post())["id"].(string)
	record, err := f.app.FindRecordById("assets", id)
	if err != nil {
		t.Fatal(err)
	}
	record.Set("author", other.Id)
	if err := f.app.Save(record); err != nil {
		t.Fatal(err)
	}
	requireUploadConflict(t, post()) // The previous author cannot replay a handed-over record.
	f.counts(1, 0, 1, 1, 2, 1)
}

func TestAssetUploadRollsBackLateFailureAndStagedFile(t *testing.T) {
	f := newAssetUploadFixture(t)
	owner := f.localActor("late-owner")
	trail := f.save("trails", map[string]any{"name": "Private", "author": owner.Id})
	point := f.save("waypoints", map[string]any{"trail": trail.Id, "author": owner.Id})
	entry := f.save("summit_logs", map[string]any{"trail": trail.Id, "author": owner.Id})
	token := f.token(owner)
	live := uploadedAsset(t, f.serve(f.request(token, "live.png", f.png, map[string]string{"uploadKey": uploadTestOtherKey, "trail": trail.Id}, nil)))
	fields := map[string]string{"uploadKey": uploadTestKey, "waypoint": point.Id, "summit_log": entry.Id}
	post := func() *httptest.ResponseRecorder {
		return f.serve(f.request(token, "staged.png", f.png, fields, nil))
	}
	seenStaged := 0
	var stagedPath string
	f.app.OnRecordCreate("summit_log_assets").BindFunc(func(e *core.RecordEvent) error {
		record, err := e.App.FindRecordById("assets", e.Record.GetString("asset"))
		if err != nil {
			return err
		}
		_, err = e.App.FindFirstRecordByData("waypoint_assets", "asset", record.Id)
		if err != nil {
			return err
		}
		fsys, err := e.App.NewFilesystem()
		if err != nil {
			return err
		}
		defer fsys.Close()
		key := record.BaseFilesPath() + "/" + record.GetString("file")
		reader, err := fsys.GetReader(key)
		if err != nil {
			return err
		}
		reader.Close()
		stagedPath = filepath.Join(f.app.DataDir(), core.LocalStorageDirName, key)
		if _, err := os.Stat(stagedPath + ".attrs"); err != nil {
			return err
		}
		seenStaged++
		return e.Next()
	})
	for _, table := range []string{"summit_log_assets", "_asset_upload_receipts"} {
		if _, err := f.app.DB().NewQuery(`CREATE TRIGGER fail_upload BEFORE INSERT ON ` + table + `
			BEGIN SELECT RAISE(ABORT, 'forced late upload error'); END`).Execute(); err != nil {
			t.Fatal(err)
		}
		requireUploadStatus(t, post(), 500)
		f.counts(1, 1, 0, 0, 1, 1)
		f.assertStoredPNG(live)
		if _, err := os.Stat(stagedPath + ".attrs"); !errors.Is(err, os.ErrNotExist) {
			t.Fatalf("late failure left the staged asset's sidecar: %v", err)
		}
		if _, err := f.app.DB().NewQuery("DROP TRIGGER fail_upload").Execute(); err != nil {
			t.Fatal(err)
		}
	}
	if seenStaged != 2 {
		t.Fatalf("late failures did not exercise rollback after upload and first link: %d", seenStaged)
	}
	requireUploadStatus(t, post(), 200)
	f.counts(2, 1, 1, 1, 2, 2)
}

func TestAssetUploadDirectEndpointValidatesAuthAndInput(t *testing.T) {
	f := newAssetUploadFixture(t)
	owner := f.localActor("validate-owner")
	trail := f.save("trails", map[string]any{"name": "Private", "author": owner.Id})
	token := f.token(owner)
	fields := map[string]string{"uploadKey": uploadTestKey, "trail": trail.Id}
	requireUploadStatus(t, f.serve(f.request("", "photo.png", f.png, fields, nil)), 401)
	requireUploadStatus(t, f.serve(f.request(token, "photo.png", f.png, map[string]string{"trail": trail.Id}, nil)), 400)
	requireUploadStatus(t, f.serve(f.request(token, "photo.png", f.png, map[string]string{
		"trail": trail.Id, "uploadKey": strings.ToUpper(uploadTestKey),
	}, nil)), 400)
	for _, extra := range []func(*multipart.Writer) error{
		func(form *multipart.Writer) error { return form.WriteField("uploadKey", uploadTestOtherKey) },
		func(form *multipart.Writer) error { return form.WriteField("id", "forged000000001") },
		func(form *multipart.Writer) error { return form.WriteField("author", owner.Id) },
		func(form *multipart.Writer) error {
			return form.WriteField("source_metadata", `{"copied_from":"secret"}`)
		},
		func(form *multipart.Writer) error { _, err := form.CreateFormFile("file", "second.png"); return err },
	} {
		requireUploadStatus(t, f.serve(f.request(token, "photo.png", f.png, fields, extra)), 400)
	}
	requireUploadStatus(t, f.serve(f.request(token, "photo.png", []byte("not a photo"), fields, nil)), 400)
	oversize := f.request(token, "photo.png", f.png, fields, nil)
	oversize.ContentLength = 53 << 20
	requireUploadStatus(t, f.serve(oversize), 413)
	collection, err := f.app.FindCollectionByNameOrId("assets")
	if err != nil {
		t.Fatal(err)
	}
	collection.Fields.GetByName("file").(*core.FileField).MaxSize = int64(len(f.png) - 1)
	if err := f.app.Save(collection); err != nil {
		t.Fatal(err)
	}
	fileLimit := f.serve(f.request(token, "photo.png", f.png, fields, nil))
	requireUploadStatus(t, fileLimit, 400)
	if !strings.Contains(fileLimit.Body.String(), "validation_file_size_limit") {
		t.Fatalf("asset size was not checked by FileField: %s", fileLimit.Body.String())
	}
	f.counts(0, 0, 0, 0, 0, 0)
}

func TestAssetUploadReceiptCascadesOnAccountDelete(t *testing.T) {
	f := newAssetUploadFixture(t)
	owner, contributor := f.localActor("retain-owner"), f.localActor("retain-contributor")
	trail := f.save("trails", map[string]any{"name": "Contributor's target", "author": owner.Id})
	f.save("trail_share", map[string]any{"trail": trail.Id, "actor": contributor.Id, "permission": "edit"})
	fields := map[string]string{"uploadKey": uploadTestKey, "trail": trail.Id}
	contributorToken := f.token(contributor)
	photo := uploadedAsset(t, f.serve(f.request(contributorToken, "photo.png", f.png, fields, nil)))
	f.counts(1, 1, 0, 0, 1, 1)
	user, err := f.app.FindRecordById("users", contributor.GetString("user"))
	if err != nil {
		t.Fatal(err)
	}
	if err := f.app.Delete(user); err != nil {
		t.Fatal(err)
	}
	if f.exists(contributor) {
		t.Fatal("account deletion retained its actor")
	}
	f.counts(1, 1, 0, 0, 0, 1)
	var author string
	if err := f.app.DB().Select("author").From("assets").Where(dbx.HashExp{"id": photo["id"]}).Row(&author); err != nil || author != owner.Id {
		t.Fatalf("deleting the receipt interfered with handover: author=%q, err=%v", author, err)
	}
	f.assertStoredPNG(photo)
	requireUploadStatus(t, f.serve(f.request(contributorToken, "photo.png", f.png, fields, nil)), 401)
	if _, err := f.app.FindCollectionByNameOrId("_asset_upload_receipts"); err == nil {
		t.Fatal("receipts must not be a PocketBase collection")
	}
}

func TestAssetUploadFailsClosedOnReceiptReadError(t *testing.T) {
	f := newAssetUploadFixture(t)
	owner := f.localActor("receipt-error")
	trail := f.save("trails", map[string]any{"name": "Private", "author": owner.Id})
	token := f.token(owner)
	fields := map[string]string{"uploadKey": uploadTestKey, "trail": trail.Id}
	f.app.OnRecordCreate("assets").BindFunc(func(_ *core.RecordEvent) error {
		t.Error("receipt lookup failure fell back to creating an asset")
		return errors.New("unexpected create")
	})
	if _, err := f.app.DB().NewQuery("ALTER TABLE _asset_upload_receipts RENAME TO _test_receipts").Execute(); err != nil {
		t.Fatal(err)
	}
	requireUploadStatus(t, f.serve(f.request(token, "photo.png", f.png, fields, nil)), 500)
}
