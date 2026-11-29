package routes

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"encoding/xml"
	"fmt"
	"io"
	"math"
	"net/http"
	"strings"
	"unicode/utf8"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
	"golang.org/x/text/encoding/charmap"

	"pocketbase/pluginsystem"
	"pocketbase/services/pluginhost"
	"pocketbase/util"
)

const maxSendGPXBytes = 8 * 1024 * 1024
const maxSendWaypoints = 2000

func pluginSystemTrailSendV2(e *core.RequestEvent, data pluginSystemTrailSendRequest, instance, trail *core.Record, plugin pluginsystem.LocalPlugin, capability pluginsystem.CapabilityManifest) error {
	ctx, cancel := context.WithTimeout(e.Request.Context(), pluginsystem.TrailSendTimeout)
	defer cancel()

	points, err := trailSendWaypoints(e.App, trail.Id, data.IncludeWaypoints)
	if err != nil {
		return apis.NewBadRequestError("invalid send waypoints", nil)
	}
	gpx, err := util.ReadTrailGPXWithLimit(e.App, trail, maxSendGPXBytes)
	if err != nil {
		return apis.NewBadRequestError("trail GPX cannot be sent", nil)
	}
	if len(gpx) == 0 {
		return apis.NewBadRequestError("trail has no GPX track", nil)
	}
	gpx, err = stripSendGPXWaypoints(gpx)
	if err != nil {
		return apis.NewBadRequestError("trail GPX is invalid", nil)
	}
	auth, err := decryptedInstanceAuth(instance)
	if err != nil {
		return apis.NewBadRequestError("plugin credentials are unavailable", nil)
	}
	config := pluginhost.EffectiveConfig(e.App, plugin.Manifest.ID, instance)
	pluginConfig := pluginhost.RuntimeConfig(config)
	guard := newTrailSendGuard(e.App, instance, plugin.Manifest.ID, trail.Id, e.Auth.Id, data.Share, config)
	policy := pluginhost.InstancePolicy(plugin, config)
	runtime, err := pluginsystem.NewRuntimeRegistry().RuntimeFor(plugin)
	if err != nil {
		return apis.NewBadRequestError("plugin runtime is unavailable", nil)
	}
	session, err := runtime.OpenSession(ctx, plugin, policy.WithHostAuth(auth))
	if err != nil {
		return apis.NewBadRequestError("plugin runtime is unavailable", nil)
	}
	defer session.Close(ctx)

	// Re-check the snapshot after worker admission, before any provider I/O.
	// Do not mix an old file reference with concurrently edited waypoints.
	freshTrail, err := e.App.FindRecordById("trails", trail.Id)
	if err != nil {
		return apis.NewNotFoundError("trail not found", nil)
	}
	freshPoints, err := trailSendWaypoints(e.App, trail.Id, data.IncludeWaypoints)
	if err != nil || freshTrail.GetString("gpx") != trail.GetString("gpx") ||
		freshTrail.GetString("name") != trail.GetString("name") || !equalSendJSON(points, freshPoints) {
		return apis.NewBadRequestError("send_input_changed", nil)
	}

	// Session login is host-managed, before the pure planner first runs. Cache
	// its injection for this short transfer; never relogin and retry a mutation.
	authName := ""
	for name := range plugin.Manifest.Auth.Contexts {
		authName = name
	}
	preparedAuth := pluginsystem.HostRequestSpec{Auth: authName}
	if err := guard(ctx); err != nil {
		return e.JSON(http.StatusOK, map[string]any{"ok": false, "result": failedTrailSend(points, "connection_changed")})
	}
	if plugin.Manifest.Auth.Contexts[authName].Type == pluginsystem.AuthTypeSession {
		err = pluginsystem.InjectHostRequestAuth(ctx, pluginsystem.AuthInjectionInput{
			App: e.App, Runtime: runtime, Session: session, Plugin: plugin,
			Instance: instance, Auth: auth, Config: pluginConfig, Spec: &preparedAuth, Policy: policy,
		})
	} else {
		// Use the pinned OAuth/API-key/bearer credentials without refreshing or
		// writing the instance. Existing v1 refresh behavior remains unchanged.
		err = pluginsystem.InjectHostRequestAuthFromPolicy(plugin.Manifest, auth, &preparedAuth)
	}
	if err != nil {
		return e.JSON(http.StatusOK, map[string]any{"ok": false, "result": failedTrailSend(points, "authentication_failed")})
	}
	if err := guard(ctx); err != nil {
		return e.JSON(http.StatusOK, map[string]any{"ok": false, "result": failedTrailSend(points, "connection_changed")})
	}
	input := pluginsystem.TrailSendV2Input{
		Instance: pluginsystem.InstanceRef{ID: instance.Id, PluginID: plugin.Manifest.ID},
		Auth:     pluginsystem.PluginInputAuth(plugin, auth), Config: pluginConfig, Name: trail.GetString("name"),
		Trail:     pluginsystem.Track{Format: "gpx", ContentBase64: base64.StdEncoding.EncodeToString(gpx)},
		Waypoints: points, Requested: pluginsystem.TrailSendRequested{Waypoints: data.IncludeWaypoints},
	}
	runner := pluginsystem.TrailSendRunner{
		Call: func(ctx context.Context, payload []byte) ([]byte, error) {
			if renewable, ok := session.(pluginsystem.RuntimeSessionRenewal); ok {
				// Unlike sync, don't recycle and replay a send. Its outputs
				// describe a transfer that may already have changed the provider.
				if err := renewable.Renew(ctx); err != nil {
					return nil, err
				}
			}
			return session.Call(ctx, capability.Export, payload, pluginsystem.RuntimeCallOptions{
				MaxHostRequests: pluginsystem.TrailSendMaxHostRequestsPerCall,
				BlockHostHTTP:   true,
			})
		},
		BeforeRequest: guard,
		Execute: func(ctx context.Context, spec pluginsystem.HostRequestSpec) (pluginsystem.HostResponse, error) {
			limit := plugin.Manifest.Permissions.Downloads.MaxBytes
			if spec.Expect.MaxBytes == 0 {
				spec.Expect.MaxBytes = limit
			} else if limit > 0 {
				spec.Expect.MaxBytes = min(spec.Expect.MaxBytes, limit)
			}
			spec.Expect.MaxBytes = min(spec.Expect.MaxBytes, pluginsystem.TrailSendMaxResponseBytes)
			if err := pluginsystem.ValidateHostRequestSpec(plugin.Manifest, spec, policy); err != nil {
				return pluginsystem.HostResponse{}, pluginsystem.HostRequestNotSentError{Err: err}
			}
			if spec.Auth != "" {
				if spec.Auth != authName {
					return pluginsystem.HostResponse{}, pluginsystem.HostRequestNotSentError{Err: fmt.Errorf("unexpected auth context")}
				}
				if spec.Headers == nil {
					spec.Headers = map[string]string{}
				}
				for key, value := range preparedAuth.Headers {
					for existing := range spec.Headers {
						if strings.EqualFold(existing, key) {
							delete(spec.Headers, existing)
						}
					}
					spec.Headers[key] = value
				}
				for _, param := range preparedAuth.Target.Query {
					filtered := spec.Target.Query[:0]
					for _, item := range spec.Target.Query {
						if item.Name != param.Name {
							filtered = append(filtered, item)
						}
					}
					spec.Target.Query = append(filtered, param)
				}
			}
			spec.Auth = ""
			return pluginsystem.ExecuteHostRequest(ctx, plugin.Manifest, policy, spec, pluginsystem.HostRequestOptions{
				Trail: gpx, AllowNoContent: true, ClassifyNotSent: true,
			})
		},
	}
	result := runner.Run(ctx, input)
	return e.JSON(http.StatusOK, map[string]any{"ok": result.Status == "complete", "result": result})
}

