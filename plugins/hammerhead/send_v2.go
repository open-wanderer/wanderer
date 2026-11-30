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
	"strings"

	"github.com/open-wanderer/wanderer/plugins/sdk"
	"github.com/open-wanderer/wanderer/plugins/sdk/polyline"
)

const sendJSONMaxBytes int64 = 16 * 1024 * 1024

type hammerheadSendState struct {
	Phase             string   `json:"phase"`
	UserID            string   `json:"userId"`
	RouteID           string   `json:"routeId,omitempty"`
	TrackHash         string   `json:"trackHash,omitempty"`
	ExistingPOIHashes []string `json:"existingPoiHashes,omitempty"`
	Notify            []bool   `json:"notify,omitempty"`
	Warnings          []string `json:"warnings,omitempty"`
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
		return sendV2Failure(input, state, state.Phase == "upload" || state.Phase == "save" || state.Phase == "verify", "invalid_provider_response"), nil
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
		state.Notify = make([]bool, len(input.Waypoints))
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
			state.Notify[index] = nearSendRoute(waypoint, points)
			if !state.Notify[index] {
				state.Warnings = appendWarning(state.Warnings, "waypoint_off_route")
			}
			poi, warning := sendWaypointPOI(waypoint, state.RouteID, state.Notify[index])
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
	if err != nil || sendObjectID(document) != state.RouteID || len(state.Notify) != len(input.Waypoints) {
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
	counts := map[string]int{}
	pois := map[string][]map[string]json.RawMessage{}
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
			continue
		}
		if len(state.ExistingPOIHashes) > 0 {
			hash, err := sendJSONHash(raw)
			if err != nil {
				return sendV2Failure(input, state, true, "invalid_provider_response")
			}
			counts[hash]++
		}
		if id := sendObjectID(poi); id != "" {
			pois[id] = append(pois[id], poi)
		}
	}
	output := sendV2Result(input, state, "complete", "transferred", "transferred", "")
	for _, hash := range state.ExistingPOIHashes {
		if counts[hash] == 0 {
			output.Result.Status = "unknown"
			output.Result.Warnings = appendWarning(output.Result.Warnings, "existing_waypoint_changed")
			break
		}
		counts[hash]--
	}
	for index, waypoint := range input.Waypoints {
		expected, _ := sendWaypointPOI(waypoint, state.RouteID, state.Notify[index])
		actual := pois[expected.ID]
		if len(actual) != 1 || !matchesSendPOI(actual[0], expected) {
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
	return err == nil &&
		matchesSendField(object, "type", want.Type) &&
		matchesSendField(object, "name", want.Name) &&
		matchesSendField(object, "description", want.Description) &&
		matchesSendField(object, "sourceId", want.SourceID) &&
		matchesSendField(object, "notify", want.Notify) &&
		matchesSendField(object, "global", want.Global) &&
		matchesSendField(coords, "lat", want.Location.Lat) &&
		matchesSendField(coords, "lng", want.Location.Lng)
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
