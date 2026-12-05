package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/base64"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"pocketbase/internal/routepreview"
	"pocketbase/routes"
	"pocketbase/services/trailmerge"
	"pocketbase/util"

	"github.com/meilisearch/meilisearch-go"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"
)

const mergeSourceText = "Source outing"
const mergeChildText = "Independent summit"

func TestTrailMergePreservesLastLinkedMigrationShapedOriginal(t *testing.T) {
	for _, onLog := range []bool{false, true} {
		for _, deleteSource := range []bool{true, false} {
			t.Run(fmt.Sprintf("summit_log=%t/delete=%t", onLog, deleteSource), func(t *testing.T) {
				f := newRecordHooksFixture(t)
				actor := f.localActor("merger")
				source := saveMergeSource(t, f, actor)
				target := f.save("trails", map[string]any{"author": actor.Id, "name": "Target"})
				parent, text := source, mergeSourceText
				if onLog {
					parent = f.save("summit_logs", map[string]any{
						"trail": source.Id, "author": actor.Id, "text": mergeChildText, "date": "2026-02-01 00:00:00.000Z",
						"gpx": mergeFile(t, []byte(changedPlaceholderGPX), "summit.gpx"),
					})
					text = mergeChildText
				}
				raw := mergeOriginalBytes(t)
				asset, link, alias := seedMergeMigratedOriginal(t, f, actor, parent, raw)
				if links := placeholderLinks(t, f.app, parent); len(links) != 1 || links[0].Id != link.Id {
					t.Fatal("the original must have exactly one source attachment before merge")
				}
				if !util.IsGeneratedRoutePreviewAsset(asset) || util.IsReservedRoutePreviewFilename(asset.GetString("file")) {
					t.Fatal("fixture must exercise the migration label, not the reserved filename heuristic")
				}
				assertMergeStoredBytes(t, f.app, asset, "file", raw)
				assertMergeAlias(t, f.app, asset, alias)

				// Migration does not run the runtime hooks. All merge operations,
				// including its source cascade, use the real hooks.
				f.bindHooks()
				assertLegacyURL := mergeLegacyURLCheck(t, f, actor, asset, alias, raw)
				assertLegacyURL(true)
				if err := trailmerge.Merge(f.app, mergeTestSearch(t), t.Context(), actor, source.Id, target.Id,
					trailmerge.MergeSettings{Photos: true, SummitLog: onLog, Delete: deleteSource}, func(*core.Record) {}); err != nil {
					t.Fatal(err)
				}
				entry := findMergeEntry(t, f.app, target.Id, text)
				gpx := placeholderGPX
				if onLog {
					gpx = changedPlaceholderGPX
				}
				assertMergeStoredBytes(t, f.app, entry, "gpx", []byte(gpx))
				links := placeholderLinks(t, f.app, entry)
				if len(links) != 1 || links[0].GetString("asset") != asset.Id {
					t.Errorf("surviving entry does not link the migration-shaped original %s", asset.Id)
				}
				if f.exists(source) != !deleteSource || f.exists(parent) != !deleteSource || f.exists(link) != !deleteSource {
					t.Errorf("source, original parent and source link must all follow delete=%t", deleteSource)
				}
				if !f.exists(asset) {
					// Wait only in the failure diagnostic: PocketBase unlinks
					// original storage asynchronously after the orphan row is deleted.
					waitForMergeFileRemoval(t, f.app, asset, "file")
					t.Error("merge removed the last asset row and its original bytes")
				} else {
					assertMergeStoredBytes(t, f.app, asset, "file", raw)
					assertMergeAlias(t, f.app, asset, alias)
				}
				// A deleted *parent* URL is not repointed; its alias stays
				// on the same asset and cannot bypass target access checks.
				assertLegacyURL(!deleteSource)
			})
		}
	}
}

