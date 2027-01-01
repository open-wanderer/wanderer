package main

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"fmt"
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

func TestSendV2LargeMixedNotifyAssignmentAndVerification(t *testing.T) {
	for _, count := range []int{9, 7000} {
		t.Run(fmt.Sprint(count), func(t *testing.T) {
			input := sendTestInput()
			input.Trail.ContentBase64 = base64.StdEncoding.EncodeToString([]byte(`<gpx><trk><trkseg><trkpt lat="38.5" lon="-120.2"/><trkpt lat="40.7" lon="-120.95"/><trkpt lat="43.252" lon="-126.453"/></trkseg></trk></gpx>`))
			input.Waypoints = make([]sdk.TrailSendWaypoint, count)
			// A nonalternating pattern checks order both within and between bytes.
			near := func(i int) bool { return i%5 != 1 && i%5 != 4 }
			for i := range input.Waypoints {
				lat := 38.5 + float64(i)/1e8
				if !near(i) {
					lat -= 0.1
				}
				input.Waypoints[i] = sdk.TrailSendWaypoint{ID: fmt.Sprintf("saved-%05d", i), Name: fmt.Sprintf("Water %05d", i),
					Description: "A synthetic waypoint", Lat: lat, Lon: -120.2, Icon: "faucet"}
			}
			_, _, save := sendTestSave(t, input)
			if save.NextRequest == nil || save.NextRequest.Method != "PUT" {
				t.Fatal("missing waypoint assignment")
			}
			verify := sendTestStep(t, input, save.State, sendTestResponse(204, ""))
			if verify.NextRequest == nil || verify.NextRequest.Method != "GET" {
				t.Fatal("missing waypoint verification")
			}
			for _, state := range []json.RawMessage{save.State, verify.State} {
				// The host limits JSON state to 32 KiB, including base64
				// expansion and the unrelated verification fields.
				if len(state) > 32*1024 {
					t.Fatalf("planner state uses %d bytes", len(state))
				}
				var decoded hammerheadSendState
				if err := json.Unmarshal(state, &decoded); err != nil || !decoded.validNotifyFlags(count) {
					t.Fatalf("invalid packed notify state: %v", err)
				}
				for i := range count {
					if decoded.notifyAt(i) != near(i) {
						t.Fatalf("wrong notify flag at index %d", i)
					}
				}
			}
			body, err := json.Marshal(save.NextRequest.Body.JSON)
			if err != nil || len(body) > 4*1024*1024 {
				t.Fatalf("verification response uses %d bytes: %v", len(body), err)
			}
			var pois []nativeSendPOI
			if err := json.Unmarshal(save.NextRequest.Body.JSON.(map[string]json.RawMessage)["pointsOfInterest"], &pois); err != nil || len(pois) != count+1 {
				t.Fatalf("PUT has %d POIs, want %d including the existing one: %v", len(pois), count+1, err)
			}
			seen := map[string]bool{pois[0].ID: true}
			for i, point := range input.Waypoints {
				poi := pois[i+1]
				if poi.ID != sendPOIID(sendTestRouteID, point.ID) || seen[poi.ID] || poi.SourceID != sendTestRouteID ||
					poi.Notify != near(i) || poi.Name != point.Name || poi.Description != point.Description ||
					poi.Location.Lat != point.Lat || poi.Location.Lng != point.Lon {
					t.Fatalf("incorrect PUT point at index %d: %+v", i, poi)
				}
				seen[poi.ID] = true
			}
			out := sendTestStep(t, input, verify.State, sendTestResponse(200, string(body)))
			if out.NextRequest != nil || out.Result == nil || out.Result.Status != "complete" ||
				out.Result.Route.Status != "transferred" || len(out.Result.WaypointResults) != count {
				t.Fatalf("did not confirm the complete %d-waypoint assignment", count)
			}
			for i, point := range out.Result.WaypointResults {
				if point.ID != input.Waypoints[i].ID || point.Status != "transferred" {
					t.Fatalf("incorrect receipt at index %d: %+v", i, point)
				}
			}
		})
	}
}

func TestSendV2RefusesImpossibleWaypointReadbackBeforeUpload(t *testing.T) {
	input := sendTestInput()
	input.Waypoints = make([]sdk.TrailSendWaypoint, 7000)
	description := strings.Repeat("x", 600)
	for i := range input.Waypoints {
		input.Waypoints[i] = sdk.TrailSendWaypoint{ID: fmt.Sprintf("saved-%05d", i),
			Description: description, Lat: 38.5, Lon: -120.2, Icon: "faucet"}
	}
	wire, err := json.Marshal(input)
	if err != nil || len(wire) > 20*1024*1024 {
		t.Fatalf("fixture must fit the initial input budget: %d bytes, %v", len(wire), err)
	}
	assertSendV2ReadbackRefusal(t, input)
}

