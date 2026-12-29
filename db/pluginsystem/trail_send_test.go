package pluginsystem

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"slices"
	"strconv"
	"strings"
	"sync/atomic"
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

func TestTrailSendRunnerDistinguishesLocalRejectionFromLostResponse(t *testing.T) {
	useUnsafeTestHTTPClient(t)
	for _, test := range []struct {
		name         string
		reject       func(*Manifest, *HostRequestSpec)
		dropResponse bool
	}{
		{name: "policy", reject: func(_ *Manifest, spec *HostRequestSpec) { spec.Target.Path = "/outside-scope" }},
		{name: "auth", reject: func(_ *Manifest, spec *HostRequestSpec) { spec.Auth = "unknown-auth" }},
		{name: "invalid body", reject: func(_ *Manifest, spec *HostRequestSpec) { spec.Body.Type = "unsupported" }},
		{name: "upload size", reject: func(manifest *Manifest, _ *HostRequestSpec) { manifest.Permissions.Uploads.MaxBytes = 1 }},
		{name: "lost response", dropResponse: true},
		{name: "truncated response body"},
	} {
		t.Run(test.name, func(t *testing.T) {
			var requests atomic.Int32
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
				requests.Add(1)
				if test.dropResponse {
					panic(http.ErrAbortHandler)
				}
				const body = `{"note":"untrusted provider text"}`
				w.Header().Set("Content-Type", "application/json")
				w.Header().Set("Content-Length", strconv.Itoa(len(body)+1))
				w.WriteHeader(http.StatusCreated)
				_, _ = io.WriteString(w, body)
			}))
			defer server.Close()
			manifest, policy := testHostManifest(t, server.URL), testHostPolicy(t, server.URL)
			options := HostRequestOptions{Trail: []byte("<gpx/>"), ClassifyNotSent: true}
			spec := HostRequestSpec{
				Method: http.MethodPost, Target: RequestTarget{Type: "connector", Connector: "api", Path: "/v1/routes"},
				Body: &HostRequestBody{Type: HostRequestBodyTypeMultipart, Parts: []MultipartPart{{Name: "file", Source: MultipartSourceTrail}}},
			}
			wantExecution, wantStatus, wantRequests := "unknown", "unknown", int32(1)
			if test.reject != nil {
				test.reject(&manifest, &spec)
				wantExecution, wantStatus, wantRequests = "not_sent", "failed", 0
				// Non-v2 callers still receive the original error, without a marker.
				legacyOptions := options
				legacyOptions.ClassifyNotSent = false
				_, legacyErr := ExecuteHostRequest(t.Context(), manifest, policy, spec, legacyOptions)
				_, markedErr := ExecuteHostRequest(t.Context(), manifest, policy, spec, options)
				var notSent HostRequestNotSentError
				if legacyErr == nil || errors.As(legacyErr, &notSent) || !errors.As(markedErr, &notSent) || markedErr.Error() != legacyErr.Error() {
					t.Fatalf("classification changed legacy error: plain=%v marked=%v", legacyErr, markedErr)
				}
			}
			calls, attempts := 0, 0
			runner := TrailSendRunner{
				Call: func(_ context.Context, payload []byte) ([]byte, error) {
					calls++
					if calls == 2 {
						var input TrailSendV2Input
						if err := json.Unmarshal(payload, &input); err != nil || input.PreviousResponse != nil || input.PreviousError == nil ||
							input.PreviousError.Execution != wantExecution || input.PreviousError.Code != "provider_request_failed" {
							t.Fatalf("want execution %s, got error %+v, response %+v (%v)", wantExecution, input.PreviousError, input.PreviousResponse, err)
						}
					}
					// Even a provably unsent request must not be retried.
					return sendTestJSON(t, TrailSendV2Output{NextRequest: &spec}), nil
				},
				Execute: func(ctx context.Context, request HostRequestSpec) (HostResponse, error) {
					attempts++
					return ExecuteHostRequest(ctx, manifest, policy, request, options)
				},
			}
			result := runner.Run(t.Context(), sendTestInput())
			if calls != 2 || attempts != 1 || requests.Load() != wantRequests || result.Status != wantStatus {
				t.Fatalf("result=%+v calls=%d attempts=%d requests=%d", result, calls, attempts, requests.Load())
			}
		})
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