func newTrailSendGuard(app core.App, instance *core.Record, pluginID, trailID, userID, share string, config map[string]any) func(context.Context) error {
	// Pin the complete stored grant as well as credentials. Concurrent rotation
	// conservatively stops this short transfer; no generation fields are needed.
	instanceID := instance.Id
	authBinding := pluginsystem.JSONMapFromRecord(instance, "auth")
	return func(ctx context.Context) error {
		if err := ctx.Err(); err != nil {
			return err
		}
		current, err := app.FindRecordById("plugin_instances", instanceID)
		if err != nil || current.GetString("user") != userID || current.GetString("plugin_id") != pluginID || !current.GetBool("enabled") {
			return fmt.Errorf("connection changed")
		}
		if !equalSendJSON(config, pluginhost.EffectiveConfig(app, pluginID, current)) || !equalSendJSON(authBinding, pluginsystem.JSONMapFromRecord(current, "auth")) {
			return fmt.Errorf("connection changed")
		}
		currentTrail, err := app.FindRecordById("trails", trailID)
		if err != nil || !util.TrailViewableByUser(app, currentTrail, userID, share) {
			return fmt.Errorf("trail access changed")
		}
		return nil
	}
}

func failedTrailSend(points []pluginsystem.TrailSendWaypoint, reason string) pluginsystem.TrailSendResult {
	result := pluginsystem.TrailSendResult{Status: "failed", Route: pluginsystem.TrailSendComponentResult{Status: "not_transferred", Reason: reason}}
	for _, point := range points {
		result.WaypointResults = append(result.WaypointResults, pluginsystem.TrailSendWaypointResult{ID: point.ID, Status: "not_transferred", Reason: reason})
	}
	_ = pluginsystem.ValidateTrailSendResult(&result, points)
	return result
}

