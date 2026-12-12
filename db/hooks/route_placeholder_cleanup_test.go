package hooks

import (
	"bytes"
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"pocketbase/routes"
	"pocketbase/util"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	pbtests "github.com/pocketbase/pocketbase/tests"
	"github.com/pocketbase/pocketbase/tools/filesystem"
)

const (
	previewCleanupWebP = "UklGRh4AAABXRUJQVlA4TBEAAAAvAAAAAAdQjjpXrv+BiOh/AAA="
	previewCleanupPNG  = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII="
	previewCleanupGPX  = `<gpx version="1.1"><trk><trkseg><trkpt lat="46.6" lon="7.2"/><trkpt lat="46.7" lon="7.3"/></trkseg></trk></gpx>`
	previewUpdatedGPX  = `<gpx version="1.1"><rte><rtept lat="47" lon="8"/><rtept lat="47.2" lon="8.1"/></rte></gpx>`
)

func TestRoutePlaceholderCleanupPreservesUnprovenPhotos(t *testing.T) {
	for _, target := range []struct{ collection, links, field string }{
		{"trails", "trail_assets", "trail"},
		{"summit_logs", "summit_log_assets", "summit_log"},
	} {
		for _, clue := range []struct {
			name, filename, data string
			migrated             bool
		}{
			{"migration_label", "route.webp", previewCleanupWebP, true},
			{"reserved_filename", "wanderer-route-preview.png", previewCleanupPNG, false},
		} {
			for _, operation := range []string{"target_save", "photo_attach"} {
				t.Run(target.collection+"/"+clue.name+"/"+operation, func(t *testing.T) {
					f := newPreviewCleanupFixture(t)
					record := f.save(target.collection, map[string]any{"author": f.actor.Id, "name": "Before"})
					original := decodeCleanupPhoto(t, clue.data)
					file := cleanupFile(t, original, clue.filename)
					values := map[string]any{"file": file}
					if clue.migrated {
						// This is the stored migration shape, not user metadata
						// posing as trusted legacy source fields.
						values[util.AssetProvenanceField] = map[string]any{
							"source_collection": target.collection, "source_record": record.Id, "source_file": file.Name,
						}
						values["metadata"] = map[string]any{"generated": map[string]any{"kind": "route-preview"}}
					}
					asset := f.photo(values)
					link := f.save(target.links, map[string]any{target.field: record.Id, "asset": asset.Id})
					if !util.IsGeneratedRoutePreviewAsset(asset) || util.IsReservedRoutePreviewFilename(asset.GetString("file")) == clue.migrated {
						t.Fatal("original does not exercise the intended display classifier branch")
					}
					aliases := util.AssetLegacyPhotoAliases(asset)
					if clue.migrated && (len(aliases) != 1 || aliases[0].Record != record.Id || aliases[0].File != file.Name) {
						t.Fatalf("missing migration-shaped alias: %v", aliases)
					}
					if clue.migrated {
						f.assertAlias(asset, aliases[0])
					}
					f.assertLinkAndStorage(link, asset, original, true)
					photo := f.ordinaryPhoto()
					attach := func() *core.Record {
						return f.save(target.links, map[string]any{target.field: record.Id, "asset": photo.Id})
					}
					if operation == "target_save" {
						// The migration can leave both links already present in
						// storage. Seed that state before enabling reconciliation.
						attach()
						f.bind()
						record.Set("name", "After")
						if err := f.app.Save(record); err != nil {
							t.Fatal(err)
						}
					} else {
						f.bind()
						companion := attach()
						f.assertLinkAndStorage(companion, photo, decodeCleanupPhoto(t, previewCleanupPNG), true)
					}
					if clue.migrated {
						f.assertAlias(asset, aliases[0])
					}
					f.assertLinkAndStorage(link, asset, original, true)
				})
			}
		}
	}
}

