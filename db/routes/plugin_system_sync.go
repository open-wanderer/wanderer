package routes

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"

	"github.com/meilisearch/meilisearch-go"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"

	"pocketbase/plugins/importer"
	"pocketbase/pluginsystem"
	"pocketbase/services/pluginhost"
	"pocketbase/services/trailmerge"
	"pocketbase/util"
)

const (
	defaultPluginSyncBatchLimit                = 50
	defaultPluginSyncMaxBatches                = 100
	defaultPluginProviderCategoryBackfillLimit = 10
	pluginSyncFailedDetailRetryLimit           = 3
	pluginSyncDetailRecoveryAdmissionTimeout   = 30 * time.Second
	pluginSyncTimeoutMessage                   = "the sync reached its time limit and was stopped"
)

var syncCapabilityDescriptors = []syncCapabilityDescriptor{
	{
		OptionKey:      "planned",
		CapabilityName: "list_routes",
		DetailName:     "get_route_detail",
		Version:        "v1",
	},
	{
		OptionKey:      "completed",
		CapabilityName: "list_activities",
		DetailName:     "get_activity_detail",
		Version:        "v1",
	},
}

type syncCapabilityDescriptor struct {
	OptionKey      string
	CapabilityName string
	DetailName     string
	Version        string
}

type pluginSystemListInput struct {
	Instance pluginsystem.InstanceRef `json:"instance"`
	Auth     map[string]any           `json:"auth,omitempty"`
	State    map[string]any           `json:"state,omitempty"`
	Options  map[string]any           `json:"options,omitempty"`
	Limits   pluginSystemSyncLimits   `json:"limits,omitempty"`
}

type pluginSystemSyncLimits struct {
	MaxItems int `json:"maxItems,omitempty"`
}

type pluginSystemListOutput struct {
	Items   []pluginsystem.TrailSummary `json:"items"`
	State   map[string]any              `json:"state,omitempty"`
	HasMore bool                        `json:"hasMore"`
	Error   *pluginsystem.PluginError   `json:"error,omitempty"`
}

type pluginSystemDetailInput struct {
	Instance pluginsystem.InstanceRef  `json:"instance"`
	Auth     map[string]any            `json:"auth,omitempty"`
	Options  map[string]any            `json:"options,omitempty"`
	Summary  pluginsystem.TrailSummary `json:"summary"`
}

type pluginSystemDetailOutput struct {
	Item  pluginsystem.TrailImport  `json:"item"`
	Error *pluginsystem.PluginError `json:"error,omitempty"`
}

type pluginSystemSyncResult struct {
	PluginID string `json:"pluginId"`
	Imported int    `json:"imported"`
	Skipped  int    `json:"skipped"`
}

// PluginSystemSyncConfigured is the cron entrypoint. It refreshes plugin
// metadata, finds enabled instances, skips instances in backoff, and syncs each
// configured import capability.
func PluginSystemSyncConfigured(ctx context.Context, app core.App, client meilisearch.ServiceManager) error {
	app.Logger().Info("plugin sync cron started")
	manager := pluginsystem.NewManager(app, "")
	if err := manager.SyncInstalledPlugins(ctx); err != nil {
		return err
	}
	plugins, err := pluginsystem.LoadInstalledPlugins(app, "")
	if err != nil {
		return err
	}
	app.Logger().Info("plugin sync discovered installed plugins", "count", len(plugins))

	var syncErr error
	for _, plugin := range plugins {
		if !pluginHasAnySyncCapability(plugin) {
			app.Logger().Info("plugin sync skipping plugin without sync capability", "plugin", plugin.Manifest.ID)
			continue
		}
		instances, err := pluginInstances(app, plugin.Manifest.ID)
		if err != nil {
			return err
		}
		app.Logger().Info("plugin sync found enabled instances", "plugin", plugin.Manifest.ID, "count", len(instances))
		if err := syncPluginInstancesOneByOne(ctx, app, client, plugin, instances); err != nil {
			if ctx.Err() != nil {
				return err
			}
			syncErr = err
		}
	}
	app.Logger().Info("plugin sync cron completed")
	return syncErr
}

// syncPluginInstancesOneByOne is the cron's loop over one plugin's instances.
// It returns the last sync error, or the context's error once it is cancelled.
func syncPluginInstancesOneByOne(ctx context.Context, app core.App, client meilisearch.ServiceManager, plugin pluginsystem.LocalPlugin, instances []*core.Record) error {
	var syncErr error
	for _, instance := range instances {
		if err := ctx.Err(); err != nil {
			return err
		}
		result, skipped, err := syncPluginInstanceLocked(ctx, app, client, plugin, instance.Id)
		if skipped || errors.Is(err, errPluginInstanceSwitchedOff) {
			app.Logger().Info("plugin sync skipping instance that is syncing, switched off, deleted or waiting for its retry time", "plugin", plugin.Manifest.ID, "instance", instance.Id)
			continue
		}
		if err != nil {
			app.Logger().Warn("plugin instance sync failed", "plugin", plugin.Manifest.ID, "instance", instance.Id, "error", err)
			syncErr = err
			continue
		}
		app.Logger().Info("plugin instance sync completed", "plugin", result.PluginID, "instance", instance.Id, "imported", result.Imported, "skipped", result.Skipped)
	}
	return syncErr
}

