package main

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"slices"
	"strings"
	"testing"
	"time"

	"pocketbase/services/trailmerge"

	"github.com/pocketbase/pocketbase/core"
)

func TestTrailMergeRelinksExistingPhotosWithoutProbingStorage(t *testing.T) {
	for _, file := range []string{"", "preexisting-missing.webp"} {
		t.Run(fmt.Sprintf("named_file=%t", file != ""), func(t *testing.T) {
			f := newRecordHooksFixture(t)
			actor := f.localActor("merger")
			source, target := saveMergeStorageTrails(f, actor)
			asset := f.save("assets", map[string]any{
				"author": actor.Id, "type": "photo", "storage_mode": "copy", "file": file,
			})
			link := f.save("trail_assets", map[string]any{"trail": source.Id, "asset": asset.Id})
			point := saveMergeWaypoint(f, source, actor)
			f.save("waypoint_assets", map[string]any{"waypoint": point.Id, "asset": asset.Id})
			f.bindHooks()
			s3 := &stagedS3Fixture{objects: map[string]stagedS3Object{}}
			bindMergeStorage(t, f, func(w http.ResponseWriter, r *http.Request) {
				// Source deletion still cleans up the source record's storage.
				// It must not read or delete the retained photo's storage.
				key := strings.TrimPrefix(r.URL.Path, "/test-media/")
				if strings.HasPrefix(key, asset.BaseFilesPath()) ||
					strings.HasPrefix(r.URL.Query().Get("prefix"), asset.BaseFilesPath()) {
					t.Errorf("relinking unexpectedly contacted storage for the original: %s", r.Method)
				}
				s3.serve(w, r)
			})

			if err := trailmerge.Merge(f.app, mergeTestSearch(t), t.Context(), actor, source.Id, target.Id,
				trailmerge.MergeSettings{Photos: true, Delete: true}, func(*core.Record) {}); err != nil {
				t.Fatal(err)
			}
			entry := findMergeEntry(t, f.app, target.Id, mergeSourceText)
			assertMergeOnlyLinkedPhoto(t, f, entry, asset.Id)
			retained, err := f.app.FindRecordById("assets", asset.Id)
			if err != nil || retained.GetString("file") != file || f.exists(source) || f.exists(link) {
				t.Fatalf("merge did not transfer the original reference unchanged: %v", err)
			}
			s3.assertOnlyHeads(t)
		})
	}
}

func TestTrailMergeReusedPhotoCopyIsCheckedOnce(t *testing.T) {
	f := newRecordHooksFixture(t)
	actor, contributor := f.localActor("merger"), f.localActor("contributor")
	source, target := saveMergeStorageTrails(f, actor)
	raw := mergeOriginalBytes(t)
	asset, _, _ := seedMergeMigratedOriginal(t, f, contributor, source, raw)
	point := saveMergeWaypoint(f, source, contributor)
	f.save("waypoint_assets", map[string]any{"waypoint": point.Id, "asset": asset.Id})
	for i, text := range []string{mergeSourceText, mergeChildText} {
		date := source.GetString("date")
		if i != 0 {
			date = "2026-02-01 00:00:00.000Z"
		}
		log := f.save("summit_logs", map[string]any{"trail": source.Id, "author": contributor.Id, "text": text, "date": date})
		f.save("summit_log_assets", map[string]any{"summit_log": log.Id, "asset": asset.Id})
	}
	f.bindHooks()
	s3 := mergeStorageWithOriginal(asset, raw)
	bindMergeStorage(t, f, s3.serve)

	if err := trailmerge.Merge(f.app, mergeTestSearch(t), t.Context(), actor, source.Id, target.Id,
		trailmerge.MergeSettings{Photos: true, SummitLog: true, Delete: true}, func(*core.Record) {}); err != nil {
		t.Fatal(err)
	}
	primary := findMergeEntry(t, f.app, target.Id, mergeSourceText)
	primaryLinks := placeholderLinks(t, f.app, primary)
	if len(primaryLinks) != 1 || primaryLinks[0].GetString("asset") == asset.Id {
		t.Fatal("primary must use one owned copy of the contributor's original")
	}
	copied, err := f.app.FindRecordById("assets", primaryLinks[0].GetString("asset"))
	if err != nil || copied.GetString("author") != contributor.Id {
		t.Fatalf("copied asset did not retain contributor ownership: %v", err)
	}
	assertMergeOnlyLinkedPhoto(t, f, findMergeEntry(t, f.app, target.Id, mergeChildText), copied.Id)
	assertMergeStoredBytes(t, f.app, copied, "file", raw)
	s3.assertOnlyHeads(t, mergeStorageKey(copied))
}

