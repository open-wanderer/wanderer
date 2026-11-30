package main

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"math"
	"strings"
	"testing"

	"github.com/open-wanderer/wanderer/plugins/sdk"
)

const sendTestRouteID = "1000.route.safe"

func sendTestInput() sdk.TrailSendV2Input {
	return sdk.TrailSendV2Input{Name: "Coffee & water", Trail: sdk.Track{Format: "gpx", ContentBase64: base64.StdEncoding.EncodeToString([]byte("<gpx/>"))}, Requested: sdk.TrailSendRequested{Waypoints: true}, Waypoints: []sdk.TrailSendWaypoint{{ID: "water", Name: "Water & <refill>", Description: "Keep all text", Lat: 38.5, Lon: -120.2, Icon: "faucet"}, {ID: "coffee", Name: "Coffee", Lat: 38.5, Lon: -120.2, Icon: "mug-saucer"}}}
}

func sendTestResponse(status int, body string) *sdk.TrailSendResponse {
	return &sdk.TrailSendResponse{Status: status, BodyBase64: base64.StdEncoding.EncodeToString([]byte(body))}
}

func sendTestStep(t *testing.T, input sdk.TrailSendV2Input, state json.RawMessage, response *sdk.TrailSendResponse) sdk.TrailSendV2Output {
	t.Helper()
	input.State, input.PreviousResponse = state, response
	output, err := prepareHammerheadTrailSendV2(input, "1000.user.safe")
	if err != nil {
		t.Fatal(err)
	}
	return output
}

func sendTestDocument() string {
	return "{\"id\":\"" + sendTestRouteID + "\",\"name\":\"Provider route\",\"routePolyline\":\"_p~iF~ps|U_ulLnnqC_mqNvxq`@\",\"source\":\"file\",\"routingConfig\":{\"avoid\":true},\"waypoints\":[{\"id\":\"routing\"}],\"pointsOfInterest\":[{\"id\":\"old\",\"type\":\"generic\",\"custom\":{\"value\":9007199254740993}}],\"surfaceSummary\":{\"big\":9007199254740993},\"stemSheet\":[{\"text\":\"keep\"}],\"collections\":[\"collection\"],\"futureField\":{\"large\":9007199254740993}}"
}

func sendTestSave(t *testing.T, input sdk.TrailSendV2Input) (sdk.TrailSendV2Output, sdk.TrailSendV2Output, sdk.TrailSendV2Output) {
	t.Helper()
	start := sendTestStep(t, input, nil, nil)
	load := sendTestStep(t, input, start.State, sendTestResponse(200, `{"id":"`+sendTestRouteID+`"}`))
	save := sendTestStep(t, input, load.State, sendTestResponse(200, sendTestDocument()))
	return start, load, save
}

func TestSendV2UploadLoadSaveAndVerify(t *testing.T) {
	input := sendTestInput()
	start, load, save := sendTestSave(t, input)
	if start.NextRequest.Method != "POST" || start.NextRequest.Target.Path != "/v1/users/1000.user.safe/routes/import/file" || start.NextRequest.Body.Parts[0].Source != sdk.MultipartSourceTrail {
		t.Fatalf("wrong upload: %+v", start)
	}
	if load.NextRequest.Method != "GET" || load.Progress == nil || load.Progress.Route.Status != "transferred" || load.Progress.RemoteResource.ID != sendTestRouteID {
		t.Fatalf("lost upload confirmation: %+v", load)
	}
	if save.NextRequest.Method != "PUT" || save.Progress.RemoteResource.ID != sendTestRouteID {
		t.Fatalf("wrong save: %+v", save)
	}
	body, err := json.Marshal(save.NextRequest.Body.JSON)
	if err != nil {
		t.Fatal(err)
	}
	if bytes.Contains(body, []byte("9007199254740992")) || bytes.Count(body, []byte("9007199254740993")) != 2 {
		t.Fatalf("large numbers changed: %s", body)
	}
	var document map[string]json.RawMessage
	json.Unmarshal(body, &document)
	for _, field := range []string{"surfaceSummary", "stemSheet", "waypoints", "routingConfig", "collections"} {
		if len(document[field]) == 0 {
			t.Fatalf("lost %s", field)
		}
	}
	if len(document["futureField"]) != 0 {
		t.Fatal("GET-only root field sent as writable")
	}
	if string(document["routingConfig"]) != `{"avoid":true}` {
		t.Fatal("opaque routing config changed")
	}
	if string(document["name"]) != `"Coffee & water"` && string(document["name"]) != `"Coffee \u0026 water"` {
		t.Fatalf("current name not sent: %s", document["name"])
	}
	var pois []nativeSendPOI
	if err := json.Unmarshal(document["pointsOfInterest"], &pois); err != nil {
		t.Fatal(err)
	}
	if len(pois) != 3 || pois[1].Type != "water" || pois[2].Type != "coffee" || !pois[1].Notify || pois[1].Global || pois[1].SourceID != sendTestRouteID || pois[1].Name != input.Waypoints[0].Name || pois[1].Description != input.Waypoints[0].Description {
		t.Fatalf("wrong POIs: %+v", pois)
	}
	if pois[1].ID == pois[2].ID {
		t.Fatal("co-located waypoints were merged")
	}
	verify := sendTestStep(t, input, save.State, sendTestResponse(204, ""))
	if verify.NextRequest.Method != "GET" || verify.Progress.WaypointResults[0].Status != "unknown" {
		t.Fatalf("missing save verification: %+v", verify)
	}
	complete := sendTestStep(t, input, verify.State, sendTestResponse(200, string(body)))
	if complete.Result == nil || complete.NextRequest != nil || complete.Result.Status != "complete" {
		t.Fatalf("wrong completion: %+v", complete)
	}
	for _, point := range complete.Result.WaypointResults {
		if point.Status != "transferred" {
			t.Fatalf("unconfirmed point: %+v", point)
		}
	}
}

