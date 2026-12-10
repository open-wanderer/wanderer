package routes

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"reflect"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/pocketbase/pocketbase/core"

	"pocketbase/pluginsystem"
)

func newDetailRecoveryFixture(t *testing.T) (*pluginInstanceFixture, *core.Record, pluginsystem.LocalPlugin) {
	t.Helper()
	f := newPluginInstanceFixture(t)
	actors := core.NewBaseCollection("activitypub_actors")
	actors.Fields.Add(&core.TextField{Name: "user"})
	trails := core.NewBaseCollection("trails")
	trails.Fields.Add(&core.TextField{Name: "name"}, &core.TextField{Name: "author"}, &core.FileField{Name: "gpx", MaxSelect: 1})
	refs := core.NewBaseCollection("trail_external_reference")
	refs.Fields.Add(&core.TextField{Name: "trail"}, &core.TextField{Name: "user"}, &core.TextField{Name: "provider"},
		&core.TextField{Name: "external_id"}, &core.AutodateField{Name: "created", OnCreate: true})
	for _, collection := range []*core.Collection{actors, trails, refs} {
		if err := f.app.Save(collection); err != nil {
			t.Fatal(err)
		}
	}
	actor := core.NewRecord(actors)
	actor.Set("user", f.ownerID)
	if err := f.app.Save(actor); err != nil {
		t.Fatal(err)
	}
	plugin := pluginsystem.LocalPlugin{Manifest: pluginsystem.Manifest{ID: "komoot"}}
	for _, descriptor := range syncCapabilityDescriptors {
		for _, name := range []string{descriptor.CapabilityName, descriptor.DetailName} {
			plugin.Manifest.Capabilities = append(plugin.Manifest.Capabilities, pluginsystem.CapabilityManifest{
				Name: name, Version: descriptor.Version, Export: name,
			})
		}
	}
	return f, f.stored(t, f.instance(t, true, time.Time{})), plugin
}

type detailRecoveryTestRuntime struct {
	pluginsystem.UnavailableRuntime
	open func(context.Context, pluginsystem.RequestPolicyContext) (pluginsystem.RuntimeSession, error)
}

func (r detailRecoveryTestRuntime) OpenSession(ctx context.Context, _ pluginsystem.LocalPlugin, policy pluginsystem.RequestPolicyContext) (pluginsystem.RuntimeSession, error) {
	return r.open(ctx, policy)
}

func useDetailRecoveryRuntime(t *testing.T, open func(context.Context, pluginsystem.RequestPolicyContext) (pluginsystem.RuntimeSession, error)) {
	t.Helper()
	original := pluginRuntimeFor
	pluginRuntimeFor = func(pluginsystem.LocalPlugin) (pluginsystem.Runtime, error) {
		return detailRecoveryTestRuntime{open: open}, nil
	}
	t.Cleanup(func() { pluginRuntimeFor = original })
}

func detailRecoveryList(hasMore bool, ids ...string) ([]byte, error) {
	list := pluginSystemListOutput{HasMore: hasMore}
	if hasMore {
		list.State = map[string]any{"next": true}
	}
	for _, id := range ids {
		list.Items = append(list.Items, pluginsystem.TrailSummary{Source: pluginsystem.TrailImportSource{ExternalID: id}})
	}
	return json.Marshal(list)
}

func detailRecoveryInput(t *testing.T, data []byte) pluginSystemDetailInput {
	t.Helper()
	var request pluginSystemDetailInput
	if err := json.Unmarshal(data, &request); err != nil {
		t.Fatal(err)
	}
	return request
}

func detailRecoveryItem(summary pluginsystem.TrailSummary) ([]byte, error) {
	return json.Marshal(pluginSystemDetailOutput{Item: pluginsystem.TrailImport{
		Name: summary.Source.ExternalID, Source: summary.Source, Kind: "planned",
		Track: pluginsystem.Track{Format: "gpx", ContentBase64: base64.StdEncoding.EncodeToString([]byte(syncWorkerTrack))},
	}})
}