// ResetInterruptedPluginSyncs clears the "syncing" status a restart left on
// instances whose sync it cut off, so they do not show as syncing until their
// next sync.
func ResetInterruptedPluginSyncs(app core.App) error {
	_, err := app.DB().NewQuery("UPDATE plugin_instances SET status = 'configured' WHERE status = 'syncing'").Execute()
	return err
}

// pluginInstances returns the enabled instances of a plugin, without those of
// suspended users. Their settings and stored connections stay as they are, so
// the next run after the suspension is lifted syncs them again.
func pluginInstances(app core.App, pluginID string) ([]*core.Record, error) {
	instances, err := app.FindRecordsByFilter(
		"plugin_instances",
		"plugin_id={:plugin_id} && enabled=true",
		"",
		-1,
		0,
		dbx.Params{"plugin_id": pluginID},
	)
	if err != nil {
		return nil, err
	}
	active := instances[:0]
	for _, instance := range instances {
		suspended, err := util.UserSuspended(app, instance.GetString("user"))
		if err != nil {
			return nil, err
		}
		if !suspended {
			active = append(active, instance)
		}
	}
	return active, nil
}

// runPluginInstanceSync is syncPluginInstance. Tests replace it to check the
// status handling around a sync without a plugin runtime.
var runPluginInstanceSync = syncPluginInstance

// pluginRuntimeFor picks the runtime for a plugin. Tests replace it to run
// syncPluginInstance without a worker process.
var pluginRuntimeFor = func(plugin pluginsystem.LocalPlugin) (pluginsystem.Runtime, error) {
	return pluginsystem.NewRuntimeRegistry().RuntimeFor(plugin)
}

// syncPluginInstanceLocked keeps the cron from overlapping another sync and
// from taking the worker that manual syncs leave free. skipped also covers a
// held instance lock; see syncFreshPluginInstance.
func syncPluginInstanceLocked(ctx context.Context, app core.App, client meilisearch.ServiceManager, plugin pluginsystem.LocalPlugin, instanceID string) (*pluginSystemSyncResult, bool, error) {
	release, acquired, err := pluginSyncs.startScheduled(ctx, instanceID)
	if err != nil {
		return nil, false, err
	}
	if !acquired {
		return nil, true, nil
	}
	defer release()
	return syncFreshPluginInstance(ctx, app, client, plugin, instanceID)
}

// syncFreshPluginInstance re-reads the instance before syncing it, since the
// caller's copy may predate a change the user or another sync made. skipped is
// true when the instance is gone, switched off or waiting for its retry time.
// A panic during the sync becomes an error on the instance instead of taking
// the server down.
func syncFreshPluginInstance(ctx context.Context, app core.App, client meilisearch.ServiceManager, plugin pluginsystem.LocalPlugin, instanceID string) (result *pluginSystemSyncResult, skipped bool, err error) {
	instance, err := app.FindRecordById("plugin_instances", instanceID)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, true, nil
	}
	if err != nil {
		return nil, false, err
	}
	if !instance.GetBool("enabled") || shouldSkipPluginInstance(instance) || pluginInstanceSuspended(app, instance) {
		return nil, true, nil
	}
	app.Logger().Info("plugin instance sync started", "plugin", plugin.Manifest.ID, "instance", instanceID)
	defer func() {
		// The panic value and stack can hold plugin data, so neither is logged.
		if recover() != nil {
			app.Logger().Error("plugin instance sync panicked", "plugin", plugin.Manifest.ID, "instance", instanceID)
			setPluginInstanceStatus(app, instance, "error", "internal_error", "the sync stopped on an internal error")
			result, skipped, err = nil, false, errors.New("plugin sync panicked")
		}
	}()
	result, err = runPluginInstanceSync(ctx, app, client, plugin, instance)
	return result, false, err
}