func TestTrailMergeCopiesContributorOriginalAndRespectsSharedLink(t *testing.T) {
	for _, shared := range []bool{false, true} {
		t.Run(fmt.Sprintf("shared=%t", shared), func(t *testing.T) {
			f := newRecordHooksFixture(t)
			actor, contributor := f.localActor("merger"), f.localActor("contributor")
			source := saveMergeSource(t, f, actor)
			target := f.save("trails", map[string]any{"author": actor.Id, "name": "Target"})
			log := saveMergeChild(t, f, source, contributor)
			raw := mergeOriginalBytes(t)
			asset, sourceLink, alias := seedMergeMigratedOriginal(t, f, contributor, log, raw)
			var sharedLink *core.Record
			if shared {
				other := f.save("trails", map[string]any{"author": contributor.Id, "name": "Unrelated"})
				sharedLink = f.save("trail_assets", map[string]any{"trail": other.Id, "asset": asset.Id})
			}
			f.bindHooks()
			assertLegacyURL := mergeLegacyURLCheck(t, f, contributor, asset, alias, raw)
			assertLegacyURL(true)
			if err := trailmerge.Merge(f.app, mergeTestSearch(t), t.Context(), actor, source.Id, target.Id,
				trailmerge.MergeSettings{Photos: true, SummitLog: true, Delete: true}, func(*core.Record) {}); err != nil {
				t.Fatal(err)
			}
			entry := findMergeEntry(t, f.app, target.Id, mergeChildText)
			if entry.GetString("author") != contributor.Id || !entry.GetBool("federation_suppressed") {
				t.Fatal("copied entry lost its contributor or federation suppression")
			}
			assertMergeStoredBytes(t, f.app, entry, "gpx", []byte(changedPlaceholderGPX))
			photos, err := util.PhotoAssetsForTarget(f.app, "summit_log", entry.Id, -1)
			if err != nil || len(photos) != 1 {
				t.Fatalf("copied entry needs exactly one photo: %v %v", photos, err)
			}
			copied := photos[0]
			if copied.Id == asset.Id || copied.GetString("author") != contributor.Id {
				t.Fatal("contributor's photo was not copied under its original owner")
			}
			if routepreview.FileProof(copied) != "" || len(util.AssetLegacyPhotoAliases(copied)) != 0 {
				t.Fatal("copy claimed renderer proof or the source's legacy alias")
			}
			assertMergeStoredBytes(t, f.app, copied, "file", raw)
			if f.exists(source) || f.exists(log) || f.exists(sourceLink) || f.exists(asset) != shared {
				t.Fatal("source deletion did not respect exclusive versus shared originals")
			}
			if shared {
				retained, err := f.app.FindRecordById(sharedLink.Collection(), sharedLink.Id)
				if err != nil || retained.GetString("asset") != asset.Id || retained.GetString("trail") != sharedLink.GetString("trail") {
					t.Fatalf("unrelated original link changed or was deleted: %v", err)
				}
				assertMergeStoredBytes(t, f.app, asset, "file", raw)
				assertMergeAlias(t, f.app, asset, alias)
			} else {
				waitForMergeFileRemoval(t, f.app, asset, "file")
				if ids := mergeAliasAssetIDs(t, f.app, alias); len(ids) != 0 {
					t.Fatalf("alias of removed original still assigned to %v", ids)
				}
			}
			assertLegacyURL(false)
		})
	}
}

