package main

import (
	"bytes"
	"crypto/sha1"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"strconv"
	"strings"
	"unicode/utf8"

	"github.com/open-wanderer/wanderer/plugins/sdk"
	"github.com/open-wanderer/wanderer/plugins/sdk/polyline"
)

const sendJSONMaxBytes int64 = 16 * 1024 * 1024

// The v2 host clamps response bodies to this ceiling (db/pluginsystem/trail_send.go).
const sendV2ResponseMaxBytes = 4 * 1024 * 1024

type hammerheadSendState struct {
	Phase             string   `json:"phase"`
	UserID            string   `json:"userId"`
	RouteID           string   `json:"routeId,omitempty"`
	TrackHash         string   `json:"trackHash,omitempty"`
	ExistingPOIHashes []string `json:"existingPoiHashes,omitempty"`
	NotifyBits        []byte   `json:"notifyBits,omitempty"`
	NotifyCount       int      `json:"notifyCount,omitempty"`
	Warnings          []string `json:"warnings,omitempty"`
}

func (s hammerheadSendState) validNotifyFlags(count int) bool {
	if count == 0 || s.NotifyCount != count || len(s.NotifyBits) != (count+7)/8 {
		return false
	}
	// Unused high bits of the final byte must be zero.
	return count%8 == 0 || s.NotifyBits[len(s.NotifyBits)-1]>>uint(count%8) == 0
}

func (s hammerheadSendState) notifyAt(i int) bool {
	return s.NotifyBits[i/8]&(1<<uint(i%8)) != 0
}

type nativeSendPOI struct {
	ID          string   `json:"id"`
	Type        string   `json:"type"`
	Name        string   `json:"name"`
	Description string   `json:"description"`
	Location    location `json:"location"`
	SourceID    string   `json:"sourceId"`
	Notify      bool     `json:"notify"`
	Global      bool     `json:"global"`
}