func TestSendV2VerificationKeepsExactMatches(t *testing.T) {
	input := sendTestInput()
	_, _, save := sendTestSave(t, input)
	verify := sendTestStep(t, input, save.State, sendTestResponse(200, `{}`))
	body, _ := json.Marshal(save.NextRequest.Body.JSON)
	var document map[string]json.RawMessage
	json.Unmarshal(body, &document)
	var pois []json.RawMessage
	json.Unmarshal(document["pointsOfInterest"], &pois)
	expectedID := sendPOIID(sendTestRouteID, input.Waypoints[1].ID)
	for _, test := range []struct {
		name   string
		modify func([]json.RawMessage) []json.RawMessage
	}{
		{"missing", func(p []json.RawMessage) []json.RawMessage { return p[:2] }},
		{"duplicate", func(p []json.RawMessage) []json.RawMessage { return append(p, p[2]) }},
		{"duplicate with ambiguous id", func(p []json.RawMessage) []json.RawMessage {
			return append(p, json.RawMessage(`{"id":"`+expectedID+`","id":"another-id"}`))
		}},
		{"id reassigned", func(p []json.RawMessage) []json.RawMessage {
			p[2] = bytes.Replace(p[2], []byte(expectedID), []byte("provider-reassigned-id"), 1)
			return p
		}},
		{"id removed", func(p []json.RawMessage) []json.RawMessage {
			p[2] = bytes.Replace(p[2], []byte(`"id":"`+expectedID+`",`), nil, 1)
			return p
		}},
		{"null entry", func(p []json.RawMessage) []json.RawMessage {
			p[2] = json.RawMessage(`null`)
			return p
		}},
		{"text changed", func(p []json.RawMessage) []json.RawMessage {
			p[2] = bytes.Replace(p[2], []byte("Coffee"), []byte("Changed"), 1)
			return p
		}},
		{"duplicate field", func(p []json.RawMessage) []json.RawMessage {
			p[2] = bytes.Replace(p[2], []byte(`"name":"Coffee"`), []byte(`"name":"Coffee","name":"Changed"`), 1)
			return p
		}},
		{"field removed", func(p []json.RawMessage) []json.RawMessage {
			p[2] = bytes.Replace(p[2], []byte(`,"global":false`), nil, 1)
			return p
		}},
		{"null field", func(p []json.RawMessage) []json.RawMessage {
			p[2] = bytes.Replace(p[2], []byte(`"description":""`), []byte(`"description":null`), 1)
			return p
		}},
	} {
		t.Run(test.name, func(t *testing.T) {
			document["pointsOfInterest"], _ = json.Marshal(test.modify(append([]json.RawMessage(nil), pois...)))
			response, _ := json.Marshal(document)
			output := sendTestStep(t, input, verify.State, sendTestResponse(200, string(response)))
			result := output.Result
			if output.NextRequest != nil || result.Status != "unknown" || result.Route.Status != "transferred" ||
				result.RemoteResource == nil || result.RemoteResource.ID != sendTestRouteID ||
				result.WaypointResults[0].Status != "transferred" ||
				result.WaypointResults[1].Status != "unknown" || result.WaypointResults[1].Reason != "waypoint_not_confirmed" {
				t.Fatalf("lost or overstated verification evidence: %+v", result)
			}
		})
	}
	document["pointsOfInterest"], _ = json.Marshal(pois[1:])
	response, _ := json.Marshal(document)
	result := sendTestStep(t, input, verify.State, sendTestResponse(200, string(response))).Result
	if result.Status != "unknown" || !strings.Contains(strings.Join(result.Warnings, ","), "existing_waypoint_changed") ||
		result.WaypointResults[0].Status != "transferred" || result.WaypointResults[1].Status != "transferred" {
		t.Fatalf("unrelated POI loss discarded exact matches: %+v", result)
	}
	changedTrack := strings.Replace(string(body), "_p~iF~ps|U_ulLnnqC_mqNvxq`@", "_p~iF~ps|U_ulLnnqC", 1)
	output := sendTestStep(t, input, verify.State, sendTestResponse(200, changedTrack))
	if output.Result.Status != "unknown" || output.Result.Route.Reason != "route_geometry_changed" {
		t.Fatalf("track loss hidden: %+v", output.Result)
	}
}

