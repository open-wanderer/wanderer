package pluginsystem

import (
	"bytes"
	"context"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"strings"
	"testing"
	"time"

	extism "github.com/extism/go-sdk"
	"github.com/pocketbase/pocketbase/core"
)

func TestWorkerRPCFrameRoundTrip(t *testing.T) {
	msg, err := workerMessageWithData(workerMessageCallExport, workerCallExport{
		WASMPath:    "/tmp/plugin.wasm",
		Export:      "list_routes_v1",
		InputBase64: encodeWorkerBytes([]byte(`{"ok":true}`)),
	})
	if err != nil {
		t.Fatal(err)
	}

	var buf bytes.Buffer
	if err := writeWorkerMessage(&buf, 1024, msg); err != nil {
		t.Fatalf("write message: %v", err)
	}
	got, err := readWorkerMessage(&buf, 1024)
	if err != nil {
		t.Fatalf("read message: %v", err)
	}
	if got.Type != workerMessageCallExport {
		t.Fatalf("unexpected type: %q", got.Type)
	}
	payload, err := workerData[workerCallExport](got)
	if err != nil {
		t.Fatalf("decode payload: %v", err)
	}
	input, err := decodeWorkerBytes(payload.InputBase64)
	if err != nil {
		t.Fatalf("decode input: %v", err)
	}
	if string(input) != `{"ok":true}` {
		t.Fatalf("unexpected input: %s", input)
	}
}

func TestWorkerRPCRejectsOversizedFrameBeforePayloadRead(t *testing.T) {
	msg, err := workerMessageWithData(workerMessageError, workerError{Message: "too large"})
	if err != nil {
		t.Fatal(err)
	}
	var buf bytes.Buffer
	if err := writeWorkerMessage(&buf, 1024, msg); err != nil {
		t.Fatalf("write message: %v", err)
	}

	if _, err := readWorkerMessage(&buf, 4); err == nil {
		t.Fatal("expected oversized frame error")
	}
}

func TestPluginWorkerExitsOnStdinEOF(t *testing.T) {
	var stdout bytes.Buffer
	var stderr bytes.Buffer
	code := RunPluginWorker(context.Background(), bytes.NewReader(nil), &stdout, &stderr)
	if code != 0 {
		t.Fatalf("unexpected exit code %d, stderr %q", code, stderr.String())
	}
	if stdout.Len() != 0 {
		t.Fatalf("unexpected stdout: %q", stdout.String())
	}
}

func TestPluginWorkerTruncatedFrameReturnsError(t *testing.T) {
	var header [4]byte
	binary.BigEndian.PutUint32(header[:], 100)
	stdin := bytes.NewReader(append(header[:], []byte("partial")...))

	var stdout bytes.Buffer
	var stderr bytes.Buffer
	code := RunPluginWorker(context.Background(), stdin, &stdout, &stderr)
	if code == 0 {
		t.Fatal("expected non-zero exit code for truncated frame")
	}
	if stderr.Len() == 0 {
		t.Fatal("expected truncated frame error on stderr")
	}
}

func TestPluginWorkerUnexpectedMessageTypeFails(t *testing.T) {
	msg, err := workerMessageWithData(workerMessageHostHTTPResponse, workerHostHTTPResponse{})
	if err != nil {
		t.Fatal(err)
	}
	var stdin bytes.Buffer
	if err := writeWorkerMessage(&stdin, defaultWorkerRequestMaxBytes, msg); err != nil {
		t.Fatal(err)
	}

	var stdout bytes.Buffer
	var stderr bytes.Buffer
	code := RunPluginWorker(context.Background(), &stdin, &stdout, &stderr)
	if code == 0 {
		t.Fatal("expected non-zero exit code for unexpected message type")
	}
	reply, err := readWorkerMessage(&stdout, defaultWorkerResponseMaxBytes)
	if err != nil {
		t.Fatalf("read worker reply: %v", err)
	}
	if reply.Type != workerMessageError {
		t.Fatalf("expected error reply, got %q", reply.Type)
	}
}