// prepareHammerheadTrailSendV2 is a pure planner. Session authentication and all
// network I/O belong to the host; only the small WASM wrapper reads session data.
func prepareHammerheadTrailSendV2(input sdk.TrailSendV2Input, userID string) (sdk.TrailSendV2Output, error) {
	if !safeSendID(userID) {
		return sdk.TrailSendV2Output{}, errors.New("invalid session user id")
	}
	state := hammerheadSendState{Phase: "upload", UserID: userID}
	if len(input.State) == 0 || string(input.State) == "null" {
		if input.PreviousResponse != nil || input.PreviousError != nil {
			return sdk.TrailSendV2Output{}, errors.New("unexpected initial response")
		}
		// The host keeps this snapshot fixed for subsequent planning calls.
		if err := validateSendV2Input(input); err != nil {
			return sdk.TrailSendV2Output{}, err
		}
		if !sendWaypointReadbackCanFit(input.Waypoints) {
			return sendV2Failure(input, state, false, "waypoint_readback_too_large"), nil
		}
		request := sendRequest("POST", "/v1/users/"+userID+"/routes/import/file")
		request.Body = &sdk.HostRequestBody{Type: sdk.HostRequestBodyTypeMultipart, Parts: []sdk.MultipartPart{{Name: "file", Source: sdk.MultipartSourceTrail, Filename: trailGPXFilename(input.Name), ContentType: "application/gpx+xml"}}}
		return sendV2Next(state, request, nil)
	}
	if err := json.Unmarshal(input.State, &state); err != nil || state.UserID != userID {
		return sdk.TrailSendV2Output{}, errors.New("invalid send state")
	}
	if state.Phase != "upload" && state.Phase != "load" && state.Phase != "save" && state.Phase != "verify" {
		return sdk.TrailSendV2Output{}, errors.New("invalid send phase")
	}
	if state.Phase != "upload" && !safeSendID(state.RouteID) {
		return sdk.TrailSendV2Output{}, errors.New("invalid route id")
	}
	if input.PreviousError != nil {
		unknown := input.PreviousError.Execution != "not_sent" && (state.Phase == "upload" || state.Phase == "save")
		return sendV2Failure(input, state, unknown, "provider_request_failed"), nil
	}
	if input.PreviousResponse == nil {
		return sdk.TrailSendV2Output{}, errors.New("missing previous response")
	}
	response := input.PreviousResponse
	if response.Status < 200 || response.Status >= 300 {
		unknown := (state.Phase == "upload" || state.Phase == "save") &&
			(response.Status < 400 || response.Status >= 500 || response.Status == 408)
		return sendV2Failure(input, state, unknown, "provider_request_rejected"), nil
	}
	if state.Phase == "upload" && response.Status == 202 {
		// Accepted for processing is not confirmation that a route exists.
		return sendV2Result(input, state, "unknown", "unknown", "not_transferred", "upload_not_confirmed"), nil
	}
	body, err := base64.StdEncoding.DecodeString(response.BodyBase64)
	if err != nil {
		return sendV2Failure(input, state, state.Phase == "upload" || state.Phase == "save", "invalid_provider_response"), nil
	}
	switch state.Phase {
	case "upload":
		// A synchronous success confirms the upload even when its body has
		// no usable route ID. Only the native waypoint follow-up needs one.
		state.RouteID = uploadedRouteID(body)
		if len(input.Waypoints) == 0 {
			return sendV2Result(input, state, "complete", "transferred", "not_transferred", ""), nil
		}
		if state.RouteID == "" {
			return sendV2Result(input, state, "partial", "transferred", "not_transferred", "upload_id_missing"), nil
		}
		state.Phase = "load"
		progress := sendV2Result(input, state, "partial", "transferred", "not_transferred", "waypoints_pending").Result
		return sendV2Next(state, sendRequest("GET", sendRoutePath(state)), progress)
	case "load":
		document, err := decodeSendObject(body)
		if err != nil || sendObjectID(document) != state.RouteID {
			return sendV2Failure(input, state, false, "invalid_provider_response"), nil
		}
		var track string
		if err := json.Unmarshal(document["routePolyline"], &track); err != nil || track == "" {
			return sendV2Failure(input, state, false, "route_geometry_missing"), nil
		}
		points, err := polyline.Decode(track, 1e5)
		if err != nil || len(points) < 2 {
			return sendV2Failure(input, state, false, "invalid_route_geometry"), nil
		}
		for _, point := range points {
			if !validSendCoordinates(point[0], point[1]) {
				return sendV2Failure(input, state, false, "invalid_route_geometry"), nil
			}
		}
		state.TrackHash = textHash(track)
		var existing []json.RawMessage
		if raw := document["pointsOfInterest"]; len(raw) > 0 && string(raw) != "null" {
			if err := json.Unmarshal(raw, &existing); err != nil {
				return sendV2Failure(input, state, false, "invalid_provider_response"), nil
			}
		}
		state.NotifyCount = len(input.Waypoints)
		state.NotifyBits = make([]byte, (state.NotifyCount+7)/8)
		state.ExistingPOIHashes = make([]string, 0, len(existing))
		usedIDs := make(map[string]bool, len(existing)+len(input.Waypoints))
		for _, raw := range existing {
			old, err := decodeSendObject(raw)
			if err != nil {
				return sendV2Failure(input, state, false, "invalid_provider_response"), nil
			}
			id := sendObjectID(old)
			if id == "" || usedIDs[id] {
				return sendV2Failure(input, state, false, "waypoint_id_conflict"), nil
			}
			usedIDs[id] = true
			hash, err := sendJSONHash(raw)
			if err != nil {
				return sendV2Failure(input, state, false, "invalid_provider_response"), nil
			}
			state.ExistingPOIHashes = append(state.ExistingPOIHashes, hash)
		}
		for index, waypoint := range input.Waypoints {
			notify := nearSendRoute(waypoint, points)
			if notify {
				state.NotifyBits[index/8] |= 1 << uint(index%8)
			} else {
				state.Warnings = appendWarning(state.Warnings, "waypoint_off_route")
			}
			poi, warning := sendWaypointPOI(waypoint, state.RouteID, notify)
			if warning != "" {
				state.Warnings = appendWarning(state.Warnings, warning)
			}
			if waypoint.Ele != nil {
				state.Warnings = appendWarning(state.Warnings, "waypoint_elevation_not_supported")
			}
			if usedIDs[poi.ID] {
				return sendV2Failure(input, state, false, "waypoint_id_conflict"), nil
			}
			usedIDs[poi.ID] = true
			raw, err := json.Marshal(poi)
			if err != nil {
				return sdk.TrailSendV2Output{}, errors.New("cannot encode waypoint")
			}
			existing = append(existing, raw)
		}
		document["pointsOfInterest"], err = json.Marshal(existing)
		if err != nil {
			return sdk.TrailSendV2Output{}, errors.New("cannot encode waypoints")
		}
		// Match Dashboard's explicit edit DTO. Preserve opaque/nested values in
		// editable fields without echoing unrelated read-only response fields.
		update := map[string]json.RawMessage{}
		for _, field := range []string{"id", "name", "source", "routingType", "routingConfig", "waypoints", "routePolyline", "pointsOfInterest", "surfaceSummary", "stemSheet", "collections"} {
			if raw, exists := document[field]; exists {
				update[field] = raw
			}
		}
		if input.Name != "" {
			update["name"], _ = json.Marshal(input.Name)
		}
		request := sendRequest("PUT", sendRoutePath(state))
		request.Body = &sdk.HostRequestBody{Type: sdk.HostRequestBodyTypeJSON, JSON: update}
		state.Phase = "save"
		progress := sendV2Result(input, state, "partial", "transferred", "not_transferred", "waypoints_pending").Result
		return sendV2Next(state, request, progress)
	case "save":
		if !state.validNotifyFlags(len(input.Waypoints)) {
			return sendV2Failure(input, state, true, "invalid_provider_response"), nil
		}
		// A successful PUT (including an empty 204) is followed by a read: count
		// success only when the provider actually retains the expected POIs.
		state.Phase = "verify"
		progress := sendV2Result(input, state, "unknown", "transferred", "unknown", "waypoints_not_confirmed").Result
		return sendV2Next(state, sendRequest("GET", sendRoutePath(state)), progress)
	case "verify":
		return verifySentWaypoints(input, state, body), nil
	}
	return sdk.TrailSendV2Output{}, errors.New("invalid send phase")
}