// syncPluginInstance prepares one plugin instance for import: it resolves the
// actor, creates the runtime, decrypts/refreshes auth, and dispatches every
// enabled sync capability.
func syncPluginInstance(ctx context.Context, app core.App, client meilisearch.ServiceManager, plugin pluginsystem.LocalPlugin, instance *core.Record) (*pluginSystemSyncResult, error) {
	previousStatus := instance.GetString("status")
	defer func() {
		err := app.RunInTransaction(func(txApp core.App) error {
			fresh, err := txApp.FindRecordById("plugin_instances", instance.Id)
			if errors.Is(err, sql.ErrNoRows) {
				return nil
			}
			if err != nil {
				return err
			}
			if (fresh.GetBool("enabled") && !pluginInstanceSuspended(txApp, fresh)) || fresh.GetString("status") != "syncing" {
				return nil
			}
			// A switch-off or a suspension can leave the sync's temporary status
			// on the record.
			fresh.Set("status", previousStatus)
			return txApp.Save(fresh)
		})
		if err != nil {
			app.Logger().Warn("failed to restore plugin instance status", "instance", instance.Id, "error", err)
		}
	}()
	actor, err := app.FindFirstRecordByData("activitypub_actors", "user", instance.GetString("user"))
	if err != nil {
		setPluginInstanceStatus(app, instance, "error", "invalid_request", "activitypub actor not found")
		return nil, err
	}

	auth, err := decryptedInstanceAuth(instance)
	if err != nil {
		setPluginInstanceStatus(app, instance, "needs_reauth", "auth_failed", err.Error())
		return nil, err
	}
	auth, err = pluginsystem.RefreshOAuthAuthIfNeeded(ctx, app, plugin, instance, auth)
	if err != nil {
		// A changed connection already has the status the user's change gave it.
		if !errors.Is(err, pluginsystem.ErrOAuthConnectionChanged) {
			setPluginInstanceStatus(app, instance, "needs_reauth", "auth_failed", err.Error())
		}
		return nil, err
	}
	config := pluginhost.EffectiveConfig(app, plugin.Manifest.ID, instance)
	pluginConfig := pluginhost.RuntimeConfig(config)
	hostConfig := pluginhost.HostConfig(config)
	defaultPublic := userDefaultPublic(app, instance.GetString("user"))
	createSummitLog := boolOption(hostConfig, "createSummitLogForCompleted", true)
	runtime, err := pluginRuntimeFor(plugin)
	if err != nil {
		setPluginInstanceStatusForError(app, instance, err)
		return nil, err
	}
	sessions := &pluginSyncRuntimeSession{
		runtime: runtime,
		plugin:  plugin,
		policy:  pluginhost.InstancePolicy(plugin, config).WithHostAuth(auth),
	}
	if err := sessions.open(ctx); err != nil {
		return nil, setPluginInstanceStatusAfterSyncError(ctx, app, instance, err)
	}
	defer func() {
		_ = sessions.close(ctx)
	}()

	if err := savePluginInstanceSyncState(app, instance, map[string]any{"status": "syncing"}); err != nil {
		return nil, err
	}

	result := &pluginSystemSyncResult{PluginID: plugin.Manifest.ID}
	for _, descriptor := range syncCapabilityDescriptors {
		if !boolOption(hostConfig, descriptor.OptionKey, true) {
			app.Logger().Info("plugin sync skipping disabled capability", "plugin", plugin.Manifest.ID, "instance", instance.Id, "capability", descriptor.CapabilityName, "option", descriptor.OptionKey)
			continue
		}
		if !pluginHasCapability(plugin, descriptor.CapabilityName, descriptor.Version) {
			app.Logger().Info("plugin sync skipping unavailable capability", "plugin", plugin.Manifest.ID, "instance", instance.Id, "capability", descriptor.CapabilityName, "version", descriptor.Version)
			continue
		}
		if !pluginHasCapability(plugin, descriptor.DetailName, descriptor.Version) {
			app.Logger().Warn("plugin sync skipping list capability because matching detail capability is unavailable", "plugin", plugin.Manifest.ID, "instance", instance.Id, "capability", descriptor.CapabilityName, "detail_capability", descriptor.DetailName, "version", descriptor.Version)
			continue
		}
		capability, err := pluginCapability(plugin, descriptor.CapabilityName, descriptor.Version)
		if err != nil {
			return nil, err
		}
		detailCapability, err := pluginCapability(plugin, descriptor.DetailName, descriptor.Version)
		if err != nil {
			return nil, err
		}
		app.Logger().Info("plugin capability sync started", "plugin", plugin.Manifest.ID, "instance", instance.Id, "capability", capability.Name, "version", capability.Version, "export", capability.Export)
		capResult, err := syncPluginCapability(ctx, app, client, sessions, plugin, capability, detailCapability, instance, actor, auth, pluginConfig, hostConfig, defaultPublic, createSummitLog)
		if errors.Is(err, errPluginInstanceSwitchedOff) {
			// Keep an explicit user status; the deferred cleanup clears syncing.
			return nil, err
		}
		if err != nil {
			return nil, setPluginInstanceStatusAfterSyncError(ctx, app, instance, err)
		}
		app.Logger().Info("plugin capability sync completed", "plugin", plugin.Manifest.ID, "instance", instance.Id, "capability", capability.Name, "imported", capResult.Imported, "skipped", capResult.Skipped)
		result.Imported += capResult.Imported
		result.Skipped += capResult.Skipped
	}

	if len(sessions.missingImports) != 0 {
		err := setPluginInstanceStatusAfterSyncError(ctx, app, instance, errPluginSyncIncomplete)
		if errors.Is(err, errPluginSyncIncomplete) {
			return result, err
		}
		return nil, err
	}
	if err := ctx.Err(); err != nil {
		return nil, setPluginInstanceStatusAfterSyncError(ctx, app, instance, err)
	}
	if err := savePluginInstanceSyncState(app, instance, map[string]any{
		"state":            map[string]any{},
		"last_sync_at":     time.Now(),
		"last_error":       map[string]any{},
		"retry_not_before": "",
		"status":           "configured",
	}); err != nil {
		return nil, err
	}
	return result, nil
}

// shouldSkipPluginInstance applies retry delay from the last sync error.
func shouldSkipPluginInstance(instance *core.Record) bool {
	retryNotBefore := instance.GetDateTime("retry_not_before")
	return !retryNotBefore.IsZero() && retryNotBefore.Time().After(time.Now())
}

type capabilitySyncResult struct {
	Imported int
	Skipped  int
}

type pluginSyncSourceKey struct {
	provider   string
	externalID string
}

type pluginSyncRuntimeSession struct {
	runtime        pluginsystem.Runtime
	plugin         pluginsystem.LocalPlugin
	policy         pluginsystem.RequestPolicyContext
	session        pluginsystem.RuntimeSession
	openGeneration uint64

	// These span all pages and capabilities, not a single worker's lifetime.
	failedDetailRetries int
	missingImports      map[pluginSyncSourceKey]struct{}

	// Keep the last failure for lazy worker re-admission even if its source is no longer missing.
	lastMissedFatalDetail pluginsystem.TrailImportSource
}