func TestHandleCallExportRejectsWasmPathSwitch(t *testing.T) {
	worker := &pluginWorkerProcess{
		ctx:      context.Background(),
		instance: &extism.Plugin{},
		wasmPath: "/plugins/a.wasm",
	}
	msg, err := workerMessageWithData(workerMessageCallExport, workerCallExport{
		WASMPath:  "/plugins/b.wasm",
		Export:    "list_routes_v1",
		SessionID: "sess-1",
	})
	if err != nil {
		t.Fatal(err)
	}

	err = worker.handleCallExport(msg)
	if err == nil {
		t.Fatal("expected error when switching wasm path")
	}
	for _, want := range []string{"sess-1", "list_routes_v1", "/plugins/a.wasm", "/plugins/b.wasm"} {
		if !strings.Contains(err.Error(), want) {
			t.Fatalf("error %q missing %q", err.Error(), want)
		}
	}
}

func TestHandleCallExportRejectsInvalidInput(t *testing.T) {
	worker := &pluginWorkerProcess{
		ctx:      context.Background(),
		instance: &extism.Plugin{},
		wasmPath: "/plugins/a.wasm",
	}
	msg, err := workerMessageWithData(workerMessageCallExport, workerCallExport{
		WASMPath:    "/plugins/a.wasm",
		Export:      "list_routes_v1",
		InputBase64: "!!!not-base64!!!",
		SessionID:   "sess-2",
	})
	if err != nil {
		t.Fatal(err)
	}

	err = worker.handleCallExport(msg)
	if err == nil {
		t.Fatal("expected error for invalid input base64")
	}
	if !strings.Contains(err.Error(), "sess-2") || !strings.Contains(err.Error(), "decode call input") {
		t.Fatalf("unexpected error: %v", err)
	}
}

func TestWorkerHostLogFrameRoundTrip(t *testing.T) {
	msg, err := workerMessageWithData(workerMessageHostLog, workerHostLog{
		Level:     "info",
		Message:   "detail fetch took 1s",
		SessionID: "sess-log",
	})
	if err != nil {
		t.Fatal(err)
	}

	var buf bytes.Buffer
	if err := writeWorkerMessage(&buf, 1024, msg); err != nil {
		t.Fatalf("write message: %v", err)
	}
	got, err := readWorkerMessage(&buf, 1024)
	if err != nil {
		t.Fatalf("read worker message: %v", err)
	}
	if got.Type != workerMessageHostLog {
		t.Fatalf("expected host_log, got %q", got.Type)
	}
	payload, err := workerData[workerHostLog](got)
	if err != nil {
		t.Fatalf("decode host log: %v", err)
	}
	if payload.Level != "info" || payload.Message != "detail fetch took 1s" || payload.SessionID != "sess-log" {
		t.Fatalf("unexpected host log payload: %#v", payload)
	}
}

func TestPluginErrorForCode(t *testing.T) {
	t.Run("falls back when raw error is empty", func(t *testing.T) {
		got := pluginErrorForCode("list_routes_v1", 7, "")
		if got.Code != "plugin_error" || !strings.Contains(got.Message, "code 7") {
			t.Fatalf("unexpected fallback error: %#v", got)
		}
	})
	t.Run("falls back when raw error is malformed", func(t *testing.T) {
		got := pluginErrorForCode("list_routes_v1", 1, "{not json")
		if got.Code != "plugin_error" {
			t.Fatalf("expected fallback for malformed json, got %#v", got)
		}
	})
	t.Run("falls back when code is empty", func(t *testing.T) {
		got := pluginErrorForCode("list_routes_v1", 1, `{"message":"boom"}`)
		if got.Code != "plugin_error" {
			t.Fatalf("expected fallback for missing code, got %#v", got)
		}
	})
	t.Run("passes through structured error", func(t *testing.T) {
		got := pluginErrorForCode("list_routes_v1", 1, `{"code":"rate_limited","message":"slow down"}`)
		if got.Code != "rate_limited" || got.Message != "slow down" {
			t.Fatalf("expected structured error, got %#v", got)
		}
	})
}

func TestExecuteHostHTTPRequestRejectsInvalidPayload(t *testing.T) {
	response := executeHostHTTPRequest(context.Background(), Manifest{}, RequestPolicyContext{}, []byte("not json"))
	if response.Error == nil || response.Error.Code != "invalid_request" {
		t.Fatalf("expected invalid_request error, got %#v", response)
	}
}