func validateSendV2Input(input sdk.TrailSendV2Input) error {
	if input.Trail.Format != "gpx" || input.Trail.ContentBase64 == "" {
		return errors.New("a GPX trail is required")
	}
	gpx := base64.NewDecoder(base64.StdEncoding, strings.NewReader(input.Trail.ContentBase64))
	if _, err := io.Copy(io.Discard, gpx); err != nil {
		return errors.New("invalid GPX encoding")
	}
	if !input.Requested.Waypoints && len(input.Waypoints) > 0 {
		return errors.New("unrequested waypoints")
	}
	seen := map[string]bool{}
	for _, waypoint := range input.Waypoints {
		if waypoint.ID == "" || seen[waypoint.ID] {
			return errors.New("invalid waypoint id")
		}
		seen[waypoint.ID] = true
		if !validSendCoordinates(waypoint.Lat, waypoint.Lon) {
			return errors.New("invalid waypoint coordinates")
		}
		if waypoint.Ele != nil && (math.IsNaN(*waypoint.Ele) || math.IsInf(*waypoint.Ele, 0)) {
			return errors.New("invalid waypoint elevation")
		}
	}
	return nil
}

// Count only bytes unavoidable in a successful confirmation. The actual route
// ID, geometry, existing POIs and provider serialization can all add bytes.
func sendWaypointReadbackCanFit(waypoints []sdk.TrailSendWaypoint) bool {
	if len(waypoints) == 0 {
		return true
	}
	// A valid route has a nonempty ID and at least two encoded lat/lng pairs.
	const envelope = `{"id":"x","routePolyline":"????","pointsOfInterest":[]}`
	const compactPOI = `{"type":"","name":"","description":"","sourceId":"x","location":{"lat":0,"lng":0}}`
	const fullExtra = len(`,"id":"00000000-0000-0000-0000-000000000000","notify":true,"global":false`)
	contentOf := func(point sdk.TrailSendWaypoint) sendPOIContent {
		poiType, _ := sendPOIType(point.Icon)
		return expectedSendPOIContent(nativeSendPOI{
			Type: poiType, Name: point.Name, Description: point.Description,
			Location: location{Lat: point.Lat, Lng: point.Lon},
		}) // SourceID is common to all expected waypoints.
	}
	remaining := sendV2ResponseMaxBytes - len(envelope)
	for i, point := range waypoints {
		content := contentOf(point)
		remaining -= len(compactPOI) + len(content.Type) +
			minSendDecimalBytes(content.Lat) + minSendDecimalBytes(content.Lng) - 2
		if i > 0 {
			remaining-- // comma between array entries
		}
		// Subtract separately, so no sum of input lengths can overflow.
		for _, text := range [...]string{point.Name, point.Description} {
			if len(text) > remaining {
				return false
			}
			remaining -= len(text)
			for j := 0; j < len(text); j++ {
				// Raw UTF-8 is legal except for the required JSON escapes.
				switch c := text[j]; c {
				case '"', '\\', '\b', '\t', '\n', '\f', '\r':
					remaining--
				default:
					if c < ' ' {
						remaining -= 5 // \u00xx instead of one raw byte
					}
				}
				if remaining < 0 {
					return false
				}
			}
		}
	}
	// No tuple map is needed if the budget fits even when every point needs
	// the extra bytes for an exact ID and booleans.
	if len(waypoints) <= remaining/fullExtra {
		return true
	}
	// Compact verification only accepts unique tuples. For a repeated tuple,
	// every member (including the first) needs its own exact ID and booleans.
	repeated := make(map[sendPOIContent]bool)
	for _, point := range waypoints {
		content := contentOf(point)
		if alreadyRepeated, seen := repeated[content]; seen {
			remaining -= fullExtra
			if !alreadyRepeated {
				remaining -= fullExtra
				repeated[content] = true
			}
			if remaining < 0 {
				return false
			}
		} else {
			repeated[content] = false
		}
	}
	return true
}