func TestSendV2RefusesImpossibleWaypointReadbackWithExactCoordinatesOrDuplicates(t *testing.T) {
	for _, tc := range []struct {
		name           string
		descriptionLen int
		duplicates     bool
	}{
		{"exact coordinates", 501, false},
		{"duplicate mapped tuples", 460, true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			input := sendTestInput()
			input.Waypoints = make([]sdk.TrailSendWaypoint, 7000)
			description := strings.Repeat("x", tc.descriptionLen)
			for i := range input.Waypoints {
				name, icon := fmt.Sprintf("Water%05d", i), "faucet"
				if tc.duplicates {
					name = "Water00000"
					if i%2 != 0 {
						icon = "droplet" // Same provider type despite a different local icon.
					}
				}
				input.Waypoints[i] = sdk.TrailSendWaypoint{ID: fmt.Sprintf("saved-%05d", i),
					Name: name, Description: description, Lat: 38.5, Lon: -120.2, Icon: icon}
			}
			assertSendV2ReadbackRefusal(t, input)
			if tc.duplicates {
				shorter := strings.Repeat("x", 420)
				for i := range input.Waypoints {
					input.Waypoints[i].Description = shorter
				}
				// The shorter tuples need 4,193,054 bytes. Two points with
				// 625 extra bytes each form a second duplicate group and
				// bring the minimum to exactly 4 MiB.
				input.Waypoints[0].Description = shorter + strings.Repeat("x", 625)
				input.Waypoints[1].Description = input.Waypoints[0].Description
				if out := sendTestStep(t, input, nil, nil); out.NextRequest == nil || out.NextRequest.Method != "POST" {
					t.Fatal("duplicates at the confirmation limit must not prevent upload")
				}
				input.Waypoints[0].Description += "x"
				input.Waypoints[1].Description += "x"
				assertSendV2ReadbackRefusal(t, input)
			}
		})
	}
}

func assertSendV2ReadbackRefusal(t *testing.T, input sdk.TrailSendV2Input) {
	t.Helper()
	out := sendTestStep(t, input, nil, nil)
	const reason = "waypoint_readback_too_large"
	if out.NextRequest != nil || len(out.State) != 0 || out.Progress != nil || out.Result == nil ||
		out.Result.Status != "failed" || out.Result.Route.Status != "not_transferred" ||
		out.Result.Route.Reason != reason || out.Result.RemoteResource != nil ||
		len(out.Result.WaypointResults) != len(input.Waypoints) {
		t.Fatal("oversized read-back did not fail definitively before upload")
	}
	// The host derives counts from these individual outcomes.
	for i, point := range out.Result.WaypointResults {
		if point.ID != input.Waypoints[i].ID || point.Status != "not_transferred" || point.Reason != reason {
			t.Fatalf("unexpected refusal at index %d: %+v", i, point)
		}
	}
}

func TestMinSendDecimalBytes(t *testing.T) {
	for _, tc := range []struct {
		value      float64
		shortest   string
		equivalent string
	}{
		{math.Copysign(0, -1), "0", "-0.000E+010"},
		{38.5, "38.5", "3850e-2"},
		{-120.2, "-120.2", "-120.2000"},
		{1e-7, "1e-7", "0.00000010"},
		{0.00012, "12e-5", "1.2E-04"},
		{0.1234, "0.1234", "1234e-4"},
		{-1.2e-99, "-12e-100", "-1.2e-99"},
		{math.SmallestNonzeroFloat64, "5e-324", "50e-325"},
	} {
		content := expectedSendPOIContent(nativeSendPOI{Location: location{Lat: tc.value}})
		if !json.Valid([]byte(tc.shortest)) || sendDecimalKey(tc.shortest) != content.Lat ||
			sendDecimalKey(tc.equivalent) != content.Lat {
			t.Fatalf("coordinate %g: mismatched test spellings %q, %q (key %q)", tc.value, tc.shortest, tc.equivalent, content.Lat)
		}
		if got := minSendDecimalBytes(content.Lat); got != len(tc.shortest) {
			t.Errorf("coordinate %g: shortest length %d, want %d (%s)", tc.value, got, len(tc.shortest), tc.shortest)
		}
	}
}

