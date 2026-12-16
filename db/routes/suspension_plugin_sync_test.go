package routes

import (
	"context"
	"encoding/json"
	"errors"
	"slices"
	"testing"
	"time"

	"github.com/meilisearch/meilisearch-go"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/types"

	"pocketbase/pluginsystem"
)

type suspendedSyncWorld struct {
	t      *testing.T
	app    *core.BaseApp
	users  map[string]*core.Record
	actors map[string]*core.Record
}

// newSuspendedSyncWorld has two users with a local actor each, on the real
// schema.
func newSuspendedSyncWorld(t *testing.T) *suspendedSyncWorld {
	t.Helper()
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", "fde406459dc1f6ca6f348e1f44a9a2af")
	w := &suspendedSyncWorld{t: t, app: newRemoteRealSchemaApp(t),
		users: map[string]*core.Record{}, actors: map[string]*core.Record{}}
	users, err := w.app.FindCollectionByNameOrId("users")
	if err != nil {
		t.Fatal(err)
	}
	actors, err := w.app.FindCollectionByNameOrId("activitypub_actors")
	if err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"a", "b"} {
		user := core.NewRecord(users)
		user.SetEmail(name + "@example.com")
		user.SetPassword("password-12345")
		user.Set("username", name)
		user.SetVerified(true)
		if err := w.app.SaveNoValidate(user); err != nil {
			t.Fatal(err)
		}
		actor := core.NewRecord(actors)
		actor.Set("user", user.Id)
		actor.Set("preferred_username", name)
		actor.Set("iri", "https://example.com/api/v1/activitypub/user/"+name)
		actor.Set("is_local", true)
		if err := w.app.SaveNoValidate(actor); err != nil {
			t.Fatal(err)
		}
		w.users[name], w.actors[name] = user, actor
	}
	return w
}

func (w *suspendedSyncWorld) instance(name string) *core.Record {
	w.t.Helper()
	collection, err := w.app.FindCollectionByNameOrId("plugin_instances")
	if err != nil {
		w.t.Fatal(err)
	}
	record := core.NewRecord(collection)
	record.Set("user", w.users[name].Id)
	record.Set("plugin_id", "komoot")
	record.Set("enabled", true)
	record.Set("status", "configured")
	if err := w.app.SaveNoValidate(record); err != nil {
		w.t.Fatal(err)
	}
	return record
}

func (w *suspendedSyncWorld) stored(instance *core.Record) *core.Record {
	w.t.Helper()
	record, err := w.app.FindRecordById("plugin_instances", instance.Id)
	if err != nil {
		w.t.Fatal(err)
	}
	return record
}

func (w *suspendedSyncWorld) setSuspended(name string, suspended bool) {
	w.t.Helper()
	at := ""
	if suspended {
		at = types.NowDateTime().String()
	}
	if _, err := w.app.DB().NewQuery("UPDATE activitypub_actors SET suspended_at = {:at} WHERE id = {:id}").
		Bind(dbx.Params{"at": at, "id": w.actors[name].Id}).Execute(); err != nil {
		w.t.Fatal(err)
	}
}

func suspendedSyncPlugin() pluginsystem.LocalPlugin {
	plugin := pluginsystem.LocalPlugin{}
	plugin.Manifest.ID = "komoot"
	plugin.Manifest.Capabilities = []pluginsystem.CapabilityManifest{
		{Name: "list_routes", Version: "v1", Export: "list_routes_v1"},
		{Name: "get_route_detail", Version: "v1", Export: "get_route_detail_v1"},
	}
	return plugin
}

