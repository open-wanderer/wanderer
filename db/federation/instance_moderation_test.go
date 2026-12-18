package federation

import (
	"crypto/rsa"
	"crypto/x509"
	"encoding/pem"
	"net/http"
	"strings"
	"testing"

	"pocketbase/util"

	pub "github.com/go-ap/activitypub"
	"github.com/pocketbase/pocketbase/core"
)

func TestInstanceInboxRefusesModerationActivities(t *testing.T) {
	t.Setenv("ORIGIN", "https://trails.example.com")
	t.Setenv("POCKETBASE_ENCRYPTION_KEY", "0123456789abcdef0123456789abcdef")
	t.Setenv("POCKETBASE_PROXY_SECRET", "s3cret")

	const (
		localInstanceIRI = "https://trails.example.com/api/v1/activitypub/instance"
		localUserIRI     = "https://trails.example.com/api/v1/activitypub/user/alice"
		peerInstanceIRI  = "https://peer.example.com/api/v1/activitypub/instance"
		peerUserIRI      = "https://peer.example.com/api/v1/activitypub/user/bob"
		strangerIRI      = "https://stranger.example.com/api/v1/activitypub/user/eve"
	)

	type fixture struct {
		app       core.App
		logs      func() string
		localInst *core.Record
		peerInst  *core.Record
		keys      map[string]*rsa.PrivateKey
		reports   int
		restore   func()
	}

	setup := func(t *testing.T) *fixture {
		t.Helper()
		base := newInboxTestApp(t)
		blocks := core.NewBaseCollection("blocks")
		blocks.Fields.Add(&core.TextField{Name: "blocker"}, &core.TextField{Name: "blocked"}, &core.TextField{Name: "activity_iri"})
		if err := base.Save(blocks); err != nil {
			t.Fatal(err)
		}
		app, buf := captureLogs(base)
		f := &fixture{app: app, logs: buf.String, keys: map[string]*rsa.PrivateKey{}}
		f.localInst = createTestActor(t, app, localInstanceIRI, "instance", true)
		createTestActor(t, app, localUserIRI, "person", true)
		f.peerInst = createTestActor(t, app, peerInstanceIRI, "instance", false)
		peerUser := createTestActor(t, app, peerUserIRI, "person", false)
		stranger := createTestActor(t, app, strangerIRI, "person", false)
		for _, r := range []*core.Record{f.peerInst, peerUser, stranger} {
			priv, pubKey, err := util.GenerateRSAKeyPair()
			if err != nil {
				t.Fatal(err)
			}
			der, err := x509.MarshalPKIXPublicKey(pubKey)
			if err != nil {
				t.Fatal(err)
			}
			r.Set("domain", mustURLHost(t, r.GetString("iri")))
			r.Set("public_key", string(pem.EncodeToMemory(&pem.Block{Type: "PUBLIC KEY", Bytes: der})))
			if err := app.Save(r); err != nil {
				t.Fatal(err)
			}
			f.keys[r.GetString("iri")] = priv
		}
		follows, err := app.FindCollectionByNameOrId("follows")
		if err != nil {
			t.Fatal(err)
		}
		follow := core.NewRecord(follows)
		follow.Set("follower", f.peerInst.Id)
		follow.Set("followee", f.localInst.Id)
		follow.Set("status", "accepted")
		if err := app.Save(follow); err != nil {
			t.Fatal(err)
		}
		f.restore = SetFlagSink(func(core.App, FlagReport) error {
			f.reports++
			return nil
		})
		t.Cleanup(f.restore)
		return f
	}

	post := func(t *testing.T, f *fixture, signerIRI string, activity *pub.Activity) error {
		t.Helper()
		e := newSignedInstanceInboxEvent(t, f.app, f.keys[signerIRI], signerIRI+"#main-key", marshalActivity(t, activity))
		return testInstanceInboxHandler(e)
	}
	blockRows := func(t *testing.T, f *fixture) int {
		t.Helper()
		count, err := f.app.CountRecords("blocks")
		if err != nil {
			t.Fatal(err)
		}
		return int(count)
	}

	refused := []struct {
		name     string
		signer   string
		activity func() *pub.Activity
	}{
		{"a Block", peerUserIRI, func() *pub.Activity {
			block := pub.BlockNew(pub.IRI(peerUserIRI+"#blocks/1"), pub.IRI(localUserIRI))
			block.Actor = pub.IRI(peerUserIRI)
			return block
		}},
		{"a Block from a server that is not a peer", strangerIRI, func() *pub.Activity {
			block := pub.BlockNew(pub.IRI(strangerIRI+"#blocks/1"), pub.IRI(localUserIRI))
			block.Actor = pub.IRI(strangerIRI)
			return block
		}},
		{"a Flag", peerInstanceIRI, func() *pub.Activity {
			flag := pub.ActivityNew(pub.IRI(peerInstanceIRI+"#flags/1"), pub.FlagType, pub.IRI(localUserIRI))
			flag.Actor = pub.IRI(peerInstanceIRI)
			flag.Content = pub.DefaultNaturalLanguageValue("secret comment")
			return flag
		}},
		{"an Undo of a Block", peerUserIRI, func() *pub.Activity {
			block := pub.BlockNew(pub.IRI(peerUserIRI+"#blocks/1"), pub.IRI(localUserIRI))
			block.Actor = pub.IRI(peerUserIRI)
			undo := pub.UndoNew(pub.IRI(peerUserIRI+"#blocks/1/undo"), block)
			undo.Actor = pub.IRI(peerUserIRI)
			return undo
		}},
	}
	for _, tc := range refused {
		t.Run(tc.name+" is refused without a trace", func(t *testing.T) {
			f := setup(t)
			err := post(t, f, tc.signer, tc.activity())
			assertInstanceInboxStatus(t, err, http.StatusBadRequest)
			if got := err.Error(); !strings.Contains(got, "Unsupported activity type") {
				t.Fatalf("answered %q, want Unsupported activity type", got)
			}
			if f.reports != 0 {
				t.Fatalf("%d reports stored", f.reports)
			}
			if rows := blockRows(t, f); rows != 0 {
				t.Fatalf("%d block rows stored", rows)
			}
			if logs := f.logs(); logs != "" {
				t.Fatalf("a log line was written: %s", logs)
			}
		})
	}

	t.Run("an Undo of a Follow from a peer is handled", func(t *testing.T) {
		f := setup(t)
		follow := pub.FollowNew(pub.IRI(peerInstanceIRI+"/activity/f1"), pub.IRI(localInstanceIRI))
		follow.Actor = pub.IRI(peerInstanceIRI)
		undo := pub.UndoNew(pub.IRI(peerInstanceIRI+"/activity/f1/undo"), follow)
		undo.Actor = pub.IRI(peerInstanceIRI)
		assertInstanceInboxStatus(t, post(t, f, peerInstanceIRI, undo), http.StatusOK)

		rows, err := f.app.FindRecordsByFilter("follows", "follower={:a} && followee={:b}", "", 10, 0,
			map[string]any{"a": f.peerInst.Id, "b": f.localInst.Id})
		if err != nil || len(rows) != 0 {
			t.Fatalf("%d follows remain after the Undo (%v)", len(rows), err)
		}
	})
}
