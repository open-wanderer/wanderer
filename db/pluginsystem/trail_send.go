package pluginsystem

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"strings"
	"time"
)

const (
	TrailSendMaxSteps               = 12
	TrailSendMaxStateBytes          = 32 * 1024
	TrailSendMaxInputBytes          = 20 * 1024 * 1024
	TrailSendMaxResponseBytes int64 = 4 * 1024 * 1024
	TrailSendTimeout                = 2 * time.Minute
)

// TrailSendRunner keeps provider interpretation in the plugin. Its callbacks
// are supplied by the route handler, which owns auth, access and HTTP policy.
type TrailSendRunner struct {
	Call          func(context.Context, []byte) ([]byte, error)
	Execute       func(context.Context, HostRequestSpec) (HostResponse, error)
	BeforeRequest func(context.Context) error
}

// Run executes one synchronous transfer. It never resumes or retries an HTTP
// request. After an error or non-2xx response, the plugin gets only one final
// chance to explain the outcome; it may not issue another request.
func (r TrailSendRunner) Run(ctx context.Context, input TrailSendV2Input) TrailSendResult {
	ctx, cancel := context.WithTimeout(ctx, TrailSendTimeout)
	defer cancel()
	progress := TrailSendResult{Route: TrailSendComponentResult{Status: "not_transferred"}}
	mutationPossible, uncertain, terminalOnly := false, false, false
	pendingMutation := false
	fallback := func(reason string) TrailSendResult {
		result := progress
		result.Warnings = []string{reason}
		if uncertain || pendingMutation || progress.Status == "unknown" {
			result.Status = "unknown"
			if result.Route.Status != "transferred" {
				result.Route.Status = "unknown"
			}
		} else if progress.Route.Status == "transferred" {
			result.Status = "partial"
		} else {
			result.Status = "failed"
		}
		confirmed := map[string]TrailSendWaypointResult{}
		for _, point := range progress.WaypointResults {
			confirmed[point.ID] = point
		}
		result.WaypointResults = nil
		for _, point := range input.Waypoints {
			status := "not_transferred"
			if mutationPossible {
				status = "unknown"
			}
			if known, ok := confirmed[point.ID]; ok {
				if known.Status == "transferred" || (!pendingMutation && !uncertain) {
					result.WaypointResults = append(result.WaypointResults, known)
					continue
				}
			}
			result.WaypointResults = append(result.WaypointResults, TrailSendWaypointResult{ID: point.ID, Status: status, Reason: reason})
		}
		_ = ValidateTrailSendResult(&result, input.Waypoints)
		return result
	}
	for step := 0; step <= TrailSendMaxSteps; step++ {
		if ctx.Err() != nil {
			return fallback("transfer_timeout")
		}
		payload, err := json.Marshal(input)
		if err != nil || len(payload) > TrailSendMaxInputBytes {
			return fallback("transfer_limit_exceeded")
		}
		output, err := r.Call(ctx, payload)
		if err != nil {
			return fallback("plugin_execution_failed")
		}
		if len(output) > TrailSendMaxInputBytes {
			return fallback("transfer_limit_exceeded")
		}
		var plan TrailSendV2Output
		decoder := json.NewDecoder(bytes.NewReader(output))
		decoder.UseNumber()
		decoder.DisallowUnknownFields()
		if err := decoder.Decode(&plan); err != nil {
			return fallback("invalid_plugin_response")
		}
		if decoder.Decode(new(any)) != io.EOF {
			return fallback("invalid_plugin_response")
		}
		if (plan.NextRequest == nil) == (plan.Result == nil) || len(plan.State) > TrailSendMaxStateBytes {
			return fallback("invalid_plugin_response")
		}
		if terminalOnly && plan.NextRequest != nil {
			return fallback("transfer_stopped")
		}
		// Only a successful provider step can support new confirmations.
		// Keep the last valid snapshot if any part of this output contradicts it.
		canConfirm := step > 0 && !terminalOnly
		nextProgress := progress
		if plan.Progress != nil {
			if !canConfirm || validateTrailSendUpdate(progress, plan.Progress, input.Waypoints, canConfirm) != nil {
				return fallback("invalid_plugin_response")
			}
			nextProgress = *plan.Progress
		}
		if plan.Result != nil {
			if (terminalOnly && plan.Result.Status == "complete") ||
				validateTrailSendUpdate(nextProgress, plan.Result, input.Waypoints, canConfirm) != nil {
				return fallback("invalid_plugin_response")
			}
			if uncertain {
				plan.Result.Status = "unknown"
				if plan.Result.Route.Status != "transferred" {
					plan.Result.Route.Status = "unknown"
				}
				for index := range plan.Result.WaypointResults {
					if plan.Result.WaypointResults[index].Status == "not_transferred" {
						plan.Result.WaypointResults[index].Status = "unknown"
					}
				}
				_ = ValidateTrailSendResult(plan.Result, input.Waypoints)
			}
			return *plan.Result
		}
		if plan.Progress != nil {
			progress = nextProgress
			pendingMutation = false
		}
		if step == TrailSendMaxSteps {
			return fallback("transfer_stopped")
		}
		if r.BeforeRequest != nil {
			if err := r.BeforeRequest(ctx); err != nil {
				return fallback("connection_changed")
			}
		}
		spec := *plan.NextRequest
		if spec.Expect.MaxBytes > TrailSendMaxResponseBytes {
			spec.Expect.MaxBytes = TrailSendMaxResponseBytes
		}
		mutating := !isReadOnlyTrailRequest(spec.Method)
		if mutating {
			// In particular, 307/308 can replay an already-sent upload.
			followRedirects := false
			spec.FollowRedirects = &followRedirects
		}
		response, err := r.Execute(ctx, spec)
		var notSent HostRequestNotSentError
		rejectedLocally := errors.As(err, &notSent)
		if mutating && !rejectedLocally {
			mutationPossible, pendingMutation = true, true
		}
		input.State = plan.State
		input.PreviousResponse, input.PreviousError = nil, nil
		if err != nil {
			terminalOnly = true
			execution := "unknown"
			if rejectedLocally {
				execution = "not_sent"
			} else if mutating {
				uncertain = true
			}
			input.PreviousError = &TrailSendStepError{Code: "provider_request_failed", Execution: execution}
			continue
		}
		if len(response.Body) > int(TrailSendMaxResponseBytes) {
			return fallback("transfer_limit_exceeded")
		}
		if response.Status < 200 || response.Status >= 300 {
			terminalOnly = true
			if mutating && (response.Status < 400 || response.Status >= 500 || response.Status == http.StatusRequestTimeout) {
				uncertain = true
			}
		}
		input.PreviousResponse = &TrailSendResponse{
			Status: response.Status, HeaderValues: trailSendResponseHeaders(response.HeaderValues),
			BodyBase64: base64.StdEncoding.EncodeToString(response.Body),
		}
	}
	return fallback("transfer_limit_exceeded")
}