// key is the canonical decimal of an expected float: zero, or a signed
// integer of at most 17 significant digits followed by "e" and an exponent.
func minSendDecimalBytes(key string) int {
	if key == "0" {
		return 1
	}
	digits, exp, _ := strings.Cut(key, "e")
	exponent, _ := strconv.Atoi(exp)
	sign := 0
	if digits[0] == '-' {
		sign = 1
		digits = digits[1:]
	}
	n := len(digits)
	// Plain decimal: pad only if the point is outside the digits.
	plain := n + 1
	if exponent >= 0 {
		plain = n + exponent
	} else if n+exponent <= 0 {
		plain = 2 - exponent // "0." plus leading zeroes and the digits
	}
	best := plain
	// Try each position within the significant digits, including an integer
	// mantissa. Exterior zeroes cost at least as much as they could save in
	// exponent digits/sign; omitting the exponent is covered by plain above.
	for split := 1; split <= n; split++ {
		e := exponent + n - split
		size := n
		if split != n {
			size++ // decimal point
		}
		if e != 0 {
			size += 2 // 'e' and at least one digit
			if e < 0 {
				size++ // minus sign; a plus sign is optional
				e = -e
			}
			for e >= 10 {
				size++
				e /= 10
			}
		}
		best = min(best, size)
	}
	return sign + best
}

func validSendCoordinates(lat, lon float64) bool {
	return lat >= -90 && lat <= 90 && lon >= -180 && lon <= 180
}

func safeSendID(id string) bool {
	if id == "" || len(id) > 256 || id == "." || id == ".." {
		return false
	}
	for _, c := range id {
		if !(c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c == '.' || c == '_' || c == '-') {
			return false
		}
	}
	return true
}

func uploadedRouteID(body []byte) string {
	// The public dashboard does not consume the upload response. Accept only an
	// unambiguous route object or singleton array, and never infer IDs from URLs.
	body = bytes.TrimSpace(body)
	if len(body) > 0 && body[0] == '[' {
		var array []json.RawMessage
		if json.Unmarshal(body, &array) != nil || len(array) != 1 {
			return ""
		}
		body = array[0]
	}
	document, err := decodeSendObject(body)
	id := sendObjectID(document)
	if err != nil || !safeSendID(id) {
		return ""
	}
	return id
}

func sendRequest(method, path string) sdk.HostRequestSpec {
	return sdk.HostRequestSpec{
		Method: method, Target: sdk.RequestTarget{Type: "connector", Connector: "api", Path: path},
		Auth: "provider_session", Headers: map[string]string{"Accept": "application/json"},
		Expect: sdk.ResponseExpect{ContentTypes: []string{"application/json"}, MaxBytes: sendJSONMaxBytes},
	}
}

func sendRoutePath(state hammerheadSendState) string {
	return "/v1/users/" + state.UserID + "/routes/" + state.RouteID
}