func checkDetailRecoveryImports(t *testing.T, app core.App, want ...string) {
	t.Helper()
	trails, err := app.FindAllRecords("trails")
	if err != nil || len(trails) != len(want) {
		t.Fatalf("trails=%d, want %d: %v", len(trails), len(want), err)
	}
	refs, err := app.FindAllRecords("trail_external_reference")
	if err != nil {
		t.Fatal(err)
	}
	var ids []string
	for _, ref := range refs {
		ids = append(ids, ref.GetString("external_id"))
	}
	slices.Sort(ids)
	if !slices.Equal(ids, want) {
		t.Fatalf("imported external IDs=%v, want %v", ids, want)
	}
}

const detailRecoveryPrivateDiagnostic = "private worker stderr or provider secret"

var detailRecoveryFatal = pluginsystem.RuntimeSessionFatalError{Err: errors.New(detailRecoveryPrivateDiagnostic)}

func TestPluginSyncRecoversFatalDetailBeforeImportAndDeduplicates(t *testing.T) {
	f, instance, plugin := newDetailRecoveryFixture(t)
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", strings.Repeat("x", 32))
	instance.Set("auth", map[string]any{"password": "test-auth"})
	instance.Set("config", map[string]any{"plugin": map[string]any{"after": "test-option"}})
	if err := f.app.Save(instance); err != nil {
		t.Fatal(err)
	}
	plugin.Manifest.Permissions.Network.Connectors = []pluginsystem.ConnectorTargetPermission{
		{Name: "provider", Type: pluginsystem.ConnectorTypePublicAPI, FixedBaseURL: "https://example.test"},
	}

	opens, closes := 0, 0
	var firstInput []byte
	var firstPolicy pluginsystem.RequestPolicyContext
	var details []string
	useDetailRecoveryRuntime(t, func(_ context.Context, policy pluginsystem.RequestPolicyContext) (pluginsystem.RuntimeSession, error) {
		opens++
		worker := opens
		if closes != worker-1 {
			t.Fatal("replacement opened before the previous worker closed")
		}
		if worker == 1 {
			firstPolicy = policy
			if policy.HostAuth["password"] != "test-auth" || policy.Connectors["provider"].BaseURL == "" {
				t.Fatal("missing host auth or connector policy")
			}
		} else if !reflect.DeepEqual(policy, firstPolicy) {
			t.Fatal("replacement received a different request policy")
		}
		return &syncRenewalTestSession{
			onClose: func() { closes++ },
			RuntimeSession: assetImportBatchTestSession{call: func(_ context.Context, export string, data []byte, options pluginsystem.RuntimeCallOptions) ([]byte, error) {
				switch export {
				case "list_routes":
					return detailRecoveryList(false, "already", "recover", "later")
				case "list_activities":
					return detailRecoveryList(false)
				}
				input := detailRecoveryInput(t, data)
				id := input.Summary.Source.ExternalID
				details = append(details, fmt.Sprintf("%d/%s", worker, id))
				if options.MaxHostRequests != pluginsystem.DetailMaxHostRequestsPerCall ||
					input.Auth["password"] != "test-auth" || input.Options["after"] != "test-option" {
					t.Fatal("detail call lost its host request budget, auth or options")
				}
				if id == "recover" {
					checkDetailRecoveryImports(t, f.app, "already")
					if worker == 1 {
						firstInput = slices.Clone(data)
						return nil, detailRecoveryFatal
					}
					if worker != 2 || !bytes.Equal(data, firstInput) {
						t.Fatal("detail retry did not use the same input on a fresh worker")
					}
				}
				return detailRecoveryItem(input.Summary)
			}},
		}, nil
	})

	result, err := syncPluginInstance(t.Context(), f.app, nil, plugin, instance, nil)
	if err != nil || result == nil || result.Imported != 3 || result.Skipped != 0 {
		t.Fatalf("successful recovery: result=%#v, err=%v", result, err)
	}
	checkDetailRecoveryImports(t, f.app, "already", "later", "recover")
	instance = f.stored(t, instance.Id)
	result, err = syncPluginInstance(t.Context(), f.app, nil, plugin, instance, nil)
	if err != nil || result == nil || result.Imported != 0 || result.Skipped != 3 {
		t.Fatalf("rerun dedup: result=%#v, err=%v", result, err)
	}
	checkDetailRecoveryImports(t, f.app, "already", "later", "recover")
	if want := []string{"1/already", "1/recover", "2/recover", "2/later"}; !slices.Equal(details, want) || opens != 3 || closes != 3 {
		t.Fatalf("detail calls=%v, want %v (opened=%d closed=%d)", details, want, opens, closes)
	}
}

