package pluginsystem

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func sendTestJSON(t *testing.T, value any) []byte {
	t.Helper()
	data, err := json.Marshal(value)
	if err != nil {
		t.Fatal(err)
	}
	return data
}

func sendTestInput() TrailSendV2Input {
	return TrailSendV2Input{Waypoints: []TrailSendWaypoint{{ID: "water", Lat: 47, Lon: 8}, {ID: "cafe", Lat: 48, Lon: 9}}, Requested: TrailSendRequested{Waypoints: true}}
}

func sendTestProgress() *TrailSendResult {
	return &TrailSendResult{Status: "partial", Route: TrailSendComponentResult{Status: "transferred"}, RemoteResource: &TrailSendRemoteResource{ID: "route-42"}}
}

func sendTestComplete(input TrailSendV2Input) *TrailSendResult {
	result := &TrailSendResult{Status: "complete", Route: TrailSendComponentResult{Status: "transferred"}}
	for _, item := range input.Waypoints {
		result.WaypointResults = append(result.WaypointResults, TrailSendWaypointResult{ID: item.ID, Status: "transferred"})
	}
	return result
}

func TestTrailSendRunnerResponseDependentHTTPAndExactNumbers(t *testing.T) {
	useUnsafeTestHTTPClient(t)
	requests, calls := 0, 0
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		requests++
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Set-Cookie", "secret-session=never-return")
		if req.Method == "POST" && req.URL.Path == "/v1/routes" {
			w.WriteHeader(201)
			_, _ = io.WriteString(w, `{"id":"route-42","large":9007199254740993}`)
			return
		}
		if req.Method != "PUT" || req.URL.Path != "/v1/routes/route-42" {
			t.Errorf("unexpected request: %s %s", req.Method, req.URL.Path)
		}
		body, _ := io.ReadAll(req.Body)
		if !strings.Contains(string(body), "9007199254740993") {
			t.Errorf("provider integer changed: %s", body)
		}
		w.WriteHeader(204)
	}))
	defer server.Close()
	manifest, policy := testHostManifest(t, server.URL), testHostPolicy(t, server.URL)
	manifest.Permissions.Downloads.MaxBytes = TrailSendMaxResponseBytes
	manifest.Permissions.Uploads.ContentTypes = append(manifest.Permissions.Uploads.ContentTypes, "application/json")
	runner := TrailSendRunner{
		Call: func(_ context.Context, payload []byte) ([]byte, error) {
			calls++
			var input TrailSendV2Input
			if err := json.Unmarshal(payload, &input); err != nil {
				t.Fatal(err)
			}
			switch calls {
			case 1:
				return sendTestJSON(t, TrailSendV2Output{NextRequest: &HostRequestSpec{Method: "POST", Target: RequestTarget{Type: "connector", Connector: "api", Path: "/v1/routes"}}}), nil
			case 2:
				if input.PreviousResponse == nil || input.PreviousResponse.Status != 201 {
					t.Fatal("missing upload response")
				}
				if len(input.PreviousResponse.HeaderValues["Set-Cookie"]) > 0 {
					t.Fatal("secret response header exposed")
				}
				body, _ := base64.StdEncoding.DecodeString(input.PreviousResponse.BodyBase64)
				var data map[string]json.RawMessage
				_ = json.Unmarshal(body, &data)
				return sendTestJSON(t, TrailSendV2Output{Progress: sendTestProgress(), NextRequest: &HostRequestSpec{Method: "PUT", Target: RequestTarget{Type: "connector", Connector: "api", Path: "/v1/routes/route-42"}, Body: &HostRequestBody{Type: "json", JSON: data}}}), nil
			default:
				if input.PreviousResponse == nil || input.PreviousResponse.Status != 204 {
					t.Fatal("missing empty successful response")
				}
				return sendTestJSON(t, TrailSendV2Output{Result: sendTestComplete(input)}), nil
			}
		},
		Execute: func(ctx context.Context, request HostRequestSpec) (HostResponse, error) {
			return ExecuteHostRequest(ctx, manifest, policy, request, HostRequestOptions{AllowNoContent: true})
		},
	}
	result := runner.Run(context.Background(), sendTestInput())
	if result.Status != "complete" || result.WaypointCounts.Transferred != 2 || requests != 2 || calls != 3 {
		t.Fatalf("result=%+v requests=%d calls=%d", result, requests, calls)
	}
}

func TestTrailSendRunnerNeverRetriesLostMutation(t *testing.T) {
	requests, calls := 0, 0
	runner := TrailSendRunner{
		Call: func(ctx context.Context, payload []byte) ([]byte, error) {
			calls++
			var input TrailSendV2Input
			_ = json.Unmarshal(payload, &input)
			if calls == 2 && (input.PreviousError == nil || input.PreviousError.Execution != "unknown") {
				t.Fatal("lost mutation not marked unknown")
			}
			// A buggy plugin tries to repeat its upload. The host must refuse it.
			return sendTestJSON(t, TrailSendV2Output{NextRequest: &HostRequestSpec{Method: "POST"}}), nil
		},
		Execute: func(context.Context, HostRequestSpec) (HostResponse, error) {
			requests++
			return HostResponse{}, errors.New("secret provider details must not escape")
		},
	}
	result := runner.Run(context.Background(), sendTestInput())
	if requests != 1 || calls != 2 || result.Status != "unknown" {
		t.Fatalf("result=%+v requests=%d calls=%d", result, requests, calls)
	}
	if strings.Contains(string(sendTestJSON(t, result)), "secret provider") {
		t.Fatal("provider error leaked")
	}
}