func TestSendV2AllowsCompactReadbackAtResponseLimit(t *testing.T) {
	input := sendTestInput()
	input.Waypoints = input.Waypoints[:1]
	point := &input.Waypoints[0]
	point.Name = "Eau < potable & fraîche \u2028/\"\\\b\t\n\f\r\x00\x0b\x1f"
	const routeID = "x"
	const track = "????" // Two points at (0, 0).
	point.Lat, point.Lon = math.Copysign(0, -1), 0.00012
	compact := func() string {
		t.Helper()
		var body strings.Builder
		encoder := json.NewEncoder(&body)
		encoder.SetEscapeHTML(false)
		err := encoder.Encode(map[string]any{
			"id": routeID, "routePolyline": track,
			"pointsOfInterest": []map[string]any{{
				"type": "water", "name": point.Name, "description": point.Description,
				"location": map[string]json.RawMessage{"lat": json.RawMessage("0"), "lng": json.RawMessage("12e-5")}, "sourceId": routeID,
			}},
		})
		if err != nil {
			t.Fatal(err)
		}
		return strings.ReplaceAll(strings.TrimSuffix(body.String(), "\n"), `\u2028`, "\u2028")
	}
	point.Description = strings.Repeat("x", sendV2ResponseMaxBytes-len(compact())+len(point.Description))
	body := compact()
	if len(body) != sendV2ResponseMaxBytes {
		t.Fatalf("compact response is %d bytes, want %d", len(body), sendV2ResponseMaxBytes)
	}
	start := sendTestStep(t, input, nil, nil)
	if start.NextRequest == nil || start.NextRequest.Method != "POST" {
		t.Fatal("a compact response can fit; the upload must be allowed")
	}
	load := sendTestStep(t, input, start.State, sendTestResponse(201, `{"id":"x"}`))
	save := sendTestStep(t, input, load.State, sendTestResponse(200, `{"id":"x","routePolyline":"????","pointsOfInterest":[]}`))
	if save.NextRequest == nil || save.NextRequest.Method != "PUT" {
		t.Fatal("missing waypoint update")
	}
	put, err := json.Marshal(save.NextRequest.Body.JSON)
	if err != nil || len(put) <= sendV2ResponseMaxBytes {
		t.Fatalf("fixture must distinguish a full PUT from a compact read: %d bytes, %v", len(put), err)
	}
	verify := sendTestStep(t, input, save.State, sendTestResponse(204, ""))
	out := sendTestStep(t, input, verify.State, sendTestResponse(200, body))
	if out.NextRequest != nil || out.Result == nil || out.Result.Status != "complete" ||
		out.Result.WaypointResults[0].Status != "transferred" {
		t.Fatal("the compact response did not verify the assignment")
	}
	point.Description += "x"
	assertSendV2ReadbackRefusal(t, input)
}

func TestSendV2MalformedNotifyStateCannotConfirmOrRetry(t *testing.T) {
	input := sendTestInput() // Two flags leave six unused bits.
	_, _, save := sendTestSave(t, input)
	verify := sendTestStep(t, input, save.State, sendTestResponse(204, ""))
	body, err := json.Marshal(save.NextRequest.Body.JSON)
	if err != nil {
		t.Fatal(err)
	}
	for _, step := range []struct {
		state    json.RawMessage
		response *sdk.TrailSendResponse
	}{
		{save.State, sendTestResponse(204, "")},
		{verify.State, sendTestResponse(200, string(body))},
	} {
		for _, test := range []struct{ key, value string }{
			{"notifyBits", `null`},
			{"notifyBits", `"AAE="`},     // extra byte
			{"notifyBits", `"gA=="`},     // nonzero padding
			{"notifyBits", `"invalid!"`}, // malformed base64
			{"notifyCount", `1`},         // length alone cannot distinguish one and two flags
		} {
			var state map[string]json.RawMessage
			if err := json.Unmarshal(step.state, &state); err != nil {
				t.Fatal(err)
			}
			state[test.key] = json.RawMessage(test.value)
			input.State, err = json.Marshal(state)
			if err != nil {
				t.Fatal(err)
			}
			input.PreviousResponse = step.response
			out, err := prepareHammerheadTrailSendV2(input, "1000.user.safe")
			if out.NextRequest != nil || (err == nil && (out.Result == nil || out.Result.Status != "unknown")) {
				t.Fatalf("malformed notify state %s=%s could confirm or request a transfer", test.key, test.value)
			}
			if out.Result != nil {
				for _, point := range out.Result.WaypointResults {
					if point.Status != "unknown" {
						t.Fatalf("malformed notify state returned unjustified status %q", point.Status)
					}
				}
			}
		}
	}
}

