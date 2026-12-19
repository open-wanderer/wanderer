package federation

import (
	"slices"
	"strconv"
	"strings"
	"testing"
	"unicode/utf8"

	"pocketbase/util"

	pub "github.com/go-ap/activitypub"
	"github.com/pocketbase/pocketbase/core"
)

type flagFixture struct {
	app      core.App
	logs     func() string
	received []FlagReport
}

// newFlagFixture installs a sink that records what it receives. The limiters are
// fresh ones, so tests do not count against each other.
func newFlagFixture(t *testing.T) *flagFixture {
	t.Helper()
	app, logs := captureLogs(nil)
	f := &flagFixture{app: app, logs: logs.String}
	t.Cleanup(SetFlagSink(func(_ core.App, report FlagReport) error {
		f.received = append(f.received, report)
		return nil
	}))
	t.Cleanup(util.ReplaceInboxRateLimitersForTesting())
	return f
}

func flagActor(iri, actorType string, local bool) *core.Record {
	collection := core.NewBaseCollection("activitypub_actors")
	collection.Fields.Add(
		&core.TextField{Name: "iri"},
		&core.TextField{Name: "actor_type"},
		&core.BoolField{Name: "is_local"},
	)
	record := core.NewRecord(collection)
	record.Set("iri", iri)
	record.Set("actor_type", actorType)
	record.Set("is_local", local)
	return record
}

func decodeFlag(t *testing.T, body string) pub.Activity {
	t.Helper()
	activity, err := UnmarshalInboxActivity([]byte(body))
	if err != nil {
		t.Fatal(err)
	}
	return activity
}

func flagJSON(actor, object, content string) string {
	body := `{"type":"Flag","actor":"` + actor + `","object":` + object
	if content != "" {
		body += `,"content":` + strconv.Quote(content)
	}
	return body + `}`
}

func TestFlagParsing(t *testing.T) {
	const (
		bob  = "https://b.example/users/bob"
		note = "https://b.example/statuses/1"
	)
	recipient := flagActor("https://local.example/users/carol", "person", true)
	instance := flagActor("https://b.example/actor", "instance", false)

	t.Run("Mastodon", func(t *testing.T) {
		f := newFlagFixture(t)
		body := `{"id":"https://b.example/actor#reports/1","type":"Flag","actor":"https://b.example/actor","content":"Spam\r\nagain  ","object":["` + bob + `","` + note + `"]}`
		if err := ProcessFlagActivity(f.app, instance, recipient, decodeFlag(t, body)); err != nil {
			t.Fatal(err)
		}
		if len(f.received) != 1 {
			t.Fatalf("%d reports reached the sink", len(f.received))
		}
		got := f.received[0]
		if !slices.Equal(got.Objects, []string{bob, note}) || got.Comment != "Spam\nagain" || got.URI != "https://b.example/actor#reports/1" || got.Signer != instance {
			t.Fatalf("got %+v", got)
		}
	})

	t.Run("GoToSocial", func(t *testing.T) {
		f := newFlagFixture(t)
		if err := ProcessFlagActivity(f.app, instance, recipient, decodeFlag(t, flagJSON("https://b.example/actor", `"`+note+`"`, ""))); err != nil {
			t.Fatal(err)
		}
		if len(f.received) != 1 || !slices.Equal(f.received[0].Objects, []string{note}) || f.received[0].Comment != "" {
			t.Fatalf("got %+v", f.received)
		}
	})

	t.Run("Pleroma", func(t *testing.T) {
		f := newFlagFixture(t)
		person := flagActor("https://b.example/users/p", "person", false)
		body := flagJSON("https://b.example/users/p", `["`+bob+`",{"type":"Note","id":"`+note+`","content":"embedded"},{"type":"Note","content":"no id"}]`, "")
		if err := ProcessFlagActivity(f.app, person, recipient, decodeFlag(t, body)); err != nil {
			t.Fatal(err)
		}
		if len(f.received) != 1 || !slices.Equal(f.received[0].Objects, []string{bob, note}) || f.received[0].Signer != person {
			t.Fatalf("got %+v", f.received)
		}
	})

	t.Run("Misskey", func(t *testing.T) {
		f := newFlagFixture(t)
		content := "Note: " + note + "\n-----\nThis is abuse"
		if err := ProcessFlagActivity(f.app, instance, recipient, decodeFlag(t, flagJSON("https://b.example/actor", `"`+bob+`"`, content))); err != nil {
			t.Fatal(err)
		}
		if len(f.received) != 1 || !slices.Equal(f.received[0].Objects, []string{bob}) || f.received[0].Comment != content {
			t.Fatalf("got %+v", f.received)
		}
	})

	t.Run("id on another host or too long", func(t *testing.T) {
		f := newFlagFixture(t)
		for _, id := range []string{"https://elsewhere.example/flags/1", "https://b.example/" + strings.Repeat("a", 2000)} {
			body := `{"id":"` + id + `","type":"Flag","actor":"https://b.example/actor","object":"` + note + `"}`
			if err := ProcessFlagActivity(f.app, instance, recipient, decodeFlag(t, body)); err != nil {
				t.Fatal(err)
			}
		}
		if len(f.received) != 2 || f.received[0].URI != "" || f.received[1].URI != "" {
			t.Fatalf("got %+v", f.received)
		}
	})
}