func TestRoutePlaceholderCleanupPreservesUnprovenPhotoOnGPXReplacement(t *testing.T) {
	for _, target := range []struct{ collection, links, field string }{
		{"trails", "trail_assets", "trail"},
		{"summit_logs", "summit_log_assets", "summit_log"},
	} {
		t.Run(target.collection, func(t *testing.T) {
			f := newPreviewCleanupFixture(t)
			record := f.save(target.collection, map[string]any{
				"author": f.actor.Id, "gpx": cleanupFile(t, []byte(previewCleanupGPX), "route.gpx"),
			})
			beforeGPX := record.GetString("gpx")
			content := decodeCleanupPhoto(t, previewCleanupWebP)
			file := cleanupFile(t, content, "wanderer-route-preview.webp")
			alias := util.LegacyPhotoAlias{Collection: target.collection, Record: record.Id, File: file.Name}
			// Seed the sole linked original as it could appear after migration.
			asset := f.photo(map[string]any{
				"file": file,
				util.AssetProvenanceField: map[string]any{
					"source_collection": alias.Collection, "source_record": alias.Record, "source_file": alias.File,
				},
				"metadata": map[string]any{"generated": map[string]any{"kind": "route-preview"}},
			})
			link := f.save(target.links, map[string]any{target.field: record.Id, "asset": asset.Id})
			if !util.IsReservedRoutePreviewFilename(asset.GetString("file")) || !util.IsGeneratedRoutePreviewAsset(asset) {
				t.Fatal("fixture should look like a generated preview")
			}
			f.assertAlias(asset, alias)
			f.assertLinkAndStorage(link, asset, content, true)

			f.bind()
			replacementGPX := cleanupFile(t, []byte(previewUpdatedGPX), "route.gpx")
			record.Set("gpx", replacementGPX)
			if err := f.app.Save(record); err != nil {
				t.Fatal(err)
			}
			saved, err := f.app.FindRecordById(target.collection, record.Id)
			if err != nil {
				t.Fatal(err)
			}
			if beforeGPX == "" || replacementGPX.Name == beforeGPX || saved.GetString("gpx") != replacementGPX.Name {
				t.Fatal("GPX replacement was not persisted")
			}
			links, err := f.app.FindRecordsByFilter(target.links, target.field+"={:target}", "", -1, 0, dbx.Params{"target": record.Id})
			if err != nil {
				t.Fatal(err)
			}
			if len(links) != 1 || links[0].Id != link.Id {
				t.Errorf("GPX save replaced or added a preview: want only the original link, got %d link(s)", len(links))
			}
			if count, err := f.app.CountRecords("assets"); err != nil || count != 1 {
				t.Errorf("GPX save should not create another preview asset: got %d asset(s), %v", count, err)
			}
			f.assertAlias(asset, alias)
			f.assertLinkAndStorage(link, asset, content, true)
		})
	}
}

func TestRoutePlaceholderCleanupStillReplacesAndRemovesRenderedPreview(t *testing.T) {
	f := newPreviewCleanupFixture(t)
	f.bind()
	trail := f.save("trails", map[string]any{
		"author": f.actor.Id, "gpx": cleanupFile(t, []byte(previewCleanupGPX), "route.gpx"),
	})
	oldLink, oldAsset := f.rendered(trail)
	trail.Set("gpx", cleanupFile(t, []byte(previewUpdatedGPX), "route.gpx"))
	if err := f.app.Save(trail); err != nil {
		t.Fatal(err)
	}
	newLink, newAsset := f.rendered(trail)
	if newAsset.Id == oldAsset.Id {
		t.Fatal("changed route did not replace rendered asset")
	}
	f.assertLinkAndStorage(oldLink, oldAsset, nil, false)
	photo := f.ordinaryPhoto()
	photoLink := f.save("trail_assets", map[string]any{"trail": trail.Id, "asset": photo.Id})
	f.assertLinkAndStorage(newLink, newAsset, nil, false)
	f.assertLinkAndStorage(photoLink, photo, decodeCleanupPhoto(t, previewCleanupPNG), true)
}

