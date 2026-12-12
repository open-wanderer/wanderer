package importer

import (
	"context"
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"

	"pocketbase/pluginsystem"
	"pocketbase/util"
)

func TestCancelledPhotoImportCanRetryWithoutPartialRecords(t *testing.T) {
	for _, phase := range []string{"trail transfer", "waypoint transfer", "persistence"} {
		t.Run(phase, func(t *testing.T) {
			app, actor := newTrailPhotoLimitTestApp(t)
			original := fetchPublicPluginMedia
			t.Cleanup(func() { fetchPublicPluginMedia = original })
			takenAt := time.Date(2026, 1, 1, 3, 0, 0, 0, time.UTC)
			photo := func(id string) pluginsystem.Photo {
				return pluginsystem.Photo{ExternalID: id, Filename: id + ".jpg", TakenAt: &takenAt, Source: pluginsystem.MediaSource{Type: "url", URL: "https://b.example/" + id + ".jpg"}}
			}
			item := pluginsystem.TrailImport{Source: pluginsystem.TrailImportSource{Provider: "komoot", ExternalID: "cancelled-import"}, Name: "Photo route", Track: gpxTrack(), Photos: []pluginsystem.Photo{photo("first"), photo("second")}, Waypoints: []pluginsystem.Waypoint{{Name: "Point", Lat: 46, Lon: 8, Photos: []pluginsystem.Photo{photo("point-first"), photo("point-second")}}}}
			public := "public"
			item.Privacy = &public
			opts := Options{UserID: "owner", ActorID: actor.Id, Manifest: pluginsystem.Manifest{ID: "komoot"}}
			assets, err := app.FindCollectionByNameOrId("assets")
			if err != nil {
				t.Fatal(err)
			}
			assets.Fields.Add(&core.DateField{Name: "taken_at"})
			if err := app.Save(assets); err != nil {
				t.Fatal(err)
			}
			existing := core.NewRecord(assets)
			file, err := filesystem.NewFileFromBytes([]byte("existing photo bytes"), "existing.jpg")
			if err != nil {
				t.Fatal(err)
			}
			existing.Load(map[string]any{"type": "photo", "storage_mode": "copy", "author": actor.Id, "external_provider": "komoot", "external_id": "first", "file": file, "metadata": map[string]any{"caption": "Keep this photo"}})
			if err := app.Save(existing); err != nil {
				t.Fatal(err)
			}
			existingFile, existingMetadata := existing.GetString("file"), existing.GetString("metadata")
			ctx, cancel := context.WithCancel(t.Context())
			defer cancel()
			created, published := 0, 0
			app.OnRecordAfterCreateSuccess("trails").BindFunc(func(e *core.RecordEvent) error { created++; return e.Next() })
			app.OnRecordAfterUpdateSuccess("trails").BindFunc(func(e *core.RecordEvent) error {
				if e.Record.GetBool("public") {
					published++
				}
				return e.Next()
			})
			interrupted := false
			cancelOn := "/second.jpg"
			if phase == "waypoint transfer" {
				cancelOn = "/point-second.jpg"
			}
			fetchPublicPluginMedia = func(_ context.Context, url string, _ int64) (*util.SafeFetchResult, error) {
				if phase != "persistence" && !interrupted && strings.HasSuffix(url, cancelOn) {
					interrupted = true
					cancel()
					return nil, ctx.Err()
				}
				return &util.SafeFetchResult{Body: []byte("downloaded photo bytes"), ContentType: "image/jpeg", FinalURL: url}, nil
			}
			if phase == "persistence" {
				app.OnRecordCreate("waypoint_assets").BindFunc(func(e *core.RecordEvent) error {
					if err := e.Next(); err != nil {
						return err
					}
					if !interrupted {
						reused, err := e.App.FindRecordById("assets", existing.Id)
						if err != nil {
							return err
						}
						if !reused.GetDateTime("taken_at").Time().Equal(takenAt) {
							t.Error("cancelled transaction did not exercise an update of the reused asset")
						}
						interrupted = true
						cancel()
					}
					return nil
				})
			}
			result, err := ImportTrail(ctx, app, item, opts)
			if !errors.Is(err, context.Canceled) || result != nil || !interrupted {
				t.Fatalf("cancelled import result=%+v error=%v interrupted=%t", result, err, interrupted)
			}
			for _, collection := range []string{"trails", "trail_external_reference", "trail_assets", "waypoints", "waypoint_assets"} {
				records, err := app.FindAllRecords(collection)
				if err != nil || len(records) != 0 {
					t.Fatalf("cancelled import left %s records=%d error=%v", collection, len(records), err)
				}
			}
			records, err := app.FindAllRecords("assets")
			if err != nil || len(records) != 1 || records[0].Id != existing.Id || records[0].GetString("file") != existingFile || records[0].GetString("metadata") != existingMetadata || !records[0].GetDateTime("taken_at").IsZero() {
				t.Fatalf("preexisting asset changed: records=%v error=%v", records, err)
			}
			if created != 0 || published != 0 {
				t.Fatalf("cancelled import reached committed hooks: created=%d published=%d", created, published)
			}
			result, err = ImportTrail(t.Context(), app, item, opts)
			if err != nil || result == nil || !result.Created || result.Skipped {
				t.Fatalf("retry result=%+v error=%v", result, err)
			}
			for collection, want := range map[string]int{"trails": 1, "trail_external_reference": 1, "trail_assets": 2, "waypoints": 1, "waypoint_assets": 2, "assets": 4} {
				records, err := app.FindAllRecords(collection)
				if err != nil || len(records) != want {
					t.Fatalf("retry %s records=%d want=%d error=%v", collection, len(records), want, err)
				}
			}
			trail, err := app.FindRecordById("trails", result.TrailID)
			if err != nil || !trail.GetBool("public") || created != 1 || published != 1 {
				t.Fatalf("retry visibility/hooks trail=%v error=%v created=%d published=%d", trail, err, created, published)
			}
			again, err := ImportTrail(t.Context(), app, item, opts)
			if err != nil || again == nil || !again.Skipped || again.TrailID != result.TrailID {
				t.Fatalf("repeat import result=%+v error=%v", again, err)
			}
		})
	}
}