func TestPluginSyncResolvesFatalDetailGapsWhenSourceReappears(t *testing.T) {
	missed := pluginsystem.TrailImportSource{ExternalID: "reappeared", URL: "https://example.test/old"}
	reappeared := pluginsystem.TrailImportSource{Provider: "komoot", ExternalID: missed.ExternalID, URL: "https://example.test/new"}
	otherProvider := pluginsystem.TrailImportSource{Provider: "other", ExternalID: missed.ExternalID, URL: missed.URL}
	otherID := pluginsystem.TrailImportSource{Provider: "komoot", ExternalID: "different-item"}
	for _, scenario := range []struct {
		name       string
		misses     []pluginsystem.TrailImportSource
		summary    pluginsystem.TrailImportSource
		detail     pluginsystem.TrailImportSource
		incomplete bool
	}{
		{"same_source", []pluginsystem.TrailImportSource{missed}, reappeared, reappeared, false},
		{"other_provider_still_missing", []pluginsystem.TrailImportSource{otherProvider, missed}, reappeared, reappeared, true},
		{"different_detail_does_not_resolve_summary", []pluginsystem.TrailImportSource{missed}, reappeared, otherID, true},
		{"detail_source_resolves_gap", []pluginsystem.TrailImportSource{missed}, otherProvider, reappeared, false},
	} {
		t.Run(scenario.name, func(t *testing.T) {
			f, instance, plugin := newDetailRecoveryFixture(t)
			instance.Set("last_error", map[string]any{"code": "sync_incomplete"})
			if err := f.app.Save(instance); err != nil {
				t.Fatal(err)
			}

			firstPage := pluginSystemListOutput{HasMore: true, State: map[string]any{"next": true}}
			for _, source := range scenario.misses {
				firstPage.Items = append(firstPage.Items, pluginsystem.TrailSummary{Source: source})
			}
			nextPage, failedDetails := false, 0
			useDetailRecoveryRuntime(t, func(context.Context, pluginsystem.RequestPolicyContext) (pluginsystem.RuntimeSession, error) {
				return syncLimitTestSession{call: func(_ context.Context, export string, data []byte) ([]byte, error) {
					switch export {
					case "list_routes":
						var input pluginSystemListInput
						if err := json.Unmarshal(data, &input); err != nil {
							t.Fatal(err)
						}
						if input.State["next"] != true {
							return json.Marshal(firstPage)
						}
						nextPage = true
						return json.Marshal(pluginSystemListOutput{Items: []pluginsystem.TrailSummary{{Source: scenario.summary}}})
					case "get_route_detail":
						if !nextPage {
							failedDetails++
							return nil, detailRecoveryFatal
						}
						return detailRecoveryItem(pluginsystem.TrailSummary{Source: scenario.detail})
					case "list_activities":
						return detailRecoveryList(false)
					default:
						t.Fatalf("unexpected export %q", export)
						return nil, nil
					}
				}}, nil
			})

			result, err := syncPluginInstance(t.Context(), f.app, nil, plugin, instance, nil)
			if failedDetails != 2*len(scenario.misses) || result == nil || result.Imported != 1 || result.Skipped != len(scenario.misses) {
				t.Fatalf("failed details=%d, result=%#v, err=%v", failedDetails, result, err)
			}
			checkDetailRecoveryImports(t, f.app, scenario.detail.ExternalID)
			var wantErr error
			if scenario.incomplete {
				wantErr = errPluginSyncIncomplete
			}
			if !errors.Is(err, wantErr) {
				t.Fatalf("sync error=%v, want %v", err, wantErr)
			}
			stored := f.stored(t, instance.Id)
			lastError := pluginsystem.JSONMapFromRecord(stored, "last_error")
			if stored.GetString("status") != "configured" || stored.GetDateTime("last_sync_at").IsZero() != scenario.incomplete ||
				(scenario.incomplete && lastError["code"] != "sync_incomplete") || (!scenario.incomplete && len(lastError) != 0) {
				t.Fatalf("unexpected sync state: status=%q, last_error=%v, last_sync_at=%v",
					stored.GetString("status"), lastError, stored.Get("last_sync_at"))
			}
		})
	}
}