func TestRoutePlaceholderCleanupKeepsSharedRenderedBytesUntilLastLink(t *testing.T) {
	f := newPreviewCleanupFixture(t)
	f.bind()
	first := f.save("trails", map[string]any{
		"author": f.actor.Id, "gpx": cleanupFile(t, []byte(previewCleanupGPX), "route.gpx"),
	})
	link, asset := f.rendered(first)
	content := f.readFile(asset)
	second := f.save("trails", map[string]any{"author": f.actor.Id})
	shared := f.save("trail_assets", map[string]any{"trail": second.Id, "asset": asset.Id})
	companion := f.save("trail_assets", map[string]any{"trail": first.Id, "asset": f.ordinaryPhoto().Id})
	if _, err := f.app.FindRecordById("trail_assets", link.Id); !errors.Is(err, sql.ErrNoRows) {
		t.Fatalf("rendered preview was not removed from the first target: %v", err)
	}
	f.assertLinkAndStorage(shared, asset, content, true)
	companion.Set("trail", second.Id)
	if err := f.app.Save(companion); err != nil {
		t.Fatal(err)
	}
	f.assertLinkAndStorage(shared, asset, nil, false)
	f.rendered(first)
}

func TestRoutePlaceholderCleanupPreservesCopiedPreview(t *testing.T) {
	f := newPreviewCleanupFixture(t)
	f.bind()
	trail := f.save("trails", map[string]any{
		"author": f.actor.Id, "gpx": cleanupFile(t, []byte(previewCleanupGPX), "route.gpx"),
	})
	renderedLink, rendered := f.rendered(trail)
	content := f.readFile(rendered)
	file := cleanupFile(t, content, rendered.GetString("file"))
	file.Name = rendered.GetString("file") // Same basename and bytes, but a new asset and storage key.
	copied := f.photo(map[string]any{
		"file": file, "metadata": rendered.Get("metadata"), util.AssetProvenanceField: rendered.Get(util.AssetProvenanceField),
	})
	if !util.IsGeneratedRoutePreviewAsset(copied) {
		t.Fatal("copy lost the display label")
	}
	copiedLink := f.save("trail_assets", map[string]any{"trail": trail.Id, "asset": copied.Id})
	f.assertLinkAndStorage(copiedLink, copied, content, true)
	f.save("trail_assets", map[string]any{"trail": trail.Id, "asset": f.ordinaryPhoto().Id})
	f.assertLinkAndStorage(renderedLink, rendered, nil, false)
	f.assertLinkAndStorage(copiedLink, copied, content, true)
}

func TestRoutePlaceholderCleanupPreservesChangedAsset(t *testing.T) {
	for _, change := range []string{"different_file", "same_storage_key", "stale_same_key_write", "restored_display_kind"} {
		t.Run(change, func(t *testing.T) {
			f := newPreviewCleanupFixture(t)
			f.bind()
			trail := f.save("trails", map[string]any{
				"author": f.actor.Id, "gpx": cleanupFile(t, []byte(previewCleanupGPX), "route.gpx"),
			})
			link, asset := f.rendered(trail)
			stale := asset.Fresh()
			data := f.readFile(asset)
			if change == "restored_display_kind" {
				asset.Set("metadata", map[string]any{"generated": map[string]any{"kind": "other"}})
				if err := f.app.Save(asset); err != nil {
					t.Fatal(err)
				}
				asset.Set("metadata", map[string]any{"generated": map[string]any{"kind": "route-preview"}})
			} else {
				data = decodeCleanupPhoto(t, previewCleanupPNG)
				file := cleanupFile(t, data, "replacement.png")
				if change != "different_file" {
					file.Name = asset.GetString("file")
				}
				asset.Set("file", file)
			}
			if err := f.app.Save(asset); err != nil {
				t.Fatal(err)
			}
			if change == "stale_same_key_write" {
				// An older model snapshot has the correct file path but
				// must not bring the removed proof back.
				if err := f.app.Save(stale); err != nil {
					t.Fatal(err)
				}
			}
			f.assertLinkAndStorage(link, asset, data, true)
			f.save("trail_assets", map[string]any{"trail": trail.Id, "asset": f.ordinaryPhoto().Id})
			f.assertLinkAndStorage(link, asset, data, true)
		})
	}
}