func TestTrailMergeNewPhotoCopyStorageFailureRollsBack(t *testing.T) {
	for _, tc := range []struct {
		name   string
		cause  error
		detail string
	}{
		{"copy_missing", nil, "cannot verify stored photo"},
		{"copy_empty", nil, "is empty"},
		{"caller_cancels_in_flight", context.Canceled, "cannot verify stored photo"},
		{"shared_storage_deadline", context.DeadlineExceeded, "cannot verify stored photo"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			f := newRecordHooksFixture(t)
			actor, contributor := f.localActor("merger"), f.localActor("contributor")
			source, target := saveMergeStorageTrails(f, actor)
			raw := mergeOriginalBytes(t)
			asset, link, alias := seedMergeMigratedOriginal(t, f, contributor, source, raw)
			f.bindHooks()
			s3 := mergeStorageWithOriginal(asset, raw)
			ctx, cancel := context.WithCancel(t.Context())
			defer cancel()
			checked := make(chan string, 1)
			canceled := make(chan struct{}, 1)
			bindMergeStorage(t, f, func(w http.ResponseWriter, r *http.Request) {
				if r.Method != http.MethodHead {
					s3.serve(w, r)
					return
				}
				key := strings.TrimPrefix(r.URL.Path, "/test-media/")
				s3.mu.Lock()
				wasCopied := key != mergeStorageKey(asset) && slices.Contains(s3.puts, key)
				if wasCopied {
					switch tc.name {
					case "copy_missing":
						delete(s3.objects, key)
					case "copy_empty":
						s3.objects[key] = stagedS3Object{contentType: "image/webp"}
					}
				}
				s3.mu.Unlock()
				if !wasCopied {
					t.Errorf("not a new copied object: %s", key)
					http.NotFound(w, r)
					return
				}
				checked <- key
				if tc.cause == nil {
					s3.serve(w, r)
					return
				}
				if tc.cause == context.Canceled {
					cancel()
				}
				select {
				case <-r.Context().Done():
					canceled <- struct{}{}
				case <-time.After(8 * time.Second):
					// Keep the negative control finite if HEAD ignores context.
					http.Error(w, "storage fixture lost cancellation", http.StatusServiceUnavailable)
				}
			})

			err := trailmerge.Merge(f.app, mergeTestSearch(t), ctx, actor, source.Id, target.Id,
				trailmerge.MergeSettings{Photos: true, Delete: true}, func(*core.Record) { t.Error("failed merge announced its entry") })
			if !errors.Is(err, trailmerge.ErrPhotoTransferFailed) || !strings.Contains(err.Error(), tc.detail) ||
				(tc.cause != nil && !errors.Is(err, tc.cause)) {
				t.Fatalf("wanted photo transfer failure caused by %v (%s), got %v", tc.cause, tc.detail, err)
			}
			copyKey := awaitAssetUpload(t, checked)
			if tc.cause != nil {
				awaitAssetUpload(t, canceled)
			}
			assertMergeRolledBack(t, f, source, target, asset, link)
			assertMergeStoredBytes(t, f.app, asset, "file", raw)
			assertMergeAlias(t, f.app, asset, alias)
			s3.mu.Lock()
			_, copyRemains := s3.objects[copyKey]
			s3.mu.Unlock()
			if copyRemains {
				t.Fatal("rollback left the newly uploaded copy in storage")
			}
		})
	}
}

func saveMergeStorageTrails(f *recordHooksFixture, actor *core.Record) (*core.Record, *core.Record) {
	// No GPX: exercise only the existing asset copy and added metadata I/O.
	source := f.save("trails", map[string]any{
		"author": actor.Id, "name": "Source", "description": mergeSourceText, "date": "2026-01-01 00:00:00.000Z",
	})
	target := f.save("trails", map[string]any{"author": actor.Id, "name": "Target"})
	return source, target
}

func assertMergeOnlyLinkedPhoto(t *testing.T, f *recordHooksFixture, entry *core.Record, assetID string) {
	t.Helper()
	if links := placeholderLinks(t, f.app, entry); len(links) != 1 || links[0].GetString("asset") != assetID {
		t.Fatalf("entry %s must only link asset %s", entry.Id, assetID)
	}
}

func mergeStorageKey(asset *core.Record) string {
	return asset.BaseFilesPath() + "/" + asset.GetString("file")
}

func mergeStorageWithOriginal(asset *core.Record, raw []byte) *stagedS3Fixture {
	return &stagedS3Fixture{objects: map[string]stagedS3Object{
		mergeStorageKey(asset): {body: raw, contentType: "image/webp", original: asset.GetString("file")},
	}}
}

func bindMergeStorage(t *testing.T, f *recordHooksFixture, serve http.HandlerFunc) {
	t.Helper()
	server := httptest.NewServer(serve)
	t.Cleanup(server.Close)
	f.app.Settings().S3 = core.S3Config{
		Enabled: true, Endpoint: server.URL, Bucket: "test-media",
		Region: "test-region", AccessKey: "fixture", Secret: "fixture", ForcePathStyle: true,
	}
}