func TestPluginSyncKeepsBoundedReadmissionAfterFatalDetailForPersistedSource(t *testing.T) {
	f, instance, plugin := newDetailRecoveryFixture(t)
	opens, details := 0, 0
	useDetailRecoveryRuntime(t, func(ctx context.Context, _ pluginsystem.RequestPolicyContext) (pluginsystem.RuntimeSession, error) {
		opens++
		if opens > 1 {
			deadline, ok := ctx.Deadline()
			if !ok || time.Until(deadline) > 30*time.Second || ctx.Err() != nil {
				t.Fatalf("replacement admission did not get a short deadline: %s, %v", deadline, ctx.Err())
			}
		}
		return syncLimitTestSession{call: func(_ context.Context, export string, data []byte) ([]byte, error) {
			switch export {
			case "list_routes":
				// The second detail is not covered by the batch's pre-import lookup.
				return detailRecoveryList(false, "saved", "saved")
			case "list_activities":
				return detailRecoveryList(false, "saved")
			case "get_route_detail":
				details++
				if details > 1 {
					return nil, detailRecoveryFatal
				}
				return detailRecoveryItem(detailRecoveryInput(t, data).Summary)
			default:
				t.Fatalf("unexpected export %q", export)
				return nil, nil
			}
		}}, nil
	})

	result, err := syncPluginInstance(t.Context(), f.app, nil, plugin, instance, nil)
	if err != nil || result == nil || result.Imported != 1 || result.Skipped != 2 || opens != 3 || details != 3 {
		t.Fatalf("sync of duplicate: result=%#v, opens=%d, detail calls=%d, err=%v", result, opens, details, err)
	}
	checkDetailRecoveryImports(t, f.app, "saved")
}