func TestCancelledImportRollsBackAfterLastWriteWithoutChildren(t *testing.T) {
	app, actor := newTrailPhotoLimitTestApp(t)
	ctx, cancel := context.WithCancel(t.Context())
	defer cancel()
	var uploadedPath string
	app.OnRecordCreate("trail_external_reference").BindFunc(func(e *core.RecordEvent) error {
		if err := e.Next(); err != nil {
			return err
		}
		// With no optional children this is the last record write. Both rows
		// and the GPX exist in the transaction before we expire the context.
		if !e.App.IsTransactional() {
			t.Error("reference wasn't saved in the import transaction")
		}
		if _, err := e.App.FindRecordById("trail_external_reference", e.Record.Id); err != nil {
			return err
		}
		trail, err := e.App.FindRecordById("trails", e.Record.GetString("trail"))
		if err != nil {
			return err
		}
		uploadedPath = filepath.Join(e.App.DataDir(), "storage", trail.BaseFilesPath(), trail.GetString("gpx"))
		if _, err := os.Stat(uploadedPath); err != nil {
			return err
		}
		cancel()
		return nil
	})
	app.OnRecordAfterUpdateSuccess("trails").BindFunc(func(e *core.RecordEvent) error {
		t.Error("cancelled import attempted to publish a trail")
		return e.Next()
	})

	privacy := "public"
	item := pluginsystem.TrailImport{
		Source: pluginsystem.TrailImportSource{Provider: "test", ExternalID: "last-write"},
		Name:   "Trail without children", Privacy: &privacy, Track: gpxTrack(),
	}
	result, err := ImportTrail(ctx, app, item, Options{UserID: "owner", ActorID: actor.Id})
	if result != nil || !errors.Is(err, context.Canceled) || uploadedPath == "" {
		t.Fatalf("import after last write: result=%+v, err=%v, written GPX=%q", result, err, uploadedPath)
	}
	for _, name := range []string{"trails", "trail_external_reference"} {
		records, err := app.FindAllRecords(name)
		if err != nil || len(records) != 0 {
			t.Fatalf("rollback left %d %s: %v", len(records), name, err)
		}
	}
	if _, err := os.Stat(uploadedPath); !errors.Is(err, fs.ErrNotExist) {
		t.Fatalf("rollback left an uploaded GPX at %s (stat error = %v)", uploadedPath, err)
	}
}
