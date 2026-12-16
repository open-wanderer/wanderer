package main

import (
	"errors"
	"net"
	"net/http"
	"regexp"
	"strings"
	"sync"
	"testing"
	"time"

	"pocketbase/moderation"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/types"
)

// digestWorld is a report world whose mail server is a list: every message
// that would leave the server is recorded, and one address can be refused.
type digestWorld struct {
	*caseWorld
	mu      sync.Mutex
	sent    []core.MailerEvent
	refused map[string]bool
}

func newDigestWorld(t *testing.T) *digestWorld {
	t.Helper()
	t.Setenv("POCKETBASE_ADMIN_URL", "https://pb.example.org")
	w := &digestWorld{caseWorld: newCaseWorld(t), refused: map[string]bool{}}
	w.f.app.Settings().SMTP.Enabled = true
	w.f.app.OnMailerSend().UnbindAll()
	w.f.app.OnMailerSend().BindFunc(func(e *core.MailerEvent) error {
		w.mu.Lock()
		defer w.mu.Unlock()
		w.sent = append(w.sent, *e)
		if w.refused[e.Message.To[0].Address] {
			return errors.New("550 mailbox unavailable")
		}
		return nil
	})
	return w
}

func (w *digestWorld) smtp(on bool) {
	w.t.Helper()
	moderation.WaitForDigests()
	w.f.app.Settings().SMTP.Enabled = on
}

func (w *digestWorld) messages() []core.MailerEvent {
	w.mu.Lock()
	defer w.mu.Unlock()
	return append([]core.MailerEvent(nil), w.sent...)
}

// settle waits for the mail of the reports stored so far.
func (w *digestWorld) settle() {
	w.t.Helper()
	moderation.WaitForDigests()
}

func (w *digestWorld) wantMails(want int) {
	w.t.Helper()
	w.settle()
	if got := len(w.messages()); got != want {
		w.t.Fatalf("%d mails, want %d", got, want)
	}
}

func (w *digestWorld) wantSubject(subject string) {
	w.t.Helper()
	messages := w.messages()
	if len(messages) == 0 {
		w.t.Fatal("no mail")
	}
	if got := messages[len(messages)-1].Message.Subject; got != subject {
		w.t.Errorf("subject = %q, want %q", got, subject)
	}
}

// run is one run of the job at a given time.
func (w *digestWorld) run(now time.Time) bool {
	w.t.Helper()
	sent, err := moderation.SendDueDigest(w.f.app, now)
	if err != nil {
		w.t.Fatal(err)
	}
	return sent
}

func (w *digestWorld) trail(name string) *core.Record {
	w.t.Helper()
	return w.publicTrail(w.b, name)
}

// mailTime is the newest mail time stored on any report.
func (w *digestWorld) mailTime() time.Time {
	w.t.Helper()
	var stored string
	if err := w.f.app.DB().NewQuery("SELECT COALESCE(MAX(notified_at), '') FROM reports").Row(&stored); err != nil || stored == "" {
		w.t.Fatalf("mail time %q: %v", stored, err)
	}
	moment, err := types.ParseDateTime(stored)
	if err != nil {
		w.t.Fatal(err)
	}
	return moment.Time()
}

func (w *digestWorld) setMailTime(stored string) {
	w.t.Helper()
	if _, err := w.f.app.DB().NewQuery("UPDATE reports SET notified_at = {:at} WHERE COALESCE(notified_at, '') != ''").
		Bind(dbx.Params{"at": stored}).Execute(); err != nil {
		w.t.Fatal(err)
	}
}

func (w *digestWorld) resolveAll() {
	w.t.Helper()
	if _, err := w.f.app.DB().NewQuery(`UPDATE reports SET status = 'resolved', action = 'dismissed',
		resolved_at = {:at} WHERE status = 'open'`).Bind(dbx.Params{"at": types.NowDateTime().String()}).Execute(); err != nil {
		w.t.Fatal(err)
	}
}