func validateTrailSendUpdate(previous TrailSendResult, next *TrailSendResult, points []TrailSendWaypoint, canConfirm bool) error {
	if err := ValidateTrailSendResult(next, points); err != nil {
		return err
	}
	consistentStatus := func(confirmed bool, status string) bool {
		if confirmed {
			return status == "transferred"
		}
		return canConfirm || status != "transferred"
	}
	if !consistentStatus(previous.Route.Status == "transferred", next.Route.Status) {
		return fmt.Errorf("inconsistent route confirmation")
	}
	confirmed := make(map[string]bool, len(previous.WaypointResults))
	for _, point := range previous.WaypointResults {
		confirmed[point.ID] = point.Status == "transferred"
	}
	for _, point := range next.WaypointResults {
		if !consistentStatus(confirmed[point.ID], point.Status) {
			return fmt.Errorf("inconsistent waypoint confirmation")
		}
	}

	if previous.RemoteResource == nil && next.RemoteResource == nil {
		return nil
	}
	var destination TrailSendRemoteResource
	if previous.RemoteResource != nil {
		destination = *previous.RemoteResource
	}
	if next.RemoteResource != nil {
		// A later acknowledgement can omit the known destination but cannot
		// replace it, or add a new detail on the strength of a failed step.
		current := *next.RemoteResource
		if current.ID != "" {
			if current.ID != destination.ID && (destination.ID != "" || !canConfirm) {
				return fmt.Errorf("inconsistent destination ID")
			}
			destination.ID = current.ID
		}
		if current.URL != "" {
			if current.URL != destination.URL && (destination.URL != "" || !canConfirm) {
				return fmt.Errorf("inconsistent destination URL")
			}
			destination.URL = current.URL
		}
	}
	next.RemoteResource = &destination
	return nil
}