func (s *pluginSyncRuntimeSession) open(ctx context.Context) error {
	ctx = pluginsystem.WithWorkerSlotAcquireTimeout(ctx, 5*time.Minute)
	session, err := s.runtime.OpenSession(ctx, s.plugin, s.policy)
	if err != nil {
		return err
	}
	s.session = session
	s.openGeneration++
	return nil
}

func (s *pluginSyncRuntimeSession) ensureOpen(ctx context.Context) error {
	if s.session == nil {
		return s.open(ctx)
	}
	if renewable, ok := s.session.(pluginsystem.RuntimeSessionRenewal); ok {
		if err := renewable.Renew(ctx); err != nil {
			if errors.Is(err, pluginsystem.ErrRuntimeSessionRecycleRequired) || pluginsystem.IsRuntimeSessionFatalError(err) {
				return s.reopen(ctx)
			}
			return err
		}
	}
	return nil
}

func (s *pluginSyncRuntimeSession) ensureOpenWhileEnabled(ctx context.Context, app core.App, instanceID string) error {
	if s.session == nil && s.lastMissedFatalDetail.ExternalID != "" {
		// Only replace the failed worker when another export needs it.
		return s.reopenAfterFatalDetail(ctx, app, instanceID, s.lastMissedFatalDetail)
	}
	generation := s.openGeneration
	if err := s.ensureOpen(ctx); err != nil {
		return err
	}
	// Re-admission can wait minutes. Recheck only after a successful session
	// replacement, before exporting with the credentials captured by this sync.
	if s.openGeneration != generation && pluginInstanceSwitchedOff(app, instanceID) {
		return errPluginInstanceSwitchedOff
	}
	return ctx.Err()
}

func (s *pluginSyncRuntimeSession) reopen(ctx context.Context) error {
	_ = s.close(ctx)
	return s.open(ctx)
}

func (s *pluginSyncRuntimeSession) reopenAfterFatalDetail(ctx context.Context, app core.App, instanceID string, source pluginsystem.TrailImportSource) error {
	if ctx.Err() != nil {
		return errPluginSyncIncomplete
	}
	if pluginInstanceSwitchedOff(app, instanceID) {
		return errPluginInstanceSwitchedOff
	}
	// The new recovery path must not hold a manual sync slot for the regular
	// five-minute admission window. Exports still use the parent context.
	admissionCtx, cancel := context.WithTimeout(ctx, pluginSyncDetailRecoveryAdmissionTimeout)
	defer cancel()
	openErr := s.reopen(admissionCtx)
	// Check even on admission failure so a switch-off is not reported as a
	// partial sync. As on the regular path, transient lookup errors are ignored.
	if pluginInstanceSwitchedOff(app, instanceID) {
		return errPluginInstanceSwitchedOff
	}
	if ctx.Err() != nil {
		return errPluginSyncIncomplete
	}
	if openErr != nil {
		reason := "worker_open_failed"
		if errors.Is(openErr, context.DeadlineExceeded) {
			reason = "worker_admission_timeout"
		}
		app.Logger().Warn("could not open replacement worker after plugin detail failure",
			"plugin", s.plugin.Manifest.ID, "instance", instanceID, "provider", source.Provider, "external_id", source.ExternalID, "reason", reason)
		return errPluginSyncIncomplete
	}
	return nil
}

func (s *pluginSyncRuntimeSession) close(ctx context.Context) error {
	if s.session == nil {
		return nil
	}
	err := s.session.Close(ctx)
	s.session = nil
	return err
}