func TestSendV2PreservesOpaqueEditableConfig(t *testing.T) {
	input := sendTestInput()
	start := sendTestStep(t, input, nil, nil)
	load := sendTestStep(t, input, start.State, sendTestResponse(200, `{"id":"`+sendTestRouteID+`"}`))
	document := strings.Replace(sendTestDocument(), `"routingConfig":{"avoid":true}`, `"routingConfig":{"avoid":true,"futureNested":{"counter":9007199254740993}}`, 1)
	save := sendTestStep(t, input, load.State, sendTestResponse(200, document))
	body, err := json.Marshal(save.NextRequest.Body.JSON)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Contains(body, []byte(`"futureNested":{"counter":9007199254740993}`)) {
		t.Fatalf("nested editable config lost precision: %s", body)
	}
	if bytes.Contains(body, []byte(`"futureField"`)) {
		t.Fatal("unrelated GET field included in PUT")
	}
}

func TestSendV2ErrorsRetainProgressAndNeverRetry(t *testing.T) {
	input := sendTestInput()
	start, load, save := sendTestSave(t, input)
	verify := sendTestStep(t, input, save.State, sendTestResponse(204, ""))
	for _, test := range []struct {
		name   string
		state  json.RawMessage
		status int
		want   string
		known  bool
	}{
		{"upload rejection", start.State, 400, "failed", false},
		{"upload redirect", start.State, 307, "unknown", false},
		{"upload uncertain", start.State, 503, "unknown", false},
		{"read failure", load.State, 503, "partial", true},
		{"save rejection", save.State, 400, "partial", true},
		{"save uncertain", save.State, 503, "unknown", true},
		{"verification failure", verify.State, 503, "unknown", true},
	} {
		t.Run(test.name, func(t *testing.T) {
			output := sendTestStep(t, input, test.state, sendTestResponse(test.status, `{"error":"private provider body"}`))
			if output.NextRequest != nil || output.Result == nil || output.Result.Status != test.want {
				t.Fatalf("wrong error: %+v", output)
			}
			if test.known && (output.Result.RemoteResource == nil || output.Result.RemoteResource.ID != sendTestRouteID || output.Result.Route.Status != "transferred") {
				t.Fatalf("confirmed route lost: %+v", output.Result)
			}
			encoded, _ := json.Marshal(output)
			if bytes.Contains(encoded, []byte("private provider body")) {
				t.Fatal("provider body leaked")
			}
		})
	}
	for _, test := range []struct {
		state           json.RawMessage
		execution, want string
	}{
		{save.State, "not_sent", "partial"},
		{save.State, "unknown", "unknown"},
		{verify.State, "not_sent", "unknown"},
		{verify.State, "unknown", "unknown"},
	} {
		input.State, input.PreviousError = test.state, &sdk.TrailSendStepError{Code: "network_error", Execution: test.execution}
		output, err := prepareHammerheadTrailSendV2(input, "1000.user.safe")
		if err != nil || output.NextRequest != nil || output.Result.RemoteResource.ID != sendTestRouteID ||
			output.Result.Status != test.want || output.Result.Route.Status != "transferred" {
			t.Fatalf("transport failure: %+v (%v), want %s with a known route", output, err, test.want)
		}
	}
}