func isReadOnlyTrailRequest(method string) bool {
	switch method {
	case http.MethodGet, http.MethodHead, http.MethodOptions:
		return true
	default:
		return false
	}
}

func trailSendResponseHeaders(headers map[string][]string) map[string][]string {
	result := map[string][]string{}
	for _, key := range []string{"Content-Type", "ETag", "Retry-After"} {
		for name, values := range headers {
			if strings.EqualFold(name, key) {
				for _, value := range values {
					if len(value) <= 1024 && len(result[key]) < 4 {
						result[key] = append(result[key], value)
					}
				}
			}
		}
	}
	return result
}

var trailSendCode = regexp.MustCompile(`^[a-z][a-z0-9_]{0,63}$`)

// ValidateTrailSendResult derives counts from identities, never a provider's
// aggregate number. Missing identities remain unknown; duplicates are errors.
func ValidateTrailSendResult(result *TrailSendResult, points []TrailSendWaypoint) error {
	if result == nil {
		return fmt.Errorf("missing result")
	}
	validComponent := func(status string) bool {
		return status == "transferred" || status == "not_transferred" || status == "unknown"
	}
	if !validComponent(result.Route.Status) {
		return fmt.Errorf("invalid route status")
	}
	if result.Route.Reason != "" && !trailSendCode.MatchString(result.Route.Reason) {
		return fmt.Errorf("invalid reason")
	}
	if len(result.Warnings) > 32 {
		return fmt.Errorf("too many warnings")
	}
	for _, warning := range result.Warnings {
		if !trailSendCode.MatchString(warning) {
			return fmt.Errorf("invalid warning")
		}
	}
	if result.RemoteResource != nil {
		if len(result.RemoteResource.ID) > 256 || len(result.RemoteResource.URL) > 2048 {
			return fmt.Errorf("invalid resource")
		}
		if result.RemoteResource.URL != "" {
			parsed, err := url.Parse(result.RemoteResource.URL)
			if err != nil || (parsed.Scheme != "https" && parsed.Scheme != "http") || parsed.Host == "" || parsed.User != nil || parsed.RawQuery != "" || parsed.Fragment != "" {
				return fmt.Errorf("invalid resource URL")
			}
		}
	}
	wanted := map[string]bool{}
	for _, point := range points {
		wanted[point.ID] = true
	}
	seen := map[string]bool{}
	counts := TrailSendWaypointCounts{Requested: len(points)}
	for _, item := range result.WaypointResults {
		if !wanted[item.ID] || seen[item.ID] || !validComponent(item.Status) {
			return fmt.Errorf("invalid waypoint result")
		}
		if item.Reason != "" && !trailSendCode.MatchString(item.Reason) {
			return fmt.Errorf("invalid reason")
		}
		seen[item.ID] = true
		switch item.Status {
		case "transferred":
			counts.Transferred++
		case "not_transferred":
			counts.Skipped++
		case "unknown":
			counts.Unknown++
		}
	}
	for _, point := range points {
		if !seen[point.ID] {
			result.WaypointResults = append(result.WaypointResults, TrailSendWaypointResult{ID: point.ID, Status: "unknown"})
			counts.Unknown++
		}
	}
	result.WaypointCounts = counts
	switch result.Status {
	case "complete":
		if result.Route.Status != "transferred" || counts.Transferred != counts.Requested {
			return fmt.Errorf("unconfirmed success")
		}
	case "partial":
		if result.Route.Status != "transferred" {
			return fmt.Errorf("partial requires a confirmed route")
		}
	case "failed":
		if result.Route.Status != "not_transferred" || counts.Transferred != 0 || counts.Unknown != 0 {
			return fmt.Errorf("unconfirmed failure")
		}
	case "unknown":
	default:
		return fmt.Errorf("invalid result status")
	}
	return nil
}
