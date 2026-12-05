package main

import (
	"bytes"
	"errors"
	"image"
	"image/color"
	"image/jpeg"
	"net/http"
	"net/http/httptest"
	"reflect"
	"sync/atomic"
	"testing"

	"github.com/meilisearch/meilisearch-go"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"

	"pocketbase/internal/routepreview"
	"pocketbase/services/trailmerge"
	"pocketbase/util"
)

func TestTrailMergeProtectsWaypointOriginals(t *testing.T) {
	for _, tc := range []struct {
		name, extraLink string
		plugin          bool
		photosOff       bool
		keepSource      bool
		refuse          bool
	}{
		{name: "exclusive_plugin_default", plugin: true, refuse: true},
		{name: "unrelated_share", extraLink: "unrelated", refuse: true},
		{name: "target_lookalike_is_not_proof", extraLink: "lookalike", refuse: true},
		{name: "target_trail", extraLink: "trail"},
		{name: "target_waypoint", extraLink: "waypoint"},
		{name: "target_summit_log", extraLink: "summit_log"},
		{name: "relinked_to_primary", extraLink: "source_trail"},
		{name: "verified_copy_on_cloned_log", extraLink: "source_log"},
		{name: "photos_opt_out", photosOff: true},
		{name: "delete_opt_out", keepSource: true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			f := newRecordHooksFixture(t)
			actor := f.localActor("merger")
			source, target := saveMergeStorageTrails(f, actor)
			point := saveMergeWaypoint(f, source, actor)
			targetPoint := saveMergeWaypoint(f, target, actor)
			if tc.plugin {
				// Geometry must match for the real opt-in plugin seam to call Merge.
				for _, trail := range []*core.Record{source, target} {
					trail.Set("gpx", mergeFile(t, []byte(placeholderGPX), "route.gpx"))
					if err := f.app.SaveNoValidate(trail); err != nil {
						t.Fatal(err)
					}
				}
				if err := util.EnsureTrailExternalReference(f.app, source.Id, "test", "outing", "test-plugin", ""); err != nil {
					t.Fatal(err)
				}
			}

			raw := mergeChildJPEG(t)
			author := actor
			if tc.extraLink == "source_log" {
				author = f.localActor("contributor")
			}
			asset := saveMergePhoto(t, f, author, "hut.jpg", raw)
			link := f.save("waypoint_assets", map[string]any{"waypoint": point.Id, "asset": asset.Id})
			var existingParent, existingLink *core.Record
			switch tc.extraLink {
			case "unrelated":
				other := f.save("trails", map[string]any{"author": actor.Id, "name": "Unrelated trail"})
				f.save("trail_assets", map[string]any{"trail": other.Id, "asset": asset.Id})
			case "lookalike":
				asset.Set("metadata", map[string]any{"generated": map[string]any{"kind": "route-preview"}})
				if err := f.app.SaveNoValidate(asset); err != nil {
					t.Fatal(err)
				}
				if !util.IsGeneratedRoutePreviewAsset(asset) || routepreview.FileProof(asset) != "" {
					t.Fatal("fixture must label the original without renderer proof")
				}
				other := saveMergePhoto(t, f, actor, "hut.jpg", raw)
				f.save("trail_assets", map[string]any{"trail": target.Id, "asset": other.Id})
			case "trail", "waypoint", "summit_log":
				existingParent = target
				if tc.extraLink == "waypoint" {
					existingParent = targetPoint
				} else if tc.extraLink == "summit_log" {
					existingParent = saveMergeChild(t, f, target, actor)
				}
				existingLink = f.save(tc.extraLink+"_assets", map[string]any{tc.extraLink: existingParent.Id, "asset": asset.Id})
			case "source_trail":
				f.save("trail_assets", map[string]any{"trail": source.Id, "asset": asset.Id})
			case "source_log":
				log := saveMergeChild(t, f, source, author)
				f.save("summit_log_assets", map[string]any{"summit_log": log.Id, "asset": asset.Id})
			}
			assertMergeStoredBytes(t, f.app, asset, "file", raw)

			client, requests := bindChildPhotoMergeSearch(t, f)
			before := childPhotoMergeRecords(t, f)
			announced := 0
			announce := func(*core.Record) { announced++ }
			var err error
			if tc.plugin {
				err = trailmerge.TryAutoMergeImportedTrail(f.app, client, t.Context(), actor, source.Id,
					trailmerge.PluginAutoMergeSettings{Enabled: true}, announce)
			} else {
				settings := trailmerge.DefaultPluginAutoMergeMergeSettings()
				settings.Photos, settings.Delete = !tc.photosOff, !tc.keepSource
				err = trailmerge.Merge(f.app, client, t.Context(), actor, source.Id, target.Id, settings, announce)
			}
			if tc.refuse {
				assertChildPhotoMergeRefused(t, f, err, before, asset, raw, announced, requests.Load())
				return
			}
			if err != nil {
				t.Fatal(err)
			}
			for _, record := range []*core.Record{source, point, link} {
				if f.exists(record) != tc.keepSource {
					t.Errorf("%s did not follow the source's delete option", record.Collection().Name)
				}
			}
			waypoints, err := f.app.FindAllRecords("waypoints", dbx.HashExp{"trail": target.Id})
			if err != nil || len(waypoints) != 1 || waypoints[0].Id != targetPoint.Id {
				t.Fatalf("merge moved or created a target waypoint: %v, %v", waypoints, err)
			}
			primary := findMergeEntry(t, f.app, target.Id, mergeSourceText)
			if tc.extraLink == "source_trail" {
				assertMergeOnlyLinkedPhoto(t, f, primary, asset.Id)
			} else if links := placeholderLinks(t, f.app, primary); len(links) != 0 {
				t.Fatalf("merge reattached a waypoint photo to the primary log: %v", links)
			}

			switch {
			case tc.photosOff:
				assertChildPhotoMergeDeleted(t, f, asset)
			case tc.extraLink == "source_log":
				entry := findMergeEntry(t, f.app, target.Id, mergeChildText)
				photos, err := util.PhotoAssetsForTarget(f.app, "summit_log", entry.Id, -1)
				if err != nil || len(photos) != 1 || photos[0].Id == asset.Id || photos[0].GetString("author") != author.Id {
					t.Fatalf("clone should link exactly one verified copy under the original owner: %v, %v", photos, err)
				}
				assertMergeStoredBytes(t, f.app, photos[0], "file", raw)
				assertChildPhotoMergeDeleted(t, f, asset)
			default:
				if existingLink != nil {
					got, err := f.app.FindRecordById(existingLink.Collection(), existingLink.Id)
					if err != nil || got.GetString(tc.extraLink) != existingParent.Id || got.GetString("asset") != asset.Id {
						t.Fatalf("merge changed a legitimate existing target association: %v, %v", got, err)
					}
				}
				assertMergeStoredBytes(t, f.app, asset, "file", raw)
			}
		})
	}
}