func TestPluginSyncBoundsFailedDetailRetriesAcrossPagesAndCapabilities(t *testing.T) {
	f, instance, plugin := newDetailRecoveryFixture(t)
	f.app.OnRecordUpdate().BindFunc(func(e *core.RecordEvent) error {
		if e.Record.Collection().Name == "plugin_instances" && e.Record.GetString("status") == "configured" &&
			pluginsystem.JSONMapFromRecord(e.Record, "last_error")["code"] == "sync_incomplete" && !e.App.IsTransactional() {
			t.Error("incomplete status was saved outside a transaction")
		}
		return e.Next()
	})
	var logs strings.Builder
	app := assetImportLoggingApp{App: f.app, logger: slog.New(slog.NewTextHandler(&logs, nil))}
	attempts := map[string]int{}
	healthy := false
	useDetailRecoveryRuntime(t, func(context.Context, pluginsystem.RequestPolicyContext) (pluginsystem.RuntimeSession, error) {
		dead := false
		return syncLimitTestSession{call: func(_ context.Context, export string, data []byte) ([]byte, error) {
			if dead {
				t.Fatal("export used a worker that returned a fatal error")
			}
			switch export {
			case "list_routes":
				var input pluginSystemListInput
				if err := json.Unmarshal(data, &input); err != nil {
					t.Fatal(err)
				}
				if input.State["next"] == true {
					return detailRecoveryList(false, "miss-c")
				}
				return detailRecoveryList(true, "recover", "miss-a", "miss-b")
			case "list_activities":
				return detailRecoveryList(false, "miss-d", "later")
			}
			input := detailRecoveryInput(t, data)
			id := input.Summary.Source.ExternalID
			attempts[id]++
			if healthy {
				return detailRecoveryItem(input.Summary)
			}
			if id == "miss-b" && attempts[id] == 2 {
				return nil, pluginsystem.PluginCallError{PluginError: pluginsystem.PluginError{Code: "auth_failed", Message: detailRecoveryPrivateDiagnostic}}
			}
			if strings.HasPrefix(id, "miss-") || (id == "recover" && attempts[id] == 1) {
				dead = true
				return nil, detailRecoveryFatal
			}
			return detailRecoveryItem(input.Summary)
		}}, nil
	})

	result, err := syncPluginInstance(t.Context(), app, nil, plugin, instance, nil)
	if !errors.Is(err, errPluginSyncIncomplete) || result == nil || result.Imported != 2 || result.Skipped != 4 {
		t.Fatalf("incomplete sync: result=%#v, err=%v", result, err)
	}
	want := map[string]int{"recover": 2, "miss-a": 2, "miss-b": 2, "miss-c": 2, "miss-d": 1, "later": 1}
	if !reflect.DeepEqual(attempts, want) {
		t.Fatalf("detail calls=%v, want %v", attempts, want)
	}
	checkDetailRecoveryImports(t, f.app, "later", "recover")
	stored := f.stored(t, instance.Id)
	lastError := pluginsystem.JSONMapFromRecord(stored, "last_error")
	if stored.GetString("status") != "configured" || lastError["code"] != "sync_incomplete" ||
		strings.Contains(stored.GetString("last_error"), detailRecoveryPrivateDiagnostic) || strings.Contains(logs.String(), detailRecoveryPrivateDiagnostic) ||
		!stored.GetDateTime("last_sync_at").IsZero() || !stored.GetDateTime("retry_not_before").IsZero() {
		t.Fatalf("unexpected partial status: %q, last_error=%v, retry_not_before=%v, last_sync_at=%v",
			stored.GetString("status"), lastError, stored.Get("retry_not_before"), stored.Get("last_sync_at"))
	}
	for _, wantLog := range []string{
		"provider=komoot external_id=recover reason=worker_fatal_recovered",
		"provider=komoot external_id=miss-a reason=retry_worker_fatal",
		"provider=komoot external_id=miss-b reason=retry_detail_failed",
		"provider=komoot external_id=miss-d reason=retry_budget_exhausted",
	} {
		if !strings.Contains(logs.String(), wantLog) {
			t.Errorf("missing safe retry metadata: %s", wantLog)
		}
	}

	healthy = true
	clear(attempts)
	result, err = syncPluginInstance(t.Context(), app, nil, plugin, stored, nil)
	if err != nil || result == nil || result.Imported != 4 || result.Skipped != 2 {
		t.Fatalf("follow-up sync did not fill the gaps: result=%#v, err=%v", result, err)
	}
	want = map[string]int{"miss-a": 1, "miss-b": 1, "miss-c": 1, "miss-d": 1}
	if !reflect.DeepEqual(attempts, want) {
		t.Fatalf("follow-up detail calls=%v, want only the missing items %v", attempts, want)
	}
	checkDetailRecoveryImports(t, f.app, "later", "miss-a", "miss-b", "miss-c", "miss-d", "recover")
	stored = f.stored(t, instance.Id)
	if stored.GetString("status") != "configured" || len(pluginsystem.JSONMapFromRecord(stored, "last_error")) != 0 ||
		stored.GetDateTime("last_sync_at").IsZero() {
		t.Fatalf("follow-up did not record success: status=%q, last_error=%v, last_sync_at=%v",
			stored.GetString("status"), stored.Get("last_error"), stored.Get("last_sync_at"))
	}
}