func sendV2Next(state hammerheadSendState, request sdk.HostRequestSpec, progress *sdk.TrailSendResult) (sdk.TrailSendV2Output, error) {
	data, err := json.Marshal(state)
	if err != nil {
		return sdk.TrailSendV2Output{}, errors.New("cannot encode send state")
	}
	return sdk.TrailSendV2Output{State: data, NextRequest: &request, Progress: progress}, nil
}

func sendV2Failure(input sdk.TrailSendV2Input, state hammerheadSendState, unknown bool, reason string) sdk.TrailSendV2Output {
	status, routeStatus, waypointStatus := "failed", "not_transferred", "not_transferred"
	if state.RouteID != "" {
		status, routeStatus = "partial", "transferred"
	}
	if unknown || state.Phase == "verify" {
		status, waypointStatus = "unknown", "unknown"
		if state.RouteID == "" {
			routeStatus = "unknown"
		}
	}
	return sendV2Result(input, state, status, routeStatus, waypointStatus, reason)
}

func sendV2Result(input sdk.TrailSendV2Input, state hammerheadSendState, status, routeStatus, waypointStatus, reason string) sdk.TrailSendV2Output {
	result := sdk.TrailSendResult{Status: status, Warnings: state.Warnings}
	result.Route.Status = routeStatus
	result.Route.Reason = reason
	if state.RouteID != "" {
		result.RemoteResource = &sdk.TrailSendRemoteResource{ID: state.RouteID, URL: "https://dashboard.hammerhead.io/routes/" + state.RouteID}
	}
	for _, waypoint := range input.Waypoints {
		result.WaypointResults = append(result.WaypointResults, sdk.TrailSendWaypointResult{ID: waypoint.ID, Status: waypointStatus, Reason: reason})
	}
	return sdk.TrailSendV2Output{Result: &result}
}

// Reject duplicate keys rather than letting JSON's last value choose a route
// ID, editable field, or confirmed POI. Keep field values opaque for the PUT.
func decodeSendObject(body []byte) (map[string]json.RawMessage, error) {
	decoder := json.NewDecoder(bytes.NewReader(body))
	token, err := decoder.Token()
	if err != nil || token != json.Delim('{') {
		return nil, errors.New("expected a JSON object")
	}
	document := make(map[string]json.RawMessage)
	for decoder.More() {
		token, err := decoder.Token()
		key, ok := token.(string)
		if err != nil || !ok {
			return nil, errors.New("invalid JSON object key")
		}
		if _, exists := document[key]; exists {
			return nil, errors.New("duplicate JSON object key")
		}
		if key != "id" && strings.EqualFold(key, "id") {
			return nil, errors.New("ambiguous object id")
		}
		var raw json.RawMessage
		if err := decoder.Decode(&raw); err != nil {
			return nil, err
		}
		document[key] = raw
	}
	token, err = decoder.Token()
	if err != nil || token != json.Delim('}') || decoder.Decode(new(any)) != io.EOF {
		return nil, errors.New("invalid JSON object")
	}
	return document, nil
}

func sendObjectID(document map[string]json.RawMessage) string {
	var id string
	_ = json.Unmarshal(document["id"], &id)
	return id
}