func TestSuspensionPluginSync(t *testing.T) {
	t.Run("the cron leaves out a suspended user and syncs the others", func(t *testing.T) {
		w := newSuspendedSyncWorld(t)
		a, b := w.instance("a"), w.instance("b")
		var synced []string
		usePluginInstanceSync(t, func(_ context.Context, _ core.App, _ meilisearch.ServiceManager, _ pluginsystem.LocalPlugin, instance *core.Record) (*pluginSystemSyncResult, error) {
			synced = append(synced, instance.Id)
			return &pluginSystemSyncResult{}, nil
		})
		run := func() []string {
			t.Helper()
			synced = nil
			instances, err := pluginInstances(w.app, "komoot")
			if err != nil {
				t.Fatal(err)
			}
			if err := syncPluginInstancesOneByOne(t.Context(), w.app, nil, pluginsystem.LocalPlugin{}, instances); err != nil {
				t.Fatal(err)
			}
			slices.Sort(synced)
			return synced
		}

		w.setSuspended("a", true)
		listed, err := pluginInstances(w.app, "komoot")
		if err != nil || len(listed) != 1 || listed[0].Id != b.Id {
			t.Fatalf("pluginInstances lists %d instances (err %v), want only %s", len(listed), err, b.Id)
		}
		if got := run(); !slices.Equal(got, []string{b.Id}) {
			t.Fatalf("a run while a is suspended synced %v, want only %s", got, b.Id)
		}
		// The instance is as the user left it.
		stored := w.stored(a)
		if !stored.GetBool("enabled") || stored.GetString("status") != "configured" {
			t.Fatalf("suspension changed the instance: enabled=%v status=%q", stored.GetBool("enabled"), stored.GetString("status"))
		}

		w.setSuspended("a", false)
		want := []string{a.Id, b.Id}
		slices.Sort(want)
		if got := run(); !slices.Equal(got, want) {
			t.Fatalf("the run after the lift synced %v, want %v", got, want)
		}
	})

	t.Run("an instance listed before the suspension is not synced", func(t *testing.T) {
		w := newSuspendedSyncWorld(t)
		a := w.instance("a")
		listed, err := pluginInstances(w.app, "komoot")
		if err != nil || len(listed) != 1 {
			t.Fatalf("listed %d instances, err %v", len(listed), err)
		}
		w.setSuspended("a", true)
		usePluginInstanceSync(t, func(context.Context, core.App, meilisearch.ServiceManager, pluginsystem.LocalPlugin, *core.Record) (*pluginSystemSyncResult, error) {
			t.Error("synced an instance of a suspended user")
			return &pluginSystemSyncResult{}, nil
		})
		if err := syncPluginInstancesOneByOne(t.Context(), w.app, nil, pluginsystem.LocalPlugin{}, listed); err != nil {
			t.Fatal(err)
		}
		if stored := w.stored(a); stored.GetString("status") != "configured" {
			t.Fatalf("status = %q", stored.GetString("status"))
		}
	})

	t.Run("a suspension during a sync stops it and the next run syncs it", func(t *testing.T) {
		w := newSuspendedSyncWorld(t)
		instance := w.instance("a")
		plugin := suspendedSyncPlugin()
		list, err := json.Marshal(pluginSystemListOutput{Items: []pluginsystem.TrailSummary{
			{Source: pluginsystem.TrailImportSource{Provider: "komoot", ExternalID: "one"}},
		}})
		if err != nil {
			t.Fatal(err)
		}
		empty, _ := json.Marshal(pluginSystemListOutput{})

		lists, details := 0, 0
		suspendDuringList := true
		session := syncLimitTestSession{call: func(_ context.Context, export string, _ []byte) ([]byte, error) {
			if export != "list_routes_v1" {
				details++
				return nil, errors.New("detail requested")
			}
			lists++
			if suspendDuringList {
				w.setSuspended("a", true)
				return list, nil
			}
			return empty, nil
		}}
		original := pluginRuntimeFor
		pluginRuntimeFor = func(pluginsystem.LocalPlugin) (pluginsystem.Runtime, error) {
			return &reopenTestRuntime{session: session}, nil
		}
		t.Cleanup(func() { pluginRuntimeFor = original })

		_, err = syncPluginInstance(t.Context(), w.app, nil, plugin, w.stored(instance))
		if !errors.Is(err, errPluginInstanceSwitchedOff) {
			t.Fatalf("sync returned %v, want it to stop as a switch-off does", err)
		}
		if lists != 1 || details != 0 {
			t.Fatalf("calls after the suspension: lists=%d details=%d", lists, details)
		}
		stored := w.stored(instance)
		if !stored.GetBool("enabled") || stored.GetString("status") != "configured" ||
			len(pluginsystem.JSONMapFromRecord(stored, "last_error")) != 0 ||
			!stored.GetDateTime("retry_not_before").IsZero() || !stored.GetDateTime("last_sync_at").IsZero() {
			t.Fatalf("the stopped sync changed the instance: enabled=%v status=%q last_error=%v retry=%v last_sync=%v",
				stored.GetBool("enabled"), stored.GetString("status"), stored.Get("last_error"),
				stored.GetDateTime("retry_not_before"), stored.GetDateTime("last_sync_at"))
		}

		w.setSuspended("a", false)
		suspendDuringList = false
		started := time.Now()
		if _, err := syncPluginInstance(t.Context(), w.app, nil, plugin, w.stored(instance)); err != nil {
			t.Fatalf("sync after the lift: %v", err)
		}
		stored = w.stored(instance)
		if stored.GetString("status") != "configured" || stored.GetDateTime("last_sync_at").Time().Before(started.Add(-time.Second)) {
			t.Fatalf("the sync after the lift did not complete: status=%q last_sync=%v", stored.GetString("status"), stored.GetDateTime("last_sync_at"))
		}
	})
}
