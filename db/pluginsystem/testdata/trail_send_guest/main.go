package main

import (
	"encoding/base64"
	"encoding/json"
	"fmt"

	"github.com/extism/go-pdk"
	"github.com/open-wanderer/wanderer/plugins/sdk"
)

func main() {}

type sendState struct {
	Step    int    `json:"step"`
	RouteID string `json:"routeId,omitempty"`
}

// Like a session-auth plugin, the fixture keeps session information in the
// worker. Changing workers between preparation and planning would lose it.
var sessionInstance string

//export refresh_session_v1
func refreshSession() int32 {
	var input sdk.RefreshSessionInput
	if err := pdk.InputJSON(&input); err != nil {
		return fail(err)
	}
	response, body, err := sdk.PostJSON("api", "/v1/session", nil, nil, input, sdk.ResponseExpect{})
	if err != nil || response.Status != 200 {
		return fail(fmt.Errorf("fixture session request failed: %v", err))
	}
	var session sdk.RefreshSessionOutput
	if err := json.Unmarshal(body, &session); err != nil {
		return fail(err)
	}
	sessionInstance = input.Instance.ID
	return output(session)
}

//export list_routes_v1
func listRoutes() int32 {
	var input sdk.ListInput
	if err := pdk.InputJSON(&input); err != nil {
		return fail(err)
	}
	response, body, err := sdk.PostJSON("api", "/v1/list", nil, nil, input, sdk.ResponseExpect{})
	if err != nil || response.Status != 200 {
		return fail(fmt.Errorf("fixture list request failed: %v", err))
	}
	var list sdk.ListOutput
	if err := json.Unmarshal(body, &list); err != nil {
		return fail(err)
	}
	return output(list)
}

//export get_route_detail_v1
func getRouteDetail() int32 {
	return fail(fmt.Errorf("the test list has no items"))
}

//export prepare_trail_send_v1
func prepareTrailSendV1() int32 {
	var input sdk.TrailSendInput
	if err := pdk.InputJSON(&input); err != nil || input.Trail.ContentBase64 == "" {
		return fail(fmt.Errorf("invalid legacy input: %v", err))
	}
	request := upload("/v1/legacy-routes")
	request.Headers = map[string]string{"X-Fixture-Trail-Id": input.TrailID}
	return output(sdk.TrailSendPlan{Request: request})
}