func TestTrailMergeProtectsSelectedDuplicateSummitOriginals(t *testing.T) {
	for _, tc := range []struct {
		name                           string
		photos, summitLog, deleteTrail bool
		shared, refuse                 bool
	}{
		{name: "photos_off", summitLog: true, deleteTrail: true, refuse: true},
		{name: "photos_on", photos: true, summitLog: true, deleteTrail: true, refuse: true},
		{name: "same_original_on_primary", photos: true, summitLog: true, deleteTrail: true, shared: true},
		{name: "summit_log_opt_out", photos: true, deleteTrail: true},
		{name: "delete_opt_out", summitLog: true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			f := newRecordHooksFixture(t)
			actor := f.localActor("merger")
			source := saveMergeSource(t, f, actor)
			target := f.save("trails", map[string]any{"author": actor.Id, "name": "Target"})
			log := f.save("summit_logs", map[string]any{
				"trail": source.Id, "author": actor.Id, "text": source.GetString("description"), "date": source.GetDateTime("date"),
				"distance": source.GetFloat("distance"), "duration": source.GetFloat("duration"),
				"elevation_gain": source.GetFloat("elevation_gain"), "elevation_loss": source.GetFloat("elevation_loss"),
			})
			raw := mergeChildJPEG(t)
			asset := saveMergePhoto(t, f, actor, "summit.jpg", raw)
			link := f.save("summit_log_assets", map[string]any{"summit_log": log.Id, "asset": asset.Id})
			if tc.shared {
				f.save("trail_assets", map[string]any{"trail": source.Id, "asset": asset.Id})
			}
			assertMergeStoredBytes(t, f.app, asset, "file", raw)

			client, requests := bindChildPhotoMergeSearch(t, f)
			before := childPhotoMergeRecords(t, f)
			announced := 0
			err := trailmerge.Merge(f.app, client, t.Context(), actor, source.Id, target.Id,
				trailmerge.MergeSettings{Photos: tc.photos, SummitLog: tc.summitLog, Delete: tc.deleteTrail}, func(*core.Record) { announced++ })
			if tc.refuse {
				assertChildPhotoMergeRefused(t, f, err, before, asset, raw, announced, requests.Load())
				return
			}
			if err != nil {
				t.Fatal(err)
			}
			for _, record := range []*core.Record{source, log, link} {
				if f.exists(record) == tc.deleteTrail {
					t.Errorf("%s did not follow the source's delete option", record.Collection().Name)
				}
			}
			primary := findMergeEntry(t, f.app, target.Id, mergeSourceText)
			if tc.shared {
				assertMergeOnlyLinkedPhoto(t, f, primary, asset.Id)
			} else {
				requireProvenMergePreview(t, f, primary)
			}
			if tc.shared || !tc.deleteTrail {
				assertMergeStoredBytes(t, f.app, asset, "file", raw)
			} else {
				assertChildPhotoMergeDeleted(t, f, asset)
			}
		})
	}
}

