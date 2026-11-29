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

func TestSendV2VerificationRejectsLossAndDuplicates(t *testing.T) {
	input := sendTestInput()
	_, _, save := sendTestSave(t, input)
	verify := sendTestStep(t, input, save.State, sendTestResponse(200, `{}`))
	body, _ := json.Marshal(save.NextRequest.Body.JSON)
	var document map[string]json.RawMessage
	json.Unmarshal(body, &document)
	var pois []json.RawMessage
	json.Unmarshal(document["pointsOfInterest"], &pois)
	for _, test := range []struct {
		name   string
		modify func([]json.RawMessage) []json.RawMessage
	}{
		{"missing", func(p []json.RawMessage) []json.RawMessage { return p[:2] }},
		{"duplicate", func(p []json.RawMessage) []json.RawMessage { return append(p, p[2]) }},
		{"text changed", func(p []json.RawMessage) []json.RawMessage {
			p[2] = bytes.Replace(p[2], []byte("Coffee"), []byte("Changed"), 1)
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
			if output.Result.Status != "partial" || output.Result.WaypointResults[0].Status != "transferred" || output.Result.WaypointResults[1].Status != "not_transferred" {
				t.Fatalf("silent loss: %+v", output.Result)
			}
		})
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
	for _, execution := range []string{"not_sent", "unknown"} {
		input.State, input.PreviousError = save.State, &sdk.TrailSendStepError{Code: "network_error", Execution: execution}
		output, err := prepareHammerheadTrailSendV2(input, "1000.user.safe")
		if err != nil || output.NextRequest != nil || output.Result.RemoteResource.ID != sendTestRouteID {
			t.Fatalf("transport failure: %+v %v", output, err)
		}
		want := "partial"
		if execution == "unknown" {
			want = "unknown"
		}
		if output.Result.Status != want {
			t.Fatalf("got %s, want %s", output.Result.Status, want)
		}
	}
}

func TestSendV2RejectsAmbiguousOrUnsafeIDs(t *testing.T) {
	for _, body := range []string{
		`{}`, `null`, `"1000.route.safe"`, `{"url":"https://example.com/route"}`, `[{"id":"one"},{"id":"two"}]`,
		`{"id":"one","id":"two"}`, `{"ID":"one","id":"two"}`, `[{"id":"one","ID":"two"}]`,
		`{"id":"../escape"}`, `{"id":"route?query"}`, `{"id":"%2froute"}`, `{"id":"https://evil.example/"}`,
	} {
		input := sendTestInput()
		start := sendTestStep(t, input, nil, nil)
		output := sendTestStep(t, input, start.State, sendTestResponse(200, body))
		if output.Result == nil || output.Result.Status != "unknown" || output.NextRequest != nil || output.Result.RemoteResource != nil {
			t.Fatalf("unsafe upload %s: %+v", body, output)
		}
	}
	for _, body := range []string{`{"id":"1000.route.safe"}`, `[{"id":"1000.route.safe"}]`} {
		if id, err := uploadedRouteID([]byte(body)); err != nil || id != sendTestRouteID {
			t.Fatalf("valid ID rejected: %s %v", id, err)
		}
	}
	for _, id := range []string{"", ".", "..", "user/route", "user?x", "user#x", "user%2froute", "user\\route"} {
		if _, err := prepareHammerheadTrailSendV2(sendTestInput(), id); err == nil {
			t.Fatalf("unsafe user ID %q", id)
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

func TestSendV2RouteOnlyAndReducedSymbol(t *testing.T) {
	input := sendTestInput()
	input.Requested.Waypoints = false
	input.Waypoints = nil
	start := sendTestStep(t, input, nil, nil)
	output := sendTestStep(t, input, start.State, sendTestResponse(200, `{"id":"`+sendTestRouteID+`"}`))
	if output.NextRequest == nil || output.NextRequest.Method != "GET" {
		t.Fatal("upload ID not verified")
	}
	output = sendTestStep(t, input, output.State, sendTestResponse(200, sendTestDocument()))
	if output.NextRequest != nil || output.Result.Status != "complete" || len(output.Result.WaypointResults) != 0 {
		t.Fatalf("route-only: %+v", output)
	}
	input = sendTestInput()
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