func TestRoutePlaceholderCleanupProofIsNotClientWritableOrExported(t *testing.T) {
	f := newPreviewCleanupFixture(t)
	f.bind()
	f.app.OnRecordEnrich("assets").BindFunc(HideAssetSourceMetadata())
	f.app.OnRecordUpdateRequest("assets").BindFunc(PreventAssetFileReplacement())
	f.app.OnRecordUpdateRequest("assets").BindFunc(PreserveAssetSourceMetadata())
	admin := f.save("_superusers", map[string]any{"email": "admin@example.test", "password": "long-test-password"})
	token, err := admin.NewAuthToken()
	if err != nil {
		t.Fatal(err)
	}
	router, err := apis.NewRouter(f.app)
	if err != nil {
		t.Fatal(err)
	}
	mux, err := router.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	patch := func(asset *core.Record, proof string) {
		t.Helper()
		body, err := json.Marshal(map[string]any{
			"metadata":                map[string]any{"generated": map[string]any{"kind": "route-preview"}, util.AssetRoutePreviewProofKey: proof, "caption": "visible"},
			util.AssetProvenanceField: map[string]any{util.AssetRoutePreviewProofKey: proof},
		})
		if err != nil {
			t.Fatal(err)
		}
		req := httptest.NewRequest(http.MethodPatch, "/api/collections/assets/records/"+asset.Id, bytes.NewReader(body))
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Authorization", token)
		response := httptest.NewRecorder()
		mux.ServeHTTP(response, req)
		if response.Code != http.StatusOK || !bytes.Contains(response.Body.Bytes(), []byte(`"kind":"route-preview"`)) ||
			!bytes.Contains(response.Body.Bytes(), []byte(`"caption":"visible"`)) {
			t.Fatalf("display metadata not saved: %d %s", response.Code, response.Body)
		}
		if bytes.Contains(response.Body.Bytes(), []byte(util.AssetRoutePreviewProofKey)) {
			t.Fatal("private cleanup proof leaked into a superuser response")
		}
	}

	trail := f.save("trails", map[string]any{"author": f.actor.Id})
	photo := f.ordinaryPhoto()
	photoLink := f.save("trail_assets", map[string]any{"trail": trail.Id, "asset": photo.Id})
	patch(photo, photo.BaseFilesPath()+"/"+photo.GetString("file"))
	f.save("trail_assets", map[string]any{"trail": trail.Id, "asset": f.ordinaryPhoto().Id})
	f.assertLinkAndStorage(photoLink, photo, decodeCleanupPhoto(t, previewCleanupPNG), true)

	routed := f.save("trails", map[string]any{
		"author": f.actor.Id, "gpx": cleanupFile(t, []byte(previewCleanupGPX), "route.gpx"),
	})
	renderedLink, rendered := f.rendered(routed)
	patch(rendered, "bogus-client-value")
	f.save("trail_assets", map[string]any{"trail": routed.Id, "asset": f.ordinaryPhoto().Id})
	f.assertLinkAndStorage(renderedLink, rendered, nil, false)
}

func TestRoutePlaceholderCleanupLeavesExplicitPhotoRemovalAvailable(t *testing.T) {
	f := newPreviewCleanupFixture(t)
	f.bind()
	owner := f.save("users", map[string]any{"email": "owner@example.test", "password": "long-test-password"})
	f.actor.Set("user", owner.Id)
	if err := f.app.Save(f.actor); err != nil {
		t.Fatal(err)
	}
	trail := f.save("trails", map[string]any{"author": f.actor.Id})
	content := decodeCleanupPhoto(t, previewCleanupPNG)
	asset := f.photo(map[string]any{"file": cleanupFile(t, content, "wanderer-route-preview.png")})
	link := f.save("trail_assets", map[string]any{"trail": trail.Id, "asset": asset.Id})
	f.assertLinkAndStorage(link, asset, content, true)
	router, err := apis.NewRouter(f.app)
	if err != nil {
		t.Fatal(err)
	}
	router.DELETE("/api/v1/assets/{id}", routes.AssetDelete).Bind(apis.RequireAuth("users"))
	mux, err := router.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	token, err := owner.NewAuthToken()
	if err != nil {
		t.Fatal(err)
	}
	req := httptest.NewRequest(http.MethodDelete, "/api/v1/assets/"+asset.Id, nil)
	req.Header.Set("Authorization", token)
	response := httptest.NewRecorder()
	mux.ServeHTTP(response, req)
	if response.Code != http.StatusOK {
		t.Fatalf("explicit delete rejected: %d %s", response.Code, response.Body)
	}
	f.assertLinkAndStorage(link, asset, nil, false)
}