func (w *digestWorld) waiting() int {
	return w.count("SELECT COUNT(*) FROM reports WHERE status = 'open' AND COALESCE(notified_at, '') = ''")
}

func TestDigestTiming(t *testing.T) {
	t.Run("the first report is mailed at once and later ones by the hour", func(t *testing.T) {
		w := newDigestWorld(t)
		one, two := w.trail("one"), w.trail("two")

		w.report(w.a, "trail", one, "spam")
		w.wantMails(1)
		w.wantSubject("wanderer: 1 new report, 1 open")
		anchor := w.mailTime()

		w.report(w.c, "trail", two, "spam")
		w.wantMails(1)
		if w.run(anchor.Add(time.Hour - time.Millisecond)) {
			t.Error("a mail went out 59 minutes 59.999 seconds after the last one")
		}
		w.wantMails(1)
		if !w.run(anchor.Add(time.Hour)) {
			t.Fatal("no mail exactly an hour after the last one")
		}
		w.wantMails(2)
		w.wantSubject("wanderer: 1 new report, 2 open")

		if w.run(anchor.Add(time.Hour + time.Second)) {
			t.Error("a second run sent the same reports again")
		}
		if w.run(anchor.Add(72 * time.Hour)) {
			t.Error("a mail went out although nothing new arrived for days")
		}
		w.wantMails(2)
	})

	t.Run("a queue that was emptied counts as empty", func(t *testing.T) {
		w := newDigestWorld(t)
		w.report(w.a, "trail", w.trail("one"), "spam")
		w.wantMails(1)

		w.resolveAll()
		w.report(w.c, "trail", w.trail("two"), "spam")
		w.wantMails(2)
		w.wantSubject("wanderer: 1 new report, 1 open")
	})

	t.Run("an open report that was mailed keeps the queue from being empty", func(t *testing.T) {
		w := newDigestWorld(t)
		mailed := w.f.save("reports", map[string]any{"target_kind": "trail", "target_id": "aaaaaaaaaaaaaaa",
			"target_iri": "https://example.com/api/v1/trail/x", "category": "spam", "comment": "mailed before",
			"status": "open", "notified_at": types.NowDateTime().String()})
		if _, err := w.f.app.DB().NewQuery("UPDATE reports SET created = '2099-01-01 00:00:00.000Z' WHERE id = {:id}").
			Bind(dbx.Params{"id": mailed.Id}).Execute(); err != nil {
			t.Fatal(err)
		}

		w.report(w.a, "trail", w.trail("one"), "spam")
		w.wantMails(0)
		if got := w.waiting(); got != 1 {
			t.Errorf("%d reports waiting, want the new one", got)
		}
	})

	t.Run("a reopened report is open and is not new", func(t *testing.T) {
		w := newDigestWorld(t)
		w.smtp(false)
		first := w.trail("one")
		w.report(w.a, "trail", first, "spam")
		w.resolveAll()
		var id string
		if err := w.f.app.DB().NewQuery("SELECT id FROM reports").Row(&id); err != nil {
			t.Fatal(err)
		}
		if result, err := moderation.Reopen(w.f.app, id); err != nil || !result.Reopened {
			t.Fatalf("reopen = %+v, %v", result, err)
		}
		w.smtp(true)
		if w.run(time.Now().Add(48 * time.Hour)) {
			t.Fatal("reopening a report made a mail due")
		}

		w.report(w.c, "trail", w.trail("two"), "spam")
		w.wantMails(0)
		if !w.run(time.Now().Add(48 * time.Hour)) {
			t.Fatal("the new report was not mailed")
		}
		w.wantSubject("wanderer: 1 new report, 2 open")
	})

	t.Run("a report of the server without a reporter counts like any other", func(t *testing.T) {
		w := newDigestWorld(t)
		w.f.save("reports", map[string]any{"target_kind": "trail", "target_id": "aaaaaaaaaaaaaaa",
			"target_iri": "https://example.com/api/v1/trail/x", "category": "spam", "comment": "by the server", "status": "open"})
		w.wantMails(1)
		w.wantSubject("wanderer: 1 new report, 1 open")
	})

	t.Run("nothing is sent or claimed while mail is off", func(t *testing.T) {
		w := newDigestWorld(t)
		w.smtp(false)
		w.report(w.a, "trail", w.trail("one"), "spam")
		w.report(w.c, "trail", w.trail("two"), "spam")
		w.settle()
		if sent := w.run(time.Now().Add(48 * time.Hour)); sent {
			t.Fatal("a run sent a mail while mail is off")
		}
		w.wantMails(0)
		if got := w.waiting(); got != 2 {
			t.Fatalf("%d reports waiting while mail is off, want 2", got)
		}

		w.smtp(true)
		if !w.run(time.Now().Add(48 * time.Hour)) {
			t.Fatal("no mail after mail was switched on")
		}
		w.wantMails(1)
		w.wantSubject("wanderer: 2 new reports, 2 open")
		if got := w.waiting(); got != 0 {
			t.Errorf("%d reports still waiting", got)
		}
	})

	t.Run("the zone and summer time change nothing", func(t *testing.T) {
		cases := []struct {
			zone, last string
			// due is the moment the next mail is due, in UTC.
			due string
		}{
			{"Europe/Berlin", "2026-03-29 00:30:00.000Z", "2026-03-29 01:30:00.000Z"},
			{"America/New_York", "2026-11-01 05:30:00.000Z", "2026-11-01 06:30:00.000Z"},
			{"Pacific/Auckland", "2026-09-26 13:59:59.500Z", "2026-09-26 14:59:59.500Z"},
			{"UTC", "2026-06-01 10:00:00.250Z", "2026-06-01 11:00:00.250Z"},
		}
		for _, c := range cases {
			t.Run(c.zone, func(t *testing.T) {
				zone, err := time.LoadLocation(c.zone)
				if err != nil {
					t.Skip("no time zone data:", err)
				}
				w := newDigestWorld(t)
				w.report(w.a, "trail", w.trail("one"), "spam")
				w.wantMails(1)
				w.report(w.c, "trail", w.trail("two"), "spam")
				w.setMailTime(c.last)

				previous := time.Local
				time.Local = zone
				t.Cleanup(func() { time.Local = previous })
				due, err := types.ParseDateTime(c.due)
				if err != nil {
					t.Fatal(err)
				}
				if w.run(due.Time().In(zone).Add(-time.Millisecond)) {
					t.Error("a mail went out a millisecond early")
				}
				if !w.run(due.Time().In(zone)) {
					t.Error("no mail at the moment it is due")
				}
			})
		}
	})

	t.Run("two reports stored at the same moment give one mail", func(t *testing.T) {
		w := newDigestWorld(t)
		trails := []*core.Record{w.trail("one"), w.trail("two")}
		tokens := []string{w.api.token(w.a), w.api.token(w.c)}
		var wg sync.WaitGroup
		start := make(chan struct{})
		statuses := make([]int, 2)
		for i := range trails {
			wg.Add(1)
			go func() {
				defer wg.Done()
				<-start
				statuses[i], _ = w.reportPost(tokens[i], "", map[string]string{"target_kind": "trail",
					"target_id": trails[i].Id, "category": "spam", "comment": "same moment"}, nil)
			}()
		}
		close(start)
		wg.Wait()
		for i, status := range statuses {
			if status != http.StatusOK {
				t.Fatalf("report %d = %d", i, status)
			}
		}
		w.wantMails(1)
	})

	t.Run("two runs at the same moment give one mail", func(t *testing.T) {
		w := newDigestWorld(t)
		w.smtp(false)
		w.report(w.a, "trail", w.trail("one"), "spam")
		w.report(w.c, "trail", w.trail("two"), "spam")
		w.smtp(true)

		var wg sync.WaitGroup
		start := make(chan struct{})
		for range 2 {
			wg.Add(1)
			go func() {
				defer wg.Done()
				<-start
				if _, err := moderation.SendDueDigest(w.f.app, time.Now().Add(time.Hour)); err != nil {
					t.Error(err)
				}
			}()
		}
		close(start)
		wg.Wait()
		w.wantMails(1)
		w.wantSubject("wanderer: 2 new reports, 2 open")
	})
}

