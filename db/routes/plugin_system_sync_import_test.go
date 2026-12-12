package routes

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"image"
	"image/png"
	"os"
	"path/filepath"
	"slices"
	"testing"
	"time"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"

	"pocketbase/hooks"
	"pocketbase/pluginsystem"
	"pocketbase/util"
)

func TestManualSyncTimeoutRetriesUncommittedImportAndKeepsCommittedPublication(t *testing.T) {
	f := newPluginSyncIntegrationFixture(t, nil)
	originalTimeout := pluginSyncTimeout
	pluginSyncTimeout = 2 * time.Second
	t.Cleanup(func() { pluginSyncTimeout = originalTimeout })
	const (
		beforeCommit = iota
		afterCommit
		finishBatch
	)
	phase := beforeCommit
	public := "public"
	first := pluginSyncIntegrationItem("first", "Public ridge")
	first.Privacy = &public
	first.Waypoints = []pluginsystem.Waypoint{{Name: "Hut", Lat: 46.5, Lon: 7.5}}
	second := pluginSyncIntegrationItem("second", "Private ridge")
	list := pluginSystemListOutput{Items: []pluginsystem.TrailSummary{{Source: first.Source}, {Source: second.Source}}}
	var runContext context.Context
	var detailCalls []string
	usePluginSyncIntegrationRuntime(t, syncLimitTestSession{call: func(ctx context.Context, export string, data []byte) ([]byte, error) {
		switch export {
		case "list_routes_v1":
			return json.Marshal(list)
		case "get_route_detail_v1":
			var input pluginSystemDetailInput
			if err := json.Unmarshal(data, &input); err != nil {
				return nil, err
			}
			runContext = ctx
			id := input.Summary.Source.ExternalID
			detailCalls = append(detailCalls, id)
			switch id {
			case first.Source.ExternalID:
				return json.Marshal(pluginSystemDetailOutput{Item: first})
			case second.Source.ExternalID:
				return json.Marshal(pluginSystemDetailOutput{Item: second})
			}
		}
		return nil, fmt.Errorf("unexpected plugin call %q", export)
	}})

	var pngData bytes.Buffer
	if err := png.Encode(&pngData, image.NewRGBA(image.Rect(0, 0, 2, 2))); err != nil {
		t.Fatal(err)
	}
	var stagedPaths []string
	var durable bool
	f.app.OnRecordCreate("waypoints").BindFunc(func(e *core.RecordEvent) error {
		if err := e.Next(); err != nil {
			return err
		}
		if !e.App.IsTransactional() {
			return errors.New("waypoint was written outside the import transaction")
		}
		// Stage provider photos via the real asset writer inside the import
		// transaction. Importer tests exercise download preparation itself;
		// this route fixture needs no exception to trusted connector policy.
		trailID := e.Record.GetString("trail")
		for _, target := range []struct{ filename, waypoint string }{{"cover.png", ""}, {"hut.png", e.Record.Id}} {
			file, err := filesystem.NewFileFromBytes(pngData.Bytes(), target.filename)
			if err != nil {
				return err
			}
			asset, err := util.CreatePhotoAsset(e.App, util.PhotoAssetInput{
				Trail: trailID, Waypoint: target.waypoint, File: file, Author: f.actor.Id,
			})
			if err != nil {
				return err
			}
			if phase == beforeCommit {
				stagedPaths = append(stagedPaths, filepath.Join(e.App.DataDir(), "storage", asset.BaseFilesPath(), asset.GetString("file")))
			}
		}
		if phase == beforeCommit {
			trail, err := e.App.FindRecordById("trails", trailID)
			if err != nil {
				return err
			}
			stagedPaths = append(stagedPaths, filepath.Join(e.App.DataDir(), "storage", trail.BaseFilesPath(), trail.GetString("gpx")))
			for _, path := range stagedPaths {
				if info, err := os.Stat(path); err != nil || !info.Mode().IsRegular() {
					t.Errorf("uncommitted file not staged at %s: %v", path, err)
				}
			}
			<-runContext.Done()
		}
		return nil
	})
	f.app.OnRecordAfterCreateSuccess("trails").BindFunc(hooks.CreateTrailHandler(f.search, f.updates))
	f.app.OnRecordAfterCreateSuccess("trails").BindFunc(func(e *core.RecordEvent) error {
		if phase == afterCommit {
			// The hook is emitted only once the private import committed.
			if e.App.IsTransactional() || e.Record.GetBool("public") {
				return errors.New("import did not commit privately before publication")
			}
			durable = true
			<-runContext.Done()
		}
		return e.Next()
	})
	f.app.OnRecordAfterUpdateSuccess("trails").BindFunc(hooks.UpdateTrailHandler(f.search, f.updates))

	count := func(name string, want int) {
		t.Helper()
		records, err := f.app.FindAllRecords(name)
		if err != nil || len(records) != want {
			t.Fatalf("%s: got %d records, want %d: %v", name, len(records), want, err)
		}
	}
	requireTimeout := func() {
		t.Helper()
		instance := f.storedInstance(t)
		if code := pluginsystem.JSONMapFromRecord(instance, "last_error")["code"]; code != "sync_timeout" || instance.GetString("status") != "configured" || !instance.GetDateTime("retry_not_before").IsZero() {
			t.Fatalf("manual timeout changed connection or backoff: %v", instance.PublicExport())
		}
	}
	f.manualSync(t, f.updates.EnqueueCreate)
	requireTimeout()
	if len(stagedPaths) != 3 || !slices.Equal(detailCalls, []string{"first"}) {
		t.Fatalf("did not stop after staging the first item: files=%v calls=%v", stagedPaths, detailCalls)
	}
	for _, name := range []string{"trails", "trail_external_reference", "trail_assets", "waypoints", "waypoint_assets", "assets", "activitypub_activities"} {
		count(name, 0)
	}
	for _, path := range stagedPaths {
		if _, err := os.Stat(path); !errors.Is(err, os.ErrNotExist) {
			t.Errorf("rollback left a file at %s: %v", path, err)
		}
	}
	if err := f.app.OnTerminate().Trigger(&core.TerminateEvent{App: f.app}); err != nil {
		t.Fatal(err)
	}
	count("activitypub_activities", 0)

	phase = afterCommit
	f.manualSync(t, f.updates.EnqueueCreate)
	requireTimeout()
	if !durable || !slices.Equal(detailCalls, []string{"first", "first"}) {
		t.Fatalf("timeout did not leave the second item for a later sync: durable=%t calls=%v", durable, detailCalls)
	}
	for name, want := range map[string]int{"trails": 1, "trail_external_reference": 1, "trail_assets": 1, "waypoints": 1, "waypoint_assets": 1, "assets": 2, "activitypub_activities": 0} {
		count(name, want)
	}
	ref, err := f.app.FindFirstRecordByData("trail_external_reference", "external_id", "first")
	if err != nil {
		t.Fatal(err)
	}
	trail, err := f.app.FindRecordById("trails", ref.GetString("trail"))
	if err != nil || !trail.GetBool("public") || trail.GetString("iri") == "" {
		t.Fatalf("first trail was not published after commit: trail=%v err=%v", trail, err)
	}
	waypoint, err := f.app.FindFirstRecordByData("waypoints", "trail", trail.Id)
	if err != nil {
		t.Fatal(err)
	}
	photos, err := util.PhotoAssetsForTarget(f.app, "waypoint", waypoint.Id, -1)
	if err != nil || len(photos) != 1 {
		t.Fatalf("waypoint photos = %v, err=%v", photos, err)
	}
	links, err := f.app.FindAllRecords("trail_assets", dbx.HashExp{"trail": trail.Id})
	if err != nil || len(links) != 1 {
		t.Fatalf("trail photo links = %v, err=%v", links, err)
	}
	cover, err := f.app.FindRecordById("assets", links[0].GetString("asset"))
	if err != nil {
		t.Fatal(err)
	}
	urls, err := util.TrailThumbnailURLs(f.app, []*core.Record{trail}, os.Getenv("ORIGIN"))
	if want := util.AssetPublicMediaURL(cover, os.Getenv("ORIGIN")); err != nil || want == "" || urls[trail.Id] != want {
		t.Fatalf("cover after retry = %q, want %q, err=%v", urls[trail.Id], want, err)
	}
	object := f.flushOneCreate(t)
	if object["id"] != trail.GetString("iri") || object["attachment"] == nil {
		t.Fatalf("publication did not advertise the committed trail and its attachments: %v", object)
	}

	phase = finishBatch
	f.manualSync(t, f.updates.EnqueueCreate)
	if !slices.Equal(detailCalls, []string{"first", "first", "second"}) {
		t.Fatalf("next sync didn't deduplicate the committed item: %v", detailCalls)
	}
	count("trails", 2)
	count("trail_external_reference", 2)
	if object := f.flushOneCreate(t); object["id"] != trail.GetString("iri") {
		t.Fatalf("retry changed the one published object: %v", object)
	}
}