func equalSendJSON(a, b any) bool {
	left, _ := json.Marshal(a)
	right, _ := json.Marshal(b)
	return bytes.Equal(left, right)
}

func trailSendWaypoints(app core.App, trailID string, include bool) ([]pluginsystem.TrailSendWaypoint, error) {
	points := []pluginsystem.TrailSendWaypoint{}
	if !include {
		return points, nil
	}
	records, err := app.FindRecordsByFilter("waypoints", "trail={:trail}", "id", maxSendWaypoints+1, 0, dbx.Params{"trail": trailID})
	if err != nil {
		return nil, err
	}
	if len(records) > maxSendWaypoints {
		return nil, fmt.Errorf("too many waypoints")
	}
	for _, record := range records {
		point := pluginsystem.TrailSendWaypoint{ID: record.Id, Name: record.GetString("name"), Description: record.GetString("description"), Lat: record.GetFloat("lat"), Lon: record.GetFloat("lon"), Icon: record.GetString("icon")}
		if math.IsNaN(point.Lat) || math.IsInf(point.Lat, 0) || math.IsNaN(point.Lon) || math.IsInf(point.Lon, 0) || point.Lat < -90 || point.Lat > 90 || point.Lon < -180 || point.Lon > 180 {
			return nil, fmt.Errorf("invalid waypoint coordinates")
		}
		points = append(points, point)
	}
	return points, nil
}

// Remove only GPX-level waypoints using byte offsets, so namespace prefixes,
// extension payloads, metadata and every track byte remain unchanged.
func stripSendGPXWaypoints(data []byte) ([]byte, error) {
	source := bytes.NewReader(data)
	decoder := xml.NewDecoder(source)
	var tokenStart, decodedCursor int64
	rawCursor := 0
	latin1 := false
	decoder.CharsetReader = func(charset string, input io.Reader) (io.Reader, error) {
		if !strings.EqualFold(charset, "ISO-8859-1") {
			return nil, fmt.Errorf("unsupported GPX encoding %q", charset)
		}
		if tokenStart != 0 || latin1 {
			return nil, fmt.Errorf("GPX encoding declaration is not at the start of the file")
		}
		// xml reads the closing ?> before switching readers, without
		// buffering ahead for a bytes.Reader. InputOffset counts raw
		// bytes up to here, then bytes from the UTF-8 decoder.
		rawCursor = len(data) - source.Len()
		decodedCursor = decoder.InputOffset()
		if int64(rawCursor) != decodedCursor {
			return nil, fmt.Errorf("GPX encoding declaration offset mismatch")
		}
		latin1 = true
		return charmap.ISO8859_1.NewDecoder().Reader(input), nil
	}
	rawOffset := func(offset int64) (int, error) {
		if !latin1 {
			return int(offset), nil
		}
		// Never use read-ahead or the converted offset to slice the
		// original bytes. Walk forward from the last mapped boundary:
		// each Latin-1 byte yields one UTF-8 byte for ASCII, two otherwise.
		for decodedCursor < offset && rawCursor < len(data) {
			decodedCursor++
			if data[rawCursor] >= utf8.RuneSelf {
				decodedCursor++
			}
			rawCursor++
		}
		if decodedCursor != offset {
			return 0, fmt.Errorf("invalid GPX waypoint byte offset")
		}
		return rawCursor, nil
	}
	depth, last := 0, 0
	rootSeen, rootClosed := false, false
	var result []byte
	for {
		tokenStart = decoder.InputOffset()
		token, err := decoder.Token()
		if err == io.EOF {
			break
		}
		if err != nil {
			return nil, err
		}
		switch item := token.(type) {
		case xml.StartElement:
			if depth == 0 {
				if rootSeen || item.Name.Local != "gpx" {
					return nil, fmt.Errorf("invalid GPX root")
				}
				rootSeen = true
			}
			// Some GPX readers match only the local name. Strip root wpt
			// elements regardless of namespace; nested extensions stay intact.
			if depth == 1 && item.Name.Local == "wpt" {
				start, err := rawOffset(tokenStart)
				if err != nil {
					return nil, err
				}
				if err := decoder.Skip(); err != nil {
					return nil, err
				}
				end, err := rawOffset(decoder.InputOffset())
				if err != nil {
					return nil, err
				}
				result = append(result, data[last:start]...)
				last = end
				continue
			}
			depth++
		case xml.EndElement:
			depth--
			if depth == 0 {
				rootClosed = true
			}
		case xml.CharData:
			if depth == 0 && len(bytes.TrimSpace(item)) > 0 {
				return nil, fmt.Errorf("text outside GPX")
			}
		}
	}
	if !rootSeen || !rootClosed || depth != 0 {
		return nil, fmt.Errorf("incomplete GPX")
	}
	if last == 0 {
		return data, nil
	}
	return append(result, data[last:]...), nil
}