var hrefPattern = regexp.MustCompile(`href="([^"]*)"`)

func TestDigestContent(t *testing.T) {
	w := newDigestWorld(t)
	t.Setenv("ORIGIN", "https://website.example")
	w.f.app.Settings().Meta.AppURL = "https://app-setting.example"
	author := w.account("yan_author")
	reporter := w.account("zoe_reporter")
	secret := "Ridge of secrets"
	trail := w.publicTrail(author, secret)
	markup := `<script>alert("zq-marker")</script><b>bold-marker</b> & more`

	post := func(actor *core.Record, target *core.Record, category string) {
		t.Helper()
		status, body := w.reportPost(w.api.token(actor), "", map[string]string{"target_kind": "trail",
			"target_id": target.Id, "category": category, "comment": markup}, nil)
		if status != http.StatusOK {
			t.Fatalf("report = %d: %s", status, body)
		}
	}
	post(reporter, trail, "harassment")
	w.wantMails(1)

	forbidden := []string{"yan_author", "zoe_reporter", secret, "alert", "zq-marker", "bold-marker", "harassment",
		"script", "&amp; more", "app-setting.example"}
	checkBare := func(name, text string) {
		t.Helper()
		for _, value := range forbidden {
			if strings.Contains(text, value) {
				t.Errorf("%s holds %q", name, value)
			}
		}
	}
	link := "https://pb.example.org/moderation/"

	one := w.messages()[0].Message
	if one.Subject != "wanderer: 1 new report, 1 open" {
		t.Errorf("subject = %q", one.Subject)
	}
	wantText := "Reports to review\n\nNew reports: 1\nOpen reports: 1\n\nReview them here: " + link + "\n\n" +
		"This email contains no details of the reports. Sign in as a superuser to read them.\n" +
		"You get at most one email an hour, and none when nothing new arrived.\n"
	if one.Text != wantText {
		t.Errorf("text = %q, want %q", one.Text, wantText)
	}
	checkBare("subject", one.Subject)
	checkBare("text", one.Text)
	checkBare("html", one.HTML)
	for _, want := range []string{"Reports to review", "New reports: 1", "Open reports: 1", "Open the review page",
		"If the button does not work, open this address:", "This email contains no details of the reports. Sign in as a superuser to read them.",
		"You get at most one email an hour, and none when nothing new arrived."} {
		if !strings.Contains(one.HTML, want) {
			t.Errorf("html lacks %q", want)
		}
	}
	hrefs := hrefPattern.FindAllStringSubmatch(one.HTML, -1)
	if len(hrefs) != 1 || hrefs[0][1] != link {
		t.Errorf("links of the html = %v, want only %s", hrefs, link)
	}
	if got := strings.Count(one.HTML, link); got != 2 {
		t.Errorf("html holds the link %d times, want in the button and in the sentence", got)
	}
	if strings.Contains(one.HTML, "localhost") || strings.Contains(one.Text, "localhost") {
		t.Error("the sentence about the local address appears although the address is set")
	}
	if !strings.Contains(one.HTML, `src="https://website.example/imgs/logo_text_light.png"`) {
		t.Error("the logo is missing although the website's address is known")
	}
	if strings.Contains(link, "website.example") || strings.Contains(link, "example.com") {
		t.Errorf("the link %q holds the website's address", link)
	}

	t.Run("three reports", func(t *testing.T) {
		w.report(w.a, "trail", w.trail("two"), "spam")
		w.report(w.c, "trail", w.trail("three"), "other")
		w.report(w.a, "trail", w.trail("four"), "other")
		w.settle()
		if !w.run(time.Now().Add(2 * time.Hour)) {
			t.Fatal("no mail")
		}
		last := w.messages()[1].Message
		if last.Subject != "wanderer: 3 new reports, 4 open" {
			t.Errorf("subject = %q", last.Subject)
		}
		if !strings.Contains(last.Text, "New reports: 3\nOpen reports: 4\n") || !strings.Contains(last.HTML, "New reports: 3") {
			t.Errorf("counts missing: %q", last.Text)
		}
		checkBare("text of three", last.Text)
		checkBare("html of three", last.HTML)
	})

	t.Run("the address of the backend", func(t *testing.T) {
		cases := map[string]string{
			"https://pb.example.org":        "https://pb.example.org/moderation/",
			"https://pb.example.org/":       "https://pb.example.org/moderation/",
			"https://pb.example.org/admin/": "https://pb.example.org/admin/moderation/",
			"http://10.0.0.5:8090":          "http://10.0.0.5:8090/moderation/",
			"":                              "http://localhost:8090/moderation/",
			"ftp://pb.example.org":          "http://localhost:8090/moderation/",
			"javascript:alert(1)":           "http://localhost:8090/moderation/",
			"pb.example.org":                "http://localhost:8090/moderation/",
			"https://pb.example.org/?a=b":   "http://localhost:8090/moderation/",
			"https://user@pb.example.org":   "http://localhost:8090/moderation/",
		}
		for value, want := range cases {
			t.Run(value, func(t *testing.T) {
				t.Setenv("POCKETBASE_ADMIN_URL", value)
				address, isDefault := moderation.AdminURL()
				if got := address + "/moderation/"; got != want {
					t.Errorf("link = %q, want %q", got, want)
				}
				if isDefault != (want == "http://localhost:8090/moderation/") {
					t.Errorf("isDefault = %v for %q", isDefault, value)
				}
			})
		}
	})

	t.Run("without an address the local one comes with its sentence", func(t *testing.T) {
		five := w.trail("five")
		t.Setenv("POCKETBASE_ADMIN_URL", "")
		t.Setenv("ORIGIN", "")
		before := len(w.messages())
		w.report(w.c, "trail", five, "spam")
		if !w.run(time.Now().Add(4 * time.Hour)) {
			t.Fatal("no mail")
		}
		message := w.messages()[before].Message
		sentence := "This address only works from the server itself, for example through an SSH tunnel. " +
			"To change it, set POCKETBASE_ADMIN_URL to the address of the backend."
		for name, text := range map[string]string{"text": message.Text, "html": message.HTML} {
			if !strings.Contains(text, "http://localhost:8090/moderation/") || !strings.Contains(text, sentence) {
				t.Errorf("%s lacks the local link or the sentence", name)
			}
		}
		if strings.Contains(message.HTML, "<img") || !strings.Contains(message.HTML, "wanderer</span>") {
			t.Error("the header shows an image although the website's address is unknown")
		}
	})

	t.Run("an address that is no web address is logged", func(t *testing.T) {
		t.Setenv("POCKETBASE_ADMIN_URL", "ftp://pb.example.org")
		w.f.app.Settings().Logs.MaxDays = 7
		six := w.trail("six")
		w.report(w.a, "trail", six, "spam")
		if !w.run(time.Now().Add(6 * time.Hour)) {
			t.Fatal("no mail")
		}
		if got := loggedText(t, w.f.app); !strings.Contains(got, "POCKETBASE_ADMIN_URL") {
			t.Errorf("nothing was logged about the address: %q", got)
		}
	})
}