// syncPluginCapability calls one plugin export such as list_routes_v1, imports
// the returned trail items, and carries transient page state only within this
// sync run. The page cursor is intentionally not persisted across runs.
func syncPluginCapability(ctx context.Context, app core.App, client meilisearch.ServiceManager, sessions *pluginSyncRuntimeSession, plugin pluginsystem.LocalPlugin, capability pluginsystem.CapabilityManifest, detailCapability pluginsystem.CapabilityManifest, instance *core.Record, actor *core.Record, auth map[string]any, pluginConfig map[string]any, hostConfig map[string]any, defaultPublic bool, createSummitLog bool) (*capabilitySyncResult, error) {
	result := &capabilitySyncResult{}
	state := map[string]any{}
	hasMore := true
	policy := sessions.policy
	limits := pluginSystemSyncLimits{MaxItems: defaultPluginSyncBatchLimit}
	providerCategoryBackfillsRemaining := 0
	if hasUsableCategoryMapping(categoryMapping(hostConfig)) {
		providerCategoryBackfillsRemaining = defaultPluginProviderCategoryBackfillLimit
	}
	for batch := 0; hasMore && batch < defaultPluginSyncMaxBatches; batch++ {
		if err := sessions.ensureOpenWhileEnabled(ctx, app, instance.Id); err != nil {
			return nil, err
		}
		input := pluginSystemListInput{
			Instance: pluginsystem.InstanceRef{
				ID:       instance.Id,
				PluginID: instance.GetString("plugin_id"),
			},
			Auth:    pluginsystem.PluginInputAuth(plugin, auth),
			State:   state,
			Options: pluginConfig,
			Limits:  limits,
		}
		inputBytes, err := json.Marshal(input)
		if err != nil {
			return nil, err
		}
		outputBytes, err := sessions.session.Call(ctx, capability.Export, inputBytes, pluginsystem.RuntimeCallOptions{MaxHostRequests: pluginsystem.ListMaxHostRequestsPerCall})
		if err != nil && pluginsystem.IsRuntimeSessionFatalError(err) && ctx.Err() == nil {
			// An idle timeout or worker failure can still race with ensureOpen.
			// Retry the list once with the same host-owned page cursor.
			if reopenErr := sessions.reopen(ctx); reopenErr != nil {
				return nil, reopenErr
			}
			if pluginInstanceSwitchedOff(app, instance.Id) {
				return nil, errPluginInstanceSwitchedOff
			}
			outputBytes, err = sessions.session.Call(ctx, capability.Export, inputBytes, pluginsystem.RuntimeCallOptions{MaxHostRequests: pluginsystem.ListMaxHostRequestsPerCall})
		}
		if err != nil {
			return nil, err
		}
		var output pluginSystemListOutput
		if err := json.Unmarshal(outputBytes, &output); err != nil {
			return nil, fmt.Errorf("plugin returned invalid %s output: %w", capability.Export, err)
		}
		if output.Error != nil {
			return nil, pluginsystem.PluginCapabilityError{Err: output.Error}
		}
		if len(output.Items) > limits.MaxItems {
			return nil, pluginsystem.SyncItemLimitError{Returned: len(output.Items), MaxItems: limits.MaxItems}
		}
		if pluginInstanceSwitchedOff(app, instance.Id) {
			return nil, errPluginInstanceSwitchedOff
		}
		app.Logger().Info("plugin capability batch returned items", "plugin", plugin.Manifest.ID, "instance", instance.Id, "capability", capability.Name, "batch", batch, "items", len(output.Items), "has_more", output.HasMore)

		summaries := output.Items
		externalIDsByProvider := map[string][]string{}
		for i := range summaries {
			if summaries[i].Source.Provider == "" {
				summaries[i].Source.Provider = plugin.Manifest.ID
			}
			if summaries[i].Source.ExternalID == "" {
				continue
			}
			externalIDsByProvider[summaries[i].Source.Provider] = append(externalIDsByProvider[summaries[i].Source.Provider], summaries[i].Source.ExternalID)
		}
		existingIDsByProvider := map[string]map[string]bool{}
		providerCategoryBackfillCandidatesByProvider := map[string]map[string]*core.Record{}
		for provider, externalIDs := range externalIDsByProvider {
			existingIDs, err := util.FindExistingExternalReferenceIDsForUser(app, instance.GetString("user"), provider, externalIDs)
			if err != nil {
				return nil, err
			}
			existingIDsByProvider[provider] = existingIDs
			if providerCategoryBackfillsRemaining > 0 && len(existingIDs) > 0 {
				candidates, err := providerCategoryBackfillCandidatesForSync(app, instance.GetString("user"), provider, externalIDs, providerCategoryBackfillsRemaining)
				if err != nil {
					return nil, err
				}
				providerCategoryBackfillCandidatesByProvider[provider] = candidates
			}
		}

		// The lookup predates this batch's imports. Remember their identities so
		// a later duplicate detail failure doesn't count as a missing import.
		confirmedInBatch := map[pluginSyncSourceKey]struct{}{}
		for _, summary := range summaries {
			if summary.Source.ExternalID == "" {
				continue
			}
			// A batch can take minutes, so check again before each item's calls.
			// A sync that reaches its time limit stops here, between trails.
			if err := ctx.Err(); err != nil {
				return nil, err
			}
			if pluginInstanceSwitchedOff(app, instance.Id) {
				return nil, errPluginInstanceSwitchedOff
			}
			summaryKey := pluginSyncSourceKey{provider: summary.Source.Provider, externalID: summary.Source.ExternalID}
			if existingIDsByProvider[summary.Source.Provider][summary.Source.ExternalID] {
				delete(sessions.missingImports, summaryKey)
				result.Skipped++
				if providerCategoryBackfillsRemaining > 0 {
					ref := providerCategoryBackfillCandidatesByProvider[summary.Source.Provider][summary.Source.ExternalID]
					attempted, err := backfillProviderCategoryDuringSync(ctx, app, sessions, plugin, detailCapability, instance, auth, pluginConfig, summary, ref)
					if err != nil {
						return nil, err
					}
					if attempted {
						providerCategoryBackfillsRemaining--
					}
				}
				continue
			}
			if err := sessions.ensureOpenWhileEnabled(ctx, app, instance.Id); err != nil {
				return nil, err
			}
			item, err := pluginDetail(ctx, sessions.session, plugin, detailCapability, instance, auth, pluginConfig, summary)
			fatal := pluginsystem.IsRuntimeSessionFatalError(err)
			if ctxErr := ctx.Err(); ctxErr != nil {
				if fatal {
					return nil, errPluginSyncIncomplete
				}
				return nil, ctxErr
			}
			if fatal {
				retryAllowed := sessions.failedDetailRetries < pluginSyncFailedDetailRetryLimit
				if retryAllowed {
					if reopenErr := sessions.reopenAfterFatalDetail(ctx, app, instance.Id, summary.Source); reopenErr != nil {
						return nil, reopenErr
					}
					item, err = pluginDetail(ctx, sessions.session, plugin, detailCapability, instance, auth, pluginConfig, summary)
					if pluginInstanceSwitchedOff(app, instance.Id) {
						return nil, errPluginInstanceSwitchedOff
					}
					if ctx.Err() != nil {
						return nil, errPluginSyncIncomplete
					}
					if err != nil {
						sessions.failedDetailRetries++
					} else {
						app.Logger().Warn("plugin detail recovered after worker failure", "plugin", plugin.Manifest.ID, "instance", instance.Id,
							"capability", capability.Name, "provider", summary.Source.Provider, "external_id", summary.Source.ExternalID, "reason", "worker_fatal_recovered")
					}
				}
				if err != nil {
					sessions.lastMissedFatalDetail = summary.Source
					if _, confirmed := confirmedInBatch[summaryKey]; !confirmed {
						if sessions.missingImports == nil {
							sessions.missingImports = make(map[pluginSyncSourceKey]struct{})
						}
						sessions.missingImports[summaryKey] = struct{}{}
					}
					fatal = pluginsystem.IsRuntimeSessionFatalError(err)
					reason := "retry_budget_exhausted"
					if retryAllowed {
						reason = "retry_detail_failed"
						if fatal {
							reason = "retry_worker_fatal"
						}
					}
					if fatal {
						_ = sessions.close(ctx)
					}
					result.Skipped++
					app.Logger().Warn("skipping plugin item after worker failure", "plugin", plugin.Manifest.ID, "instance", instance.Id,
						"capability", capability.Name, "provider", summary.Source.Provider, "external_id", summary.Source.ExternalID, "reason", reason)
					continue
				}
			}
			if err != nil {
				result.Skipped++
				app.Logger().Warn("skipping plugin item after detail fetch failed", "plugin", plugin.Manifest.ID, "instance", instance.Id, "capability", capability.Name, "provider", summary.Source.Provider, "external_id", summary.Source.ExternalID, "error", err)
				continue
			}
			applyHostPolicy(&item, hostConfig)
			movePhotosToWaypoints(app, &item, categoryMapping(hostConfig))
			imported, err := importer.ImportTrail(ctx, app, item, importer.Options{
				UserID:                      instance.GetString("user"),
				ActorID:                     actor.Id,
				DefaultPublic:               defaultPublic,
				CreateSummitLogForCompleted: createSummitLog,
				CategoryMapping:             categoryMapping(hostConfig),
				Manifest:                    plugin.Manifest,
				Policy:                      policy,
				Auth:                        auth,
			})
			if err != nil {
				// Unusable track content skips only this item. Nothing was saved, so
				// the next sync tries it again. App failures abort the sync.
				if errors.Is(err, importer.ErrUnusableTrack) {
					result.Skipped++
					app.Logger().Warn("skipping plugin item with unusable track", "plugin", plugin.Manifest.ID, "instance", instance.Id, "capability", capability.Name, "provider", item.Source.Provider, "external_id", item.Source.ExternalID, "error", err)
					continue
				}
				return nil, err
			}
			if imported.Created || imported.Skipped {
				// ImportTrail saves or deduplicates the detail source, not the summary source.
				itemKey := pluginSyncSourceKey{provider: item.Source.Provider, externalID: item.Source.ExternalID}
				delete(sessions.missingImports, itemKey)
				confirmedInBatch[itemKey] = struct{}{}
			}
			if imported.Created {
				result.Imported++
				app.Logger().Info("imported plugin trail", "provider", item.Source.Provider, "external_id", item.Source.ExternalID, "trail", imported.TrailID)
				if autoMergeEnabled(hostConfig) {
					settings := trailmerge.DefaultPluginAutoMergeSettings()
					settings.Enabled = true
					if err := trailmerge.TryAutoMergeImportedTrail(app, client, ctx, actor, imported.TrailID, settings); err != nil {
						app.Logger().Warn("unable to auto-merge imported plugin trail", "provider", item.Source.Provider, "external_id", item.Source.ExternalID, "trail", imported.TrailID, "error", err)
					}
				}
			}
			if imported.Skipped {
				result.Skipped++
			}
		}

		state = output.State
		if state == nil {
			state = map[string]any{}
		}
		hasMore = output.HasMore
	}
	if hasMore {
		return nil, fmt.Errorf("sync stopped after %d batches", defaultPluginSyncMaxBatches)
	}
	return result, nil
}