func verifySentWaypoints(input sdk.TrailSendV2Input, state hammerheadSendState, body []byte) sdk.TrailSendV2Output {
	document, err := decodeSendObject(body)
	if err != nil || !utf8.Valid(body) || hasSendKeyAliases(document, "routePolyline", "pointsOfInterest") ||
		sendObjectID(document) != state.RouteID || !state.validNotifyFlags(len(input.Waypoints)) {
		return sendV2Failure(input, state, true, "invalid_provider_response")
	}
	var track string
	if json.Unmarshal(document["routePolyline"], &track) != nil || textHash(track) != state.TrackHash {
		return sendV2Failure(input, state, true, "route_geometry_changed")
	}
	var rawPOIs []json.RawMessage
	if json.Unmarshal(document["pointsOfInterest"], &rawPOIs) != nil {
		return sendV2Failure(input, state, true, "invalid_provider_response")
	}
	expected := make([]nativeSendPOI, len(input.Waypoints))
	sentCounts := make(map[sendPOIContent]int, len(expected))
	for i, waypoint := range input.Waypoints {
		expected[i], _ = sendWaypointPOI(waypoint, state.RouteID, state.notifyAt(i))
		sentCounts[expectedSendPOIContent(expected[i])]++
	}
	type projectionEvidence struct {
		count   int
		compact bool
	}
	projections := make(map[sendPOIContent]projectionEvidence)
	existing := make(map[string][]string, len(state.ExistingPOIHashes))
	for _, hash := range state.ExistingPOIHashes {
		existing[hash] = nil
	}
	pois := map[string][]map[string]json.RawMessage{}
	ambiguousProjection := false
	for _, raw := range rawPOIs {
		if trimmed := bytes.TrimSpace(raw); len(trimmed) == 0 || trimmed[0] != '{' {
			// A non-object entry cannot identify any of the sent points.
			continue
		}
		poi, err := decodeSendObject(raw)
		if err != nil {
			// A malformed entry cannot confirm a point, but any ID it
			// mentions must still prevent confirmation of a duplicate.
			for _, id := range possibleSendPOIIDs(raw) {
				pois[id] = append(pois[id], nil)
			}
			// Repeated keys can conceal a second copy of a projected tuple.
			ambiguousProjection = true
			continue
		}
		id := sendObjectID(poi)
		if len(existing) > 0 {
			hash, err := sendJSONHash(raw)
			if err != nil {
				return sendV2Failure(input, state, true, "invalid_provider_response")
			}
			if _, ok := existing[hash]; ok && uniqueSendJSONKeys(json.NewDecoder(bytes.NewReader(raw))) {
				existing[hash] = append(existing[hash], id)
			}
		}
		if id != "" {
			pois[id] = append(pois[id], poi)
		}
		coords, coordsErr := decodeSendObject(poi["location"])
		if hasSendKeyAliases(poi, "type", "name", "description", "sourceId", "location") ||
			hasSendKeyAliases(coords, "lat", "lng") ||
			(coordsErr != nil && bytes.HasPrefix(bytes.TrimSpace(poi["location"]), []byte("{"))) {
			ambiguousProjection = true
			continue
		}
		content, ok := readSendPOIContent(poi, coords)
		if ok && sentCounts[content] != 0 {
			// All matching projections count, including records with an ID,
			// malformed flags, extra fields, or pre-existing points.
			evidence := projections[content]
			evidence.count++
			// The five required fields and two required coordinates exhaust
			// the compact shape; in particular none of id/notify/global exists.
			evidence.compact = len(poi) == 5 && len(coords) == 2
			projections[content] = evidence
		}
	}
	output := sendV2Result(input, state, "complete", "transferred", "transferred", "")
	existingIntact := true
	for _, ids := range existing {
		if len(ids) != 1 || len(pois[ids[0]]) != 1 {
			existingIntact = false
			output.Result.Status = "unknown"
			output.Result.Warnings = appendWarning(output.Result.Warnings, "existing_waypoint_changed")
			break
		}
	}
	for index, want := range expected {
		actual := pois[want.ID]
		content := expectedSendPOIContent(want)
		projected := projections[content]
		exact := len(actual) == 1 && matchesSendPOI(actual[0], want)
		compact := len(actual) == 0 && existingIntact && !ambiguousProjection &&
			sentCounts[content] == 1 && projected.count == 1 && projected.compact
		if !exact && !compact {
			// One read can be stale or return normalized fields. Absence or
			// mismatch does not prove that an accepted write lost the point.
			output.Result.Status = "unknown"
			output.Result.WaypointResults[index].Status = "unknown"
			output.Result.WaypointResults[index].Reason = "waypoint_not_confirmed"
		}
	}
	return output
}

// The entry is syntactically valid JSON, but may have repeated keys. Collect
// possible top-level IDs rather than letting the last key win or matching by
// name/location. These IDs are used only to withhold confirmation.
func possibleSendPOIIDs(raw json.RawMessage) []string {
	decoder := json.NewDecoder(bytes.NewReader(raw))
	if token, err := decoder.Token(); err != nil || token != json.Delim('{') {
		return nil
	}
	var ids []string
	for decoder.More() {
		token, err := decoder.Token()
		key, ok := token.(string)
		if err != nil || !ok {
			break
		}
		var field json.RawMessage
		if decoder.Decode(&field) != nil {
			break
		}
		var id string
		if strings.EqualFold(key, "id") && json.Unmarshal(field, &id) == nil && id != "" {
			ids = append(ids, id)
		}
	}
	return ids
}