func TestTrailSendRunnerServerErrorCannotBecomeCertainFailure(t *testing.T) {
	for _, status := range []int{400, 408, 500} {
		t.Run(http.StatusText(status), func(t *testing.T) {
			calls := 0
			runner := TrailSendRunner{
				Call: func(context.Context, []byte) ([]byte, error) {
					calls++
					if calls == 1 {
						return sendTestJSON(t, TrailSendV2Output{NextRequest: &HostRequestSpec{Method: "POST"}}), nil
					}
					result := &TrailSendResult{Status: "failed", Route: TrailSendComponentResult{Status: "not_transferred"}}
					for _, point := range sendTestInput().Waypoints {
						result.WaypointResults = append(result.WaypointResults, TrailSendWaypointResult{ID: point.ID, Status: "not_transferred"})
					}
					return sendTestJSON(t, TrailSendV2Output{Result: result}), nil
				},
				Execute: func(context.Context, HostRequestSpec) (HostResponse, error) { return HostResponse{Status: status}, nil },
			}
			result := runner.Run(context.Background(), sendTestInput())
			want := "unknown"
			if status == 400 {
				want = "failed"
			}
			if result.Status != want {
				t.Fatalf("status %d gave %+v", status, result)
			}
			if want == "unknown" && (result.WaypointCounts.Unknown != 2 || result.WaypointCounts.Skipped != 0) {
				t.Fatalf("uncertain mutation retained false skipped counts: %+v", result)
			}
		})
	}
}

func TestTrailSendRunnerPreservesKnownRouteWhenGuardStopsNextRequest(t *testing.T) {
	requests, calls, guards := 0, 0, 0
	runner := TrailSendRunner{
		Call: func(context.Context, []byte) ([]byte, error) {
			calls++
			output := TrailSendV2Output{NextRequest: &HostRequestSpec{Method: "POST"}}
			if calls > 1 {
				output.Progress = sendTestProgress()
				output.NextRequest.Method = "GET"
			}
			return sendTestJSON(t, output), nil
		},
		BeforeRequest: func(context.Context) error {
			guards++
			if guards > 1 {
				return errors.New("disabled")
			}
			return nil
		},
		Execute: func(context.Context, HostRequestSpec) (HostResponse, error) {
			requests++
			return HostResponse{Status: 201}, nil
		},
	}
	result := runner.Run(context.Background(), sendTestInput())
	if result.Status != "partial" || result.RemoteResource.ID != "route-42" || requests != 1 {
		t.Fatalf("unexpected result: %+v requests=%d", result, requests)
	}
}

func TestTrailSendRunnerPreservesConfirmedWaypointsAfterLaterFailure(t *testing.T) {
	for _, stop := range []string{"guard", "runtime"} {
		t.Run(stop, func(t *testing.T) {
			calls, requests := 0, 0
			runner := TrailSendRunner{
				Call: func(context.Context, []byte) ([]byte, error) {
					calls++
					if calls == 3 {
						return nil, errors.New("guest terminated")
					}
					output := TrailSendV2Output{NextRequest: &HostRequestSpec{Method: "POST"}}
					if calls == 2 {
						output.NextRequest.Method = "GET"
						output.Progress = sendTestProgress()
						output.Progress.WaypointResults = []TrailSendWaypointResult{{ID: "water", Status: "transferred"}, {ID: "cafe", Status: "not_transferred"}}
					}
					return sendTestJSON(t, output), nil
				},
				BeforeRequest: func(context.Context) error {
					if stop == "guard" && requests == 1 {
						return errors.New("disabled")
					}
					return nil
				},
				Execute: func(context.Context, HostRequestSpec) (HostResponse, error) {
					requests++
					return HostResponse{Status: 200}, nil
				},
			}
			result := runner.Run(context.Background(), sendTestInput())
			if result.Status != "partial" || result.WaypointCounts.Transferred != 1 || result.WaypointCounts.Skipped != 1 || result.WaypointCounts.Unknown != 0 {
				t.Fatalf("confirmed component was lost: %+v", result)
			}
		})
	}
}

func TestTrailSendRunnerBoundsRequestsAndState(t *testing.T) {
	for _, state := range []json.RawMessage{nil, json.RawMessage(`"` + strings.Repeat("x", TrailSendMaxStateBytes) + `"`)} {
		requests := 0
		runner := TrailSendRunner{
			Call: func(context.Context, []byte) ([]byte, error) {
				return sendTestJSON(t, TrailSendV2Output{State: state, NextRequest: &HostRequestSpec{Method: "GET"}}), nil
			},
			Execute: func(context.Context, HostRequestSpec) (HostResponse, error) {
				requests++
				return HostResponse{Status: 200}, nil
			},
		}
		result := runner.Run(context.Background(), sendTestInput())
		if requests > TrailSendMaxSteps || result.Status != "failed" {
			t.Fatalf("unbounded runner: requests=%d result=%+v", requests, result)
		}
		if state != nil && requests != 0 {
			t.Fatal("oversized state reached HTTP")
		}
	}
}

func TestValidateTrailSendResultRejectsFalseSuccess(t *testing.T) {
	input := sendTestInput()
	for _, results := range [][]TrailSendWaypointResult{
		{{ID: "water", Status: "transferred"}},
		{{ID: "water", Status: "transferred"}, {ID: "water", Status: "transferred"}},
		{{ID: "water", Status: "transferred"}, {ID: "foreign", Status: "transferred"}},
	} {
		result := TrailSendResult{Status: "complete", Route: TrailSendComponentResult{Status: "transferred"}, WaypointResults: results}
		if err := ValidateTrailSendResult(&result, input.Waypoints); err == nil {
			t.Fatalf("false success accepted: %+v", results)
		}
	}
}