func TestTrailMergeGuardsPhotosOnSkippedPrimarySummitLog(t *testing.T) {
	for _, scenario := range []string{"unique_owner", "unique_contributor", "also_on_trail"} {
		t.Run(scenario, func(t *testing.T) {
			f := newRecordHooksFixture(t)
			actor := f.localActor("merger")
			author := actor
			if scenario == "unique_contributor" {
				author = f.localActor("contributor")
			}
			source := saveMergeSource(t, f, actor)
			target := f.save("trails", map[string]any{"author": actor.Id, "name": "Target"})
			duplicate := f.save("summit_logs", map[string]any{
				"trail": source.Id, "author": author.Id, "text": mergeSourceText, "date": source.GetString("date"),
				"gpx": mergeFile(t, []byte(placeholderGPX), "duplicate.gpx"),
			})
			raw := mergeOriginalBytes(t)
			asset, link, alias := seedMergeMigratedOriginal(t, f, author, duplicate, raw)
			if scenario == "also_on_trail" {
				f.save("trail_assets", map[string]any{"trail": source.Id, "asset": asset.Id})
			}
			f.bindHooks()
			err := trailmerge.Merge(f.app, mergeTestSearch(t), t.Context(), actor, source.Id, target.Id,
				trailmerge.MergeSettings{Photos: true, SummitLog: true, Delete: true}, func(*core.Record) {})
			if scenario == "also_on_trail" {
				if err != nil {
					t.Fatal(err)
				}
				entry := findMergeEntry(t, f.app, target.Id, mergeSourceText)
				if links := placeholderLinks(t, f.app, entry); len(links) != 1 || links[0].GetString("asset") != asset.Id {
					t.Fatal("shared original did not survive the duplicate-log skip on the primary entry")
				}
				if f.exists(source) || f.exists(duplicate) || f.exists(link) {
					t.Fatal("source or redundant log did not get deleted")
				}
			} else {
				if !errors.Is(err, trailmerge.ErrPhotoTransferFailed) {
					t.Fatalf("destructive duplicate-log skip must fail rather than lose its original: %v", err)
				}
				assertMergeRolledBack(t, f, source, target, duplicate, link, asset)
			}
			assertMergeStoredBytes(t, f.app, asset, "file", raw)
			assertMergeAlias(t, f.app, asset, alias)
		})
	}
}

func TestTrailMergeDestructivePhotoTransferFailureRollsBack(t *testing.T) {
	for _, scenario := range []string{"foreign_reference", "foreign_empty_file", "foreign_missing_object", "link_error", "link_silent_skip"} {
		t.Run(scenario, func(t *testing.T) {
			f := newRecordHooksFixture(t)
			actor, contributor := f.localActor("merger"), f.localActor("contributor")
			source := saveMergeSource(t, f, actor)
			target := f.save("trails", map[string]any{"author": actor.Id, "name": "Target"})
			raw := mergeOriginalBytes(t)
			// This copy succeeds before the second entry's transfer fails.
			original, originalLink, alias := seedMergeMigratedOriginal(t, f, contributor, source, raw)
			log := saveMergeChild(t, f, source, actor)
			author, mode := actor, "copy"
			if strings.HasPrefix(scenario, "foreign") {
				author = contributor
			}
			if scenario == "foreign_reference" {
				mode = "link_private"
			}
			values := map[string]any{"author": author.Id, "type": "photo", "storage_mode": mode}
			if scenario == "foreign_reference" {
				values["external_provider"], values["external_id"] = "federation", "https://b.example/photo"
			}
			switch scenario {
			case "foreign_missing_object":
				values["file"] = "unavailable.webp"
			case "link_error", "link_silent_skip":
				values["file"] = mergeFile(t, raw, "untouched.webp")
			}
			asset := f.save("assets", values)
			if strings.HasSuffix(scenario, "missing_object") && asset.GetString("file") != "unavailable.webp" {
				t.Fatal("missing-object fixture should retain a nonempty file reference")
			}
			link := f.save("summit_log_assets", map[string]any{"summit_log": log.Id, "asset": asset.Id})
			f.bindHooks()
			var copied *core.Record
			f.app.OnRecordCreate("assets").BindFunc(func(e *core.RecordEvent) error {
				if err := e.Next(); err != nil {
					return err
				}
				if e.Record.GetString("author") == contributor.Id {
					copied = e.Record
				}
				return nil
			})
			injected := errors.New("injected link failure")
			f.app.OnRecordCreate("summit_log_assets").BindFunc(func(e *core.RecordEvent) error {
				if e.Record.GetString("asset") == asset.Id {
					switch scenario {
					case "link_error":
						return injected
					case "link_silent_skip":
						return nil
					}
				}
				return e.Next()
			})
			announcements := 0
			err := trailmerge.Merge(f.app, mergeTestSearch(t), t.Context(), actor, source.Id, target.Id,
				trailmerge.MergeSettings{Photos: true, SummitLog: true, Delete: true}, func(*core.Record) { announcements++ })
			if !errors.Is(err, trailmerge.ErrPhotoTransferFailed) || scenario == "link_error" && !errors.Is(err, injected) {
				t.Fatalf("wanted original transfer failure and rollback, got %v", err)
			}
			assertMergeRolledBack(t, f, source, target, log, link, asset, originalLink, original)
			if announcements != 0 || copied == nil || f.exists(copied) {
				t.Fatal("expected a rolled-back photo copy and no announcements")
			}
			waitForMergeFileRemoval(t, f.app, copied, "file")
			assertMergeAlias(t, f.app, original, alias)
			assertMergeStoredBytes(t, f.app, original, "file", raw)
			if strings.HasPrefix(scenario, "link_") {
				assertMergeStoredBytes(t, f.app, asset, "file", raw)
			}
		})
	}
}