func TestPluginSyncDetailAdmissionFailureIsBoundedAndIncomplete(t *testing.T) {
	for _, scenario := range []struct {
		reason string
		err    error
	}{
		{"worker_admission_timeout", fmt.Errorf("%s: %w", detailRecoveryPrivateDiagnostic, context.DeadlineExceeded)},
		{"worker_open_failed", errors.New(detailRecoveryPrivateDiagnostic)},
	} {
		t.Run(scenario.reason, func(t *testing.T) {
			f, instance, plugin := newDetailRecoveryFixture(t)
			var logs strings.Builder
			app := assetImportLoggingApp{App: f.app, logger: slog.New(slog.NewTextHandler(&logs, nil))}
			opens := 0
			useDetailRecoveryRuntime(t, func(ctx context.Context, _ pluginsystem.RequestPolicyContext) (pluginsystem.RuntimeSession, error) {
				opens++
				if opens > 1 {
					deadline, ok := ctx.Deadline()
					if !ok || time.Until(deadline) > 30*time.Second || ctx.Err() != nil {
						t.Fatalf("replacement admission did not get a short deadline: %s, %v", deadline, ctx.Err())
					}
					return nil, scenario.err
				}
				return syncLimitTestSession{call: func(_ context.Context, export string, _ []byte) ([]byte, error) {
					if export == "list_routes" {
						return detailRecoveryList(false, "lost", "later")
					}
					return nil, detailRecoveryFatal
				}}, nil
			})
			_, _, err := syncPluginInstanceLocked(t.Context(), app, nil, plugin, instance.Id, nil)
			if !errors.Is(err, errPluginSyncIncomplete) || opens != 2 || pluginsystem.InstanceBusy(instance.Id) {
				t.Fatalf("admission failure: opens=%d, busy=%v, err=%v", opens, pluginsystem.InstanceBusy(instance.Id), err)
			}
			stored := f.stored(t, instance.Id)
			if lastError := pluginsystem.JSONMapFromRecord(stored, "last_error"); stored.GetString("status") != "configured" ||
				lastError["code"] != "sync_incomplete" || strings.Contains(stored.GetString("last_error"), detailRecoveryPrivateDiagnostic) {
				t.Fatalf("local worker failure became a sync timeout or leaked diagnostics: %q, %v", stored.GetString("status"), lastError)
			}
			if output := logs.String(); strings.Contains(output, detailRecoveryPrivateDiagnostic) ||
				!strings.Contains(output, "provider=komoot external_id=lost reason="+scenario.reason) {
				t.Fatal("admission log leaked diagnostics or missed safe recovery metadata")
			}
			checkDetailRecoveryImports(t, f.app)
		})
	}
}