// Use PocketBase's local storage and real model hooks without running any
// Wanderer migrations. Only the fields needed by this write path are set up.
type previewCleanupFixture struct {
	t     *testing.T
	app   *pbtests.TestApp
	actor *core.Record
}

func newPreviewCleanupFixture(t *testing.T) *previewCleanupFixture {
	t.Helper()
	app, err := pbtests.NewTestApp(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(app.Cleanup)
	f := &previewCleanupFixture{t: t, app: app}
	add := func(name string, fields ...core.Field) *core.Collection {
		t.Helper()
		c := core.NewBaseCollection(name)
		c.Fields.Add(fields...)
		if err := app.Save(c); err != nil {
			t.Fatal(err)
		}
		return c
	}
	relation := func(name string, target *core.Collection) *core.RelationField {
		return &core.RelationField{Name: name, CollectionId: target.Id, MaxSelect: 1, CascadeDelete: true, Required: true}
	}
	actors := add("activitypub_actors", &core.TextField{Name: "user"})
	f.actor = f.save(actors.Name, nil)
	assets := add("assets", relation("author", actors), &core.TextField{Name: "type"}, &core.TextField{Name: "storage_mode"},
		&core.TextField{Name: "remote_status"}, &core.FileField{Name: "file", MaxSelect: 1},
		&core.JSONField{Name: "metadata"}, &core.JSONField{Name: util.AssetProvenanceField, Hidden: true})
	for _, target := range []struct{ name, links, field string }{
		{"trails", "trail_assets", "trail"}, {"summit_logs", "summit_log_assets", "summit_log"},
	} {
		c := add(target.name, relation("author", actors), &core.TextField{Name: "name"}, &core.FileField{Name: "gpx", MaxSelect: 1})
		add(target.links, relation(target.field, c), relation("asset", assets), &core.BoolField{Name: "is_thumbnail"}, &core.AutodateField{Name: "created", OnCreate: true})
	}
	add("waypoint_assets", relation("asset", assets))
	if err := util.CreateLegacyPhotoAliasTable(app); err != nil {
		t.Fatal(err)
	}
	app.OnRecordCreate("assets").BindFunc(StoreAssetSourceMetadata())
	app.OnRecordUpdate("assets").BindFunc(StoreAssetSourceMetadata())
	app.OnRecordUpdate("assets").BindFunc(InvalidateAssetContentHashOnFileChange())
	app.OnRecordCreate("assets").BindFunc(HashAssetPhotoOnWrite())
	app.OnRecordUpdate("assets").BindFunc(HashAssetPhotoOnWrite())
	return f
}

func (f *previewCleanupFixture) bind() {
	f.app.OnRecordCreate("trails", "summit_logs").BindFunc(RoutePlaceholderHandler())
	f.app.OnRecordUpdate("trails", "summit_logs").BindFunc(RoutePlaceholderHandler())
	f.app.OnRecordCreate("trail_assets", "summit_log_assets").BindFunc(RoutePlaceholderLinkHandler())
	f.app.OnRecordUpdate("trail_assets", "summit_log_assets").BindFunc(RoutePlaceholderLinkHandler())
	f.app.OnRecordDelete("trail_assets", "summit_log_assets").BindFunc(RoutePlaceholderLinkHandler())
}

func (f *previewCleanupFixture) save(collection string, values map[string]any) *core.Record {
	f.t.Helper()
	c, err := f.app.FindCollectionByNameOrId(collection)
	if err != nil {
		f.t.Fatal(err)
	}
	r := core.NewRecord(c)
	r.Load(values)
	if err := f.app.Save(r); err != nil {
		f.t.Fatal(err)
	}
	got, err := f.app.FindRecordById(c, r.Id)
	if err != nil {
		f.t.Fatal(err)
	}
	return got
}

func (f *previewCleanupFixture) photo(values map[string]any) *core.Record {
	f.t.Helper()
	values["author"], values["type"], values["storage_mode"], values["remote_status"] = f.actor.Id, "photo", "copy", "available"
	return f.save("assets", values)
}

func (f *previewCleanupFixture) ordinaryPhoto() *core.Record {
	f.t.Helper()
	return f.photo(map[string]any{"file": cleanupFile(f.t, decodeCleanupPhoto(f.t, previewCleanupPNG), "photo.png")})
}

func (f *previewCleanupFixture) rendered(trail *core.Record) (*core.Record, *core.Record) {
	f.t.Helper()
	links, err := f.app.FindRecordsByFilter("trail_assets", "trail={:trail}", "", -1, 0, dbx.Params{"trail": trail.Id})
	if err != nil || len(links) != 1 {
		f.t.Fatalf("expected one preview link for the trail, found %d: %v", len(links), err)
	}
	asset, err := f.app.FindRecordById("assets", links[0].GetString("asset"))
	if err != nil {
		f.t.Fatal(err)
	}
	if !util.IsGeneratedRoutePreviewAsset(asset) || !bytes.Contains(f.readFile(asset), []byte(`class="route"`)) {
		f.t.Fatal("route hook did not store a rendered preview")
	}
	return links[0], asset
}

func (f *previewCleanupFixture) assertLinkAndStorage(link, asset *core.Record, content []byte, keep bool) {
	f.t.Helper()
	storedLink, linkErr := f.app.FindRecordById(link.Collection(), link.Id)
	storedAsset, assetErr := f.app.FindRecordById("assets", asset.Id)
	for _, err := range []error{linkErr, assetErr} {
		if err != nil && !errors.Is(err, sql.ErrNoRows) {
			f.t.Fatal(err)
		}
	}
	fs, err := f.app.NewFilesystem()
	if err != nil {
		f.t.Fatal(err)
	}
	defer fs.Close()
	key := asset.BaseFilesPath() + "/" + asset.GetString("file")
	var fileExists bool
	// PocketBase deletes a record's file prefix asynchronously after commit.
	// Wait only if the record was actually deleted (including on a red run).
	deadline := time.Now().Add(3 * time.Second)
	for {
		fileExists, err = fs.Exists(key)
		if err != nil {
			f.t.Fatal(err)
		}
		if !fileExists || storedAsset != nil || time.Now().After(deadline) {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	if (storedLink != nil) != keep || (storedAsset != nil) != keep || fileExists != keep {
		f.t.Fatalf("link=%t asset=%t stored_file=%t; want all %t", storedLink != nil, storedAsset != nil, fileExists, keep)
	}
	if keep && (storedLink.GetString("asset") != asset.Id || storedAsset.GetString("file") != asset.GetString("file") || !bytes.Equal(f.readFile(storedAsset), content)) {
		f.t.Fatal("preserved photo link, storage key, or original bytes changed")
	}
}

func (f *previewCleanupFixture) assertAlias(asset *core.Record, alias util.LegacyPhotoAlias) {
	f.t.Helper()
	var ids []string
	err := f.app.DB().Select("asset").From(util.LegacyPhotoAliasTable).Where(dbx.HashExp{
		"source_collection": alias.Collection, "source_record": alias.Record, "source_file": alias.File,
	}).Column(&ids)
	if err != nil || len(ids) != 1 || ids[0] != asset.Id {
		f.t.Errorf("legacy alias no longer resolves to asset: %v, %v", ids, err)
	}
}

func (f *previewCleanupFixture) readFile(asset *core.Record) []byte {
	f.t.Helper()
	fs, err := f.app.NewFilesystem()
	if err != nil {
		f.t.Fatal(err)
	}
	defer fs.Close()
	r, err := fs.GetReader(asset.BaseFilesPath() + "/" + asset.GetString("file"))
	if err != nil {
		f.t.Fatal(err)
	}
	defer r.Close()
	content, err := io.ReadAll(r)
	if err != nil {
		f.t.Fatal(err)
	}
	return content
}

func cleanupFile(t *testing.T, content []byte, filename string) *filesystem.File {
	t.Helper()
	file, err := filesystem.NewFileFromBytes(content, filename)
	if err != nil {
		t.Fatal(err)
	}
	return file
}

func decodeCleanupPhoto(t *testing.T, encoded string) []byte {
	t.Helper()
	content, err := base64.StdEncoding.DecodeString(encoded)
	if err != nil {
		t.Fatal(err)
	}
	return content
}
