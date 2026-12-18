package federation

import (
	"errors"
	"io"
	"net/http"
	"slices"
	"strings"
	"sync"
	"testing"

	pub "github.com/go-ap/activitypub"
)

func TestPostActivityQuietly(t *testing.T) {
	app, actor, _ := deliverySigningActor(t)
	logged, lines := captureLogs(app)

	answer := func(status int, req *http.Request) (*http.Response, error) {
		return &http.Response{StatusCode: status, Header: http.Header{}, Body: io.NopCloser(strings.NewReader("secret body")), Request: req}, nil
	}
	client := *httpClient.Load()
	client.Transport = deliveryPolicyTransport(func(req *http.Request) (*http.Response, error) {
		switch req.URL.Host {
		case "accepts.example":
			return answer(http.StatusAccepted, req)
		case "fails.example":
			return answer(http.StatusInternalServerError, req)
		}
		return nil, errors.New("connection refused")
	})
	t.Cleanup(SetDeliveryClientForTesting(&client))

	inboxes := []string{
		"https://accepts.example/inbox",
		"https://fails.example/inbox",
		"https://unreachable.example/inbox",
		"ftp://bad.example/inbox",
	}
	activity := pub.ActivityNew(pub.IRI("https://local.example/activity"), pub.FlagType, pub.IRI("https://remote.example/trail"))

	var mu sync.Mutex
	var delivered []string
	err := PostActivityQuietly(logged, actor, activity, inboxes, func(inbox string) {
		mu.Lock()
		defer mu.Unlock()
		delivered = append(delivered, inbox)
	})
	if err != nil {
		t.Fatal(err)
	}
	waitPolicyDelivery(t)

	if got := lines.String(); got != "" {
		t.Fatalf("a quiet send logged:\n%s", got)
	}
	if !slices.Equal(delivered, []string{"https://accepts.example/inbox"}) {
		t.Fatalf("delivered = %v, want only the inbox that answered 202", delivered)
	}

	if err := PostActivity(logged, actor, activity, []string{"https://accepts.example/inbox"}); err != nil {
		t.Fatal(err)
	}
	waitPolicyDelivery(t)
	if got := strings.Count(lines.String(), "Sent"); got != 1 {
		t.Fatalf("a normal send logged %d lines containing Sent, want 1:\n%s", got, lines.String())
	}
}

func TestPostActivityQuietlyAcceptsNoCallback(t *testing.T) {
	app, actor, _ := deliverySigningActor(t)
	client := *httpClient.Load()
	client.Transport = deliveryPolicyTransport(func(req *http.Request) (*http.Response, error) {
		return &http.Response{StatusCode: http.StatusOK, Header: http.Header{}, Body: io.NopCloser(strings.NewReader("")), Request: req}, nil
	})
	t.Cleanup(SetDeliveryClientForTesting(&client))
	activity := pub.ActivityNew(pub.IRI("https://local.example/activity"), pub.FlagType, pub.IRI("https://remote.example/trail"))
	if err := PostActivityQuietly(app, actor, activity, []string{"https://accepts.example/inbox"}, nil); err != nil {
		t.Fatal(err)
	}
	waitPolicyDelivery(t)
}