func TestTrailSendRunnerPreservesPartialProgressWhenGuardStopsNextRequest(t *testing.T) {
	requests, calls, guards := 0, 0, 0
	runner := TrailSendRunner{
		Call: func(context.Context, []byte) ([]byte, error) {
			calls++
			output := TrailSendV2Output{NextRequest: &HostRequestSpec{Method: "POST"}}
			if calls > 1 {
				output.Progress = sendTestProgress()
				output.Progress.Route.Reason = "route_created"
				output.Progress.WaypointResults = []TrailSendWaypointResult{
					{ID: "water", Status: "transferred", Reason: "waypoint_created"},
				}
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
		Execute: func(_ context.Context, spec HostRequestSpec) (HostResponse, error) {
			requests++
			if spec.Method != "POST" {
				t.Fatalf("unexpected request: %s", spec.Method)
			}
			return HostResponse{Status: 201}, nil
		},
	}
	result := runner.Run(context.Background(), sendTestInput())
	if result.Status != "partial" || result.Route != (TrailSendComponentResult{Status: "transferred", Reason: "route_created"}) ||
		result.RemoteResource == nil || result.RemoteResource.ID != "route-42" ||
		!slices.Equal(result.Warnings, []string{"connection_changed"}) || requests != 1 || calls != 2 || guards != 2 {
		t.Fatalf("unexpected result: %+v requests=%d calls=%d guards=%d", result, requests, calls, guards)
	}
	want := []TrailSendWaypointResult{{ID: "water", Status: "transferred", Reason: "waypoint_created"}, {ID: "cafe", Status: "unknown"}}
	if !slices.Equal(result.WaypointResults, want) ||
		result.WaypointCounts != (TrailSendWaypointCounts{Requested: 2, Transferred: 1, Unknown: 1}) {
		t.Fatalf("unexpected waypoint progress: %+v, counts: %+v", result.WaypointResults, result.WaypointCounts)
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

func TestTrailSendRunnerDoesNotDiscardConfirmedProgress(t *testing.T) {
	knownDestination := TrailSendRemoteResource{ID: "route-42", URL: "https://provider.example/routes/route-42"}
	confirmed := func() *TrailSendResult {
		return &TrailSendResult{
			Status: "partial", Route: TrailSendComponentResult{Status: "transferred"}, RemoteResource: &knownDestination,
			WaypointResults: []TrailSendWaypointResult{{ID: "water", Status: "transferred"}, {ID: "cafe", Status: "not_transferred"}},
		}
	}
	for _, test := range []struct {
		name         string
		updateStatus int
		output       func() TrailSendV2Output
		status       string
	}{
		{"conflicting final", 422, func() TrailSendV2Output {
			result := confirmed()
			result.Status, result.Route.Status = "failed", "not_transferred"
			result.WaypointResults[0].Status = "not_transferred"
			result.RemoteResource = nil
			return TrailSendV2Output{Result: result}
		}, "unknown"},
		{"retry with false progress", 422, func() TrailSendV2Output {
			progress := confirmed()
			progress.WaypointResults[1].Status = "transferred"
			return TrailSendV2Output{Progress: progress, NextRequest: &HostRequestSpec{Method: http.MethodPost}}
		}, "unknown"},
		{"new confirmation after rejection", 422, func() TrailSendV2Output {
			result := confirmed()
			result.WaypointResults[1].Status = "transferred"
			return TrailSendV2Output{Result: result}
		}, "unknown"},
		{"different destination", 422, func() TrailSendV2Output {
			result := confirmed()
			result.RemoteResource = &TrailSendRemoteResource{ID: "another-route", URL: knownDestination.URL}
			return TrailSendV2Output{Result: result}
		}, "unknown"},
		{"omitted destination", 422, func() TrailSendV2Output {
			result := confirmed()
			result.RemoteResource = nil
			return TrailSendV2Output{Result: result}
		}, "partial"},
		{"regressed progress after success", 204, func() TrailSendV2Output {
			progress := confirmed()
			progress.WaypointResults[0].Status = "unknown"
			return TrailSendV2Output{Progress: progress, NextRequest: &HostRequestSpec{Method: http.MethodGet}}
		}, "unknown"},
	} {
		t.Run(test.name, func(t *testing.T) {
			calls := 0
			var requests []string
			runner := TrailSendRunner{
				Call: func(_ context.Context, payload []byte) ([]byte, error) {
					calls++
					switch calls {
					case 1:
						return sendTestJSON(t, TrailSendV2Output{NextRequest: &HostRequestSpec{Method: http.MethodPost}}), nil
					case 2:
						return sendTestJSON(t, TrailSendV2Output{Progress: confirmed(), NextRequest: &HostRequestSpec{Method: http.MethodPut}}), nil
					case 3:
						var input TrailSendV2Input
						if err := json.Unmarshal(payload, &input); err != nil || input.PreviousResponse == nil ||
							input.PreviousResponse.Status != test.updateStatus {
							t.Fatalf("expected update response %d, got %+v (%v)", test.updateStatus, input.PreviousResponse, err)
						}
						return sendTestJSON(t, test.output()), nil
					default:
						t.Fatal("unexpected additional planner call")
						return nil, nil
					}
				},
				Execute: func(_ context.Context, spec HostRequestSpec) (HostResponse, error) {
					requests = append(requests, spec.Method)
					if len(requests) == 1 {
						return HostResponse{Status: 201}, nil
					}
					return HostResponse{Status: test.updateStatus}, nil
				},
			}
			result := runner.Run(t.Context(), sendTestInput())
			if calls != 3 || !slices.Equal(requests, []string{http.MethodPost, http.MethodPut}) {
				t.Fatalf("want one upload and one update, got calls=%d requests=%v", calls, requests)
			}
			if result.Status != test.status || result.Route.Status != "transferred" ||
				result.RemoteResource == nil || *result.RemoteResource != knownDestination || result.WaypointCounts.Transferred != 1 {
				t.Fatalf("confirmed route, destination or waypoint lost, or unconfirmed success: %+v", result)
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

func TestValidateTrailSendResultFillsMissingInRequestOrder(t *testing.T) {
	points := []TrailSendWaypoint{{ID: "z"}, {ID: "known"}, {ID: "a"}}
	original := slices.Clone(points)
	known := TrailSendWaypointResult{ID: "known", Status: "not_transferred", Reason: "provider_skipped"}
	result := TrailSendResult{
		Status: "partial", Route: TrailSendComponentResult{Status: "transferred"},
		WaypointResults: []TrailSendWaypointResult{known},
	}
	if err := ValidateTrailSendResult(&result, points); err != nil {
		t.Fatal(err)
	}
	want := []TrailSendWaypointResult{known, {ID: "z", Status: "unknown"}, {ID: "a", Status: "unknown"}}
	if !slices.Equal(result.WaypointResults, want) ||
		result.WaypointCounts != (TrailSendWaypointCounts{Requested: 3, Skipped: 1, Unknown: 2}) {
		t.Fatalf("unexpected waypoint results: %+v, counts: %+v", result.WaypointResults, result.WaypointCounts)
	}
	if !slices.Equal(points, original) {
		t.Fatalf("requested points changed: %+v", points)
	}
}

func TestValidateTrailSendResultRejectsInvalidWaypointIDsInPartialResult(t *testing.T) {
	for _, id := range []string{"water", "foreign"} {
		t.Run(id, func(t *testing.T) {
			result := TrailSendResult{
				Status: "partial", Route: TrailSendComponentResult{Status: "transferred"},
				WaypointResults: []TrailSendWaypointResult{{ID: "water", Status: "transferred"}, {ID: id, Status: "transferred"}},
			}
			if err := ValidateTrailSendResult(&result, sendTestInput().Waypoints); err == nil {
				t.Fatalf("accepted duplicate or foreign ID: %q", id)
			}
		})
	}
}