func TestSendV2VerificationCompactReordered(t *testing.T) {
	input := sendTestInput()
	input.Waypoints[0].Name, input.Waypoints[0].Description = "Fixture Spring A", ""
	input.Waypoints[0].Lat, input.Waypoints[0].Lon = 38.500123456789, -120.200123456789
	input.Waypoints[1].Name, input.Waypoints[1].Icon = "Fixture Spring B", "faucet"
	input.Waypoints[1].Lat, input.Waypoints[1].Lon = 38.500234567891, -120.200234567891
	_, _, save := sendTestSave(t, input)
	verify := sendTestStep(t, input, save.State, sendTestResponse(204, ""))
	body := `{"id":"` + sendTestRouteID + `","routePolyline":"_p~iF~ps|U_ulLnnqC_mqNvxq` + "`" + `@","pointsOfInterest":[
		{"type":"water","name":"Fixture Spring B","description":"","location":{"lat":38.500234567891,"lng":-120.200234567891},"sourceId":"` + sendTestRouteID + `"},
		{"id":"old","type":"generic","custom":{"value":9007199254740993}},
		{"type":"water","name":"Fixture Spring A","description":"","location":{"lat":38.500123456789,"lng":-120.200123456789},"sourceId":"` + sendTestRouteID + `"}]}`
	output := sendTestStep(t, input, verify.State, sendTestResponse(200, body))
	result := output.Result
	if output.NextRequest != nil || result == nil || result.Status != "complete" || result.Route.Status != "transferred" ||
		result.RemoteResource == nil || result.RemoteResource.ID != sendTestRouteID ||
		len(result.WaypointResults) != 2 || result.WaypointResults[0].Status != "transferred" || result.WaypointResults[1].Status != "transferred" {
		t.Fatalf("compact response did not confirm both points: %+v", result)
	}
}