func TestDigestRecipients(t *testing.T) {
	w := newDigestWorld(t)
	w.f.app.Settings().Logs.MaxDays = 7
	w.f.save("_superusers", map[string]any{"email": "refused@example.com", "password": "test-password"})
	w.f.save("_superusers", map[string]any{"email": "third@example.com", "password": "test-password"})
	w.refused["refused@example.com"] = true

	w.report(w.a, "trail", w.trail("one"), "spam")
	w.wantMails(3)

	got := map[string]int{}
	for _, event := range w.messages() {
		if len(event.Message.To) != 1 {
			t.Errorf("a message has %d recipients", len(event.Message.To))
		}
		got[event.Message.To[0].Address]++
	}
	for _, address := range []string{"root@example.com", "refused@example.com", "third@example.com"} {
		if got[address] != 1 {
			t.Errorf("%s got %d messages, want 1 (%v)", address, got[address], got)
		}
	}
	if text := loggedText(t, w.f.app); !strings.Contains(text, "was not delivered") {
		t.Errorf("the refusal was not logged: %q", text)
	}
}

func TestDigestNeverBlocks(t *testing.T) {
	silent, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	var connections []net.Conn
	var connMu sync.Mutex
	go func() {
		for {
			conn, err := silent.Accept()
			if err != nil {
				return
			}
			connMu.Lock()
			connections = append(connections, conn)
			connMu.Unlock()
		}
	}()
	t.Cleanup(func() {
		silent.Close()
		connMu.Lock()
		defer connMu.Unlock()
		for _, conn := range connections {
			conn.Close()
		}
	})

	w := newDigestWorld(t)
	w.f.app.Settings().Logs.MaxDays = 7
	address := silent.Addr().(*net.TCPAddr)
	w.f.app.Settings().SMTP.Host = "127.0.0.1"
	w.f.app.Settings().SMTP.Port = address.Port
	w.f.app.OnMailerSend().UnbindAll()

	previous := moderation.DigestSendTimeout
	moderation.DigestSendTimeout = 1500 * time.Millisecond
	t.Cleanup(func() { moderation.DigestSendTimeout = previous })

	started := time.Now()
	w.report(w.a, "trail", w.trail("one"), "spam")
	if took := time.Since(started); took > time.Second {
		t.Errorf("creating a report took %v while the mail server was silent", took)
	}
	w.settle()
	if text := loggedText(t, w.f.app); !strings.Contains(text, "was not delivered") {
		t.Errorf("the silent server was not logged: %q", text)
	}

	t.Run("the next digest works", func(t *testing.T) {
		w.f.app.OnMailerSend().UnbindAll()
		w.f.app.OnMailerSend().BindFunc(func(e *core.MailerEvent) error {
			w.mu.Lock()
			defer w.mu.Unlock()
			w.sent = append(w.sent, *e)
			return nil
		})
		w.report(w.c, "trail", w.trail("two"), "spam")
		w.settle()
		if !w.run(time.Now().Add(2 * time.Hour)) {
			t.Fatal("no digest after a silent server")
		}
		w.wantMails(1)
	})

	t.Run("a panic of the sender is logged and the server goes on", func(t *testing.T) {
		w.f.app.OnMailerSend().UnbindAll()
		w.f.app.OnMailerSend().BindFunc(func(e *core.MailerEvent) error { panic("sender broke") })
		w.resolveAll()
		w.report(w.a, "trail", w.trail("three"), "spam")
		w.settle()
		if text := loggedText(t, w.f.app); !strings.Contains(text, "panicked") {
			t.Errorf("the panic was not logged: %q", text)
		}
		if got := w.count("SELECT COUNT(*) FROM reports"); got != 3 {
			t.Errorf("%d reports stored, want 3", got)
		}
		status, _ := w.send(w.api.token(w.c), "", "trail", w.trail("four").Id, "spam")
		if status != http.StatusOK {
			t.Errorf("a report after the panic = %d", status)
		}
		w.settle()
	})
}