func matchesSendPOI(object map[string]json.RawMessage, want nativeSendPOI) bool {
	coords, err := decodeSendObject(object["location"])
	if err != nil || hasSendKeyAliases(object, "type", "name", "description", "sourceId", "location", "notify", "global") ||
		hasSendKeyAliases(coords, "lat", "lng") {
		return false
	}
	content, ok := readSendPOIContent(object, coords)
	return ok && content == expectedSendPOIContent(want) &&
		matchesSendField(object, "notify", want.Notify) &&
		matchesSendField(object, "global", want.Global)
}

type sendPOIContent struct {
	Type, Name, Description, SourceID string
	Lat, Lng                          string
}

func expectedSendPOIContent(poi nativeSendPOI) sendPOIContent {
	return sendPOIContent{poi.Type, poi.Name, poi.Description, poi.SourceID,
		sendDecimalKey(strconv.FormatFloat(poi.Location.Lat, 'g', -1, 64)),
		sendDecimalKey(strconv.FormatFloat(poi.Location.Lng, 'g', -1, 64))}
}

func readSendPOIContent(object, coords map[string]json.RawMessage) (sendPOIContent, bool) {
	var content sendPOIContent
	for _, field := range []struct {
		key string
		dst *string
	}{{"type", &content.Type}, {"name", &content.Name}, {"description", &content.Description}, {"sourceId", &content.SourceID}} {
		var value *string
		if json.Unmarshal(object[field.key], &value) != nil || value == nil {
			return sendPOIContent{}, false
		}
		*field.dst = *value
	}
	var lat, lng *float64
	if json.Unmarshal(coords["lat"], &lat) != nil || json.Unmarshal(coords["lng"], &lng) != nil ||
		lat == nil || lng == nil || !validSendCoordinates(*lat, *lng) {
		return sendPOIContent{}, false
	}
	content.Lat = sendDecimalKey(string(coords["lat"]))
	content.Lng = sendDecimalKey(string(coords["lng"]))
	return content, content.Lat != "" && content.Lng != ""
}

// Canonicalize a JSON number as digits * 10^exponent without rounding or
// exponent expansion. For example 1.20, 1.2, and 12e-1 compare equal.
func sendDecimalKey(number string) string {
	exponent := 0
	if i := strings.IndexAny(number, "eE"); i != -1 {
		var err error
		exponent, err = strconv.Atoi(number[i+1:])
		if err != nil || exponent < -int(sendJSONMaxBytes) || exponent > int(sendJSONMaxBytes) {
			return ""
		}
		number = number[:i]
	}
	sign := ""
	if strings.HasPrefix(number, "-") {
		sign, number = "-", number[1:]
	}
	if i := strings.IndexByte(number, '.'); i != -1 {
		exponent -= len(number) - i - 1
		number = number[:i] + number[i+1:]
	}
	number = strings.TrimLeft(number, "0")
	if number == "" {
		return "0"
	}
	digits := strings.TrimRight(number, "0")
	return sign + digits + "e" + strconv.Itoa(exponent+len(number)-len(digits))
}

func hasSendKeyAliases(object map[string]json.RawMessage, keys ...string) bool {
	for key := range object {
		for _, expected := range keys {
			if key != expected && strings.EqualFold(key, expected) {
				return true
			}
		}
	}
	return false
}

// A canonical hash alone could hide repeated keys inside an opaque old POI.
// Traverse only records with an expected hash; no reinterpretation of values.
func uniqueSendJSONKeys(decoder *json.Decoder) bool {
	decoder.UseNumber()
	token, err := decoder.Token()
	if err != nil {
		return false
	}
	if token == json.Delim('{') {
		keys := map[string]bool{}
		for decoder.More() {
			key, err := decoder.Token()
			name, ok := key.(string)
			if err != nil || !ok || keys[name] || !uniqueSendJSONKeys(decoder) {
				return false
			}
			keys[name] = true
		}
	} else if token == json.Delim('[') {
		for decoder.More() {
			if !uniqueSendJSONKeys(decoder) {
				return false
			}
		}
	} else {
		return true
	}
	_, err = decoder.Token()
	return err == nil
}