func TestTrailMergeRollsBackUntransferableSelectedSummitOriginalsWithPhotosOff(t *testing.T) {
	for _, failure := range []string{"silent_link_failure", "copy_write_failure"} {
		t.Run(failure, func(t *testing.T) {
			f := newRecordHooksFixture(t)
			actor, contributor := f.localActor("merger"), f.localActor("contributor")
			source, target := saveMergeStorageTrails(f, actor)
			earlier := f.save("summit_logs", map[string]any{
				"trail": source.Id, "author": contributor.Id, "text": "Earlier summit", "date": "2026-01-02 00:00:00.000Z",
			})
			log := saveMergeChild(t, f, source, actor)
			raw := mergeChildJPEG(t)
			first := saveMergePhoto(t, f, contributor, "first.jpg", raw)
			f.save("summit_log_assets", map[string]any{"summit_log": earlier.Id, "asset": first.Id})
			author := actor
			if failure == "copy_write_failure" {
				author = f.localActor("other")
			}
			asset := saveMergePhoto(t, f, author, "last.jpg", raw)
			f.save("summit_log_assets", map[string]any{"summit_log": log.Id, "asset": asset.Id})
			assertMergeStoredBytes(t, f.app, first, "file", raw)
			assertMergeStoredBytes(t, f.app, asset, "file", raw)

			client, requests := bindChildPhotoMergeSearch(t, f)
			before := childPhotoMergeRecords(t, f)
			injected := errors.New("could not save the photo copy")
			var firstCopy *core.Record
			f.app.OnRecordCreate("assets").BindFunc(func(e *core.RecordEvent) error {
				if failure == "copy_write_failure" && e.Record.GetString("author") == author.Id {
					return injected
				}
				if err := e.Next(); err != nil {
					return err
				}
				if e.Record.GetString("author") == contributor.Id {
					firstCopy = e.Record
				}
				return nil
			})
			f.app.OnRecordCreate("summit_log_assets").BindFunc(func(e *core.RecordEvent) error {
				if failure == "silent_link_failure" && e.Record.GetString("asset") == asset.Id {
					return nil // Return success without persisting the required destination link.
				}
				return e.Next()
			})
			announced := 0
			err := trailmerge.Merge(f.app, client, t.Context(), actor, source.Id, target.Id,
				trailmerge.MergeSettings{SummitLog: true, Delete: true}, func(*core.Record) { announced++ })
			if failure == "copy_write_failure" && !errors.Is(err, injected) {
				t.Errorf("merge did not report the failed photo copy: %v", err)
			}
			assertChildPhotoMergeRefused(t, f, err, before, asset, raw, announced, requests.Load())
			assertMergeStoredBytes(t, f.app, first, "file", raw)
			if firstCopy == nil || firstCopy.GetString("file") == "" {
				t.Fatal("expected a persisted photo copy before the later failure")
			}
			assertChildPhotoMergeDeleted(t, f, firstCopy)
		})
	}
}