func TestPluginSyncDoesNotMaskLaterErrorAfterAFatalDetailGap(t *testing.T) {
	for _, phase := range []string{"replacement-timeout", "before-completion", "later-provider-error"} {
		t.Run(phase, func(t *testing.T) {
			f, instance, plugin := newDetailRecoveryFixture(t)
			// End the sync directly after the last routes page.
			plugin.Manifest.Capabilities = plugin.Manifest.Capabilities[:2]
			opens, details := 0, 0
			useDetailRecoveryRuntime(t, func(ctx context.Context, _ pluginsystem.RequestPolicyContext) (pluginsystem.RuntimeSession, error) {
				opens++
				if opens == 3 && phase == "replacement-timeout" {
					<-ctx.Done()
					return nil, detailRecoveryFatal
				}
				return syncLimitTestSession{call: func(ctx context.Context, export string, _ []byte) ([]byte, error) {
					if export == "list_routes" && opens == 1 {
						if phase == "replacement-timeout" {
							return detailRecoveryList(false, "lost", "next")
						}
						return detailRecoveryList(true, "lost")
					}
					if strings.HasPrefix(export, "list_") {
						switch phase {
						case "before-completion":
							<-ctx.Done()
							return detailRecoveryList(false)
						case "later-provider-error":
							return json.Marshal(pluginSystemListOutput{Error: &pluginsystem.PluginError{Code: "rate_limited"}})
						}
					}
					// The first two detail calls are fatal, leaving a gap.
					details++
					return nil, detailRecoveryFatal
				}}, nil
			})
			ctx := t.Context()
			if phase != "later-provider-error" {
				var cancel context.CancelFunc
				ctx, cancel = context.WithTimeout(ctx, 2*time.Second)
				defer cancel()
			}
			_, err := syncPluginInstance(ctx, f.app, nil, plugin, instance, nil)
			if opens != 3 || details != 2 {
				t.Fatalf("did not reach the later failure after the missed detail: opens=%d, details=%d, err=%v", opens, details, err)
			}
			status, code := "configured", "sync_timeout"
			if phase == "later-provider-error" {
				status, code = "rate_limited", "rate_limited"
				if err == nil || errors.Is(err, errPluginSyncIncomplete) {
					t.Fatalf("later list failure became partial success: %v", err)
				}
			} else if !errors.Is(err, context.DeadlineExceeded) {
				t.Fatalf("sync deadline did not win: %v", err)
			}
			stored := f.stored(t, instance.Id)
			if lastError := pluginsystem.JSONMapFromRecord(stored, "last_error"); stored.GetString("status") != status ||
				lastError["code"] != code || !stored.GetDateTime("last_sync_at").IsZero() {
				t.Fatalf("status=%q error=%v last_sync_at=%v; want %s/%s without completion",
					stored.GetString("status"), lastError, stored.Get("last_sync_at"), status, code)
			}
		})
	}
}

func TestPluginSyncFatalDetailRecoveryHonorsStopAndRestore(t *testing.T) {
	for _, phase := range []string{
		"first-detail", "failed-admission", "deleted-during-admission", "switched-off-during-retry", "cancelled-during-retry",
		"switched-off-after-budget", "deleted-after-budget",
	} {
		t.Run(phase, func(t *testing.T) {
			f, instance, plugin := newDetailRecoveryFixture(t)
			afterBudget := strings.HasSuffix(phase, "after-budget")
			deleted := strings.HasPrefix(phase, "deleted-")
			if afterBudget {
				// No later capability or page can detect the switch-off.
				plugin.Manifest.Capabilities = plugin.Manifest.Capabilities[:2]
			}
			ctx, cancel := context.WithCancel(t.Context())
			defer cancel()
			instance.Set("last_error", map[string]any{"code": "previous_error"})
			if err := f.app.Save(instance); err != nil {
				t.Fatal(err)
			}
			switchOff := func() {
				fresh := f.stored(t, instance.Id)
				if deleted {
					if err := f.app.Delete(fresh); err != nil {
						t.Fatal(err)
					}
					return
				}
				fresh.Set("enabled", false)
				// Leave the sync's temporary status in place on switch-off.
				if err := f.app.Save(fresh); err != nil {
					t.Fatal(err)
				}
			}
			opens, details := 0, 0
			useDetailRecoveryRuntime(t, func(context.Context, pluginsystem.RequestPolicyContext) (pluginsystem.RuntimeSession, error) {
				opens++
				if opens == 2 && (phase == "failed-admission" || phase == "deleted-during-admission") {
					switchOff()
					if phase == "failed-admission" {
						return nil, context.DeadlineExceeded
					}
				}
				return syncLimitTestSession{call: func(_ context.Context, export string, data []byte) ([]byte, error) {
					if export == "list_routes" {
						if afterBudget {
							return detailRecoveryList(false, "first", "second", "third", "lost")
						}
						return detailRecoveryList(false, "lost")
					}
					details++
					if afterBudget {
						if id := detailRecoveryInput(t, data).Summary.Source.ExternalID; id == "lost" {
							switchOff()
						}
						return nil, detailRecoveryFatal
					}
					if details == 1 {
						if phase == "first-detail" {
							switchOff()
						}
						return nil, detailRecoveryFatal
					}
					switch phase {
					case "switched-off-during-retry":
						switchOff()
					case "cancelled-during-retry":
						cancel()
					}
					return detailRecoveryItem(detailRecoveryInput(t, data).Summary)
				}}, nil
			})

			result, err := syncPluginInstance(ctx, f.app, nil, plugin, instance, nil)
			wantOpens, wantDetails := 2, 1
			wantErr := errPluginInstanceSwitchedOff
			switch phase {
			case "first-detail":
				wantOpens = 1
			case "switched-off-during-retry":
				wantDetails = 2
			case "cancelled-during-retry":
				wantDetails = 2
				wantErr = context.Canceled
			case "switched-off-after-budget", "deleted-after-budget":
				wantOpens, wantDetails = 7, 7
			}
			if result != nil || !errors.Is(err, wantErr) || opens != wantOpens || details != wantDetails {
				t.Fatalf("sync did not stop as expected: opens=%d, details=%d, result=%#v, err=%v", opens, details, result, err)
			}
			checkDetailRecoveryImports(t, f.app)
			switch phase {
			case "cancelled-during-retry":
				// Cancellation is not a deadline and follows the existing error path.
				stored := f.stored(t, instance.Id)
				if pluginsystem.JSONMapFromRecord(stored, "last_error")["code"] != "provider_unavailable" {
					t.Fatalf("cancelled retry wrote the wrong error: %v", stored.Get("last_error"))
				}
			case "deleted-during-admission", "deleted-after-budget":
				if _, err := f.app.FindRecordById("plugin_instances", instance.Id); !errors.Is(err, sql.ErrNoRows) {
					t.Fatalf("deleted instance was recreated: %v", err)
				}
			default:
				stored := f.stored(t, instance.Id)
				if stored.GetBool("enabled") || stored.GetString("status") != "configured" ||
					pluginsystem.JSONMapFromRecord(stored, "last_error")["code"] != "previous_error" {
					t.Fatalf("switch-off did not restore status or keep diagnostics: %q, %v", stored.GetString("status"), stored.Get("last_error"))
				}
			}
		})
	}
}