func TestPluginWorkerHostRPCFatalSetsClearError(t *testing.T) {
	worker := &pluginWorkerProcess{}
	stack := []uint64{123}

	worker.failHostRPC(stack, errors.New("host RPC read failed"))

	if stack[0] != 0 {
		t.Fatalf("expected null response pointer, got %d", stack[0])
	}
	if worker.fatalErr == nil || worker.fatalErr.Error() != "host RPC read failed" {
		t.Fatalf("unexpected fatal error: %v", worker.fatalErr)
	}
}

func TestRuntimeSessionFatalErrorIsDetectableThroughWrapping(t *testing.T) {
	err := fmt.Errorf("outer: %w", RuntimeSessionFatalError{Err: errors.New("worker died")})
	if !IsRuntimeSessionFatalError(err) {
		t.Fatal("expected fatal session error")
	}
	if IsRuntimeSessionFatalError(errors.New("plugin error")) {
		t.Fatal("unexpected fatal session error")
	}
}

func TestEffectiveMaxHostRequestsUsesDefaultAndAbsoluteCeiling(t *testing.T) {
	if got := EffectiveMaxHostRequests(RuntimeCallOptions{}); got != DefaultMaxHostRequestsPerCall {
		t.Fatalf("default limit = %d, want %d", got, DefaultMaxHostRequestsPerCall)
	}
	if got := EffectiveMaxHostRequests(RuntimeCallOptions{MaxHostRequests: AbsoluteMaxHostRequestsPerCall + 1}); got != AbsoluteMaxHostRequestsPerCall {
		t.Fatalf("clamped limit = %d, want %d", got, AbsoluteMaxHostRequestsPerCall)
	}
}

func TestHostRequestBudgetConstantsMatchDocumentedContract(t *testing.T) {
	for name, budget := range map[string]struct{ got, want int }{
		"session refresh": {SessionRefreshMaxHostRequestsPerCall, 4},
		"list":            {ListMaxHostRequestsPerCall, 8},
		"trail send":      {TrailSendMaxHostRequestsPerCall, 8},
		"detail":          {DetailMaxHostRequestsPerCall, 32},
		"default":         {DefaultMaxHostRequestsPerCall, 64},
		"absolute":        {AbsoluteMaxHostRequestsPerCall, 512},
	} {
		if budget.got != budget.want {
			t.Errorf("%s budget = %d, want %d", name, budget.got, budget.want)
		}
	}
}

func TestWorkerCallFailsWhenPluginSwallowsHostRequestBudgetError(t *testing.T) {
	t.Run("normal", func(t *testing.T) { testHostRequestBudgetError(t, false) })
	t.Run("pure_planner", func(t *testing.T) { testHostRequestBudgetError(t, true) })
}

func testHostRequestBudgetError(t *testing.T, blockHTTP bool) {
	t.Helper()
	var workerOutput bytes.Buffer
	writeWorkerHostRequestForTest(t, &workerOutput)
	writeWorkerHostRequestForTest(t, &workerOutput)
	result, err := workerMessageWithData(workerMessageCallResult, workerCallResult{OutputBase64: encodeWorkerBytes([]byte(`{"partial":true}`))})
	if err != nil {
		t.Fatal(err)
	}
	if err := writeWorkerMessage(&workerOutput, defaultWorkerResponseMaxBytes, result); err != nil {
		t.Fatal(err)
	}

	var workerInput bytes.Buffer
	session := &workerRuntimeSession{
		plugin:           LocalPlugin{Manifest: Manifest{ID: "test.trails"}},
		stdin:            nopWriteCloser{Writer: &workerInput},
		stdout:           io.NopCloser(&workerOutput),
		requestMaxBytes:  defaultWorkerRequestMaxBytes,
		responseMaxBytes: defaultWorkerResponseMaxBytes,
	}
	outcome := session.call(context.Background(), "fixture_export", nil, RuntimeCallOptions{MaxHostRequests: 1, BlockHostHTTP: blockHTTP})
	var budgetErr HostRequestBudgetError
	if !errors.As(outcome.err, &budgetErr) || budgetErr.Limit != 1 {
		t.Fatalf("error = %v, want HostRequestBudgetError with limit 1", outcome.err)
	}
}

