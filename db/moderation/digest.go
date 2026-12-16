package moderation

import (
	"bytes"
	"embed"
	"errors"
	"fmt"
	htmltemplate "html/template"
	"net/mail"
	"net/url"
	"os"
	"strings"
	"sync"
	texttemplate "text/template"
	"time"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/mailer"
	"github.com/pocketbase/pocketbase/tools/types"
)

// DigestInterval is the shortest time between two digest mails.
const DigestInterval = time.Hour

// DigestSendTimeout is how long the sender waits for one recipient's mail
// server. The mail library sets no time limit of its own.
var DigestSendTimeout = 30 * time.Second

const (
	adminURLVariable = "POCKETBASE_ADMIN_URL"
	defaultAdminURL  = "http://localhost:8090"
	logoPath         = "/imgs/logo_text_light.png"
)

//go:embed digest.html digest.txt
var digestFiles embed.FS

var (
	digestHTML = htmltemplate.Must(htmltemplate.ParseFS(digestFiles, "digest.html"))
	digestText = texttemplate.Must(texttemplate.ParseFS(digestFiles, "digest.txt"))

	// digestSend lets one digest at a time talk to mail servers.
	digestSend sync.Mutex
	digestJobs sync.WaitGroup
)

var errSendTimeout = errors.New("the mail server did not answer in time")

// digestMail is all that reaches a digest: two numbers and an address.
type digestMail struct {
	New       int
	Open      int
	Link      string
	LocalOnly bool
	LogoURL   string
}

// AdminURL is the address the superusers reach the backend under. It comes
// from the environment only: the application URL setting holds the address of
// the website.
func AdminURL() (address string, isDefault bool) {
	address, isDefault, _ = adminURL()
	return address, isDefault
}

func adminURL() (address string, isDefault, invalid bool) {
	raw := strings.TrimSpace(os.Getenv(adminURLVariable))
	if raw == "" {
		return defaultAdminURL, true, false
	}
	parsed, err := url.Parse(raw)
	if err != nil || (parsed.Scheme != "http" && parsed.Scheme != "https") || parsed.Host == "" ||
		parsed.User != nil || parsed.RawQuery != "" || parsed.ForceQuery || parsed.Fragment != "" {
		return defaultAdminURL, true, true
	}
	return strings.TrimRight(raw, "/"), false, false
}

// logoURL is the logo of the website, when the website's address is known.
func logoURL() string {
	origin := strings.TrimRight(strings.TrimSpace(os.Getenv("ORIGIN")), "/")
	parsed, err := url.Parse(origin)
	if err != nil || (parsed.Scheme != "http" && parsed.Scheme != "https") || parsed.Host == "" {
		return ""
	}
	return origin + logoPath
}

// NotifyNewReport is the hook that runs after a report was stored. It never
// holds up the request: whatever happens to the mail happens in a goroutine of
// its own.
func NotifyNewReport() func(e *core.RecordEvent) error {
	return func(e *core.RecordEvent) error {
		if e.App.Settings().SMTP.Enabled {
			app, id := e.App, e.Record.Id
			digestJobs.Add(1)
			go func() {
				defer digestJobs.Done()
				if _, err := deliverDigest(app, time.Now(), id); err != nil {
					app.Logger().Error("The report digest failed", "error", err)
				}
			}()
		}
		return e.Next()
	}
}

// WaitForDigests returns when every mail started by NotifyNewReport is done.
func WaitForDigests() {
	digestJobs.Wait()
}

// SendDueDigest sends the digest when open reports are waiting that no mail
// has counted and the last mail is an hour old or older.
func SendDueDigest(app core.App, now time.Time) (sent bool, err error) {
	return deliverDigest(app, now, "")
}

// deliverDigest claims the waiting reports and mails the superusers. first is
// the report that was just stored: it is mailed at once when no other open
// report is older or has been mailed, which means the queue was empty before
// it. Without it the hourly rule decides.
func deliverDigest(app core.App, now time.Time, first string) (sent bool, err error) {
	defer func() {
		if r := recover(); r != nil {
			app.Logger().Error(fmt.Sprintf("The report digest panicked: %v", r))
			sent, err = false, nil
		}
	}()
	// Without SMTP the mail client falls back to a sendmail binary, and
	// nothing may count as reported then.
	if !app.Settings().SMTP.Enabled {
		return false, nil
	}

	var counts digestMail
	err = app.RunInTransaction(func(tx core.App) error {
		due, err := digestDue(tx, now, first)
		if err != nil || !due {
			return err
		}
		result, err := tx.DB().NewQuery(`UPDATE reports SET notified_at = {:now}
			WHERE status = 'open' AND COALESCE(notified_at, '') = ''`).
			Bind(dbx.Params{"now": now.UTC().Format(types.DefaultDateLayout)}).Execute()
		if err != nil {
			return err
		}
		claimed, err := result.RowsAffected()
		if err != nil || claimed == 0 {
			return err
		}
		counts.New = int(claimed)
		return tx.DB().NewQuery("SELECT COUNT(*) FROM reports WHERE status = 'open'").Row(&counts.Open)
	})
	if err != nil || counts.New == 0 {
		return false, err
	}

	address, isDefault, invalid := adminURL()
	if invalid {
		app.Logger().Warn(adminURLVariable + " is not an http or https address without user, query or fragment; the local address is used")
	}
	counts.Link = address + "/moderation/"
	counts.LocalOnly = isDefault
	counts.LogoURL = logoURL()
	sendDigest(app, counts)
	return true, nil
}

