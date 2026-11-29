package routes

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strings"

	validation "github.com/go-ozzo/ozzo-validation/v4"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"

	"pocketbase/pluginsystem"
	"pocketbase/services/pluginhost"
	"pocketbase/util"
)

type pluginSystemTrailSendRequest struct {
	PluginID         string `json:"pluginId"`
	TrailID          string `json:"trailId"`
	Share            string `json:"share,omitempty"`
	Protocol         string `json:"protocol,omitempty"`
	IncludeWaypoints bool   `json:"includeWaypoints,omitempty"`
}

type pluginSystemTrailSendInput struct {
	Instance pluginsystem.InstanceRef `json:"instance"`
	Auth     map[string]any           `json:"auth,omitempty"`
	Config   map[string]any           `json:"config,omitempty"`
	Name     string                   `json:"name,omitempty"`
	Trail    pluginsystem.Track       `json:"trail"`
}

// PluginSystemTrailSend asks a plugin to prepare a trail send request for an
// existing trail and then executes that request through the host policy layer.
func PluginSystemTrailSend(e *core.RequestEvent) error {
	if e.Auth == nil {
		return apis.NewUnauthorizedError("authentication required", nil)
	}

	var data pluginSystemTrailSendRequest
	if err := e.BindBody(&data); err != nil {
		return apis.NewBadRequestError("Failed to read request data", err)
	}
	if data.PluginID == "" || data.TrailID == "" {
		return apis.NewBadRequestError("pluginId and trailId are required", nil)
	}
	if data.Protocol != "" && data.Protocol != "v1" && data.Protocol != "v2" {
		return apis.NewBadRequestError("unsupported send protocol", nil)
	}
	if data.IncludeWaypoints && data.Protocol != "v2" {
		return apis.NewBadRequestError("waypoints require send protocol v2", nil)
	}

	instance, err := e.App.FindFirstRecordByFilter(
		"plugin_instances",
		"user={:user} && plugin_id={:plugin_id} && enabled=true",
		dbx.Params{"user": e.Auth.Id, "plugin_id": data.PluginID},
	)
	if err != nil {
		return trailSendPreflightError("plugin_instance_unavailable", "no enabled plugin instance configured for this plugin")
	}
	version := data.Protocol
	if version == "" {
		version = "v1"
	}
	plugin, capability, err := localPluginCapability(e.App, data.PluginID, "prepare_trail_send", version)
	if err != nil {
		return err
	}
	if version == "v2" {
		if len(plugin.Manifest.Auth.Contexts) > 1 {
			return trailSendPreflightError("send_auth_unavailable", "send auth context is ambiguous")
		}
		if data.IncludeWaypoints && (capability.Supports == nil || capability.Supports.Waypoints == nil) {
			return apis.NewBadRequestError("feature_not_supported", nil)
		}
	}

	trail, err := e.App.FindRecordById("trails", data.TrailID)
	if err != nil {
		return apis.NewNotFoundError("trail not found", nil)
	}
	if !util.TrailViewableByUser(e.App, trail, e.Auth.Id, data.Share) {
		return apis.NewForbiddenError("not allowed to send this trail", nil)
	}
	// Acquire in the same order as sync (instance, then worker). Sending does
	// not consume a sync slot, but must not race another operation on its own
	// connection, including a v1 send that may refresh stored OAuth credentials.
	unlock, ok := pluginsystem.TryLockInstance(instance.Id)
	if !ok {
		const msg = "plugin instance is busy"
		return apis.NewApiError(http.StatusConflict, msg, validation.Errors{"operation": validation.NewError("plugin_instance_busy", msg)})
	}
	defer unlock()

	// The lookup above could have raced a sync or a settings write before we
	// took the lock. Read the latest config and credentials before any export.
	instance, err = e.App.FindRecordById("plugin_instances", instance.Id)
	if err != nil || !instance.GetBool("enabled") || instance.GetString("user") != e.Auth.Id || instance.GetString("plugin_id") != plugin.Manifest.ID {
		return trailSendPreflightError("plugin_instance_unavailable", "no enabled plugin instance configured for this plugin")
	}
	if version == "v2" {
		return pluginSystemTrailSendV2(e, data, instance, trail, plugin, capability)
	}

	gpx, err := util.ReadTrailGPX(e.App, trail)
	if err != nil {
		return err
	}
	if len(gpx) == 0 {
		return trailSendPreflightError("send_gpx_unusable", "trail has no GPX track")
	}

	auth, err := decryptedInstanceAuth(instance)
	if err != nil {
		return err
	}

	input := pluginSystemTrailSendInput{
		Instance: pluginsystem.InstanceRef{
			ID:       instance.Id,
			PluginID: instance.GetString("plugin_id"),
		},
		Auth: pluginsystem.PluginInputAuth(plugin, auth),
		Name: trail.GetString("name"),
		Trail: pluginsystem.Track{
			Format:        "gpx",
			ContentBase64: base64.StdEncoding.EncodeToString(gpx),
		},
	}
	config := pluginhost.EffectiveConfig(e.App, plugin.Manifest.ID, instance)
	pluginConfig := pluginhost.RuntimeConfig(config)
	policy := pluginhost.InstancePolicy(plugin, config)
	input.Config = pluginConfig
	inputBytes, err := json.Marshal(input)
	if err != nil {
		return err
	}

	runtime, err := pluginsystem.NewRuntimeRegistry().RuntimeFor(plugin)
	if err != nil {
		return err
	}
	session, err := runtime.OpenSession(e.Request.Context(), plugin, policy.WithHostAuth(auth))
	if err != nil {
		return err
	}
	defer session.Close(e.Request.Context())
	output, err := session.Call(e.Request.Context(), capability.Export, inputBytes, pluginsystem.RuntimeCallOptions{MaxHostRequests: pluginsystem.TrailSendMaxHostRequestsPerCall})
	if err != nil {
		return err
	}

	var plan pluginsystem.TrailSendPlan
	if err := json.Unmarshal(output, &plan); err != nil {
		return apis.NewBadRequestError("plugin returned an invalid send plan", err)
	}
	if plan.Request.Method == "" {
		return apis.NewBadRequestError("plugin returned an empty send request", nil)
	}
	if err := pluginsystem.ValidateHostRequestSpec(plugin.Manifest, plan.Request, policy); err != nil {
		return apis.NewBadRequestError("plugin send request is not permitted by manifest", err)
	}

	if err := pluginsystem.InjectHostRequestAuth(e.Request.Context(), pluginsystem.AuthInjectionInput{
		App:      e.App,
		Runtime:  runtime,
		Session:  session,
		Plugin:   plugin,
		Instance: instance,
		Auth:     auth,
		Config:   pluginConfig,
		Spec:     &plan.Request,
		Policy:   policy,
	}); err != nil {
		return apis.NewBadRequestError("plugin auth injection failed", err)
	}
	// Auth is fully resolved above (including OAuth refresh and plugin session
	// refresh). Clearing the reference makes this handler the sole injector so the
	// executor's policy-based injection becomes a no-op instead of re-injecting
	// against an empty policy.HostAuth.
	plan.Request.Auth = ""
	if err := executeHostRequest(e.Request.Context(), plugin.Manifest, policy, plan.Request, gpx); err != nil {
		return err
	}

	return e.JSON(http.StatusOK, map[string]any{"ok": true})
}