func TestSendV2VerificationCompactNeedsUniqueEvidence(t *testing.T) {
	input := sendTestInput()
	_, _, save := sendTestSave(t, input)
	verifyState, document, full := prepareSendTestVerification(t, input, save, sendTestResponse(204, ""))
	water, coffee := compactSendTestPOI(t, full[1]), compactSendTestPOI(t, full[2])
	id := sendPOIID(sendTestRouteID, input.Waypoints[1].ID)

	replace := func(raw json.RawMessage, from, to string) json.RawMessage {
		t.Helper()
		if !bytes.Contains(raw, []byte(from)) {
			t.Fatalf("fixture substitution missing %s in %s", from, raw)
		}
		return bytes.Replace(raw, []byte(from), []byte(to), 1)
	}
	extra := func(raw json.RawMessage, field string) json.RawMessage {
		return replace(raw, "{", "{"+field+",")
	}

	for _, test := range []struct {
		name   string
		points []json.RawMessage
		want   [2]string
		old    bool
	}{
		{"mixed shapes", []json.RawMessage{full[0], full[1], coffee}, [2]string{"transferred", "transferred"}, true},
		{"missing compact point", []json.RawMessage{full[0], water}, [2]string{"transferred", "unknown"}, true},
		{"duplicate compact point", []json.RawMessage{full[0], water, coffee, coffee}, [2]string{"transferred", "unknown"}, true},
		{"full ID takes precedence over compact duplicate", []json.RawMessage{full[0], water, coffee, full[2]}, [2]string{"transferred", "transferred"}, true},
		{"foreign full projection", []json.RawMessage{full[0], water, coffee, replace(full[2], id, "another-id")}, [2]string{"transferred", "unknown"}, true},
		{"compact cannot override contradictory expected ID", []json.RawMessage{full[0], water, coffee, json.RawMessage(`{"id":"` + id + `","global":true}`)}, [2]string{"transferred", "unknown"}, true},
		{"null ID conflicts with a compact projection", []json.RawMessage{full[0], water, coffee, extra(coffee, `"id":null`)}, [2]string{"transferred", "unknown"}, true},
		{"missing old point", []json.RawMessage{full[1], coffee}, [2]string{"transferred", "unknown"}, false},
		{"duplicate old point", []json.RawMessage{full[0], full[0], full[1], coffee}, [2]string{"transferred", "unknown"}, false},
		{"old ID also appears on a changed point", []json.RawMessage{full[0], json.RawMessage(`{"id":"old"}`), full[1], coffee}, [2]string{"transferred", "unknown"}, false},
		{"changed old point", []json.RawMessage{replace(full[0], "9007199254740993", "9007199254740994"), full[1], coffee}, [2]string{"transferred", "unknown"}, false},
		{"ambiguous nested old evidence", []json.RawMessage{replace(full[0], `"value":`, `"value":0,"value":`), full[1], coffee}, [2]string{"transferred", "unknown"}, false},
		{"ambiguous compact field can conceal a duplicate", []json.RawMessage{full[0], full[1], coffee, extra(coffee, `"name":"Conflicting"`)}, [2]string{"transferred", "unknown"}, true},
		{"ambiguous location can conceal a duplicate", []json.RawMessage{full[0], full[1], coffee, replace(coffee, `"lat":`, `"lat":0,"lat":`)}, [2]string{"transferred", "unknown"}, true},
		{"case alias can conceal a duplicate", []json.RawMessage{full[0], full[1], coffee, extra(coffee, `"NAME":"Conflicting"`)}, [2]string{"transferred", "unknown"}, true},
		{"case-conflicting full waypoint flag", []json.RawMessage{full[0], water, extra(full[2], `"Global":true`)}, [2]string{"transferred", "unknown"}, true},
		{"equivalent decimal coordinates", []json.RawMessage{full[0], water, replace(replace(coffee, "38.5", "3850e-2"), "-120.2", "-120.2000")}, [2]string{"transferred", "transferred"}, true},
	} {
		t.Run(test.name, func(t *testing.T) {
			assertSendTestVerification(t, input, verifyState, document, test.points, test.want, test.old)
		})
	}
	for _, test := range []struct{ name, from, to string }{
		{"wrong source", sendTestRouteID, "other-test-route"},
		{"wrong mapped type", `"coffee"`, `"water"`},
		{"renamed", `"Coffee"`, `"Other Name"`},
		{"nonempty description", `"description":""`, `"description":"changed"`},
		{"missing description", `"description":"",`, ""},
		{"null description", `"description":""`, `"description":null`},
		{"nearby numeric coordinate", `"lat":38.5`, `"lat":38.500001`},
		{"numeric coordinate that would round to expected", `"lat":38.5`, `"lat":38.50000000000000001`},
		{"out of range", `"lat":38.5`, `"lat":90.5`},
		{"non-finite overflow", `"lat":38.5`, `"lat":1e999`},
		{"quoted latitude", `"lat":38.5`, `"lat":"38.5"`},
		{"null latitude", `"lat":38.5`, `"lat":null`},
		{"missing longitude", `,"lng":-120.2`, ""},
		{"null ID", "{", `{"id":null,`},
		{"numeric ID", "{", `{"id":42,`},
		{"empty ID", "{", `{"id":"",`},
		{"explicit ID only", "{", `{"id":"` + id + `",`},
		{"explicit null notify", "{", `{"notify":null,`},
		{"explicit true notify", "{", `{"notify":true,`},
		{"explicit false global", "{", `{"global":false,`},
		{"case alias for omitted flag", "{", `{"GLOBAL":false,`},
		{"extra field outside compact shape", "{", `{"unexpected":false,`},
	} {
		t.Run(test.name, func(t *testing.T) {
			assertSendTestVerification(t, input, verifyState, document, []json.RawMessage{full[0], water, replace(coffee, test.from, test.to)}, [2]string{"transferred", "unknown"}, true)
		})
	}
}