// digestDue says whether a mail is allowed now. It runs inside the transaction
// that claims, so two runs at once cannot both pass.
func digestDue(app core.App, now time.Time, first string) (bool, error) {
	if first != "" {
		var n int
		err := app.DB().NewQuery(`SELECT COUNT(*) FROM reports r WHERE r.id = {:id} AND r.status = 'open'
			AND COALESCE(r.notified_at, '') = ''
			AND NOT EXISTS (SELECT 1 FROM reports o WHERE o.status = 'open' AND o.id != r.id
				AND (COALESCE(o.notified_at, '') != '' OR o.created < r.created
					OR (o.created = r.created AND o.id < r.id)))`).
			Bind(dbx.Params{"id": first}).Row(&n)
		return n > 0, err
	}

	var waiting int
	if err := app.DB().NewQuery(`SELECT COUNT(*) FROM reports WHERE status = 'open'
		AND COALESCE(notified_at, '') = ''`).Row(&waiting); err != nil || waiting == 0 {
		return false, err
	}
	// Both sides are stored text of one layout: UTC with milliseconds.
	var last string
	if err := app.DB().NewQuery("SELECT COALESCE(MAX(notified_at), '') FROM reports").Row(&last); err != nil {
		return false, err
	}
	return last == "" || last <= now.Add(-DigestInterval).UTC().Format(types.DefaultDateLayout), nil
}

// sendDigest mails every superuser with an address, one message each. A
// refused address or a silent server costs that recipient's mail only.
func sendDigest(app core.App, counts digestMail) {
	digestSend.Lock()
	defer digestSend.Unlock()
	defer func() {
		if r := recover(); r != nil {
			app.Logger().Error(fmt.Sprintf("Sending the report digest panicked: %v", r))
		}
	}()

	var htmlBody, textBody bytes.Buffer
	if err := digestHTML.Execute(&htmlBody, counts); err != nil {
		app.Logger().Error("The report digest could not be rendered", "error", err)
		return
	}
	if err := digestText.Execute(&textBody, counts); err != nil {
		app.Logger().Error("The report digest could not be rendered", "error", err)
		return
	}
	superusers, err := app.FindAllRecords(core.CollectionNameSuperusers)
	if err != nil {
		app.Logger().Error("The superusers of the report digest could not be read", "error", err)
		return
	}

	noun := "reports"
	if counts.New == 1 {
		noun = "report"
	}
	subject := fmt.Sprintf("wanderer: %d new %s, %d open", counts.New, noun, counts.Open)
	from := mail.Address{Address: app.Settings().Meta.SenderAddress, Name: app.Settings().Meta.SenderName}

	for _, superuser := range superusers {
		if superuser.Email() == "" {
			continue
		}
		message := &mailer.Message{
			From:    from,
			To:      []mail.Address{{Address: superuser.Email()}},
			Subject: subject,
			HTML:    htmlBody.String(),
			Text:    textBody.String(),
		}
		if err := sendWithin(app.NewMailClient(), message, DigestSendTimeout); err != nil {
			app.Logger().Error("The report digest was not delivered", "superuser", superuser.Id, "error", err)
		}
	}
}

// sendWithin sends from a goroutine of its own and gives up after limit; a send
// that hangs ends when its connection does.
func sendWithin(client mailer.Mailer, message *mailer.Message, limit time.Duration) error {
	done := make(chan error, 1)
	go func() {
		defer func() {
			if r := recover(); r != nil {
				done <- fmt.Errorf("the mail sender panicked: %v", r)
			}
		}()
		done <- client.Send(message)
	}()
	timer := time.NewTimer(limit)
	defer timer.Stop()
	select {
	case err := <-done:
		return err
	case <-timer.C:
		return errSendTimeout
	}
}