// Only use this before any export can send the route. In particular, v1 also
// reports provider HTTP failures as 400, which must not carry these codes.
func trailSendPreflightError(code, message string) error {
	return apis.NewBadRequestError(message, validation.Errors{"operation": validation.NewError(code, message)})
}

// executeHostRequest runs a plugin send plan through the shared host request
// executor and maps provider failures to API errors.
func executeHostRequest(ctx context.Context, manifest pluginsystem.Manifest, policy pluginsystem.RequestPolicyContext, spec pluginsystem.HostRequestSpec, gpx []byte) error {
	resp, err := pluginsystem.ExecuteHostRequest(ctx, manifest, policy, spec, pluginsystem.HostRequestOptions{
		Trail: gpx,
	})
	if err != nil {
		return err
	}
	if resp.Status < 200 || resp.Status >= 300 {
		return apis.NewBadRequestError(
			fmt.Sprintf("provider request failed: %d", resp.Status),
			strings.TrimSpace(string(resp.Body)),
		)
	}
	return nil
}

// decryptedInstanceAuth returns auth fields in the shape expected by host-side
// auth injection and plugin input preparation.
func decryptedInstanceAuth(instance *core.Record) (map[string]any, error) {
	auth, err := pluginhost.DecryptedInstanceAuth(instance)
	if errors.Is(err, pluginhost.ErrMissingEncryptionKey) {
		return nil, apis.NewBadRequestError("POCKETBASE_ENCRYPTION_KEY not set", nil)
	}
	return auth, err
}