func saveMergeWaypoint(f *recordHooksFixture, trail, actor *core.Record) *core.Record {
	return f.save("waypoints", map[string]any{
		"trail": trail.Id, "author": actor.Id, "name": "Hut", "lat": 46.5, "lon": 7.5,
	})
}

func mergeChildJPEG(t *testing.T) []byte {
	t.Helper()
	img := image.NewRGBA(image.Rect(0, 0, 8, 8))
	for y := 0; y < 8; y++ {
		for x := 0; x < 8; x++ {
			img.SetRGBA(x, y, color.RGBA{R: uint8(32 * x), G: uint8(32 * y), B: 220, A: 255})
		}
	}
	var jpg bytes.Buffer
	if err := jpeg.Encode(&jpg, img, &jpeg.Options{Quality: 93}); err != nil {
		t.Fatal(err)
	}
	return jpg.Bytes()
}

// The explicit merge and the real after-commit hooks must both leave search alone on failure.
func bindChildPhotoMergeSearch(t *testing.T, f *recordHooksFixture) (meilisearch.ServiceManager, *atomic.Int32) {
	t.Helper()
	var requests atomic.Int32
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		requests.Add(1)
		w.Header().Set("Content-Type", "application/json")
		if r.Method == http.MethodGet {
			_, _ = w.Write([]byte(`{"uid":1,"status":"succeeded"}`))
			return
		}
		w.WriteHeader(http.StatusAccepted)
		_, _ = w.Write([]byte(`{"taskUid":1,"status":"enqueued"}`))
	}))
	t.Cleanup(server.Close)
	client := meilisearch.New(server.URL)
	f.bindHooksWithSearch(client)
	return client, &requests
}

func childPhotoMergeRecords(t *testing.T, f *recordHooksFixture) map[string]map[string]any {
	t.Helper()
	rows := make(map[string]map[string]any)
	for _, table := range []string{"trails", "waypoints", "summit_logs", "assets", "trail_assets",
		"waypoint_assets", "summit_log_assets", "trail_external_reference", "activitypub_activities"} {
		records, err := f.app.FindAllRecords(table)
		if err != nil {
			t.Fatal(err)
		}
		for _, record := range records {
			rows[table+"/"+record.Id] = record.FieldsData()
		}
	}
	return rows
}

func assertChildPhotoMergeRefused(t *testing.T, f *recordHooksFixture, err error, before map[string]map[string]any,
	asset *core.Record, raw []byte, announced int, searchRequests int32) {
	t.Helper()
	if !errors.Is(err, trailmerge.ErrPhotoTransferFailed) {
		t.Errorf("expected photo transfer refusal, got %v", err)
	}
	if !reflect.DeepEqual(before, childPhotoMergeRecords(t, f)) {
		t.Error("refusal did not roll back trail, waypoint, summit log, asset, or reference writes")
	}
	if announced != 0 || searchRequests != 0 {
		t.Errorf("failed merge issued %d announcements and %d search requests", announced, searchRequests)
	}
	if f.exists(asset) {
		assertMergeStoredBytes(t, f.app, asset, "file", raw)
	} else {
		waitForMergeFileRemoval(t, f.app, asset, "file")
		t.Error("merge deleted the original asset and its stored JPEG")
	}
}

func assertChildPhotoMergeDeleted(t *testing.T, f *recordHooksFixture, asset *core.Record) {
	t.Helper()
	if f.exists(asset) {
		t.Errorf("unexpected surviving asset %s", asset.Id)
		return
	}
	waitForMergeFileRemoval(t, f.app, asset, "file")
}