func providerCategoryBackfillCandidatesForSync(app core.App, userID string, provider string, externalIDs []string, limit int) (map[string]*core.Record, error) {
	candidates := map[string]*core.Record{}
	if userID == "" || provider == "" || len(externalIDs) == 0 || limit <= 0 {
		return candidates, nil
	}

	refs, err := util.FindTrailExternalReferencesForUser(app, userID, provider, externalIDs)
	if err != nil || len(refs) == 0 {
		return candidates, err
	}

	for _, ref := range refs {
		if len(candidates) >= limit {
			break
		}
		if ref.GetString("provider_category") != "" || !ref.GetDateTime("provider_category_checked_at").IsZero() {
			continue
		}
		candidates[ref.GetString("external_id")] = ref
	}
	return candidates, nil
}

func backfillProviderCategoryDuringSync(ctx context.Context, app core.App, sessions *pluginSyncRuntimeSession, plugin pluginsystem.LocalPlugin, detailCapability pluginsystem.CapabilityManifest, instance *core.Record, auth map[string]any, pluginConfig map[string]any, summary pluginsystem.TrailSummary, ref *core.Record) (bool, error) {
	if ref == nil {
		return false, nil
	}

	if err := sessions.ensureOpenWhileEnabled(ctx, app, instance.Id); err != nil {
		return false, err
	}
	item, err := pluginDetail(ctx, sessions.session, plugin, detailCapability, instance, auth, pluginConfig, summary)
	if ctxErr := ctx.Err(); ctxErr != nil {
		return true, ctxErr
	}
	if err != nil {
		app.Logger().Warn("skipping provider category backfill after detail fetch failed", "plugin", plugin.Manifest.ID, "instance", instance.Id, "provider", summary.Source.Provider, "external_id", summary.Source.ExternalID, "error", err)
		if pluginsystem.IsRuntimeSessionFatalError(err) {
			if reopenErr := sessions.reopen(ctx); reopenErr != nil {
				return true, reopenErr
			}
		}
		return true, nil
	}

	ref.Set("provider_category", importer.ProviderCategoryFromImport(item))
	ref.Set("provider_category_checked_at", time.Now())
	if err := app.Save(ref); err != nil {
		return false, err
	}
	return true, nil
}