func TestSendV2RejectsAmbiguousOrUnsafeIDs(t *testing.T) {
	for _, body := range []string{
		`{}`, `null`, `"1000.route.safe"`, `{"id":1000}`, `{"url":"https://example.com/route"}`, `[{"id":"one"},{"id":"two"}]`,
		`{"id":"one","id":"two"}`, `{"ID":"one","id":"two"}`, `[{"id":"one","ID":"two"}]`,
		`{"id":"../escape"}`, `{"id":"route?query"}`, `{"id":"%2froute"}`, `{"id":"https://evil.example/"}`,
	} {
		input := sendTestInput()
		start := sendTestStep(t, input, nil, nil)
		output := sendTestStep(t, input, start.State, sendTestResponse(200, body))
		if output.Result == nil || output.Result.Status != "partial" || output.Result.Route.Status != "transferred" ||
			output.Result.Route.Reason != "upload_id_missing" || output.NextRequest != nil || output.Result.RemoteResource != nil {
			t.Fatalf("unsafe ID did not stop follow-up to an accepted upload %s: %+v", body, output)
		}
		for _, point := range output.Result.WaypointResults {
			if point.Status != "not_transferred" {
				t.Fatalf("unexpected waypoint status without a PUT: %+v", point)
			}
		}
	}
	for _, body := range []string{`{"id":"1000.route.safe"}`, `[{"id":"1000.route.safe"}]`} {
		if id := uploadedRouteID([]byte(body)); id != sendTestRouteID {
			t.Fatalf("valid ID rejected: %s", id)
		}
	}
	for _, id := range []string{"", ".", "..", "user/route", "user?x", "user#x", "user%2froute", "user\\route"} {
		if _, err := prepareHammerheadTrailSendV2(sendTestInput(), id); err == nil {
			t.Fatalf("unsafe user ID %q", id)
		}
	}
}

func TestSendV2DeferredUploadConfirmsNeitherRouteNorFollowUp(t *testing.T) {
	input := sendTestInput()
	start := sendTestStep(t, input, nil, nil)
	result := sendTestStep(t, input, start.State, sendTestResponse(202, `{"id":"`+sendTestRouteID+`"}`))
	if result.NextRequest != nil || result.Result.Status != "unknown" || result.Result.Route.Status != "unknown" ||
		result.Result.Route.Reason != "upload_not_confirmed" || result.Result.RemoteResource != nil {
		t.Fatalf("202 did not stop as unconfirmed: %+v", result)
	}
	for _, point := range result.Result.WaypointResults {
		if point.Status != "not_transferred" {
			t.Fatalf("follow-up never sent: %+v", point)
		}
	}
}

func TestSendV2DoesNotUpdateAMismatchedRoute(t *testing.T) {
	input := sendTestInput()
	start := sendTestStep(t, input, nil, nil)
	load := sendTestStep(t, input, start.State, sendTestResponse(200, `{"id":"`+sendTestRouteID+`"}`))
	for _, body := range []string{
		strings.Replace(sendTestDocument(), sendTestRouteID, "other-route", 1),
		strings.Replace(sendTestDocument(), `"id":"`+sendTestRouteID+`"`, `"id":"other-route","id":"`+sendTestRouteID+`"`, 1),
	} {
		output := sendTestStep(t, input, load.State, sendTestResponse(200, body))
		if output.NextRequest != nil || output.Result.Status != "partial" || output.Result.RemoteResource.ID != sendTestRouteID {
			t.Fatalf("mismatched route did not stop: %+v", output)
		}
	}
}

func TestSendV2NeedsReadableGeometryOnlyForWaypointFollowUp(t *testing.T) {
	input := sendTestInput()
	start := sendTestStep(t, input, nil, nil)
	load := sendTestStep(t, input, start.State, sendTestResponse(201, `{"id":"`+sendTestRouteID+`"}`))
	for _, test := range []struct{ field, reason string }{
		{`null`, "route_geometry_missing"},
		{`"_p"`, "invalid_route_geometry"},
	} {
		response := sendTestResponse(200, `{"id":"`+sendTestRouteID+`","routePolyline":`+test.field+`}`)
		output := sendTestStep(t, input, load.State, response)
		if output.NextRequest != nil || output.Result.Status != "partial" || output.Result.Route.Status != "transferred" ||
			output.Result.Route.Reason != test.reason || output.Result.WaypointResults[0].Status != "not_transferred" {
			t.Fatalf("invalid geometry did not preserve the accepted route while stopping POIs: %+v", output)
		}
	}
}