func TestSendV2VerificationDoesNotReattributeIdenticalContent(t *testing.T) {
	input := sendTestInput()
	input.Waypoints[1] = input.Waypoints[0]
	input.Waypoints[1].ID = "second-local-id"
	_, load, save := sendTestSave(t, input)
	verifyState, document, full := prepareSendTestVerification(t, input, save, sendTestResponse(204, ""))
	compact := compactSendTestPOI(t, full[1])
	assertSendTestVerification(t, input, verifyState, document, full, [2]string{"transferred", "transferred"}, true)
	assertSendTestVerification(t, input, verifyState, document, []json.RawMessage{full[0], compact}, [2]string{"unknown", "unknown"}, true)
	assertSendTestVerification(t, input, verifyState, document, []json.RawMessage{full[0], compact, compact}, [2]string{"unknown", "unknown"}, true)
	assertSendTestVerification(t, input, verifyState, document, []json.RawMessage{full[0], compact, full[2]}, [2]string{"unknown", "transferred"}, true)

	// An old point with the same content is never evidence for the new point,
	// even though the original, full record is still present.
	input = sendTestInput()
	old := bytes.Replace(full[1], []byte(sendPOIID(sendTestRouteID, input.Waypoints[0].ID)), []byte("old-same-content"), 1)
	var before map[string]json.RawMessage
	if err := json.Unmarshal([]byte(sendTestDocument()), &before); err != nil {
		t.Fatal(err)
	}
	before["pointsOfInterest"], _ = json.Marshal([]json.RawMessage{old})
	body, _ := json.Marshal(before)
	save = sendTestStep(t, input, load.State, sendTestResponse(200, string(body)))
	verifyState, document, full = prepareSendTestVerification(t, input, save, sendTestResponse(204, ""))
	assertSendTestVerification(t, input, verifyState, document, []json.RawMessage{old, compact, full[2]}, [2]string{"unknown", "transferred"}, true)
	assertSendTestVerification(t, input, verifyState, document, []json.RawMessage{compact, full[2]}, [2]string{"unknown", "transferred"}, false)
}

func compactSendTestPOI(t *testing.T, raw json.RawMessage) json.RawMessage {
	t.Helper()
	var fields map[string]json.RawMessage
	if err := json.Unmarshal(raw, &fields); err != nil {
		t.Fatal(err)
	}
	delete(fields, "id")
	delete(fields, "notify")
	delete(fields, "global")
	compact, err := json.Marshal(fields)
	if err != nil {
		t.Fatal(err)
	}
	return compact
}

func prepareSendTestVerification(t *testing.T, input sdk.TrailSendV2Input, save sdk.TrailSendV2Output, response *sdk.TrailSendResponse) (json.RawMessage, map[string]json.RawMessage, []json.RawMessage) {
	t.Helper()
	verify := sendTestStep(t, input, save.State, response)
	document := save.NextRequest.Body.JSON.(map[string]json.RawMessage)
	var points []json.RawMessage
	if err := json.Unmarshal(document["pointsOfInterest"], &points); err != nil {
		t.Fatal(err)
	}
	return verify.State, document, points
}

func assertSendTestVerification(t *testing.T, input sdk.TrailSendV2Input, state json.RawMessage, document map[string]json.RawMessage, points []json.RawMessage, want [2]string, oldIntact bool) {
	t.Helper()
	document["pointsOfInterest"], _ = json.Marshal(points)
	response, err := json.Marshal(document)
	if err != nil {
		t.Fatal(err)
	}
	result := sendTestStep(t, input, state, sendTestResponse(200, string(response)))
	receipt := result.Result
	status := "unknown"
	if oldIntact && want == [2]string{"transferred", "transferred"} {
		status = "complete"
	}
	if result.NextRequest != nil || receipt == nil || receipt.Status != status || receipt.Route.Status != "transferred" ||
		receipt.RemoteResource == nil || receipt.RemoteResource.ID != sendTestRouteID ||
		len(receipt.WaypointResults) != len(want) ||
		strings.Contains(strings.Join(receipt.Warnings, ","), "existing_waypoint_changed") == oldIntact {
		t.Fatalf("unexpected verification result: %+v", receipt)
	}
	for i, point := range receipt.WaypointResults {
		reason := ""
		if want[i] == "unknown" {
			reason = "waypoint_not_confirmed"
		}
		if point.ID != input.Waypoints[i].ID || point.Status != want[i] || point.Reason != reason {
			t.Fatalf("waypoint %d: got %+v, want %s (%s)", i, point, want[i], reason)
		}
	}
}

func TestSendV2VerificationKeepsExactMatches(t *testing.T) {
	input := sendTestInput()
	_, _, save := sendTestSave(t, input)
	verifyState, document, pois := prepareSendTestVerification(t, input, save, sendTestResponse(200, `{}`))
	body, err := json.Marshal(document)
	if err != nil {
		t.Fatal(err)
	}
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
			points := test.modify(append([]json.RawMessage(nil), pois...))
			assertSendTestVerification(t, input, verifyState, document, points, [2]string{"transferred", "unknown"}, true)
		})
	}
	assertSendTestVerification(t, input, verifyState, document, pois[1:], [2]string{"transferred", "transferred"}, false)
	changedTrack := strings.Replace(string(body), "_p~iF~ps|U_ulLnnqC_mqNvxq`@", "_p~iF~ps|U_ulLnnqC", 1)
	output := sendTestStep(t, input, verifyState, sendTestResponse(200, changedTrack))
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