func pluginDetail(ctx context.Context, session pluginsystem.RuntimeSession, plugin pluginsystem.LocalPlugin, capability pluginsystem.CapabilityManifest, instance *core.Record, auth map[string]any, pluginConfig map[string]any, summary pluginsystem.TrailSummary) (pluginsystem.TrailImport, error) {
	input := pluginSystemDetailInput{
		Instance: pluginsystem.InstanceRef{
			ID:       instance.Id,
			PluginID: instance.GetString("plugin_id"),
		},
		Auth:    pluginsystem.PluginInputAuth(plugin, auth),
		Options: pluginConfig,
		Summary: summary,
	}
	inputBytes, err := json.Marshal(input)
	if err != nil {
		return pluginsystem.TrailImport{}, err
	}
	outputBytes, err := session.Call(ctx, capability.Export, inputBytes, pluginsystem.RuntimeCallOptions{MaxHostRequests: pluginsystem.DetailMaxHostRequestsPerCall})
	if err != nil {
		return pluginsystem.TrailImport{}, err
	}
	var output pluginSystemDetailOutput
	if err := json.Unmarshal(outputBytes, &output); err != nil {
		return pluginsystem.TrailImport{}, fmt.Errorf("plugin returned invalid %s output: %w", capability.Export, err)
	}
	if output.Error != nil {
		return pluginsystem.TrailImport{}, pluginsystem.PluginCapabilityError{Err: output.Error}
	}
	return output.Item, nil
}

func pluginHasCapability(plugin pluginsystem.LocalPlugin, name string, version string) bool {
	for _, capability := range plugin.Manifest.Capabilities {
		if capability.Name == name && capability.Version == version {
			return true
		}
	}
	return false
}

func pluginHasAnySyncCapability(plugin pluginsystem.LocalPlugin) bool {
	for _, descriptor := range syncCapabilityDescriptors {
		if pluginHasCapability(plugin, descriptor.CapabilityName, descriptor.Version) {
			return true
		}
	}
	return false
}

var (
	errPluginInstanceSwitchedOff = errors.New("plugin instance was switched off or deleted during the sync")
	// The recovery path returns this candidate outcome until the sync checks
	// the deadline and the instance's activity in the status transaction.
	errPluginSyncIncomplete = errors.New("some trails could not be imported; the next sync can retry them")
)

// pluginInstanceSwitchedOff reports whether the user switched the instance off
// or deleted it since the sync started, or whether the user was suspended. A
// suspension stops a sync the way switching off does, without changing the
// instance. A failed lookup for any other reason lets the sync go on.
func pluginInstanceSwitchedOff(app core.App, instanceID string) bool {
	fresh, err := app.FindRecordById("plugin_instances", instanceID)
	if errors.Is(err, sql.ErrNoRows) {
		return true
	}
	return err == nil && (!fresh.GetBool("enabled") || pluginInstanceSuspended(app, fresh))
}

// pluginInstanceSuspended reports whether the instance's user is suspended. A
// failed lookup lets the sync go on.
func pluginInstanceSuspended(app core.App, instance *core.Record) bool {
	suspended, err := util.UserSuspended(app, instance.GetString("user"))
	return err == nil && suspended
}

// savePluginInstanceSyncState writes the fields a sync owns onto a fresh copy
// of the instance. A sync can run for many minutes, and saving the copy it
// started with would write back every other field too, undoing changes the
// user made in the meantime, such as switching the plugin off or disconnecting
// it. When the user has switched the plugin off, their status is kept.
func savePluginInstanceSyncState(app core.App, instance *core.Record, fields map[string]any) error {
	fresh, err := app.FindRecordById("plugin_instances", instance.Id)
	if err != nil {
		return err
	}
	for key, value := range fields {
		if key == "status" && (!fresh.GetBool("enabled") || pluginInstanceSuspended(app, fresh)) {
			continue
		}
		fresh.Set(key, value)
	}
	return app.Save(fresh)
}

func setPluginInstanceStatus(app core.App, instance *core.Record, status string, code string, message string) {
	err := savePluginInstanceSyncState(app, instance, map[string]any{
		"status":     status,
		"last_error": map[string]any{"code": code, "message": message},
	})
	if err != nil {
		app.Logger().Warn("failed to update plugin instance status", "instance", instance.Id, "error", err)
	}
}