func TestTrailMergeKeepSourceRetainsBestEffortForeignAssetSkip(t *testing.T) {
	f := newRecordHooksFixture(t)
	actor, contributor := f.localActor("merger"), f.localActor("contributor")
	source := saveMergeSource(t, f, actor)
	target := f.save("trails", map[string]any{"author": actor.Id, "name": "Target"})
	foreign := f.save("assets", map[string]any{
		"author": contributor.Id, "type": "photo", "storage_mode": "link_private",
		"external_provider": "federation", "external_id": "https://b.example/photo",
	})
	link := f.save("trail_assets", map[string]any{"trail": source.Id, "asset": foreign.Id})
	f.bindHooks()
	if err := trailmerge.Merge(f.app, mergeTestSearch(t), t.Context(), actor, source.Id, target.Id,
		trailmerge.MergeSettings{Photos: true}, func(*core.Record) {}); err != nil {
		t.Fatal(err)
	}
	requireProvenMergePreview(t, f, findMergeEntry(t, f.app, target.Id, mergeSourceText))
	if !f.exists(source) || !f.exists(link) || !f.exists(foreign) {
		t.Fatal("best-effort skip of a non-copy foreign reference changed the retained source")
	}
}

func TestTrailMergePhotoAndSummitLogOptionsStayIndependent(t *testing.T) {
	for _, photos := range []bool{false, true} {
		t.Run(fmt.Sprintf("photos=%t/summit_logs=%t", photos, !photos), func(t *testing.T) {
			f := newRecordHooksFixture(t)
			actor := f.localActor("merger")
			source := saveMergeSource(t, f, actor)
			target := f.save("trails", map[string]any{"author": actor.Id, "name": "Target"})
			log := saveMergeChild(t, f, source, actor)
			raw := mergeOriginalBytes(t)
			trailPhoto, _, _ := seedMergeMigratedOriginal(t, f, actor, source, raw)
			logPhoto, _, _ := seedMergeMigratedOriginal(t, f, actor, log, raw)
			f.bindHooks()
			if err := trailmerge.Merge(f.app, mergeTestSearch(t), t.Context(), actor, source.Id, target.Id,
				trailmerge.MergeSettings{Photos: photos, SummitLog: !photos, Delete: true}, func(*core.Record) {}); err != nil {
				t.Fatal(err)
			}
			if f.exists(source) || f.exists(log) {
				t.Fatal("requested deletion did not take place")
			}
			primary := findMergeEntry(t, f.app, target.Id, mergeSourceText)
			entry, kept, dropped := primary, trailPhoto, logPhoto
			if photos {
				if n, err := f.app.CountRecords("summit_logs"); err != nil || n != 1 {
					t.Fatalf("unselected summit log was cloned: %d %v", n, err)
				}
			} else {
				requireProvenMergePreview(t, f, primary)
				entry, kept, dropped = findMergeEntry(t, f.app, target.Id, mergeChildText), logPhoto, trailPhoto
			}
			if links := placeholderLinks(t, f.app, entry); len(links) != 1 || links[0].GetString("asset") != kept.Id {
				t.Fatal("selected photo did not follow its intended entry")
			}
			assertMergeStoredBytes(t, f.app, kept, "file", raw)
			if f.exists(dropped) {
				t.Fatal("unselected contents were carried to the target")
			}
			waitForMergeFileRemoval(t, f.app, dropped, "file")
		})
	}
}