func matchesSendField[T comparable](object map[string]json.RawMessage, key string, want T) bool {
	// Missing/null values must not compare equal to an expected zero value.
	var got *T
	return json.Unmarshal(object[key], &got) == nil && got != nil && *got == want
}

func sendWaypointPOI(waypoint sdk.TrailSendWaypoint, routeID string, notify bool) (nativeSendPOI, string) {
	typeName, warning := sendPOIType(waypoint.Icon)
	return nativeSendPOI{ID: sendPOIID(routeID, waypoint.ID), Type: typeName, Name: waypoint.Name, Description: waypoint.Description, Location: location{Lat: waypoint.Lat, Lng: waypoint.Lon}, SourceID: routeID, Notify: notify}, warning
}

func sendPOIID(routeID, localID string) string {
	// UUIDv5 in a fixed private namespace, scoped to the newly created route.
	namespace := []byte{0x25, 0xb8, 0x2a, 0x4e, 0xa5, 0x27, 0x42, 0xf6, 0xb9, 0xca, 0xc1, 0xdc, 0x6a, 0x93, 0xa4, 0x61}
	hash := sha1.New()
	hash.Write(namespace)
	hash.Write([]byte(routeID + "\x00" + localID))
	sum := hash.Sum(nil)[:16]
	sum[6] = (sum[6] & 0x0f) | 0x50
	sum[8] = (sum[8] & 0x3f) | 0x80
	return fmt.Sprintf("%x-%x-%x-%x-%x", sum[:4], sum[4:6], sum[6:8], sum[8:10], sum[10:])
}

func sendPOIType(icon string) (string, string) {
	switch icon {
	case "droplet", "faucet", "faucet-drip", "bottle-water", "glass-water", "glass-water-droplet", "bottle-droplet":
		return "water", ""
	case "water":
		// Wanderer uses the waves icon for natural water too, not just drinking water.
		return "generic", "waypoint_icon_generic"
	case "coffee", "mug-saucer", "mug-hot":
		return "coffee", ""
	case "first_aid", "suitcase-medical", "kit-medical", "briefcase-medical", "star-of-life":
		return "first_aid", ""
	case "gas_station", "gas-pump":
		return "gas_station", ""
	case "bike_shop", "wrench", "screwdriver-wrench":
		return "bike_shop", ""
	case "camping", "campground", "tent", "tents", "caravan":
		return "camping", ""
	case "food", "utensils", "burger", "bowl-food":
		return "food", ""
	case "", "circle", "location-dot", "generic":
		return "generic", ""
	default:
		return "generic", "waypoint_icon_generic"
	}
}

func nearSendRoute(waypoint sdk.TrailSendWaypoint, points [][2]float64) bool {
	const metersPerDegree = math.Pi * 6371000 / 180
	cosLat := math.Cos(waypoint.Lat * math.Pi / 180)
	for index := 1; index < len(points); index++ {
		ax := math.Remainder(points[index-1][1]-waypoint.Lon, 360) * metersPerDegree * cosLat
		ay := (points[index-1][0] - waypoint.Lat) * metersPerDegree
		bx := ax + math.Remainder(points[index][1]-points[index-1][1], 360)*metersPerDegree*cosLat
		by := (points[index][0] - waypoint.Lat) * metersPerDegree
		dx, dy := bx-ax, by-ay
		t := 0.0
		if length := dx*dx + dy*dy; length > 0 {
			t = math.Max(0, math.Min(1, -(ax*dx+ay*dy)/length))
		}
		if math.Hypot(ax+t*dx, ay+t*dy) < 120 {
			return true
		}
	}
	return false
}

func textHash(value string) string {
	sum := sha256.Sum256([]byte(value))
	return hex.EncodeToString(sum[:])
}

func sendJSONHash(raw []byte) (string, error) {
	decoder := json.NewDecoder(bytes.NewReader(raw))
	decoder.UseNumber()
	var value any
	if err := decoder.Decode(&value); err != nil {
		return "", err
	}
	canonical, err := json.Marshal(value)
	if err != nil {
		return "", err
	}
	return textHash(string(canonical)), nil
}

func appendWarning(warnings []string, warning string) []string {
	for _, old := range warnings {
		if old == warning {
			return warnings
		}
	}
	return append(warnings, warning)
}