//export prepare_trail_send_v2
func prepareTrailSendV2() int32 {
	var input sdk.TrailSendV2Input
	if err := pdk.InputJSON(&input); err != nil {
		return fail(err)
	}
	if sessionInstance != input.Instance.ID || (!input.Requested.Waypoints && len(input.Waypoints) != 0) {
		return fail(fmt.Errorf("unexpected session or waypoint scope"))
	}
	var state sendState
	if len(input.State) > 0 {
		if err := json.Unmarshal(input.State, &state); err != nil {
			return fail(err)
		}
	}
	mode := input.Config["mode"]
	switch state.Step {
	case 0:
		// This real guest call must be refused by the parent worker's context.
		response, _, err := sdk.HostRequest(sdk.HostRequestSpec{
			Method: "GET", Target: sdk.RequestTarget{Type: "connector", Connector: "api", Path: "/v1/direct"},
		})
		if err == nil || response.Error == nil || response.Error.Code != "http_not_allowed" {
			return fail(fmt.Errorf("direct planner HTTP was not blocked"))
		}
		nextState, _ := json.Marshal(sendState{Step: 1})
		request := upload("/v1/routes")
		if mode == "reject_upload_locally" {
			request.Target.Path = "/outside-scope"
		}
		request.Headers = map[string]string{"authorization": "must be replaced by host auth"}
		request.FollowRedirects = sdk.Bool(true)
		return output(sdk.TrailSendV2Output{State: nextState, NextRequest: &request})
	case 1:
		if mode == "reject_upload_locally" {
			if input.PreviousResponse != nil || input.PreviousError == nil || input.PreviousError.Execution != "not_sent" {
				return fail(fmt.Errorf("local rejection was not reported as unsent"))
			}
			return output(sdk.TrailSendV2Output{Result: failed(input)})
		}
		if input.PreviousResponse != nil && input.PreviousResponse.Status == 307 {
			// A mistaken second upload after an unsuccessful HTTP step must not run.
			replay := upload("/v1/routes")
			return output(sdk.TrailSendV2Output{NextRequest: &replay})
		}
		if input.PreviousResponse == nil || input.PreviousResponse.Status != 201 {
			return fail(fmt.Errorf("missing upload response"))
		}
		if mode == "trap_after_upload" {
			panic("fixture runtime trap after successful upload")
		}
		if len(input.PreviousResponse.HeaderValues["Set-Cookie"]) != 0 {
			return fail(fmt.Errorf("secret header exposed to guest"))
		}
		body, err := base64.StdEncoding.DecodeString(input.PreviousResponse.BodyBase64)
		if err != nil {
			return fail(err)
		}
		var route struct {
			ID string `json:"id"`
		}
		if err := json.Unmarshal(body, &route); err != nil || route.ID == "" {
			return fail(fmt.Errorf("missing uploaded route identity"))
		}
		if len(input.Waypoints) == 0 {
			return output(sdk.TrailSendV2Output{Result: result(input, route.ID, "complete", "transferred")})
		}
		nextState, _ := json.Marshal(sendState{Step: 2, RouteID: route.ID})
		return output(sdk.TrailSendV2Output{State: nextState, Progress: result(input, route.ID, "partial", "unknown"), NextRequest: &sdk.HostRequestSpec{
			Method: "PUT", Target: sdk.RequestTarget{Type: "connector", Connector: "api", Path: "/v1/routes/" + route.ID},
			Auth: "test_session",
			Body: &sdk.HostRequestBody{Type: sdk.HostRequestBodyTypeJSON, JSON: map[string]any{"waypoints": input.Waypoints}},
		}})
	case 2:
		if input.PreviousError != nil {
			return output(sdk.TrailSendV2Output{Result: result(input, state.RouteID, "unknown", "unknown")})
		}
		if input.PreviousResponse == nil {
			return fail(fmt.Errorf("missing update response"))
		}
		if input.PreviousResponse.Status == 204 {
			return output(sdk.TrailSendV2Output{Result: result(input, state.RouteID, "complete", "transferred")})
		}
		if input.PreviousResponse.Status == 422 {
			switch mode {
			case "contradict_rejected_update":
				return output(sdk.TrailSendV2Output{Result: failed(input)})
			case "retry_rejected_update":
				replay := upload("/v1/routes")
				return output(sdk.TrailSendV2Output{NextRequest: &replay, Progress: result(input, state.RouteID, "complete", "transferred")})
			}
		}
		return output(sdk.TrailSendV2Output{Result: result(input, state.RouteID, "partial", "not_transferred")})
	default:
		return fail(fmt.Errorf("unexpected state"))
	}
}

func upload(path string) sdk.HostRequestSpec {
	return sdk.HostRequestSpec{
		Method: "POST", Target: sdk.RequestTarget{Type: "connector", Connector: "api", Path: path}, Auth: "test_session",
		Body: &sdk.HostRequestBody{Type: sdk.HostRequestBodyTypeMultipart, Parts: []sdk.MultipartPart{{Name: "file", Source: sdk.MultipartSourceTrail}}},
	}
}

func result(input sdk.TrailSendV2Input, routeID, status, pointStatus string) *sdk.TrailSendResult {
	value := &sdk.TrailSendResult{Status: status, RemoteResource: &sdk.TrailSendRemoteResource{ID: routeID}, Route: sdk.TrailSendComponentResult{Status: "transferred"}}
	for _, waypoint := range input.Waypoints {
		value.WaypointResults = append(value.WaypointResults, sdk.TrailSendWaypointResult{ID: waypoint.ID, Status: pointStatus})
	}
	return value
}

func failed(input sdk.TrailSendV2Input) *sdk.TrailSendResult {
	value := result(input, "", "failed", "not_transferred")
	value.Route.Status = "not_transferred"
	value.RemoteResource = nil
	return value
}

func output(value any) int32 {
	if err := pdk.OutputJSON(value); err != nil {
		return fail(err)
	}
	return 0
}

func fail(err error) int32 { pdk.SetErrorString(err.Error()); return 1 }