func assertMergeRolledBack(t *testing.T, f *recordHooksFixture, source, target *core.Record, original ...*core.Record) {
	t.Helper()
	for _, record := range append(original, source) {
		if !f.exists(record) {
			t.Fatalf("merge rollback lost source %s %s", record.Collection().Name, record.Id)
		}
	}
	if logs, err := f.app.FindRecordsByFilter("summit_logs", "trail={:trail}", "", -1, 0, dbx.Params{"trail": target.Id}); err != nil || len(logs) != 0 {
		t.Fatalf("failed merge wrote target entries: %v %v", logs, err)
	}
}

func saveMergeSource(t *testing.T, f *recordHooksFixture, actor *core.Record) *core.Record {
	t.Helper()
	return f.save("trails", map[string]any{
		"author": actor.Id, "name": "Source", "description": mergeSourceText, "date": "2026-01-01 00:00:00.000Z",
		"gpx": mergeFile(t, []byte(placeholderGPX), "source.gpx"),
	})
}

func saveMergeChild(t *testing.T, f *recordHooksFixture, source, actor *core.Record) *core.Record {
	t.Helper()
	return f.save("summit_logs", map[string]any{
		"trail": source.Id, "author": actor.Id, "text": mergeChildText, "date": "2026-02-01 00:00:00.000Z",
		"gpx": mergeFile(t, []byte(changedPlaceholderGPX), "summit.gpx"),
	})
}

func mergeFile(t *testing.T, data []byte, name string) *filesystem.File {
	t.Helper()
	file, err := filesystem.NewFileFromBytes(data, name)
	if err != nil {
		t.Fatal(err)
	}
	return file
}

func mergeOriginalBytes(t *testing.T) []byte {
	t.Helper()
	raw, err := base64.StdEncoding.DecodeString("UklGRh4AAABXRUJQVlA4TBEAAAAvAAAAAAdQjjpXrv+BiOh/AAA=")
	if err != nil {
		t.Fatal(err)
	}
	return raw
}

func seedMergeMigratedOriginal(t *testing.T, f *recordHooksFixture, actor, parent *core.Record, raw []byte) (*core.Record, *core.Record, util.LegacyPhotoAlias) {
	t.Helper()
	// The migration qualifies this stored basename as a preview even
	// though its bytes are a real (synthetic) raster, not renderer output.
	const name = "route_abcdefghij.webp"
	file := mergeFile(t, raw, name)
	file.Name = name // Preserve the old PocketBase name, as migration does.
	alias := util.LegacyPhotoAlias{Collection: parent.Collection().Name, Record: parent.Id, File: name}
	asset := f.save("assets", map[string]any{
		"author": actor.Id, "type": "photo", "storage_mode": "copy", "remote_status": "available", "file": file,
		"metadata": map[string]any{"generated": map[string]any{"kind": "route-preview"}, "content_hash": fmt.Sprintf("%x", sha256.Sum256(raw))},
		util.AssetProvenanceField: map[string]any{
			"source_collection": alias.Collection, "source_record": alias.Record, "source_file": alias.File,
		},
	})
	if err := util.SyncAssetLegacyPhotoAliases(f.app, asset); err != nil {
		t.Fatal(err)
	}
	collection, field := "trail_assets", "trail"
	if alias.Collection == "summit_logs" {
		collection, field = "summit_log_assets", "summit_log"
	}
	link := f.save(collection, map[string]any{field: parent.Id, "asset": asset.Id})
	return asset, link, alias
}

func mergeTestSearch(t *testing.T) meilisearch.ServiceManager {
	t.Helper()
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusAccepted)
		_, _ = w.Write([]byte(`{"taskUid":1,"status":"enqueued"}`))
	}))
	t.Cleanup(server.Close)
	return meilisearch.New(server.URL)
}

func findMergeEntry(t *testing.T, app core.App, trailID, text string) *core.Record {
	t.Helper()
	logs, err := app.FindRecordsByFilter("summit_logs", "trail={:trail} && text={:text}", "", -1, 0, dbx.Params{"trail": trailID, "text": text})
	if err != nil || len(logs) != 1 {
		t.Fatalf("merged entry %q: count=%d err=%v", text, len(logs), err)
	}
	return logs[0]
}