func TestSendV2ValidatesBeforeUpload(t *testing.T) {
	for _, change := range []func(*sdk.TrailSendV2Input){
		func(i *sdk.TrailSendV2Input) { i.Waypoints[0].Lat = math.NaN() },
		func(i *sdk.TrailSendV2Input) { i.Waypoints[0].Lon = 181 },
		func(i *sdk.TrailSendV2Input) { i.Waypoints[1].ID = i.Waypoints[0].ID },
		func(i *sdk.TrailSendV2Input) { i.Requested.Waypoints = false },
		func(i *sdk.TrailSendV2Input) { i.Trail.ContentBase64 = "invalid!" },
	} {
		input := sendTestInput()
		change(&input)
		if _, err := prepareHammerheadTrailSendV2(input, "safe-user"); err == nil {
			t.Fatal("invalid input accepted")
		}
	}
}

func TestSendV2WithoutWaypointsStopsAfterUpload(t *testing.T) {
	for _, test := range []struct {
		name, body, result, route string
		status                    int
		hasID                     bool
	}{
		{"safe ID", `{"id":"` + sendTestRouteID + `"}`, "complete", "transferred", 201, true},
		{"missing ID", `{}`, "complete", "transferred", 200, false},
		{"numeric ID", `{"id":1000}`, "complete", "transferred", 201, false},
		{"unsafe ID", `{"id":"../wrong"}`, "complete", "transferred", 201, false},
		{"no body", ``, "complete", "transferred", 204, false},
		{"deferred", `{"id":"` + sendTestRouteID + `"}`, "unknown", "unknown", 202, false},
	} {
		t.Run(test.name, func(t *testing.T) {
			for _, include := range []bool{false, true} {
				input := sendTestInput()
				input.Requested.Waypoints, input.Waypoints = include, nil
				start := sendTestStep(t, input, nil, nil)
				response := sendTestResponse(test.status, test.body)
				// Not every upload header is forwarded by the host; the
				// adapter must not guess the ID even when given a Location.
				response.HeaderValues = map[string][]string{"Location": {"/routes/guessed"}}
				output := sendTestStep(t, input, start.State, response)
				result := output.Result
				if output.NextRequest != nil || result == nil || result.Status != test.result ||
					result.Route.Status != test.route || len(result.WaypointResults) != 0 {
					t.Fatalf("upload-only outcome (opt-in %v): %+v", include, output)
				}
				if (test.hasID && (result.RemoteResource == nil || result.RemoteResource.ID != sendTestRouteID || result.RemoteResource.URL == "")) ||
					(!test.hasID && result.RemoteResource != nil) {
					t.Fatalf("unexpected route resource: %+v", result.RemoteResource)
				}
			}
		})
	}
}

func TestSendV2ReducedSymbol(t *testing.T) {
	input := sendTestInput()
	input.Waypoints[0].Lat = 10
	input.Waypoints[0].Icon = "future-symbol"
	_, _, save := sendTestSave(t, input)
	body, _ := json.Marshal(save.NextRequest.Body.JSON)
	var document struct {
		POIs []nativeSendPOI `json:"pointsOfInterest"`
	}
	json.Unmarshal(body, &document)
	if len(document.POIs) != 3 || document.POIs[1].Type != "generic" || document.POIs[1].Notify || document.POIs[1].Name != input.Waypoints[0].Name {
		t.Fatalf("off-route point lost: %+v", document)
	}
	warnings := strings.Join(save.Progress.Warnings, ",")
	if !strings.Contains(warnings, "waypoint_icon_generic") || !strings.Contains(warnings, "waypoint_off_route") {
		t.Fatalf("missing warnings: %s", warnings)
	}
}

func TestSendV2WaterIconMapping(t *testing.T) {
	for _, icon := range []string{"faucet", "faucet-drip", "bottle-water", "glass-water", "glass-water-droplet", "bottle-droplet"} {
		t.Run(icon, func(t *testing.T) {
			if got, warning := sendPOIType(icon); got != "water" || warning != "" {
				t.Fatalf("drinking/refill icon mapped to %q with warning %q", got, warning)
			}
		})
	}
	if got, warning := sendPOIType("water"); got != "generic" || warning != "waypoint_icon_generic" {
		t.Fatalf("waves icon must not imply drinking water: %q, %q", got, warning)
	}
}