func setPluginInstanceStatusForError(app core.App, instance *core.Record, err error) {
	update := pluginsystem.InstanceStatusForError(err, time.Now())
	fields := map[string]any{
		"status":           update.Status,
		"last_error":       map[string]any{"code": update.Code, "message": update.Message},
		"retry_not_before": "",
	}
	if update.RetryNotBefore != nil {
		fields["retry_not_before"] = *update.RetryNotBefore
	}
	if saveErr := savePluginInstanceSyncState(app, instance, fields); saveErr != nil {
		app.Logger().Warn("failed to update plugin instance status", "instance", instance.Id, "error", saveErr)
	}
}

// setPluginInstanceStatusAfterSyncError checks the sync deadline itself rather
// than mistaking a worker's own timeout for the sync time limit.
func setPluginInstanceStatusAfterSyncError(ctx context.Context, app core.App, instance *core.Record, err error) error {
	if errors.Is(err, errPluginSyncIncomplete) {
		return saveIncompletePluginSync(ctx, app, instance.Id)
	}
	if ctxErr := ctx.Err(); ctxErr != nil {
		if errors.Is(ctxErr, context.DeadlineExceeded) {
			setPluginInstanceStatus(app, instance, "configured", "sync_timeout", pluginSyncTimeoutMessage)
			return ctxErr
		}
		err = ctxErr
	}
	setPluginInstanceStatusForError(app, instance, err)
	return err
}

// The new recovery outcome must not update a switched-off instance. Keep the
// check and the whole-record Save in one transaction, and choose the outcome
// after admission to that transaction so an expired sync cannot look partial.
func saveIncompletePluginSync(ctx context.Context, app core.App, instanceID string) error {
	outcome := errPluginSyncIncomplete
	err := app.RunInTransaction(func(txApp core.App) error {
		fresh, err := txApp.FindRecordById("plugin_instances", instanceID)
		if errors.Is(err, sql.ErrNoRows) || (err == nil && (!fresh.GetBool("enabled") || pluginInstanceSuspended(txApp, fresh))) {
			return errPluginInstanceSwitchedOff
		}
		if err != nil {
			return err
		}

		status, code, message := "configured", "sync_incomplete", outcome.Error()
		if ctxErr := ctx.Err(); ctxErr != nil {
			outcome = ctxErr
			if errors.Is(ctxErr, context.DeadlineExceeded) {
				code, message = "sync_timeout", pluginSyncTimeoutMessage
			} else {
				update := pluginsystem.InstanceStatusForError(ctxErr, time.Now())
				status, code, message = update.Status, update.Code, update.Message
				fresh.Set("retry_not_before", "")
			}
		}
		fresh.Set("status", status)
		fresh.Set("last_error", map[string]any{"code": code, "message": message})
		return txApp.Save(fresh)
	})
	if errors.Is(err, errPluginInstanceSwitchedOff) {
		return errPluginInstanceSwitchedOff
	}
	if err != nil {
		// Errors from storage/hooks are not a new source of sync diagnostics.
		const message = "failed to save plugin detail recovery outcome"
		if ctxErr := ctx.Err(); ctxErr != nil {
			app.Logger().Warn(message, "instance", instanceID)
			return ctxErr
		}
		return errors.New(message)
	}
	return outcome
}

func applyHostPolicy(item *pluginsystem.TrailImport, config map[string]any) {
	privacyMode, ok := config["privacy"].(string)
	if !ok || privacyMode == "" {
		privacyMode = "original"
	}
	if privacyMode != "original" {
		item.Privacy = nil
	}
}

func autoMergeEnabled(config map[string]any) bool {
	merge, ok := config["merge"].(map[string]any)
	return ok && boolOption(merge, "available", true) && boolOption(merge, "enabled", false)
}

func boolOption(config map[string]any, key string, fallback bool) bool {
	value, ok := config[key].(bool)
	if !ok {
		return fallback
	}
	return value
}

func categoryMapping(config map[string]any) map[string]importer.CategoryMappingValue {
	raw, ok := config["categoryMapping"].(map[string]any)
	if !ok {
		return nil
	}
	result := make(map[string]importer.CategoryMappingValue, len(raw))
	for key, value := range raw {
		switch typed := value.(type) {
		case string:
			result[key] = importer.CategoryMappingValue{Category: strings.TrimSpace(typed)}
		case map[string]any:
			category, _ := typed["category"].(string)
			subcategory, _ := typed["subcategory"].(string)
			result[key] = importer.CategoryMappingValue{
				Category:    strings.TrimSpace(category),
				Subcategory: strings.TrimSpace(subcategory),
			}
		}
	}
	return result
}

func hasUsableCategoryMapping(mapping map[string]importer.CategoryMappingValue) bool {
	for _, target := range mapping {
		if strings.TrimSpace(target.Category) != "" || strings.TrimSpace(target.Subcategory) != "" {
			return true
		}
	}
	return false
}

func userDefaultPublic(app core.App, userID string) bool {
	settings, err := app.FindFirstRecordByData("settings", "user", userID)
	if err != nil || settings == nil {
		return false
	}

	privacySettings := struct {
		Trails string `json:"trails"`
	}{}
	if err := settings.UnmarshalJSONField("privacy", &privacySettings); err != nil {
		return false
	}

	return privacySettings.Trails == "public"
}