func TestFlagLimits(t *testing.T) {
	recipient := flagActor("https://local.example/users/carol", "person", true)
	instance := flagActor("https://b.example/actor", "instance", false)
	address := func(i int) string { return "https://local.example/trail/" + strconv.Itoa(i) }
	list := func(entries ...string) string {
		quoted := make([]string, len(entries))
		for i, entry := range entries {
			quoted[i] = strconv.Quote(entry)
		}
		return "[" + strings.Join(quoted, ",") + "]"
	}
	send := func(t *testing.T, object, content string) []FlagReport {
		t.Helper()
		f := newFlagFixture(t)
		if err := ProcessFlagActivity(f.app, instance, recipient, decodeFlag(t, flagJSON("https://b.example/actor", object, content))); err != nil {
			t.Fatal(err)
		}
		return f.received
	}
	var entries []string
	for i := 0; i < 12; i++ {
		entries = append(entries, address(i))
	}

	t.Run("ten objects", func(t *testing.T) {
		got := send(t, list(entries[:10]...), "")
		if len(got) != 1 || !slices.Equal(got[0].Objects, entries[:10]) {
			t.Fatalf("got %+v", got)
		}
	})
	t.Run("eleven objects", func(t *testing.T) {
		got := send(t, list(entries[:11]...), "")
		if len(got) != 1 || !slices.Equal(got[0].Objects, entries[:10]) {
			t.Fatalf("got %+v", got)
		}
	})
	t.Run("duplicates count once and keep their first place", func(t *testing.T) {
		withDuplicates := append([]string{entries[0], entries[1], entries[0], entries[1]}, entries[2:10]...)
		got := send(t, list(withDuplicates...), "")
		if len(got) != 1 || !slices.Equal(got[0].Objects, entries[:10]) {
			t.Fatalf("got %+v", got)
		}
	})
	t.Run("an address is kept byte for byte", func(t *testing.T) {
		for _, variant := range []string{entries[0] + "/", strings.ToUpper(entries[0])} {
			got := send(t, list(variant), "")
			if len(got) != 1 || !slices.Equal(got[0].Objects, []string{variant}) {
				t.Fatalf("got %+v for %s", got, variant)
			}
		}
	})
	t.Run("comment of 5000 code points", func(t *testing.T) {
		comment := strings.Repeat("ä", 5000)
		got := send(t, `"`+entries[0]+`"`, comment)
		if len(got) != 1 || got[0].Comment != comment {
			t.Fatalf("the comment of 5000 code points was changed")
		}
	})
	t.Run("comment of 5001 code points", func(t *testing.T) {
		got := send(t, `"`+entries[0]+`"`, strings.Repeat("ä", 5001))
		if len(got) != 1 || utf8.RuneCountInString(got[0].Comment) != 5000 || !utf8.ValidString(got[0].Comment) {
			t.Fatalf("got a comment of %d code points", utf8.RuneCountInString(got[0].Comment))
		}
	})
	t.Run("emoji at the cut", func(t *testing.T) {
		got := send(t, `"`+entries[0]+`"`, strings.Repeat("a", 4999)+"\U0001F600\U0001F600")
		if len(got) != 1 || utf8.RuneCountInString(got[0].Comment) != 5000 || !strings.HasSuffix(got[0].Comment, "\U0001F600") || !utf8.ValidString(got[0].Comment) {
			t.Fatalf("the cut split a code point")
		}
	})
	t.Run("trimmed before it is cut", func(t *testing.T) {
		got := send(t, `"`+entries[0]+`"`, "  \r\n"+strings.Repeat("b", 5000)+"  ")
		if len(got) != 1 || got[0].Comment != strings.Repeat("b", 5000) {
			t.Fatalf("got a comment of %d code points", utf8.RuneCountInString(got[0].Comment))
		}
	})
	t.Run("nothing named", func(t *testing.T) {
		for _, object := range []string{`[]`, `[{"type":"Note"}]`} {
			if got := send(t, object, "text"); len(got) != 0 {
				t.Fatalf("%s reached the sink: %+v", object, got)
			}
		}
	})
}