func readMergeStoredBytes(t *testing.T, app core.App, record *core.Record, field string) []byte {
	t.Helper()
	fs, err := app.NewFilesystem()
	if err != nil {
		t.Fatal(err)
	}
	defer fs.Close()
	reader, err := fs.GetReader(record.BaseFilesPath() + "/" + record.GetString(field))
	if err != nil {
		t.Fatalf("cannot read %s for %s: %v", field, record.Id, err)
	}
	defer reader.Close()
	content, err := io.ReadAll(reader)
	if err != nil {
		t.Fatal(err)
	}
	return content
}

func assertMergeStoredBytes(t *testing.T, app core.App, record *core.Record, field string, want []byte) {
	t.Helper()
	if !bytes.Equal(readMergeStoredBytes(t, app, record, field), want) {
		t.Fatalf("merge changed %s bytes for %s", field, record.Id)
	}
}

func waitForMergeFileRemoval(t *testing.T, app core.App, record *core.Record, field string) {
	t.Helper()
	fs, err := app.NewFilesystem()
	if err != nil {
		t.Fatal(err)
	}
	defer fs.Close()
	key := record.BaseFilesPath() + "/" + record.GetString(field)
	deadline := time.Now().Add(3 * time.Second)
	for {
		exists, err := fs.Exists(key)
		if err != nil {
			t.Fatal(err)
		}
		if !exists {
			return
		}
		if !time.Now().Before(deadline) {
			t.Fatalf("exclusive deleted file still exists at %s", key)
		}
		time.Sleep(10 * time.Millisecond)
	}
}

func assertMergeAlias(t *testing.T, app core.App, asset *core.Record, alias util.LegacyPhotoAlias) {
	t.Helper()
	if ids := mergeAliasAssetIDs(t, app, alias); len(ids) != 1 || ids[0] != asset.Id {
		t.Fatalf("legacy alias no longer identifies the original asset: %v", ids)
	}
}

func mergeAliasAssetIDs(t *testing.T, app core.App, alias util.LegacyPhotoAlias) []string {
	t.Helper()
	var ids []string
	err := app.DB().Select("asset").From(util.LegacyPhotoAliasTable).Where(dbx.HashExp{
		"source_collection": alias.Collection, "source_record": alias.Record, "source_file": alias.File,
	}).Column(&ids)
	if err != nil {
		t.Fatal(err)
	}
	return ids
}

func mergeLegacyURLCheck(t *testing.T, f *recordHooksFixture, actor, asset *core.Record, alias util.LegacyPhotoAlias, raw []byte) func(bool) {
	t.Helper()
	api, err := apis.NewRouter(f.app)
	if err != nil {
		t.Fatal(err)
	}
	api.BindFunc(routes.LegacyPhotoFileRedirect)
	mux, err := api.BuildMux()
	if err != nil {
		t.Fatal(err)
	}
	token := handoverToken(t, handoverUser(t, f.app, actor))
	legacy := "/api/files/" + alias.Collection + "/" + alias.Record + "/" + alias.File
	path := "/api/files/" + asset.Collection().Id + "/" + asset.Id + "/" + asset.GetString("file")
	return func(parentExists bool) {
		t.Helper()
		if !parentExists {
			res := handoverRequest(t, mux, token, http.MethodGet, legacy, "", http.StatusNotFound)
			if res.Header().Get("Location") != "" {
				t.Fatal("legacy URL of a deleted parent still redirects")
			}
			return
		}
		res := handoverRequest(t, mux, token, http.MethodGet, legacy, "", http.StatusTemporaryRedirect)
		if res.Header().Get("Location") != path {
			t.Fatal("legacy URL redirected to a different asset")
		}
		download := handoverRequest(t, mux, token, http.MethodGet, path, "", http.StatusOK)
		if !bytes.Equal(download.Body.Bytes(), raw) {
			t.Fatal("legacy download changed original bytes")
		}
	}
}
