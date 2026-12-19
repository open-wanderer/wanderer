package routes

import (
	"bytes"
	"crypto/rand"
	"crypto/rsa"
	"crypto/x509"
	"encoding/pem"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"pocketbase/util"

	"github.com/go-fed/httpsig"
	"github.com/pocketbase/pocketbase/core"
	pbtests "github.com/pocketbase/pocketbase/tests"
	"github.com/pocketbase/pocketbase/tools/router"
)

const (
	moderationSenderIRI = "https://remote.example/api/v1/activitypub/user/alice"
	moderationInboxPath = "/api/v1/activitypub/user/bob/inbox"
	moderationLocalIRI  = "https://local.example/api/v1/activitypub/user/bob"
)

// postToUserInbox delivers a body signed by the remote sender to the inbox of
// the local recipient and returns the status it is answered with and what the
// app logged.
func postToUserInbox(t *testing.T, body string) (int, string) {
	t.Helper()
	t.Setenv("ORIGIN", "https://local.example")
	t.Setenv("POCKETBASE_PROXY_SECRET", "inbox-test-secret")
	base, err := pbtests.NewTestApp(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(base.Cleanup)
	drainTestAppStartupLogs(t, base)
	actors := core.NewBaseCollection("activitypub_actors")
	actors.Fields.Add(&core.TextField{Name: "iri"}, &core.TextField{Name: "inbox"}, &core.TextField{Name: "domain"}, &core.TextField{Name: "public_key"}, &core.BoolField{Name: "is_local"}, &core.TextField{Name: "user"}, &core.TextField{Name: "username"}, &core.TextField{Name: "preferred_username"}, &core.DateField{Name: "suspended_at"}, &core.BoolField{Name: "origin_suspended"})
	if err := base.Save(actors); err != nil {
		t.Fatal(err)
	}
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	der, err := x509.MarshalPKIXPublicKey(&key.PublicKey)
	if err != nil {
		t.Fatal(err)
	}
	remote := core.NewRecord(actors)
	remote.Set("iri", moderationSenderIRI)
	remote.Set("domain", "remote.example")
	remote.Set("public_key", string(pem.EncodeToMemory(&pem.Block{Type: "PUBLIC KEY", Bytes: der})))
	if err := base.Save(remote); err != nil {
		t.Fatal(err)
	}
	recipient := core.NewRecord(actors)
	recipient.Set("iri", moderationLocalIRI)
	recipient.Set("inbox", "https://local.example"+moderationInboxPath)
	recipient.Set("is_local", true)
	recipient.Set("preferred_username", "bob")
	if err := base.Save(recipient); err != nil {
		t.Fatal(err)
	}

	var logs bytes.Buffer
	app := activityProcessingLoggerApp{App: base, logger: slog.New(slog.NewJSONHandler(&logs, nil))}
	req := httptest.NewRequest(http.MethodPost, "https://local.example"+moderationInboxPath, strings.NewReader(body))
	req.Header.Set("X-Internal-Secret", "inbox-test-secret")
	req.Header.Set("X-Forwarded-Path", moderationInboxPath)
	req.Header.Set("Date", time.Now().UTC().Format(http.TimeFormat))
	signer, _, err := httpsig.NewSigner([]httpsig.Algorithm{httpsig.RSA_SHA256}, httpsig.DigestSha256, []string{"(request-target)", "date", "digest"}, httpsig.Signature, 60)
	if err != nil {
		t.Fatal(err)
	}
	if err := signer.SignRequest(key, moderationSenderIRI+"#main-key", req, []byte(body)); err != nil {
		t.Fatal(err)
	}
	response := httptest.NewRecorder()
	event := &core.RequestEvent{App: app}
	event.Request = req
	event.Response = response
	if err := ActivitypubActivityProcess(event); err != nil {
		var apiErr *router.ApiError
		if errors.As(err, &apiErr) {
			return apiErr.Status, logs.String()
		}
		t.Fatalf("processing failed before the acknowledgement: %v", err)
	}
	return response.Code, logs.String()
}

func TestInboxModerationActivityNotLogged(t *testing.T) {
	const context = `"@context":"https://www.w3.org/ns/activitystreams"`

	cases := []struct {
		name string
		body string
	}{
		{"a Block that is refused", fmt.Sprintf(`{%s,"type":"Block","id":"https://remote.example/blocks/1","actor":%q,"object":"https://local.example/api/v1/activitypub/user/somebody-else"}`, context, moderationSenderIRI)},
		{"a Flag that is dropped", fmt.Sprintf(`{%s,"type":"Flag","id":"https://remote.example/flags/1","actor":%q,"object":[%q],"content":"secret comment"}`, context, moderationSenderIRI, moderationLocalIRI)},
		{"an Undo of a Block that names no block", fmt.Sprintf(`{%s,"type":"Undo","id":"https://remote.example/blocks/1/undo","actor":%q,"object":{"type":"Block","id":"https://remote.example/blocks/1","actor":%q,"object":"https://local.example/api/v1/activitypub/user/nobody"}}`, context, moderationSenderIRI, moderationSenderIRI)},
		{"an Undo that names its object by address", fmt.Sprintf(`{%s,"type":"Undo","id":"https://remote.example/blocks/1/undo","actor":%q,"object":"https://remote.example/blocks/1"}`, context, moderationSenderIRI)},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			status, logs := postToUserInbox(t, tc.body)
			if status != http.StatusOK {
				t.Fatalf("answered %d", status)
			}
			if logs != "" {
				t.Fatalf("a log line was written: %s", logs)
			}
		})
	}

	t.Run("a failing Follow still logs its warning", func(t *testing.T) {
		body := fmt.Sprintf(`{%s,"type":"Follow","id":"https://remote.example/follows/1","actor":%q,"object":"https://local.example/api/v1/activitypub/user/nobody"}`, context, moderationSenderIRI)
		_, logs := postToUserInbox(t, body)
		if !strings.Contains(logs, "ActivityPub activity could not be processed") {
			t.Fatalf("the failing Follow stayed silent: %q", logs)
		}
	})
}

func TestInboxAnswersBusyBlockWith429(t *testing.T) {
	t.Cleanup(util.ReplaceInboxRateLimitersForTesting())
	for range 100 {
		if err := util.BlockRateLimiter.CheckRateLimit("remote.example", "remote.example"); err != nil {
			t.Fatal(err)
		}
	}
	body := fmt.Sprintf(`{"@context":"https://www.w3.org/ns/activitystreams","type":"Block","id":"https://remote.example/blocks/101","actor":%q,"object":%q}`, moderationSenderIRI, moderationLocalIRI)
	status, logs := postToUserInbox(t, body)
	if status != http.StatusTooManyRequests {
		t.Fatalf("answered %d, want 429 so the sender delivers the Block again", status)
	}
	if logs != "" {
		t.Fatalf("a log line was written: %s", logs)
	}
}