func TestFlagRefusals(t *testing.T) {
	const object = `"https://local.example/trail/1"`
	person := flagActor("https://local.example/users/carol", "person", true)
	instanceRecipient := flagActor("https://local.example/actor", "instance", true)
	remote := flagActor("https://b.example/actor", "instance", false)
	local := flagActor("https://local.example/users/dave", "person", true)

	cases := []struct {
		name      string
		signer    *core.Record
		recipient *core.Record
		actor     string
	}{
		{"recipient is an instance actor", remote, instanceRecipient, "https://b.example/actor"},
		{"sender is local", local, person, "https://local.example/users/dave"},
		{"actor differs from the signer", remote, person, "https://b.example/users/other"},
		{"actor of another host", remote, person, "https://c.example/actor"},
		{"no actor", remote, person, ""},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			f := newFlagFixture(t)
			body := flagJSON(tc.actor, object, "text")
			if tc.actor == "" {
				body = `{"type":"Flag","object":` + object + `}`
			}
			if err := ProcessFlagActivity(f.app, tc.signer, tc.recipient, decodeFlag(t, body)); err != nil {
				t.Fatalf("a refusal returned %v", err)
			}
			if len(f.received) != 0 {
				t.Fatalf("the sink got %+v", f.received)
			}
			if f.logs() != "" {
				t.Fatalf("the refusal logged %q", f.logs())
			}
		})
	}
}

func TestFlagRateLimit(t *testing.T) {
	recipient := flagActor("https://local.example/users/carol", "person", true)
	flag := func(actor string) pub.Activity {
		return decodeFlag(t, flagJSON(actor, `"https://local.example/trail/1"`, "secret content"))
	}
	instanceB := flagActor("https://b.example/actor", "instance", false)
	personB := flagActor("https://B.Example/users/p", "person", false)
	instanceC := flagActor("https://c.example/actor", "instance", false)
	instancePort := flagActor("https://b.example:8443/actor", "instance", false)

	f := newFlagFixture(t)
	for i := 1; i <= 9; i++ {
		if err := ProcessFlagActivity(f.app, instanceB, recipient, flag("https://b.example/actor")); err != nil {
			t.Fatal(err)
		}
	}
	// The tenth, by a person on the same host in other letters.
	if err := ProcessFlagActivity(f.app, personB, recipient, flag("https://B.Example/users/p")); err != nil {
		t.Fatal(err)
	}
	if len(f.received) != 10 {
		t.Fatalf("%d of the first 10 Flags reached the sink", len(f.received))
	}

	if err := ProcessFlagActivity(f.app, instanceB, recipient, flag("https://b.example/actor")); err != nil {
		t.Fatalf("the 11th Flag returned %v", err)
	}
	if len(f.received) != 10 {
		t.Fatalf("the 11th Flag reached the sink")
	}
	if f.logs() != "" {
		t.Fatalf("the limit logged %q", f.logs())
	}

	for _, other := range []struct {
		signer *core.Record
		actor  string
	}{{instanceC, "https://c.example/actor"}, {instancePort, "https://b.example:8443/actor"}} {
		if err := ProcessFlagActivity(f.app, other.signer, recipient, flag(other.actor)); err != nil {
			t.Fatal(err)
		}
	}
	if len(f.received) != 12 {
		t.Fatalf("%d Flags reached the sink, want 12: other servers are not limited by b.example", len(f.received))
	}

	// All servers together get 200 an hour; 12 are used above.
	for i := 0; i < 188; i++ {
		if err := util.FlagTotalRateLimiter.CheckRateLimit(util.TotalRateLimitKey, util.TotalRateLimitKey); err != nil {
			t.Fatalf("claim %d of the total refused: %v", i+1, err)
		}
	}
	instanceD := flagActor("https://d.example/actor", "instance", false)
	if err := ProcessFlagActivity(f.app, instanceD, recipient, flag("https://d.example/actor")); err != nil {
		t.Fatalf("a Flag past the total returned %v", err)
	}
	if len(f.received) != 12 {
		t.Fatal("a Flag of a fresh server past the total reached the sink")
	}
	if f.logs() != "" {
		t.Fatalf("the total limit logged %q", f.logs())
	}
}