func TestPluginSyncOrdinaryDetailFailuresStillSkipWithoutBackoff(t *testing.T) {
	f, instance, plugin := newDetailRecoveryFixture(t)
	opens := 0
	codes := []string{"auth_failed", "rate_limited", "temporary_unavailable"}
	useDetailRecoveryRuntime(t, func(context.Context, pluginsystem.RequestPolicyContext) (pluginsystem.RuntimeSession, error) {
		opens++
		return syncLimitTestSession{call: func(_ context.Context, export string, data []byte) ([]byte, error) {
			switch export {
			case "list_routes":
				return detailRecoveryList(false, append(slices.Clone(codes), "later")...)
			case "list_activities":
				return detailRecoveryList(false)
			}
			input := detailRecoveryInput(t, data)
			if code := input.Summary.Source.ExternalID; slices.Contains(codes, code) {
				seconds := 60
				return json.Marshal(pluginSystemDetailOutput{Error: &pluginsystem.PluginError{Code: code, RetryAfterSeconds: &seconds}})
			}
			return detailRecoveryItem(input.Summary)
		}}, nil
	})
	result, err := syncPluginInstance(t.Context(), f.app, nil, plugin, instance, nil)
	if err != nil || opens != 1 || result == nil || result.Imported != 1 || result.Skipped != len(codes) {
		t.Fatalf("ordinary detail error stopped or reopened sync: result=%#v, opens=%d, err=%v", result, opens, err)
	}
	checkDetailRecoveryImports(t, f.app, "later")
	stored := f.stored(t, instance.Id)
	if stored.GetString("status") != "configured" || !stored.GetDateTime("retry_not_before").IsZero() ||
		len(pluginsystem.JSONMapFromRecord(stored, "last_error")) != 0 {
		t.Fatalf("ordinary detail errors changed connection/backoff: %q %v", stored.GetString("status"), stored.Get("last_error"))
	}
}
