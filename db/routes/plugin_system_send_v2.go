package routes

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"encoding/xml"
	"errors"
	"fmt"
	"io"
	"math"
	"net/http"
	"regexp"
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

var errTrailSendInputTooLarge = errors.New("serialized send input exceeds the 20 MiB plugin limit")

func pluginSystemTrailSendV2(e *core.RequestEvent, data pluginSystemTrailSendRequest, instance, trail *core.Record, plugin pluginsystem.LocalPlugin, capability pluginsystem.CapabilityManifest) error {
	ctx, cancel := context.WithTimeout(e.Request.Context(), pluginsystem.TrailSendTimeout)
	defer cancel()

	gpx, err := util.ReadTrailGPXWithLimit(e.App, trail, maxSendGPXBytes)
	if errors.Is(err, util.ErrTrailGPXTooLarge) {
		return trailSendPreflightError("send_gpx_too_large", "trail GPX cannot be sent")
	}
	if err != nil {
		return trailSendPreflightError("send_gpx_unusable", "trail GPX cannot be sent")
	}
	if len(gpx) == 0 {
		return trailSendPreflightError("send_gpx_missing", "trail has no GPX track")
	}
	gpx, err = stripSendGPXWaypoints(gpx)
	if err != nil {
		return trailSendPreflightError("send_gpx_invalid", "trail GPX is invalid")
	}
	auth, err := decryptedInstanceAuth(instance)
	if err != nil {
		return trailSendPreflightError("send_auth_unavailable", "plugin credentials are unavailable")
	}
	config := pluginhost.EffectiveConfig(e.App, plugin.Manifest.ID, instance)
	pluginConfig := pluginhost.RuntimeConfig(config)
	input := pluginsystem.TrailSendV2Input{
		Instance: pluginsystem.InstanceRef{ID: instance.Id, PluginID: plugin.Manifest.ID},
		Auth:     pluginsystem.PluginInputAuth(plugin, auth), Config: pluginConfig, Name: trail.GetString("name"),
		Trail:     pluginsystem.Track{Format: "gpx", ContentBase64: base64.StdEncoding.EncodeToString(gpx)},
		Requested: pluginsystem.TrailSendRequested{Waypoints: data.IncludeWaypoints},
	}
	if err := loadTrailSendWaypoints(ctx, e.App, trail.Id, &input); err != nil {
		if errors.Is(err, errTrailSendInputTooLarge) {
			return trailSendPreflightError("send_input_too_large", errTrailSendInputTooLarge.Error())
		}
		return apis.NewBadRequestError("invalid send waypoints", nil)
	}
	points := input.Waypoints
	guard := newTrailSendGuard(e.App, instance, plugin.Manifest.ID, trail.Id, e.Auth.Id, data.Share, config)
	policy := pluginhost.InstancePolicy(plugin, config)
	runtime, err := pluginsystem.NewRuntimeRegistry().RuntimeFor(plugin)
	if err != nil {
		return trailSendPreflightError("send_runtime_unavailable", "plugin runtime is unavailable")
	}
	session, err := runtime.OpenSession(ctx, plugin, policy.WithHostAuth(auth))
	if err != nil {
		return trailSendPreflightError("send_runtime_unavailable", "plugin runtime is unavailable")
	}
	defer session.Close(ctx)

	// Re-check the snapshot after worker admission, before any provider I/O.
	// Do not mix an old file reference with concurrently edited waypoints.
	freshTrail, err := e.App.FindRecordById("trails", trail.Id)
	if err != nil {
		return apis.NewNotFoundError("trail not found", nil)
	}
	if freshTrail.GetString("gpx") != trail.GetString("gpx") || freshTrail.GetString("name") != input.Name ||
		!trailSendWaypointsUnchanged(ctx, e.App, trail.Id, input) {
		return trailSendPreflightError("send_input_changed", "send_input_changed")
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

// Account for the exact initial JSON input before worker admission (session
// login can contact the provider). Later steps also include a response/state
// and are still checked by the runner.
func loadTrailSendWaypoints(ctx context.Context, app core.App, trailID string, input *pluginsystem.TrailSendV2Input) error {
	input.Waypoints = []pluginsystem.TrailSendWaypoint{}
	base, err := json.Marshal(input)
	if err != nil {
		return err
	}
	remaining := pluginsystem.TrailSendMaxInputBytes - len(base)
	if remaining < 0 {
		return errTrailSendInputTooLarge
	}
	if !input.Requested.Waypoints {
		return nil
	}
	points := []pluginsystem.TrailSendWaypoint{}
	err = streamTrailSendWaypoints(ctx, app, trailID, func(point pluginsystem.TrailSendWaypoint) error {
		// The contents alone are a lower bound, even before JSON escaping.
		if len(point.ID)+len(point.Name)+len(point.Description)+len(point.Icon) > remaining {
			return errTrailSendInputTooLarge
		}
		encoded, err := json.Marshal(point)
		if err != nil {
			return err
		}
		remaining -= len(encoded)
		if len(points) > 0 {
			remaining-- // comma between array entries
		}
		if remaining < 0 {
			return errTrailSendInputTooLarge
		}
		points = append(points, point)
		return nil
	})
	if err == nil {
		input.Waypoints = points
	}
	return err
}

func trailSendWaypointsUnchanged(ctx context.Context, app core.App, trailID string, input pluginsystem.TrailSendV2Input) bool {
	if !input.Requested.Waypoints {
		return true
	}
	i := 0
	err := streamTrailSendWaypoints(ctx, app, trailID, func(point pluginsystem.TrailSendWaypoint) error {
		if i >= len(input.Waypoints) || point != input.Waypoints[i] {
			return fmt.Errorf("send waypoints changed")
		}
		i++
		return nil
	})
	return err == nil && i == len(input.Waypoints)
}

func streamTrailSendWaypoints(ctx context.Context, app core.App, trailID string, visit func(pluginsystem.TrailSendWaypoint) error) error {
	rows, err := app.DB().NewQuery(`
		SELECT id, COALESCE(name, ''), COALESCE(description, ''), COALESCE(lat, 0), COALESCE(lon, 0), COALESCE(icon, '')
		FROM waypoints WHERE trail = {:trail} ORDER BY id
	`).Bind(dbx.Params{"trail": trailID}).WithContext(ctx).Rows()
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var point pluginsystem.TrailSendWaypoint
		if err := rows.Scan(&point.ID, &point.Name, &point.Description, &point.Lat, &point.Lon, &point.Icon); err != nil {
			return err
		}
		if math.IsNaN(point.Lat) || math.IsInf(point.Lat, 0) || math.IsNaN(point.Lon) || math.IsInf(point.Lon, 0) || point.Lat < -90 || point.Lat > 90 || point.Lon < -180 || point.Lon > 180 {
			return fmt.Errorf("invalid waypoint coordinates")
		}
		if err := visit(point); err != nil {
			return err
		}
	}
	return rows.Err()
}

const sendGPXUTF8BOM = "\uFEFF"

// Match just the leading XML 1.0 declaration. Go's encoding probe misses
// legal whitespace around '=', so it cannot reliably reject a BOM conflict.
var sendGPXXMLDeclaration = regexp.MustCompile(
	`^<\?xml[ \t\r\n]+version[ \t\r\n]*=[ \t\r\n]*(?:"1\.0"|'1\.0')` +
		`(?:[ \t\r\n]+encoding[ \t\r\n]*=[ \t\r\n]*("[A-Za-z][A-Za-z0-9._-]*"|'[A-Za-z][A-Za-z0-9._-]*'))?` +
		`(?:[ \t\r\n]+standalone[ \t\r\n]*=[ \t\r\n]*(?:"yes"|"no"|'yes'|'no'))?[ \t\r\n]*\?>`,
)

func newSendGPXDecoder(data []byte) (*xml.Decoder, func(int64) (int, error), error) {
	parseStart := 0
	hasBOM := bytes.HasPrefix(data, []byte(sendGPXUTF8BOM))
	if hasBOM {
		parseStart = len(sendGPXUTF8BOM)
		if bytes.HasPrefix(data[parseStart:], []byte(sendGPXUTF8BOM)) {
			return nil, nil, fmt.Errorf("GPX has multiple UTF-8 BOMs")
		}
	}
	var declared string
	// Do not mistake processing instructions (e.g. xml-stylesheet) for the
	// declaration. The declaration, if present, must start after the BOM.
	if tail, ok := bytes.CutPrefix(data[parseStart:], []byte("<?xml")); ok && len(tail) > 0 &&
		strings.IndexByte(" \t\r\n?", tail[0]) >= 0 {
		declaration := sendGPXXMLDeclaration.FindSubmatch(data[parseStart:])
		if declaration == nil {
			return nil, nil, fmt.Errorf("invalid GPX XML declaration")
		}
		if value := declaration[1]; len(value) > 0 {
			declared = string(value[1 : len(value)-1])
		}
		parseStart += len(declaration[0])
	}
	if hasBOM && declared != "" && !strings.EqualFold(declared, "UTF-8") {
		return nil, nil, fmt.Errorf("GPX UTF-8 BOM conflicts with encoding %q", declared)
	}

	payload := data[parseStart:]
	var charset *charmap.Charmap
	switch strings.ToLower(declared) {
	case "", "utf-8":
	case "ascii", "us-ascii":
		for _, b := range payload {
			if b >= utf8.RuneSelf {
				return nil, nil, fmt.Errorf("non-ASCII byte in ASCII GPX")
			}
		}
	case "iso-8859-1", "iso_8859-1", "iso-ir-100", "latin1", "l1", "ibm819", "cp819", "csisolatin1":
		charset = charmap.ISO8859_1
	case "windows-1252":
		charset = charmap.Windows1252
		for _, b := range payload {
			if b >= utf8.RuneSelf && charset.DecodeByte(b) == utf8.RuneError {
				return nil, nil, fmt.Errorf("undefined Windows-1252 byte in GPX")
			}
		}
	default:
		return nil, nil, fmt.Errorf("unsupported GPX encoding %q", declared)
	}

	// Neither the BOM nor the declaration is fed to the XML decoder. They
	// stay in the original bytes, and there is no reader switch mid-stream.
	var reader io.Reader = bytes.NewReader(payload)
	if charset != nil {
		reader = charset.NewDecoder().Reader(reader)
	}
	decoder := xml.NewDecoder(reader)
	decoder.CharsetReader = func(string, io.Reader) (io.Reader, error) {
		return nil, fmt.Errorf("GPX encoding declaration is not at the start of the file")
	}

	rawCursor, decodedCursor := parseStart, int64(0)
	rawOffset := func(offset int64) (int, error) {
		if charset == nil {
			if offset < 0 || offset > int64(len(payload)) {
				return 0, fmt.Errorf("invalid GPX waypoint byte offset")
			}
			return parseStart + int(offset), nil
		}
		// InputOffset counts converted UTF-8 bytes, not reader read-ahead.
		// Walk the bounded input once, using the same byte-to-rune mapping
		// as the decoder (a Windows-1252 byte can expand to three bytes).
		for decodedCursor < offset && rawCursor < len(data) {
			decodedCursor += int64(utf8.RuneLen(charset.DecodeByte(data[rawCursor])))
			rawCursor++
		}
		if decodedCursor != offset {
			return 0, fmt.Errorf("invalid GPX waypoint byte offset")
		}
		return rawCursor, nil
	}
	return decoder, rawOffset, nil
}

// Remove only GPX-level waypoints using byte offsets, so namespace prefixes,
// extension payloads, metadata and every track byte remain unchanged.
func stripSendGPXWaypoints(data []byte) ([]byte, error) {
	decoder, rawOffset, err := newSendGPXDecoder(data)
	if err != nil {
		return nil, err
	}
	depth, last := 0, 0
	rootSeen := false
	var result []byte
	for {
		tokenStart := decoder.InputOffset()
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
				if start < last || end < start {
					return nil, fmt.Errorf("invalid GPX waypoint byte range")
				}
				result = append(result, data[last:start]...)
				last = end
				continue
			}
			depth++
		case xml.EndElement:
			depth--
		case xml.CharData:
			if depth == 0 && len(bytes.TrimSpace(item)) > 0 {
				return nil, fmt.Errorf("text outside GPX")
			}
		}
	}
	if !rootSeen || depth != 0 {
		return nil, fmt.Errorf("incomplete GPX")
	}
	if last == 0 {
		return data, nil
	}
	return append(result, data[last:]...), nil
}