func TestWorkerCallAcceptsConfiguredRequestCount(t *testing.T) {
	const requestCount = 200
	var workerOutput bytes.Buffer
	for range requestCount {
		writeWorkerHostRequestForTest(t, &workerOutput)
	}
	result, err := workerMessageWithData(workerMessageCallResult, workerCallResult{OutputBase64: encodeWorkerBytes([]byte(`{"items":[]}`))})
	if err != nil {
		t.Fatal(err)
	}
	if err := writeWorkerMessage(&workerOutput, defaultWorkerResponseMaxBytes, result); err != nil {
		t.Fatal(err)
	}

	var workerInput bytes.Buffer
	session := &workerRuntimeSession{
		plugin:           LocalPlugin{Manifest: Manifest{ID: "test.trails"}},
		stdin:            nopWriteCloser{Writer: &workerInput},
		stdout:           io.NopCloser(&workerOutput),
		requestMaxBytes:  defaultWorkerRequestMaxBytes,
		responseMaxBytes: defaultWorkerResponseMaxBytes,
	}
	outcome := session.call(context.Background(), "list_routes_v1", nil, RuntimeCallOptions{MaxHostRequests: requestCount + 8})
	if outcome.err != nil {
		t.Fatalf("maximum import request count exceeded its budget: %v", outcome.err)
	}
}

func TestWorkerHostRequestCounterResetsBetweenSessionCalls(t *testing.T) {
	var workerOutput bytes.Buffer
	for range 2 {
		writeWorkerHostRequestForTest(t, &workerOutput)
		result, err := workerMessageWithData(workerMessageCallResult, workerCallResult{OutputBase64: encodeWorkerBytes([]byte(`{}`))})
		if err != nil {
			t.Fatal(err)
		}
		if err := writeWorkerMessage(&workerOutput, defaultWorkerResponseMaxBytes, result); err != nil {
			t.Fatal(err)
		}
	}

	var workerInput bytes.Buffer
	session := &workerRuntimeSession{
		plugin:           LocalPlugin{Manifest: Manifest{ID: "test.session"}},
		stdin:            nopWriteCloser{Writer: &workerInput},
		stdout:           io.NopCloser(&workerOutput),
		requestMaxBytes:  defaultWorkerRequestMaxBytes,
		responseMaxBytes: defaultWorkerResponseMaxBytes,
	}
	for _, export := range []string{"list_v1", "detail_v1"} {
		outcome := session.call(context.Background(), export, nil, RuntimeCallOptions{MaxHostRequests: 1})
		if outcome.err != nil {
			t.Fatalf("%s inherited the previous call's request count: %v", export, outcome.err)
		}
	}
}

func writeWorkerHostRequestForTest(t *testing.T, output *bytes.Buffer) {
	t.Helper()
	message, err := workerMessageWithData(workerMessageHostHTTPRequest, workerHostHTTPRequest{
		RequestBase64: encodeWorkerBytes([]byte(`{}`)),
	})
	if err != nil {
		t.Fatal(err)
	}
	if err := writeWorkerMessage(output, defaultWorkerResponseMaxBytes, message); err != nil {
		t.Fatal(err)
	}
}

type nopWriteCloser struct {
	io.Writer
}

func (nopWriteCloser) Close() error { return nil }

func TestChildEnvWithoutStripsKeys(t *testing.T) {
	t.Setenv("EXTISM_ENABLE_WASI_OUTPUT", "1")
	t.Setenv("WANDERER_TEST_KEEP", "yes")

	env := childEnvWithout("EXTISM_ENABLE_WASI_OUTPUT")
	for _, entry := range env {
		if entry == "EXTISM_ENABLE_WASI_OUTPUT=1" {
			t.Fatalf("unexpected stripped env entry in %#v", env)
		}
	}
	if os.Getenv("EXTISM_ENABLE_WASI_OUTPUT") != "1" {
		t.Fatal("childEnvWithout should not mutate the current process env")
	}
}

func TestInjectHostRequestAuthUsesExistingSessionForRefresh(t *testing.T) {
	spec := HostRequestSpec{Auth: "session"}
	session := &fakeRuntimeSession{
		output: []byte(`{"token":"session-token"}`),
	}
	err := InjectHostRequestAuth(context.Background(), AuthInjectionInput{
		Session: session,
		Plugin: LocalPlugin{Manifest: Manifest{
			Auth: AuthManifest{Contexts: map[string]AuthContext{
				"session": {
					Type:         AuthTypeSession,
					SecretFields: []string{"email", "password"},
					Refresh:      &AuthRefresh{Mode: AuthRefreshModePlugin, Function: "refresh_session_v1"},
				},
			}},
			Permissions: PermissionManifest{Auth: []string{"session"}},
		}},
		Instance: testPluginInstance("inst1", "plugin.test"),
		Auth:     map[string]any{"email": "user@example.com", "password": "secret"},
		Spec:     &spec,
	})
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if session.export != "refresh_session_v1" {
		t.Fatalf("unexpected export: %q", session.export)
	}
	if session.options.MaxHostRequests != 4 {
		t.Fatalf("refresh budget = %d, want 4", session.options.MaxHostRequests)
	}
	if got := spec.Headers[AuthHeaderAuthorization]; got != AuthSchemeBearer+" session-token" {
		t.Fatalf("unexpected auth header: %q", got)
	}

	var input map[string]any
	if err := json.Unmarshal(session.input, &input); err != nil {
		t.Fatalf("invalid refresh input: %v", err)
	}
	auth, ok := input["auth"].(map[string]any)
	if !ok {
		t.Fatalf("missing refresh auth: %#v", input)
	}
	if _, ok := auth["accessToken"]; ok {
		t.Fatalf("refresh auth leaked access token: %#v", auth)
	}
}

type fakeRuntimeSession struct {
	export  string
	input   []byte
	output  []byte
	err     error
	options RuntimeCallOptions
}

func (s *fakeRuntimeSession) Call(_ context.Context, export string, input []byte, options RuntimeCallOptions) ([]byte, error) {
	s.export = export
	s.input = append([]byte(nil), input...)
	s.options = options
	if s.err != nil {
		return nil, s.err
	}
	return s.output, nil
}

func (s *fakeRuntimeSession) Close(context.Context) error {
	return nil
}

func TestInjectHostRequestAuthDoesNotRequireRuntimeWhenSessionProvided(t *testing.T) {
	spec := HostRequestSpec{Auth: "session"}
	session := &fakeRuntimeSession{err: errors.New("session failed")}
	err := InjectHostRequestAuth(context.Background(), AuthInjectionInput{
		Session: session,
		Plugin: LocalPlugin{Manifest: Manifest{
			Auth: AuthManifest{Contexts: map[string]AuthContext{
				"session": {
					Type:         AuthTypeSession,
					SecretFields: []string{"email"},
					Refresh:      &AuthRefresh{Mode: AuthRefreshModePlugin, Function: "refresh_session_v1"},
				},
			}},
			Permissions: PermissionManifest{Auth: []string{"session"}},
		}},
		Instance: testPluginInstance("inst1", "plugin.test"),
		Auth:     map[string]any{"email": "user@example.com"},
		Spec:     &spec,
	})
	if err == nil || err.Error() != "session failed" {
		t.Fatalf("unexpected error: %v", err)
	}
}

func testPluginInstance(id string, pluginID string) *core.Record {
	collection := core.NewBaseCollection("plugin_instances")
	collection.Fields.Add(&core.TextField{Name: "plugin_id"})
	record := core.NewRecord(collection)
	record.Id = id
	record.Set("plugin_id", pluginID)
	return record
}

// panickingWriteCloser panics on its first write only, so a second write shows
// the session was used again.
type panickingWriteCloser struct{ writes int }

func (w *panickingWriteCloser) Write(p []byte) (int, error) {
	w.writes++
	if w.writes == 1 {
		panic("write failed")
	}
	return len(p), nil
}
func (*panickingWriteCloser) Close() error { return nil }

func TestWorkerCallPanicEndsTheSession(t *testing.T) {
	stdin := &panickingWriteCloser{}
	session := &workerRuntimeSession{
		stdin:           stdin,
		stdout:          io.NopCloser(strings.NewReader("")),
		requestMaxBytes: defaultWorkerRequestMaxBytes,
		exportTimeout:   time.Minute,
	}
	_, err := session.Call(context.Background(), "list_routes_v1", []byte("{}"), RuntimeCallOptions{})
	if !IsRuntimeSessionFatalError(err) {
		t.Fatalf("panic in the worker call: %v", err)
	}
	_, err = session.Call(context.Background(), "list_routes_v1", []byte("{}"), RuntimeCallOptions{})
	if !IsRuntimeSessionFatalError(err) || !strings.Contains(err.Error(), "worker session is invalid") || stdin.writes != 1 {
		t.Fatalf("session still used after a panic: writes=%d, err=%v", stdin.writes, err)
	}
}
